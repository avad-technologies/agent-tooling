# Compatibility

Agent Tooling requires macOS 26 or later. The public release target is Apple
Silicon. Install each client separately; the app checks available executables
and supported operations before preparing an install.

The versions below identify interfaces used during development. They are not
a guarantee that every feature works on every newer client build.

| Client or interface | Recorded version | Coverage |
|---|---|---|
| Claude Code CLI | 2.1.207 | Plugin validation and isolated marketplace add/install |
| Codex CLI | 0.144.0-alpha.4 | Isolated marketplace add/install |
| Claude Code account reader | 2.1.300; account skill and plugin sync needs 2.1.273 | `auth status --json`, `plugin list --json`, and `mcp list` fixtures |
| Codex account reader | 0.162.1 (`codex app-server`) | Account/configuration/app response fixtures |
| Codex MCP session | 0.180.0 | Listed all 14 Agent Tooling tools and called `get_client_status` in a temporary profile, with a session command alone and with a matching native entry |
| T3 Code settings | 0.1.19-nightly.20261226.6833 | Compared [discovery and switch rules](tool-access.md#reading-the-saved-switches) with the published source. Tested nested transports, project overrides and name precedence with local fixtures. |
| Gemini CLI | 0.74.1 | Isolated user stdio and trusted-project HTTP add/remove, argument handling and saved server format |
| Grok Build TUI | 2.0.25 (public 1.0.116) | Isolated user/project add, list and remove, native plugin listing and disabled-plugin configuration |
| Antigravity CLI | 1.5.27 | Isolated user add, list, disable, enable and remove, native plugin listing and shared MCP settings |
| Agent Skills validation | `skills-ref` 0.1.1 | `agentskills validate` |

The newer Google and Grok checks above describe source builds. They are
observations from temporary homes with synthetic servers, without account
sign-in. They establish argument and file formats. They do not set new
minimum versions, guarantee runtime connectivity or change the signed 0.1.0
download. Kiro CLI has fixture coverage for its supported skill and MCP
formats. Unsupported operations remain available for manual review.

[Apps → Access](tool-access.md) also reviews T3 Code, Claude Duet, Grok Bot,
Dot, Gemini and Antigravity. These views cannot assign tools to a companion
or change a cloud permission. A bundled component can be present while
a feature remains unavailable to the signed-in account.

Hosted accounts have separate installation and authentication state. The account
readers have not been verified against live claude.ai or ChatGPT subscription
sign-in. See [account surfaces](account-surfaces-v1.md) for their exact scope.

## Upgrading a shared library

Update each participating Mac before selecting new clients or syncing
assignments to them. An older app or a helper process left running by an
existing session may reject an unfamiliar client in saved state. Keep a
paired backup of the app and library and [restart agent sessions after the
upgrade](tool-access.md#after-upgrading).

Recheck native commands and configuration schemas when a client changes its
plugin, skill, MCP, hook, or marketplace behavior.
