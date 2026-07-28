# Token Maxxx

A native macOS menu-bar dashboard for keeping an eye on AI subscription limits across Claude (including multiple accounts), Codex, Gemini, Kimi, and Grok.

## Run it

Requires macOS 14+ and Xcode 16+ command-line tools.

```bash
swift run TokenMaxxx
```

To build a standalone menu-bar app with no Dock icon:

```bash
chmod +x scripts/build-app.sh
./scripts/build-app.sh
open dist/TokenMaxxx.app
```

The script creates an ad-hoc signed app at `dist/TokenMaxxx.app`. For distribution to other Macs, open the package in Xcode and use **Product → Archive** with your Apple Developer signing identity.

## Current behavior

- Six subscription slots, including two separate Claude accounts
- One-screen 2×3 quota deck with every account visible without scrolling
- Claude cards identify each signed-in account by email rather than a generic plan nickname
- Menu-bar health icon, tightest-window summary, and live/setup counts
- Editable usage, limit, reset period, and account label
- Automatic local rollover when a reset date passes
- Local-only persistence in `UserDefaults`
- Light/dark mode and accessibility labels

## Live CLI connectors

| Provider | Source | Coverage |
| --- | --- | --- |
| Claude | Built-in CLI `/usage` plus an optional Keychain-backed web account | Weekly and current-session windows for two independent accounts |
| Codex | Local app-server protocol | Authenticated rate-limit windows and plan |
| Kimi Code | Kimi usage service, authenticated by the existing CLI session | Weekly and rolling short-term windows |
| Grok | Grok billing service, authenticated by the existing CLI session | Shared consumer usage percentage and reset |
| Gemini | Not connected | Google retired consumer Gemini CLI access; Antigravity CLI is required |

TokenMaxxx prefers local CLI protocols. Kimi and Grok currently require a fresh bearer token from their existing CLI credential files to make a read-only quota request. Tokens remain in memory only: TokenMaxxx never refreshes, logs, or persists them, and it never stores them in `UserDefaults`.

The optional second Claude account is different: its Claude web `sessionKey` is stored as a generic password in encrypted macOS Keychain. It is sent only to `claude.ai` for read-only account, organization, and usage requests. The login window uses a non-persistent WebKit data store, so it does not share or replace the Claude Code login or normal browser cookies. The email labels returned by Claude are stored locally with the rest of the dashboard state in `UserDefaults`.

## Connect the second Claude account

Open **Settings**, select the second Claude card, and choose **Connect second Claude account**. Sign in through the isolated Claude window, then TokenMaxxx stores the resulting web session in macOS Keychain and refreshes the card.

Anthropic does not publish a supported Pro/Max subscription-quota API. This connector uses the same private web usage endpoint as Claude's website, so it can change without notice. Disconnecting the account deletes TokenMaxxx's Keychain item immediately.

TokenMaxxx retains the older `CLAUDE_CONFIG_DIR=~/.claude-account-2` CLI-profile route as a fallback on systems where Claude Code stores isolated credentials correctly. On macOS, Claude Code normally uses a single global Keychain login, which is why the web connector is preferred for the second account.

## Gemini / Antigravity

The installed Gemini CLI cannot authenticate consumer Google AI Pro/Ultra accounts after Google's June 18, 2026 migration. Install and sign in to Antigravity CLI before a future TokenMaxxx connector can read its official `/usage` data:

```bash
curl -fsSL https://antigravity.google/cli/install.sh | bash
agy
```

Gemini web-app limits are separate from Antigravity coding quotas and currently have no documented public quota API.
