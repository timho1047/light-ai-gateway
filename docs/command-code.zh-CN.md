# Command Code：套餐 credits 与模型权重

[English](command-code.md) | **简体中文**

Command Code 的个人套餐（Go、GOAT、Pro）有一个共享的月度 credit 池、两个作用于该池的滚动窗口，以及每模型的月度 credit 分配。每模型分配是权重，不是独立的桶：一次请求按模型对应的倍率消耗计划 credits。

## 网关读取什么

probe 读取：

- `windowLimits.fiveHour` 和 `windowLimits.weekly` —— 已经是计划 credit 单位；
- `credits.monthlyCredits` —— 剩余计划 credits，不是美元；
- `credits.purchasedCredits` —— 单独的真钱余额。

subscription 和 usage-summary 仍用于账单周期，但不再用来猜月度上限。上限来自配置。

## 配置

设置套餐包含的月度 credits，以及每个实际路由模型的权重：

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

GOAT 的池是 $70 计划 credits。权重公式：

```text
plan_monthly_credits / 模型文档中的 monthly credits
```

GOAT 示例：

| 模型 monthly credits | 权重 |
|---|---:|
| $100 | 0.7 |
| $80 | 0.875 |
| $70 | 1.0 |
| $20 | 3.5 |
| $10 | 7.0 |

缺少模型权重时按 `1.0` 处理。它只是中性默认值；如果模型文档额度更低，实际消耗更高，所以实际用到的模型都应写入权重。

权重只影响 **gate 估算**。账本仍然记录真实 USD 成本，跨 provider 的报表仍可比较。

## 改变了什么

- 5 小时和 weekly 比较使用 `raw_estimate × weight`；
- monthly gate 使用 `plan_monthly_credits`，已用为
  `plan_monthly_credits - monthlyCredits`；
- monthly gate 不再把 USD usage-summary 总额加到计划 credit 余额上；
- 未配置的模型权重按 1.0 处理，不造第二个配置模型。

## 在控制台配置

进入 `Config → Providers & accounts`，用 provider 子标签选中 Command Code provider，表单会显示：

- `plan monthly credits`；
- 模型权重表，每行可编辑、可删除；
- `Add a model weight` 表单。

同样的修改也可以走 `/console/api/config/*` 和 raw TOML 面板。

## Purchased credits

Command Code 的额外 credits 会绕过滚动窗口。网关把它保留为 Metered gate。如果希望它在窗口超限时接住请求，给 command-code provider（或全局）打开 `allow_metered = true`。默认 `false` 时，窗口用尽后网关会拒绝 covered 请求，而不是静默花 purchased credits。
