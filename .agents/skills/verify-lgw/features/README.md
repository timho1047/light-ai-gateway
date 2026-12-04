# lgw feature map

One file per user-facing feature. Every file uses the same four sections so a
cold reader can move from a change to a proof without re-reading the app:

1. **Sub-features** - what the feature contains.
2. **How to get to it (user POV)** - the entry point a user actually uses.
3. **Driving it with run.sh, curl and the Chrome DevTools MCP** - concrete
   commands and selectors.
4. **Gotchas** - what breaks, what the seed data does not cover, and what a
   green result would not prove.

Start with the launch and doctor sections in [../SKILL.md](../SKILL.md). Then
pick one file below and end at its observable state.

| Feature | Entry point | File |
|---|---|---|
| Chat completions | `POST /v1/chat/completions` | [chat-completions.md](chat-completions.md) |
| Responses API | `POST /v1/responses` | [responses.md](responses.md) |
| Models and usage | `GET /v1/models`, `GET /v1/usage` | [models-and-usage.md](models-and-usage.md) |
| Console board | `GET /` | [console-board.md](console-board.md) |
| Console configuration | `GET /config`, `POST /console/api/config/{validate,apply}` | [console-config.md](console-config.md) |
| CLI operator surface | `lgw status`, `usage`, `tail`, `prices`, `doctor` | [cli-operator.md](cli-operator.md) |

Add a file when a new route, page or command becomes something a user relies
on. Keep the title outcome-based, and keep the four sections.