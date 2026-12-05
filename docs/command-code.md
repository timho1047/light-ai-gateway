# Command Code: plan credits and model weights

**English** | [简体中文](command-code.zh-CN.md)

Command Code's personal plans (Go, GOAT, Pro) have one shared monthly credit
pool, two rolling windows over that pool, and per-model monthly credit
allocations. The per-model allocation is a weight, not a separate bucket: a
request consumes plan credits at a rate determined by the model.

## What the gateway reads

The probe reads:

- `windowLimits.fiveHour` and `windowLimits.weekly` — already in plan credits;
- `credits.monthlyCredits` — plan credits remaining, not USD;
- `credits.purchasedCredits` — a separate metered balance.

The subscriptions and usage-summary calls are still used for the billing period,
but they are not used to invent a monthly cap. The cap comes from configuration.

## Configuration

Set the plan's included monthly credits and the weight of every model you route:

```toml
[providers.commandcode]
adapter = "command-code"
base_url = "https://api.commandcode.ai/provider/v1"
probe_base_url = "https://api.commandcode.ai"
plan_monthly_credits = 70

[providers.commandcode.model_weights]
"deepseek/deepseek-v4.1-flash" = 0.875
"inclusionai/ling-3.1-flash" = 0.7
```

GOAT's pool is $70 of plan credits. The weight is:

```text
plan_monthly_credits / the model's documented monthly credits
```

Examples for GOAT:

| Model monthly credits | Weight |
|---|---:|
| $100 | 0.7 |
| $80 | 0.875 |
| $70 | 1.0 |
| $20 | 3.5 |
| $10 | 7.0 |

A missing model weight is `1.0`. That is only a neutral default: if the model
has a lower documented allocation, its real consumption is higher, so add a
weight for every model you actually use.

The model weights only change the **gate estimate**. The usage ledger still
records raw USD cost; reports remain comparable across providers.

## What this changes

- 5-hour and weekly comparisons use `raw_estimate × weight`.
- The monthly gate is `plan_monthly_credits` with
  `used = plan_monthly_credits - monthlyCredits`.
- The monthly gate no longer adds the USD usage-summary total to a plan-credit
  balance.
- Unknown model weights default to 1.0 rather than creating a second config
  model.

## Configure in the console

In `Config → Providers & accounts`, use the provider tab strip to select the
Command Code provider. The form shows:

- `plan monthly credits`;
- a table of model weights, each editable and removable;
- an `Add a model weight` form.

The same edits are available through the `/console/api/config/*` endpoints and
the raw TOML panel.

## Purchased credits

Command Code's purchased credits bypass the rolling windows. The gateway keeps
them as a Metered gate. If you want them to absorb a window overflow, set
`allow_metered = true` on the command-code provider (or globally). With the
default `false`, the gateway refuses covered requests once a window is spent
instead of silently spending purchased credits.
