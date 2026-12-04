---
name: verify-lgw
description: Prove light-ai-gateway behavior on the real running app, without real provider credentials. Launch an isolated gateway against a fake provider, drive /v1 and the browser console, inspect the ledger, and capture evidence. Use when changing the proxy, routing, quota gating, settlement, console or config reload.
---

# Verify lgw

`lgw` is an OpenAI-compatible gateway that pools provider accounts. The user
surfaces are `POST /v1/chat/completions`, `POST /v1/responses`, `GET /v1/models`,
`GET /v1/usage`, the browser console at `/`, and the `lgw`/`lgwl` commands.

The provider is the external boundary. This skill replaces it with a fake
provider on loopback (`helpers/fake_upstream.py`), so the gateway's own
routing, quota gates, ledger, console and reload path run for real without
spending money or needing a credential. The fake provider is the only mock.
Do not add a test-only path inside lgw to make a journey pass.

Run everything from the repository root. Generated state lives in `.verify/`,
which is gitignored.

## Launch

```bash
bash .agents/skills/verify-lgw/helpers/run.sh start
```

`start` builds `target/debug/lgw`, allocates ephemeral ports, writes a
disposable config with its own SQLite ledger, starts the fake provider, then
starts `lgw serve` with `LGW_READY_FILE` set and waits until the instance is
usable. It prints the gateway URL, the fake-provider URL and the evidence
directory.

Ready means all of these, and `start` checks them before printing:

- `ready.json` names the bound URL and `GET /` returns the console page.
- The startup probe of `xkiro/verify` succeeded and `lgw status` shows
  `ACTIVE`. `Gateway::new` probes before the listener binds, so an open port
  alone is not enough.
- The provider base URL points at the fake provider, and the ledger is inside
  the run directory.

Load the run's variables into every later shell:

```bash
eval "$(bash .agents/skills/verify-lgw/helpers/run.sh env)"
```

`$LOCAL_KEY` is a fake loopback token written into the run's config. `/v1`
requires it; the gateway checks it locally and never forwards it upstream. The
console is not behind it.

The fake provider answers:

| Request | Answer |
|---|---|
| `GET /v1/usage` | xKiro shape: 5h `0.05/2`, 7d `1/10`, free tokens `1200/10000`, wallet `5` |
| `GET /v1/models` | one model, `z-ai/glm-5.3-flash` |
| `POST /v1/chat/completions` | JSON or SSE completion with usage `9/5` tokens |
| `POST /v1/responses` | Responses JSON, or SSE ending in `response.completed`, with `9/5` tokens and `cached_tokens` 2 |
| `GET /__stats` | request count, for the doctor check |

It writes every upstream request to `$UPSTREAM_LOG` as one JSON line with the
method, path, bearer and body. That log is how a proof shows what the gateway
actually sent.

Teardown is in [Cleanup](#cleanup).

## Doctor

Run this first whenever a run looks off:

```bash
bash .agents/skills/verify-lgw/helpers/run.sh doctor
```

It is read-only and exits non-zero on a failed expectation. It checks the
recorded PIDs and that each command line names this run's directory, that each
ephemeral port is owned by its process, that the console and fake provider
answer, that `/v1/models` rejects a missing bearer and accepts `$LOCAL_KEY`,
that the account is `ACTIVE`, and that `target/debug/lgw` is newer than `src/`
and `Cargo.toml`.

## Drive

Use the URLs from `env.sh`. Never drive `127.0.0.1:8787`: that is the
operator's real gateway with real credentials and the real ledger.

Chat completion:

```bash
eval "$(bash .agents/skills/verify-lgw/helpers/run.sh env)"
curl -sS -D "$EVIDENCE_DIR/chat.headers" \
  -H "Authorization: Bearer $LOCAL_KEY" -H 'Content-Type: application/json' \
  -d "{\"model\":\"$MODEL\",\"messages\":[{\"role\":\"user\",\"content\":\"ping\"}]}" \
  "$GATEWAY_URL/v1/chat/completions"
```

Browser console with the Chrome DevTools MCP, when it is available:

1. `navigate_page({ pageId, type: "url", url: "<GATEWAY_URL>/" })`.
2. `take_snapshot({ pageId })` and assert on the text: the account row,
   covered windows, inventory and `ACTIVE`.
3. Click a control by the `uid` from that snapshot, then take a fresh snapshot
   and assert the updated state. The Board's `PROBE` button is a safe first
   action.
4. `take_screenshot({ pageId })` and copy the returned `Image.path` into
   `$EVIDENCE_DIR`. The MCP may not be allowed to write inside this repo.

Browser calls must be sequential. Running `navigate_page` and `take_snapshot`
for two pages in parallel returns whichever navigation landed last.

Console mutations need `Content-Type: application/json`, the header
`X-LGW-Console: 1` and a loopback `Host`. The browser page supplies all three;
curl must set them explicitly.

## Evidence

Write every proof to `.verify/<run>/evidence/` (`$EVIDENCE_DIR`). A proof
consists of at least:

- The action, not only the final picture: the request method, path, headers and
  body for a curl drive; the snapshot and click for a console drive.
- The observed result: HTTP status and body, or DOM text and a screenshot.
- The side effect: the fake provider's JSONL line (path, bearer, body), the
  ledger row from `lgw tail`/`lgw usage`, or the config file's actual bytes.
- For a console page, a screenshot plus the DOM HTML or the snapshot text. A
  screenshot alone cannot show that a number is the expected one.

`helpers/prove-chat.sh` is the worked example. It drives one chat completion,
saves the response, the upstream request, models, usage, status, tail and the
usage report, then asserts that the response, upstream log, rolling usage and
ledger agree.

Exercise the real user path. Do not insert rows into the SQLite ledger, call a
test-only endpoint, or set an account's state directly. The fake provider is
allowed because it replaces the production boundary, not the gateway.

Limits of this stand-in: the fake provider always returns a healthy 200 with
fixed usage. It cannot prove provider-specific payload quirks, 429 failover,
retry-after handling, streaming cancellation, or real credential-store
behavior. A change in those areas needs a recorded fixture or a real provider
run, and the feature file must say so.

## Cleanup

```bash
bash .agents/skills/verify-lgw/helpers/run.sh stop
```

`stop` kills only the PIDs recorded for that run, after checking that each
command line still names the run directory. It never kills by process name.
It keeps the run directory, so evidence survives teardown. Remove a run
directory by hand only after its proof has been reviewed.

## Helpers

| File | Invocation | What it does |
|---|---|---|
| `helpers/run.sh` | `run.sh start\|doctor\|stop\|env [name]` | Owns the lifecycle; `start` builds and waits for `ACTIVE`. |
| `helpers/fake_upstream.py` | started by `run.sh` | Serves xKiro `/v1/usage`, OpenAI `/v1/chat/completions` and `/v1/responses` (JSON and SSE), `/v1/models` and `/__stats`; appends every request to JSONL. |
| `helpers/prove-chat.sh` | `prove-chat.sh [run-name]` | Drives one chat completion and asserts response, upstream request and ledger evidence. |
| `helpers/prove-responses.sh` | `prove-responses.sh [run-name]` | Drives the Responses JSON and SSE paths and asserts the relayed events, the upstream body and the ledger. |

The maintained journey list is [features/README.md](features/README.md).