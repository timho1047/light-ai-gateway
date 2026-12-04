# Responses API

## Sub-features

- `POST /v1/responses` as a byte-transparent passthrough. The upstream status,
  content type and body reach the client unchanged: lgw does not rename events,
  rewrite ids or reorder frames.
- A meter dialect for the surface: usage from `response.completed.response.usage`
  (or the top-level `usage` of a JSON body), `input_tokens_details.cached_tokens`,
  `output_tokens_details.reasoning_tokens`, the `response.*` terminal events, and
  bare-string deltas.
- Five fields are interpreted, everything else is forwarded: `model` (routing),
  `input` and `max_output_tokens` (the gate estimate), `stream` (the Accept
  header) and `previous_response_id` (the sticky session key).
- Settlement binds the upstream response id to the account that served it, so a
  follow-up that names `previous_response_id` lands on the account that stored
  the response.
- `background: true` is refused with 400 `unsupported_parameter`. There is no
  `GET` or `DELETE /v1/responses/{id}`.
- A provider that serves only chat completions answers 404 or 405; lgw returns
  400 `unsupported_endpoint`, names the provider and points at
  `/v1/chat/completions`, without retrying on another account.

## How to get to it (user POV)

Point a Responses-API client at `$GATEWAY_URL/v1` and use a model that appears in
`[routes]`. The generated config routes `z-ai/glm-5.3-flash` to `xkiro`, and the
fake provider answers `POST /v1/responses` for it.

## Driving it with run.sh, curl and the Chrome DevTools MCP

One command runs the whole proof:

```bash
bash .agents/skills/verify-lgw/helpers/prove-responses.sh
```

It sends one JSON and one SSE request, then asserts:

- HTTP 200 and `"object": "response"` with the fake provider's text.
- Usage `9/5/14` and `input_tokens_details.cached_tokens` 2, so the dialect read
  the Responses field names rather than the chat ones.
- The stream carries `response.created`, `response.output_text.delta` and
  `response.completed` in that order, and no `[DONE]`.
- Two upstream JSONL lines with `Bearer verify-key`, the client's model, and no
  `stream_options` in the body.
- `lgw tail` settles both requests as `ok`, and the usage report prices them.

To drive it by hand:

```bash
eval "$(bash .agents/skills/verify-lgw/helpers/run.sh env)"
curl -sS -D "$EVIDENCE_DIR/responses.headers" \
  -H "Authorization: Bearer $LOCAL_KEY" -H 'Content-Type: application/json' \
  -d "{\"model\":\"$MODEL\",\"input\":\"ping\",\"max_output_tokens\":32}" \
  "$GATEWAY_URL/v1/responses" | tee "$EVIDENCE_DIR/responses.response.json"
grep '/v1/responses' "$UPSTREAM_LOG" | tail -1
"$LGW" --color never --config "$CONFIG" tail --limit 5
```

For the streaming path add `"stream":true` and `-N`, then check the terminal
event and the absence of `[DONE]`:

```bash
curl -sS -N -H "Authorization: Bearer $LOCAL_KEY" -H 'Content-Type: application/json' \
  -d "{\"model\":\"$MODEL\",\"input\":\"ping\",\"stream\":true}" \
  "$GATEWAY_URL/v1/responses" | tee "$EVIDENCE_DIR/responses.sse"
tail -4 "$EVIDENCE_DIR/responses.sse"
```

## Gotchas

- The fake provider mints one fixed id, `resp_verify`, and the run has one
  account, so the binding is exercised but a second account is what would prove
  an account switch. Prove failover with a recorded fixture or a real provider
  run that has two eligible accounts.
- `background: true` gets 400. Polling and cancellation are not part of this
  surface, so do not read a passing stream as proof that they exist.
- A `previous_response_id` whose binding was evicted from the sticky map rebinds
  to another account, and the upstream then answers `not found`. The client sees
  that as a 400 with the provider's message.
- The fake provider always answers 200 with fixed usage. It cannot prove a
  provider that rejects the endpoint with 404, a `response.failed` frame, or a
  truncated stream. The Rust integration tests cover those; say so instead of
  claiming this journey does.
- Settlement is asynchronous. The proof script retries the ledger reads, and a
  one-shot `lgw tail` right after the response can still lag.
