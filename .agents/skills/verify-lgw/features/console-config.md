# Console configuration

## Sub-features

- Six sections in one draft: Server, Policy, Providers & accounts, Routing &
  aliases, Prices, and the read-only raw TOML.
- Validate a draft and see the TOML diff before anything is written.
- Apply the draft: validate the whole document, write it atomically with mode
  `0600`, then publish a new runtime snapshot.
- Restart-only fields (`server.listen`, `server.db_path`,
  `policy.max_body_bytes`) are shown read-only and refused by name if a crafted
  draft tries to change them.
- The file watcher applies an external edit through the same rules; a console
  write is not applied twice.

## How to get to it (user POV)

Open `$GATEWAY_URL/config`, then the `PROVIDERS & ACCOUNTS` tab. The page
names the exact config file it will rewrite. The run's file is disposable;
never point this at `~/.light-ai-gateway/config.toml`.

## Driving it with run.sh, curl and the Chrome DevTools MCP

Start from a running instance and a value a user can observe. Changing the
account label is safe and appears on the Board:

1. `navigate_page({ pageId, type: "url", url: "<GATEWAY_URL>/config" })`.
2. Click the `PROVIDERS & ACCOUNTS` tab by its `uid`.
3. Take a snapshot; find the `LABEL` textbox under
   `PROVIDERS.XKIRO.ACCOUNTS.VERIFY`.
4. `fill({ pageId, uid, value: "verify renamed" })`. The tab should show
   `1 change(s) pending`.
5. Click `VALIDATE DRAFT`. Assert `The draft is valid.` and the pending diff
   (`-label = "verify account"`, `+label = "verify renamed"`).
6. Click `APPLY`. A browser confirm opens; the MCP call reports an open dialog.
   Resolve it with `handle_dialog({ pageId, action: "accept" })`.
7. Take a fresh snapshot. Assert `Applied. New requests use this
   configuration.`
8. Verify the side effects: `grep 'label' "$CONFIG"` shows the new value,
   and a Board snapshot shows `verify renamed`.

The exact click/confirm sequence matters. Clicking `APPLY` without handling
the dialog leaves the mutation pending and the next interaction fails.

## Gotchas

- Apply is guarded by the file fingerprint taken when the page loaded. An
  external edit after that answers `409` and writes nothing; reload and redo
  the draft.
- An invalid draft or a failed snapshot build changes neither the file nor the
  running configuration. Assert the file's bytes, not only the banner.
- A structural apply (adding/removing a provider or account, routes, prices)
  reloads the page after 700 ms. A label-only apply does not.
- Key values are never editable. A key field shows its source; changing the
  credential goes through the Keys page or `lgw keys`, not the config form.
- The verification config contains a literal fake key. Do not copy this shape
  to a real deployment; use the OS credential store or an env/file reference.
- Applying a change to this run only affects the run's throwaway file and
  ledger. It never touches the operator's real config.