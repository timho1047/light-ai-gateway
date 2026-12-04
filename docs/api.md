# HTTP API

**English** | [简体中文](api.zh-CN.md)

The proxy surfaces exposed by the gateway. The full /v1/usage contract lives
in [usage-endpoint.md](usage-endpoint.md).

## Endpoints

    GET  /                        the operator console (loopback only)
    POST /v1/chat/completions     the proxy: retries, account switching, the usage ledger
    POST /v1/responses            the same proxy for OpenAI Responses clients
    GET  /v1/models               the models this gateway will serve, described by the provider
    GET  /v1/usage                how much of the pool's allowance is gone, and when it comes back

## Responses API

`POST /v1/responses` is the same proxy for clients that speak the OpenAI
Responses API. The body goes upstream unchanged and the provider's own response
is relayed byte for byte, so event names, ids and ordering are the provider's,
not ours. lgw reads five fields and nothing else:

| Field | What it decides |
|---|---|
| `model` | the route, exactly as on `/v1/chat/completions` |
| `input` | the gate's prompt estimate |
| `max_output_tokens` | the gate's completion estimate |
| `stream` | the upstream `Accept` header |
| `previous_response_id` | which account holds the conversation |

Everything else -- `tools`, `text.format`, `store`, `instructions`, `include` --
is the provider's business.

A stored response only resolves on the account that created it, so settlement
binds the new response id to the serving account and the next turn's
`previous_response_id` lands there. If that account is parked or disabled, the
next turn is planned on another account, which answers "response not found", and
the binding stays with the account that holds the conversation for when it comes
back. A binding evicted from the sticky map behaves the same way. Resend the full
input for the turn that failed.

A non-empty `previous_response_id` outranks `x-session-id`, `x-session-key`,
`x-conversation-id` and the body's `user` field on this surface, because the id
names the account that holds the conversation. `/v1/chat/completions` reads a
session header first.

`background: true` answers 400 `unsupported_parameter`: there is no `GET` or
`DELETE /v1/responses/{id}` here, so a polled response could never be retrieved.

A provider 404 or 405 is reported as a 400 bad request carrying that provider's
own message, exactly as it is on `/v1/chat/completions`, and it is not retried.
The status alone does not say the endpoint is missing. A provider that just
served a response answers 404 `previous_response_not_found` for a conversation
it does not hold, and that answer reaches you unchanged in the same shape.
`/v1/models` still tells you which models a provider publishes for the endpoint:
its `supported_endpoints` field is passed through unchanged.

The ledger is the one `/v1/chat/completions` already writes: one row per request,
`input_tokens` and `output_tokens` in the in/out columns, cached and reasoning
tokens read from `input_tokens_details` and `output_tokens_details`, and TTFT
stamped at the first delta. `lgw tail`, `lgw usage`, the console and `/v1/usage`
need no special case.

## Authentication

The /v1 endpoints use the bearer token configured as server.local_key. When it is set, clients must send Authorization: Bearer <token>; the token is never forwarded upstream. The console is not behind this token: it is restricted to loopback peers. The OpenAI client should point at http://127.0.0.1:8787/, the same address as the console.

`/v1/models` answers with your `[routes]` and nothing else: a model the provider
sells but you have not routed is left out, because asking for it gets a "no route
for model" error. The fields come from the provider's own `/v1/models` response,
passed through unchanged -- context length, prices, capability flags -- with `id`,
`object` and, when the provider does not name an owner itself, `owned_by` set to
the provider:

    curl http://127.0.0.1:8787/v1/models                     # every route
    curl "http://127.0.0.1:8787/v1/models?provider=xkiro"    # one provider's routes

One upstream call per provider per request, made with an eligible account's key;
a model list spends no tokens. A provider whose catalog cannot be read does not
break the list: its routes are still returned, without that provider's fields, and
the reason is logged. A route the provider's catalog does not mention is still
listed -- the route is what works -- and `RUST_LOG=debug` prints the published ids
closest to it, which is how a wrong vendor prefix gets found
(`glm/glm-5.3-flash` where xkiro publishes `z-ai/glm-5.3-flash`).

`/v1/usage` is for a dashboard: what the poller last saw, turned into
percentages. It calls no provider, so a widget can refresh on a timer without
spending anything. The windows are named rather than indexed (`rolling`,
`weekly`, `monthly`) so a client that can only follow a JSON path can read them,
and a window with no reading is left out rather than sent as `0`:

    curl -H "Authorization: Bearer $KEY" http://127.0.0.1:8787/v1/usage
    curl -H "Authorization: Bearer $KEY" "http://127.0.0.1:8787/v1/usage?provider=xkiro"
    curl -H "Authorization: Bearer $KEY" "http://127.0.0.1:8787/v1/usage?account=xkiro/acc-1"

The percentages are inventory across the whole scope -- sum(used) over sum(cap),
parked accounts included -- so one spent account beside one fresh one reads 50%,
not 0%. `usage` and `balance` carry JSON numbers, for drawing; the same figures
under `accounts[]` keep their exact decimals as text, for auditing. Covered
allowance never lands in `balance`, because a subscription's headroom is not
money you can spend anywhere else. A scope nobody has probed yet answers 503:
zeros and an untouched allowance look identical. The full shape is in
[usage-endpoint.md](usage-endpoint.md).
