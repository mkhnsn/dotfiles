# Cloudflare API MCP server, read-only (#119)

Status: in use on the workstation Macs and echo-turbine. Since #194 the server comes from the
`unst` plugin (`plugin:unst:cloudflare`, in
[unstable-studios/claude-plugins](https://github.com/unstable-studios/claude-plugins)), which the
dotfiles install everywhere; before that, the dotfiles registered it at user scope (decided
2026-11-22: the planned per-repo trial was in `unstable-studios/dashboard`, which isn't launched
yet, and the token is what keeps it read-only, so a repo boundary added little). Nothing with
write access is added.

## What it is

Cloudflare's API server, `https://mcp.cloudflare.com/mcp` (Streamable HTTP), covers the whole
Cloudflare API in a few tools: `search` (finds endpoints in the OpenAPI spec), `execute` (runs
JavaScript that calls `cloudflare.request()`), `docs` and `whoami`. Source:
[developers.cloudflare.com › MCP servers for Cloudflare](https://developers.cloudflare.com/agents/model-context-protocol/mcp-servers-for-cloudflare/),
[github.com/cloudflare/mcp](https://github.com/cloudflare/mcp).

`execute` can send any request the credential allows: DNS edits, Access policy changes, Worker
deletes. The server has no read-only switch, so the credential is the only limit.

## Why a token, not OAuth

OAuth is the default: Claude Code opens Cloudflare's consent page and you pick what to grant. The
grant lives in Claude Code's credential store, nothing in the repo says what it allows, and the
server asks to widen it when a call needs a missing scope. That's easy to click through.

A Cloudflare API token can be read-only by construction and is visible in the dashboard. The
server takes one as `Authorization: Bearer <token>`. Account tokens need **Account Resources:
Read** so the server can find the account; tokens with client IP filtering aren't supported.

## Design

1. **Token** (by hand, Cloudflare dashboard › Manage account › API tokens, an account token):
   name `claude-mcp-readonly`; only **Read** permissions: Account Resources (required), then
   Workers scripts, KV, R2, D1, analytics, Access apps and policies, and Zone and DNS for the
   Unstable Studios zones, picked from the dashboard's permission list. No Edit permission. Stored in Doppler as
   `CF_MCP_TOKEN` (project `dotfiles`, config `base`).

   The token made on 2026-11-22 has two policies, both only Read (checked with
   `GET /accounts/{id}/tokens/{id}`: every group is named `… Read` or `… Read-Only`): every
   account-level Read permission (141 groups), and zone Read (47 groups) for all 28 zones in
   the account. That includes Billing, Audit Logs and the Zero Trust PII reads; narrow it in
   the dashboard if that's more than Claude should see.
2. **Header helper** in the plugin: `scripts/cf-mcp-headers` prints
   `{"Authorization": "Bearer <token>"}` from a token stored once per machine by
   `cf-mcp-headers --store-token`:
   - macOS: the login Keychain (service `cf-mcp`, account `cloudflare-readonly`), copied from
     Doppler (`CF_MCP_TOKEN`, project `dotfiles`, config `base`) by the `mac-setup` step
     `cf_mcp`, which runs the helper in the user-scope install's `installPath` from
     `claude plugin list --json`. `CF_MCP_DOPPLER_CONFIG` picks another config.
   - Linux: `~/.config/cf-mcp/token`, mode 0600, since there's no Keychain. On a host signed in
     to Doppler, including over SSH, the same helper reads Doppler directly; on echo-turbine,
     run it there (`claude plugin list --json` gives the plugin's `installPath`):

     ```bash
     ssh echo-turbine '"$(claude plugin list --json | jq -r ".[] | select(.id == \"unst@unstable-studios\" and .scope == \"user\") | .installPath")/scripts/cf-mcp-headers" --store-token'
     ```

     On a host without Doppler, pipe the token in instead (`--store-token -` reads stdin; the
     token is never shown or in an argument), for example from a Mac's Keychain:

     ```bash
     security find-generic-password -s cf-mcp -a cloudflare-readonly -w |
       ssh <host> '"$(claude plugin list --json | jq -r ".[] | select(.id == \"unst@unstable-studios\" and .scope == \"user\") | .installPath")/scripts/cf-mcp-headers" --store-token -'
     ```

   Not a Doppler or 1Password read at runtime: Claude Code gives a `headersHelper` 10 seconds and
   runs it on every connect and reconnect (and again when a tool call gets a 401/403), so a
   Doppler network call each time could run past the limit or fail offline
   ([code.claude.com/docs/en/mcp](https://code.claude.com/docs/en/mcp)). The token never
   lands in a repo file or the shell environment. It comes from this per-machine store rather
   than a plugin `userConfig` value because a `headersHelper` gets no `userConfig` values
   ([plugins reference](https://code.claude.com/docs/en/plugins-reference#user-configuration)).
3. **Plugin server**: the plugin's `.mcp.json` defines `cloudflare`, so every session where
   `unst` is enabled has it as `plugin:unst:cloudflare`:

   ```json
   {
     "type": "http",
     "url": "https://mcp.cloudflare.com/mcp",
     "headers": { "Authorization": "Bearer missing" },
     "headersHelper": "\"${CLAUDE_PLUGIN_ROOT}/scripts/cf-mcp-headers\""
   }
   ```

   `run_onchange_after_claude-setup.sh.tmpl` installs the plugin and removes the user-scope
   `cloudflare` server older dotfiles registered, so sessions don't connect twice. On a machine
   with no token, the helper fails and the server is listed but can't connect.
4. **Check that a write fails** before relying on it: ask it to add a DNS TXT record and expect
   a 403.

Write access (a second token with Edit permissions) is a separate decision for Mike, not part
of this.

## Open questions

- The helper is named by `${CLAUDE_PLUGIN_ROOT}`, an absolute path, so it doesn't depend on
  whether an app launched from the Dock has `~/.local/bin` on its `PATH`.
- Without a token (or if the helper fails), Claude Code connects with the static `headers`
  alone, and a server that gets no `Authorization` offers an OAuth sign-in from `/mcp`, which can
  grant write access. So the definition also sets a static `Authorization: Bearer missing`: the
  server rejects it and nothing offers OAuth. Don't sign in to it with OAuth.
- If the Keychain item ever stops trusting `/usr/bin/security`, reading it shows a prompt, which
  can run past the helper's 10 s; `cf-mcp-headers --store-token` rewrites the item.
- Zone Read covers all zones today; narrow it to the ones the Workers repos use if that's
  more than needed.

## Not chosen

- **OAuth grant**: works with no token, but the grant isn't visible or pinned (see above).
- **Per-product servers** (docs, Browser Run, Containers, DEX, CASB): the API server's `docs` tool
  covers documentation, and the others aren't needed for Workers work.
