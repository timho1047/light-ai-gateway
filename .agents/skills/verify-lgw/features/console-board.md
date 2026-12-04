# Console board

## Sub-features

- The account table: label, provider, covered windows, metered balance, reset
  countdowns and state.
- Inventory: per-window utilization and the all-window figure.
- Vitals: requests per minute, in-flight count, p95 TTFT, errors, cache hit.
- Price drift: learned rates against configured rates.
- Actions: `PROBE`, `DISABLE`, `ENABLE` and `REFRESH`.
- The language switch (`EN` / `简体中文`) and the light/dark switch.

## How to get to it (user POV)

Open `$GATEWAY_URL/` in a browser. The console is served by the same listener
as the proxy, is loopback-only, and has no login. The console's `Host`
allowlist is pinned to the bound port, so use the URL printed by `run.sh`, not
`localhost:8787`.

## Driving it with run.sh, curl and the Chrome DevTools MCP

```text
navigate_page({ pageId, type: "url", url: "<GATEWAY_URL>/" })
take_snapshot({ pageId })
```

Assert that the snapshot contains:

- `Accounts & allowance` and the account label (`verify account` unless the
  config was edited).
- The covered windows (`5h`, `7d`) with spent/cap values, and `$5.00` for the
  wallet.
- `ACTIVE` and the `PROBE` / `DISABLE` buttons.
- `INVENTORY` with `2.5%` for 5h, `10%` for 7d and `8.8%` for all windows.
- `No learned price has drifted.`

Click `PROBE` by its `uid`, wait, then take a fresh snapshot. The `UPDATED`
time should advance and the state should remain `ACTIVE`. The fake provider
records the probe as `GET /v1/usage`.

Take the visual proof:

```text
take_screenshot({ pageId })
cp <returned Image.path> "$EVIDENCE_DIR/board.jpg"
```

The MCP may refuse a `filePath` inside this repository because of its own
workspace roots. The returned attachment path is the reliable route; copy it
and keep it with the rest of the evidence.

## Gotchas

- Run browser calls sequentially. A concurrent `navigate_page` plus
  `take_snapshot` pair returns whichever page landed last, not the one you
  meant to inspect.
- The Board polls its fragment every 10 seconds. Assert on a fresh snapshot
  after an action, not on a DOM that was captured before it.
- `DISABLE` takes the account out of the pool and probes will not undo it;
  `ENABLE` returns it to `UNKNOWN` until a probe succeeds. Re-probe before
  continuing with chat proofs.
- Non-loopback peers get 404 from every console path, including when the
  gateway is exposed on another address. That is the contract, not a bug.
- A screenshot shows what rendered; the snapshot text is what proves the
  number. Keep both.