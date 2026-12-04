# Models and usage

## Sub-features

- `GET /v1/models` lists exactly the configured `[routes]`, enriched with each
  provider's own catalog fields.
- The optional `provider` query narrows the list to one provider.
- A provider whose catalog cannot be read does not break the list; its routes
  still appear without that provider's fields.
- `GET /v1/usage` reports inventory percentages across the scope, with named
  windows (`rolling`, `weekly`, `monthly`) and exact decimals under
  `accounts[]`.
- `/v1/usage` calls no provider; it reads the poller's last reading.

## How to get to it (user POV)

`GET $GATEWAY_URL/v1/models` for clients that discover models. `GET
$GATEWAY_URL/v1/usage` for a dashboard that refreshes on a timer. Both need
`Authorization: Bearer $LOCAL_KEY`; the verification run sets that fake loopback
token in its config.

## Driving it with run.sh, curl and the Chrome DevTools MCP

```bash
eval "$(bash .agents/skills/verify-lgw/helpers/run.sh env)"
curl -sS -H "Authorization: Bearer $LOCAL_KEY" "$GATEWAY_URL/v1/models" \
  | tee "$EVIDENCE_DIR/models.json"
curl -sS -H "Authorization: Bearer $LOCAL_KEY" "$GATEWAY_URL/v1/usage" \
  | tee "$EVIDENCE_DIR/usage.json"
```

Assert these in the saved files:

- `data[]` contains `z-ai/glm-5.3-flash` with `owned_by` and
  `context_length` from the fake catalog.
- `accounts[0].id` is `xkiro/verify`, `state` is `active`, and the rolling and
  weekly windows carry exact decimal strings.
- `usage.rolling.percent` and `usage.weekly.percent` are numbers.

To prove `/v1/usage` does not contact the provider, count the fake provider's
request lines before and after:

```bash
before=$(wc -l < "$UPSTREAM_LOG")
curl -sS -H "Authorization: Bearer $LOCAL_KEY" "$GATEWAY_URL/v1/usage" >/dev/null
after=$(wc -l < "$UPSTREAM_LOG")
test "$before" = "$after" && echo 'usage did not call the provider'
```

## Gotchas

- A scope nobody has probed yet answers `503`. The startup probe normally
  prevents this; if it happens, the fake provider or `base_url` is wrong.
- A route the provider catalog does not mention is still listed. `/v1/models`
  reports what the gateway will serve, not what the vendor publishes.
- Filtering by an unknown provider answers `404` with `error.message`
  `unknown provider <name>`, not an empty list.
- `/v1/models` makes one upstream call per provider per request. Raise
  `RUST_LOG=debug` to see the catalog ids closest to a route that looks wrong.
- Percentages are inventory across the whole scope, parked accounts included;
  they are not a per-account view.