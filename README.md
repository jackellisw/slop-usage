<img src="assets/icon.svg" width="64" height="64" alt="">

# slop-usage

A macOS menu bar app that shows how much of your AI subscriptions you've used:
**Claude**, **ChatGPT / Codex**, **Gemini** and **OpenCode**, all in one dropdown.

```
 ▮▯▮▯ 70%          ← menu bar: one bar per provider + the highest %

┌ AI Usage                         Updated just now  ↻ ⚙ ┐
│ ● Claude  Pro                                          │
│   Session (5h)                                  70%    │
│   ██████████████░░░░░░  Resets in 2h 20m · 4:19 PM     │
│   Weekly                                        65%    │
│ ● ChatGPT / Codex  Plus                                │
│   5-hour  6%  ·  Weekly  1%                            │
│ ● Gemini  AI Pro   (per-model daily quota)             │
│ ● OpenCode  Go     $3.10 of $12.00 (5h) …              │
└────────────────────────────────────────────────────────┘
```

No API keys to paste. It reuses the logins your CLIs already have.

## Install

Requires macOS 13+ and Xcode or the Command Line Tools (`xcode-select --install`).

```sh
git clone <this repo> && cd slop-usage
scripts/build-app.sh --install      # builds, copies to /Applications, launches
```

Then open the dropdown → ⚙ to turn on **Launch at login** and pick a **Theme** (System / Light / Dark).

There's also a terminal version: `swift run slop-usage` (or `slop-usage --json`, or
`slop-usage claude codex`). The built app also contains it at
`/Applications/Slop Usage.app/Contents/Resources/slop-usage`.

## Where the numbers come from

| Provider | Login it reuses | Data |
| --- | --- | --- |
| **Claude** (Pro / Max) | Claude Code's login (Keychain item `Claude Code-credentials`, or `~/.claude/.credentials.json`) | Live from `api.anthropic.com/api/oauth/usage`, the same source as Claude Code's `/usage`: the 5-hour session, the weekly limit, per-model weekly limits and extra usage. |
| **ChatGPT / Codex** (Plus / Pro / Business) | Codex CLI login (`~/.codex/auth.json`) | Live from `chatgpt.com/backend-api/wham/usage`: the 5-hour and weekly windows, plus credits. If that call fails, it uses the last rate-limit snapshot in your newest Codex session log. |
| **Gemini** (Free / AI Pro / Ultra) | Gemini CLI "Login with Google" (`~/.gemini/oauth_creds.json`) | Live per-model request quota from the Code Assist API, the same data as Gemini CLI's `/stats`. Expired tokens are refreshed in memory and never written back to the CLI's files. |
| **OpenCode** (Go / Zen) | OpenCode's local history (`~/.local/share/opencode/opencode.db`) | OpenCode has no usage API, so this adds up the per-message cost OpenCode records over rolling 5h / 7d / 30d windows and compares it to the Go plan caps. It only counts usage from this Mac. |

None of this is an official API. If a provider changes its format, that one card shows an error
and the others keep working.

### Login notes

- **Claude:** tokens last a few hours, and Claude Code refreshes them whenever you use it. If the
  card says "token expired", open `claude` once. The first time the app reads the Keychain, macOS
  may ask to allow `security`. Choose **Always Allow**.
- **Codex:** run `codex login` and pick "Sign in with ChatGPT". An API-key login has no plan limits to show.
- **Gemini:** run `gemini` and choose "Login with Google". If you use a Workspace / GCP project,
  set `"gemini": { "project": "your-project" }` in the config.

## Config (optional)

`~/.config/slop-usage/config.json` (⚙ → *Edit config file…* creates it):

```json
{
  "opencode": { "fiveHourLimit": 12, "weeklyLimit": 30, "monthlyLimit": 60 },
  "gemini":   { "project": "my-gcp-project" }
}
```

The OpenCode numbers are the Go plan's dollar caps. Change them if your plan's caps are different.

## Develop

```sh
swift build            # works on Linux too (the menu bar target becomes a stub)
swift test             # parser + SQLite tests
swift run slop-usage   # print current usage
```

`Sources/UsageCore` holds the providers (Foundation only). `Sources/SlopUsage` is the menu bar app
(an `NSStatusItem` with a SwiftUI popover), and `Sources/slop-usage` is the CLI.
