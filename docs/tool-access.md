# Tool access and T3 Code

**Applies to current source builds.** The signed 0.1.0 preview predates
Apps → Access, Grok Build and Antigravity CLI support.

## Why a Mac can have tools and no T3 Code servers

T3 Code keeps a list of its own servers on each environment. A coding client
can also load servers from its own files. In **Settings → Tools**, check the
selected Mac and project first. **MCP servers** shows the registrations T3
owns. **Found in your agents** is a separate list of definitions T3 discovered.
An empty first list is consistent with a working tool in an agent.

![T3 has no server definitions. A switch hides a name that Claude Code and Codex have saved. Grok Build lists it as a possible import.](images/app-access.png)

**Turn on** removes an exact name from T3’s list of agent servers to skip.
It lets supported agents load their own copy again. The original registration
stays in the agent. A dimmed row can therefore coexist with an enabled entry
in a client’s settings. See the [button action](https://github.com/pingdotgg/t3code/blob/v0.1.19-nightly.20261226.6833/apps/web/src/components/settings/ToolsSettingsPanel.tsx#L1026-L1052).

**Add** copies a definition into T3. The original stays in the client.
Variable references can follow the copy, while credentials and OAuth sessions
need separate attention. Enabling a T3 copy can make it available to other
supported agents. A project can add or replace a definition or change a
global server's enabled state. A project override without a matching global
definition cannot switch on a server. Restart the agent session after changes.
See [T3 Code's tools guide](https://github.com/pingdotgg/t3code/blob/main/docs/user/tools.md)
for the gateway, supported clients, variable resolution, caching and skill
visibility.

### Reading the saved switches

- **Off in T3** means T3 asks supported agents to skip their own server with
  that name. It leaves the client’s standalone sessions alone.
- **T3 takes priority** means T3 defines the exact name globally or in at
  least one project. Its [name check](https://github.com/pingdotgg/t3code/blob/v0.1.19-nightly.20261226.6833/packages/shared/src/agentTools.ts#L14-L52)
  ignores the older agent switch even if the definition is off. Check the
  selected project’s own enabled state. A definition in another project can
  affect this name check without making the server available here.
- **With session** marks a command configured for startup. A project with
  its own command can override that preference, including **On demand**.
  The default gateway can cache tool lists. Verify availability with a
  harmless read in a fresh session. When Codex has the same name and one
  copy uses a URL while the other uses a command,
  [the Codex adapter](https://github.com/pingdotgg/t3code/blob/v0.1.19-nightly.20261226.6833/apps/server/src/orchestration-v2/Adapters/CodexAdapter.ts#L2090-L2104)
  keeps Codex’s entry.

The T3 sources above describe one nightly build. Check the installed
version when the labels or supported agents differ.

Access understands both the flat command or URL in the tools API and the
nested [transport saved in T3 settings](https://github.com/pingdotgg/t3code/blob/main/packages/contracts/src/agentTools.ts).
It reports the transport type and switch state. Command arguments, addresses,
headers, environment values, OAuth details and project IDs stay out of the report.

**Choosing a scope**

Keep a connection in the client that needs it.
Use a T3 project registration when several agents need it in that project.
Use all-project scope only for servers intended for every supported agent on
that Mac. Check the command, arguments, endpoint and sign-in in the owning
app before making a copy. The gateway can start command servers on demand
and reuse a cached tool list. A visible tool may still fail on first use. A matching name alone does not identify a server.
Test in a fresh session before removing a duplicate. Turning one copy off
leaves the others in place.

### When the two lists look different

- If a native server works and its only consumer is that client, leave it there.
- If T3 shows a switch for a name you recognize, inspect the selected Mac
  and project before turning it on. A same-name switch can change which
  agents receive the tool. An inherited or plugin server might still be active.
- **Grok Build** in the **From** column can refer to a Cursor file. The
  [T3 discovery reader](https://github.com/pingdotgg/t3code/blob/v0.1.19-nightly.20261226.6833/apps/server/src/mcp/AgentMcpServers.ts#L329-L335)
  reads `~/.cursor/mcp.json` under that label. Include Grok’s compatibility
  sources in Access, compare **Source only** with direct definitions, then
  run `grok inspect` locally to check the session.
- If a tool is missing in the next session, check the client, required
  environment variables, OAuth in the owning app and the project's overrides.
  T3 can omit a server when a variable is missing.
- The current [T3 guide](https://github.com/pingdotgg/t3code/blob/main/docs/user/tools.md)
  describes native discovery for Claude, Codex, Grok Build and Antigravity,
  among others. The standalone Gemini CLI has its own settings. Review it
  independently even if no Gemini row appears in T3.

## Where to look

| Question | Where to check | What the result tells you |
|---|---|---|
| What does T3 supply? | Apps → Access → T3 Code | Saved definitions, project overrides, agent server switches and skill visibility choices alongside the names found in client files. |
| Which package supplied a tool? | Apps → Clients, then Library → Plugins | Last scan of native listings, package members and standalone items. A plugin can supply several skills and servers. |
| Can an agent call the tool now? | Apps → Health, then the active session's tool list | An explicit connection result is stronger evidence than a saved switch. A configured server can still need approval or sign-in. |
| What can a client read or change? | Apps → Access → the client, then Apps → Settings | Saved rules, including approval and sandbox defaults where recognized. A profile, organization policy, workspace trust or session can override them. |
| Which account apps are connected? | Apps → Accounts, then the provider's own settings | The account readers show what Claude Code or Codex reports. A connector's current grants and the signed-in account must be checked at the provider. |
| What can the helper do? | Apps → Access → Agent Tooling | Nine lookup and navigation tools, and five tools that queue requests for review. See the [MCP contract](mcp-server-surface-v1.md). |

A **skill** gives instructions. An **MCP server** offers callable tools and can
run a local program or connect to a service. A **plugin** can bundle these and
other capabilities. A **connector** links a provider account to an app. Each
has its own controls. Hiding a skill is not a way to revoke a server, a
connector or a macOS privacy grant. The MCP **Tool preferences** checkboxes
record which tools you want. A **selected** count changes no permission.
Use the client or service to restrict or revoke a tool.

### When a client check takes a minute

**Apps → Access → Check this Mac** reads local settings. For a quick check of
a saved switch, start there. **Apps → Clients → Check apps** also asks the
clients for their inventories. A client can contact its service during a
listing. For example, [Codex can refresh a remote catalog](https://github.com/openai/codex/issues/47286)
when asked for installed plugins.

If the Codex plugin command reaches the one-minute limit, Agent Tooling
keeps the plugin settings it can read from `config.toml` and records a note
on the observation. The MCP listing runs independently. A successful MCP
check says nothing about the completeness of the plugin list. Check the
installed plugins in Codex and repeat **Check apps** after its catalog has
refreshed. Avoid reinstalling a plugin solely because a listing timed out.

## Run a local check

1. On a new Mac, select **Review tool access before setup…** on the welcome
   screen. This leaves the choice of starting or joining a library open.
   With a library, open **Apps → Access**. Raycast's **Review Tool Access**
   and the `agent-tooling://access` link lead there too. Opening the view
   and choosing a scope leave the check idle.
2. Choose **Scope**. Before setup the check covers all six coding clients.
   With a library it defaults to managed clients. To include other clients
   in local checks, turn off **Only managed coding apps**. To change which
   clients get regular checks and appear in assignment menus, use **Apps →
   Clients → Choose apps…**. You can include one project directory in a
   local check. To see possible Grok imports,
   select **Include Grok’s Claude and Cursor sources**.
   This project choice affects client files. T3's saved project overrides
   are shown for its entire environment, numbered to avoid copying project IDs.
3. Confirm **T3 Code home**. The default is `$T3CODE_HOME` when visible to
   the process, otherwise `~/.t3`. If Finder and the shell use different
   profiles, choose the folder containing `userdata`. No settings from
   other T3 installations are merged.
4. Click **Check this Mac**. Search for a server or choose an app.
   Select a coding app next to a server to open its filtered settings.
   Sidebar counts include saved entries that are off. Possible imports
   stay separate. **Mixed** means the saved switches for that name differ across scopes
   or extensions. Review each definition in its original app.
5. Check broad permissions and partial results before relying on them.
   Unreadable settings and unrecognized definitions can leave gaps.
   An empty list cannot tell you whether an account or system grant exists.

The check looks for app bundles and commands and reads bounded local settings
and application metadata.
It does not launch clients or MCP servers, read Keychain entries, query the
macOS privacy database, or request an account token. A regular **Clients**
scan can run version and inventory commands. **Accounts** and **Health** can
invoke clients and their services. Gemini CLI's listing can start servers, so
Health reads Gemini's saved registrations instead. Grok and Antigravity
listings report configuration. Health labels these **Configured · Not tested**.

The Agent Tooling helper’s `get_client_status` reads saved checks. It
reports managed commands with no observation separately from commands that
were missing at check time. An optional client outside your selection does
not lower the managed health result. After changing your selection, run a
check with **Apps → Clients → Check apps** to refresh the saved observations.

### Client file coverage

| Coding client | User files and review points |
|---|---|
| [Claude Code](https://code.claude.com/docs/en/permissions) | `~/.claude/settings.json`, `~/.claude.json`. Check approval mode, rule counts, local account switches and project approvals. A selected project can also have local registrations in the user file. |
| [Codex](https://learn.chatgpt.com/docs/config-file/config-reference) | `~/.codex/config.toml`. Check sandbox and approvals, app defaults, tool overrides, server allow/deny counts, plugin switches and bundled-server overrides. See also the [configuration examples](https://learn.chatgpt.com/docs/config-file/config-sample). |
| [Gemini CLI](https://geminicli.com/docs/tools/mcp-server/) | `~/.gemini/settings.json`, `~/.gemini/mcp-server-enablement.json`. Check server restrictions and trusted tools. Installed [extension manifests](https://geminicli.com/docs/extensions/reference/) and `.gemini/extensions/extension-enablement.json` identify extension servers and switches. The check applies global switches and matching project rules in file order. |
| [Antigravity CLI](https://antigravity.google/docs/mcp/) | `~/.gemini/config/mcp_config.json` and `~/.gemini/antigravity-cli/settings.json`. The app and CLI keep [separate permission rules](https://antigravity.google/docs/permissions/). |
| [Grok Build](https://docs.grok.com/build/features/mcp-servers) | `~/.grok/config.toml`. Check [permission mode and rules](https://docs.grok.com/build/features/permissions), enabled plugins and compatibility settings. Grok can also inherit Claude and Cursor servers. Its disabled list can include inherited names. A switch alone does not prove a server is installed. Confirm the merged list in Grok. |
| [Kiro CLI](https://kiro.dev/docs/cli/) | `~/.kiro/settings/mcp.json`. Review disabled servers and tool approvals. |

**Grok compatibility sources.** When you choose to check them and Grok is
present or configured, the app also looks for names in `~/.claude.json` and
`~/.cursor/mcp.json`. With a project, it checks that project's Claude entry,
`.mcp.json` and `.cursor/mcp.json`. A disabled vendor is skipped. Direct Grok
entries take precedence. **Source only** identifies a possible import.
**Off in Grok** identifies a name on Grok's disabled list. Neither creates a
registration. Compare `grok inspect` with `grok mcp list` in the intended
project. The inspection can show Claude sources absent from the listing.
Confirm the active session in Grok. Treat the original output as private.

The optional project check covers known settings and MCP files directly in
that project, including `.mcp.json`, client settings and
`.agents/mcp_config.json`. It does not search parent directories or read
unrelated project histories. Inherited definitions, custom client homes,
unrecognized formats, account tools and temporary session overrides may
differ from the local list. A name in a shared skills folder does not prove
any particular client is installed.

Google [moved individual accounts to Antigravity CLI](https://github.com/google-gemini/gemini-cli/discussions/28017).
Keep the two clients distinct. Use `agy` for an individual subscription and
check the supported sign-in path before relying on `gemini`.

### Companion apps

| App | Where to verify permissions |
|---|---|
| [Claude Duet for Mac](https://support.claude.com/en/articles/18942477-install-and-use-claude-duet-for-mac) | Review app control, folders, Calendar, Reminders and access from other devices under **Settings → This Mac**. Check connectors and **Other Claude apps** under [Connections](https://support.claude.com/en/articles/17631495-get-started-with-claude-duet). Approving a folder can allow reads while the Mac is locked. |
| [Grok Bot](https://docs.grok.com/grok-bot/approvals-security-and-privacy) | Check **Settings → Computer → Your computer** on each Mac. Compare the saved local execution, Messages, Mail and routing preferences with the running app. Under **General**, review Auto Review and Security key. Turning off Auto Review skips those checks and custom rules. Forwarding a hardware key still requires approval each time. Check cloud [MCP connections](https://docs.grok.com/grok-bot/mcp) separately from Grok Build. |
| [Dot](https://learn.chatgpt.com/docs/dots/computers-and-apps) | Check **Computers** in your Dot profile and [shared plugin permissions](https://help.openai.com/en/articles/20001529-dots-privacy-security-and-safety-faqs) in ChatGPT. A bundled component proves neither a connected computer nor permission to use it. |
| [Gemini](https://support.google.com/gemini/answer/18766567) | Check Connected Apps, account and browser actions in Gemini. |
| [Antigravity](https://antigravity.google/docs/permissions/) | Review app permission preset, terminal sandbox and access outside the workspace. Check the CLI separately. |

On Grok Bot, **Always allow** for local commands is a broad choice. If only
occasional local work is needed, consider **Ask every time**. Use **Never
allow** when the Bot only needs its cloud computer. Team policy can restrict
the local choice. Check read and send access separately for Messages, and
check Mail independently.

**Declared privacy requests** lists recognized categories from an installed
app’s [purpose strings](https://developer.apple.com/help/app-review/guideline-reference/5-1-1-purpose-strings).
Dot’s declarations are separate from those of its ChatGPT host. A declaration
indicates a possible request. It cannot confirm that an app requested or
received access. A bundle can declare categories for other platforms. Some permissions have no declaration.

Check macOS [System Settings → Privacy & Security](https://support.apple.com/guide/mac-help/change-privacy-security-settings-on-mac-mchl211c911f/mac)
for Accessibility, screen recording, camera and microphone. The **Your checks**
section stores only your selected answer and date in local app preferences. Choose
**Clear check** to return to **Unchecked**. Recheck when an account, device or policy changes.
A recorded check never grants or revokes anything.

## Terminal and multi-Mac use

```sh
helper="/Applications/Agent Tooling.app/Contents/Helpers/agent-tooling"
"$helper" access --json
"$helper" access --project "$PWD" --t3-home "$HOME/.t3" --json
"$helper" access --grok-sources --json
```

`--home` selects a separate home, useful for synthetic checks. Output includes
client and tool names, recognized modes, counts, scope labels and declared
privacy categories. It omits
commands, endpoints, headers, environment values, rule patterns and private
project paths. Names can still identify your tools. Treat the report as
private. It is outside the portable workspace, MCP responses and Git sync.

Install the same app build on each Mac. Back up an existing installation
before replacing it. Review **Apps → Clients** and **Access** independently
on each device. Keep stand-alone skill assignments and portable definitions
in the library if you use [multi-Mac sync](multi-mac-sync-v1.md). Keep
executables, credentials, client sign-ins, T3 choices and macOS approvals
local. After a change, start a new session and verify the expected tools
there. Avoid copying an entire home, account cache or client configuration
between machines.

### After upgrading

Restart existing agent sessions to pick up the new helper and tool list.
Older helpers may report an inconsistent workspace after a newer client is
selected. Check the library with the current app before attempting repair.

To verify a T3 registration, start a fresh session in the intended project.
Ask the agent to call Agent Tooling’s `get_client_status` and report only
the managed, unchecked and unavailable counts. This reads the selected
library without queuing a request. If the tool is missing, check the command
in **Settings → Tools** and confirm that this Mac has a library. A successful
answer verifies that session only. Other coding apps can load a different
set of servers.

For a rollback, quit the app and save a separate copy of the current library
first. Restore the earlier app and its matching pre-upgrade library together.
The earlier snapshot omits later changes. Keep both copies until you have
verified the recovered library. Review sync before resuming it.
