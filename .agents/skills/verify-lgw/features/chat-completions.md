# Chat completions

## Sub-features

- Resolve a client model to exactly one provider through `[routes]`.
- Pick an eligible account: covered headroom on the hard gate, sticky session
  first, then consume-first below the soft threshold.
- Relay a non-streaming JSON completion and an SSE stream.
- Settle the upstream usage into the SQLite ledger, then surface it through
  `lgw tail`, `lgw usage`, the console and `/v1/usage`.
- Retry an upstream 429 and switch accounts. The seed does not cover this.
- Require `server.local_key` on every `/v1` request. The verification run
  sets a fake loopback token, exported as `$LOCAL_KEY`.

## How to get to it (user POV)

Point an OpenAI-compatible client at `$GATEWAY_URL/v1`. Use a model that
appears in `[routes]`; the generated config routes `z-ai/glm-5.3-flash` to
`xkiro`, and the fake provider answers for it.

## Driving it with run.sh, curl and the Chrome DevTools MCP

One command runs the whole proof:

```bash
bash .agents/skills/verify-lgw/helpers/prove-chat.sh
```

It sends one request, then asserts:

- HTTP 200 and a completion whose model, content and `total_tokens` are the
  fake provider's.
- The fake provider's JSONL line for the request, with `Bearer verify-key` and
  the client's model in the body.
- The rolling window's `used` grew between the before and after `/v1/usage`
  reads, and the account is still `active`.
- `/v1/models`, `lgw usage` and `lgw tail` mention the model.

To drive it by hand:

```bash
eval "$(bash .agents/skills/verify-lgw/helpers/run.sh env)"
curl -sS -D "$EVIDENCE_DIR/chat.headers" \
  -H "Authorization: Bearer $LOCAL_KEY" -H 'Content-Type: application/json' \
  -d "{\"model\":\"$MODEL\",\"messages\":[{\"role\":\"user\",\"content\":\"ping\"}]}" \
  "$GATEWAY_URL/v1/chat/completions" | tee "$EVIDENCE_DIR/chat.response.json"
grep '/v1/chat/completions' "$UPSTREAM_LOG" | tail -1
"$LGW" --color never --config "$CONFIG" tail --limit 5
```

For the streaming path add `"stream":true` to the body and `-N` to curl, then
assert the body ends with `data: [DONE]`:

```bash
curl -sS -N -H "Authorization: Bearer $LOCAL_KEY" -H 'Content-Type: application/json' \
  -d "{\"model\":\"$MODEL\",\"stream\":true,\"messages\":[{\"role\":\"user\",\"content\":\"ping\"}]}" \
  "$GATEWAY_URL/v1/chat/completions" | tee "$EVIDENCE_DIR/chat.sse"
tail -2 "$EVIDENCE_DIR/chat.sse"
```

A proof should exercise an OpenAI client path, not a test-only route. Capture
the request, the response, the upstream line and the ledger row.

## Gotchas

- `429 no eligible account` means no account passed the gate. Run `run.sh
  doctor`, then `lgw status`; a probe that failed leaves the account out of the
  pool even though the process is up.
- The fake provider does not validate the key's value. The upstream bearer
  assertion reads the JSONL log; the client's bearer is the local token, which
  the gateway consumes and never forwards.
- The fake provider always returns 200. It cannot prove 429 failover, retry
  classification, `Retry-After`, streaming cancellation or upstream payload
  quirks. Add a recorded fixture or a real provider run before claiming those.
- The generated run config sets `server.local_key` to `verify-local-key` and
  exports it as `$LOCAL_KEY`. A missing or wrong bearer gets `401` before the
  request reaches routing. This token is not a provider credential.
- Settlement is asynchronous. `prove-chat.sh` retries the ledger reads; a
  one-shot `lgw tail` immediately after the response can still lag.