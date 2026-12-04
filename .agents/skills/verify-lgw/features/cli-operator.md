# CLI operator surface

## Sub-features

- `lgw status [--refresh]`: the account board with covered versus metered
  allowance and reset countdowns.
- `lgw usage --since --group-by`: spend, requests, tokens and cache rate from
  the ledger.
- `lgw tail --limit`: recent attempts and their outcomes.
- `lgw prices [--drift-only] [--forget]`: configured versus learned rates.
- `lgw doctor`: config, credentials and probe reachability.
- `lgw accounts list/probe/disable/enable`: account maintenance.
- `lgw keys add/list/remove/test`: credential-store management.

## How to get to it (user POV)

Run the command from the repository root with `--config` pointing at the
run's config. Read-only commands never touch the network; `status --refresh`,
`accounts probe`, `keys test` and `doctor` do.

## Driving it with run.sh, curl and the Chrome DevTools MCP

```bash
eval "$(bash .agents/skills/verify-lgw/helpers/run.sh env)"
"$LGW" --color never --config "$CONFIG" status
"$LGW" --color never --config "$CONFIG" usage --since 24h --group-by provider,model
"$LGW" --color never --config "$CONFIG" tail --limit 20
"$LGW" --color never --config "$CONFIG" prices
"$LGW" --color never --config "$CONFIG" doctor
```

Assert the observable state:

- `status` shows `xkiro verify` and `ACTIVE`, with a rounded `0.1/2` in the
  5h window and `1/10` in the 7d window after a probe.
- `usage` contains a row for `z-ai/glm-5.3-flash` after a chat proof.
- `tail` contains an `ok` attempt with the model and token counts.
- `doctor` exits 0 with a configured `local auth`, a successful probe
  (`xkiro/verify: ok`) and a readable catalog, and no credential failure.

## Gotchas

- `lgw status` reads the persisted ledger. If the gateway has not saved its
  accounts yet, the board is empty; let `run.sh start` finish, or re-run
  `lgw accounts probe`.
- `doctor` and `status --refresh` probe the provider. They are bounded but
  still fail if the fake provider is down; run `run.sh doctor` first.
- `keys add` writes to the OS credential store and can prompt. Do not use it
  on the verification run; the generated config carries a literal fake key.
- `tail` accepts any limit; the console offers 25/50/100/250. A
  difference in limits is expected, not a bug.
- Read-only commands work without a running gateway. A proof that only runs
  `lgw usage` has not exercised the proxy.