# HTTP API

[English](api.md) | **简体中文**

网关对外提供的代理接口。 /v1/usage 的完整契约见 [usage-endpoint.zh-CN.md](usage-endpoint.zh-CN.md)。

## 端点

    GET  /                        运维控制台（只绑 loopback）
    POST /v1/chat/completions     代理：重试、换号、记账
    POST /v1/responses            同样一条代理，给用 OpenAI Responses 的客户端
    GET  /v1/models               本网关会服务的模型，由 provider 描述
    GET  /v1/usage                池子的额度用掉了多少、什么时候回来

## Responses API

`POST /v1/responses` 是同一条代理，给说 OpenAI Responses 的客户端用。请求体原样发给上游，
上游的响应逐字节转发，所以事件名、id、顺序都是 provider 的，不是我们编的。lgw 只读五个字段：

| 字段 | 决定什么 |
|---|---|
| `model` | 路由，和 `/v1/chat/completions` 完全一样 |
| `input` | 门禁的 prompt 估算 |
| `max_output_tokens` | 门禁的补全估算 |
| `stream` | 发给上游的 `Accept` |
| `previous_response_id` | 这段会话存在哪个账号上 |

其余字段 -- `tools`、`text.format`、`store`、`instructions`、`include` -- 都是 provider 的事。

已存的 response 只在创建它的账号上解得开，所以结算时会把新的 response id 绑到本次服务的账号，
下一轮带 `previous_response_id` 就落回这里。那个账号被 park 或停用时，下一轮会计划到别的账号，
上游回「response not found」，而绑定仍然留在真正持有会话的账号上，等它回来。绑定被粘性表挤掉时
表现相同。失败的那一轮重发完整输入。

`previous_response_id` 非空时，在这个端点上优先于 `x-session-id`、`x-session-key`、
`x-conversation-id` 和请求体里的 `user` 字段，因为这个 id 指向保存会话的账号。
`/v1/chat/completions` 仍然先读会话头。

`background: true` 返回 400 `unsupported_parameter`：这里没有 `GET` 或 `DELETE
/v1/responses/{id}`，轮询出来的 response 也取不回来。

provider 回的 404 或 405 一律报成 400 bad request，带上 provider 自己的消息，
和 `/v1/chat/completions` 上完全一样，也不会重试。只看状态码判断不出「这个端点不存在」：
刚服务过一轮的 provider，遇到它手上没有的会话会回 404 `previous_response_not_found`，
这条回复以同样的形状原样到你手上。`/v1/models` 仍然能告诉你某个 provider
给这个端点发布了哪些模型：它的 `supported_endpoints` 字段原样透传。

账本还是 `/v1/chat/completions` 那一本：一个请求一行，`input_tokens`、`output_tokens` 进
in/out 两列，缓存和推理 token 读 `input_tokens_details`、`output_tokens_details`，TTFT 打
在第一个 delta 上。`lgw tail`、`lgw usage`、控制台和 `/v1/usage` 都不用特判。

## 认证

/v1 端点使用 server.local_key 配置的 bearer token。设置后客户端必须发送 Authorization: Bearer <token>；这个 token 不会被转发给上游。控制台不走这层认证，它只允许 loopback peer 访问。OpenAI 客户端应指向 http://127.0.0.1:8787/，也就是控制台地址。

`/v1/models` 返回的就是你的 `[routes]`，一个不多：provider 在卖、但你没路由过去的模型
不会出现 —— 请求它只会拿到「no route for model」。其余字段（上下文长度、价格、能力标志）
原样来自该 provider 的 `/v1/models`；只有 `id`、`object` 是我们写的，`owned_by` 也
只在上游自己没给的时候才填 provider 名：

    curl http://127.0.0.1:8787/v1/models                     # 所有路由
    curl "http://127.0.0.1:8787/v1/models?provider=xkiro"    # 某个 provider 的路由

每个 provider 每次请求只问一次上游，用的是有资格账号的 key；模型列表不花 token。哪家的
目录读不到，也不会让整个列表失败：它的路由照常返回，只是没有那家的字段，原因写进日志。
路由不在 provider 目录里也照常列出 —— 路由才是真正能用的东西 —— 开 `RUST_LOG=debug` 时，
日志会打出最接近的已发布 id；vendor 前缀写错就是这么查出来的（`glm/glm-5.3-flash`，而
xkiro 发布的是 `z-ai/glm-5.3-flash`）。

`/v1/usage` 是给面板用的：把轮询器最后看到的读数换算成百分比。它不碰 provider，所以挂件
按秒刷新也不花钱。窗口是有名字的（`rolling`、`weekly`、`monthly`），不是数组下标，只会
读 JSON 路径的客户端也取得到；没有读数的窗口直接不出现，而不是给个 `0`：

    curl -H "Authorization: Bearer $KEY" http://127.0.0.1:8787/v1/usage
    curl -H "Authorization: Bearer $KEY" "http://127.0.0.1:8787/v1/usage?provider=xkiro"
    curl -H "Authorization: Bearer $KEY" "http://127.0.0.1:8787/v1/usage?account=xkiro/acc-1"

百分比算的是整个范围的存货 —— sum(used) 除以 sum(cap)，parked 的账号也算在分母里 ——
所以一个用光的账号配一个全新的账号，读数是 50%，不是 0%。`usage` 和 `balance` 里是
JSON 数字，方便直接画；`accounts[]` 里同样的数保留精确小数，是文本，方便对账。包月的额度
不会进 `balance`：订阅里剩下的份额不是你能拿去别处花的钱。一次都没探过的范围返回 503 ——
一堆 0 和「额度还没动过」长得一模一样。完整结构见
[usage-endpoint.zh-CN.md](usage-endpoint.zh-CN.md)。
