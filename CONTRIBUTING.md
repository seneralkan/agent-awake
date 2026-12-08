# Contributing to AgentAwake

Thanks for taking the time. AgentAwake is small on purpose: one native app, no dependencies, no network. Most good contributions keep it that way.

Before a large change, please open an issue so we can agree on the approach first.

## Setup

You need macOS 14 or later and the Xcode Command Line Tools. Full Xcode is not required.

```bash
xcode-select --install
git clone https://github.com/seneralkan/agent-awake.git
cd agent-awake

swift build                  # debug build
swift test                   # unit tests (swift-testing)
./scripts/build.sh           # universal app bundle → build/AgentAwake.app
./scripts/build.sh --install # build, copy to ~/Applications and (re)launch
```

`scripts/build.sh` takes a few environment variables: `ARCHS="arm64"` for a faster single-architecture build, `VERSION=2.0.0` to override the version (by default it comes from the git tag), and `SIGN_IDENTITY` for a Developer ID signature (default: ad-hoc).

The tests never run `pmset`, never read your battery, and never touch your real hooks or agent files. Everything machine-specific sits behind a seam (`PowerSystem`, `ProcessTable`, a `home` folder per source) with fakes in `Tests/AgentAwakeTests/Support/`.

## Visual checks

Both modes render without screen-recording permission and use fixed demo data, never your live agents or `pmset`.

```bash
# Render the menu bar panel (and the notch views) off-screen in every language
./build/AgentAwake.app/Contents/MacOS/AgentAwake --render-screenshot /tmp/shots

# Show the notch with a fixed demo scene (NotchPreview): several sessions in every state,
# a filled 7-day heatmap and usage figures
./build/AgentAwake.app/Contents/MacOS/AgentAwake --demo-notch

# The desktop widget with the same scene (small, medium or large)
./build/AgentAwake.app/Contents/MacOS/AgentAwake --demo-desktop large
```

For UI changes, check at least English and Arabic (right to left), with and without a notch, and with **Reduce Motion** and **Increase Contrast** turned on in System Settings → Accessibility → Display.

## Project layout

```
Sources/AgentAwake/
  App.swift            entry point; --uninstall-hooks, --render-screenshot, --demo-notch and --demo-desktop modes
  Model/               AgentSession and AgentState, ActivityEvent, UsageSnapshot
  Sources/             detection, one AgentSource per agent
                       ClaudeHookSource (hook events + the session state machine), ClaudeSessionSource,
                       CodexSource, CursorSource + CursorBridge, ProcessSource;
                       HookBridge (hook script, settings.json merge/migration), EventLogReader
  Usage/               UsageProvider: ClaudeUsage, CodexUsage (local files only)
  Core/                AgentMonitor     merges sources into [AgentSession], watches files (FSEvents)
                       ActivityTimeline per-minute strips, the 7-day store, activity.json
                       UsageService     usage snapshots and 80/95% alerts
                       SleepGuard       the power decision: poll → decide → pmset
                       Power            pmset and sudoers, battery, lid state
                       FileWatch, Notifier
  UI/MenuBar/          StatusController, PanelView, MenuBarIcon, PanelPreview
  UI/Notch/            the notch window, shape, views and activity grid
  UI/Desktop/          the desktop widget: its window (desktop level, drag, menu) and its three sizes
  UI/NotchPreview.swift  deterministic demo scene for screenshots and --demo-notch
  UI/Localization.swift  all user-facing strings, 6 languages
Tests/AgentAwakeTests/ unit tests; Support/ holds the fakes
scripts/               build.sh, release.sh, ship.sh, make-icon.swift
packaging/homebrew/    cask template
```

The data flow is one way: sources report sessions → `AgentMonitor` merges them and feeds `ActivityTimeline` → the UI reads `AgentMonitor`, `ActivityTimeline` and `UsageService` (all `@Observable`) → `SleepGuard` asks `AgentMonitor` whether any session keeps the Mac awake. Every source can fail on its own and report nothing; it must never crash the app or block the others.

## Design rules

The v2 design follows the **unslop** method by Damir Sokolovsky ([@heydamir](https://x.com/heydamir)), licensed [CC BY 4.0](https://heydamir.design/unslop). In short:

- **Quiet chrome.** Ink-tinted neutrals on black, SF Pro for text and SF Mono for figures and tool names, weights 400 and 500 only, sentence case, no uppercase labels, nothing smaller than 11 pt.
- **One accent, one meaning.** Amber means "this needs you": a session waiting for approval or input, a usage window at 80% or more, and your own selections in the panel. Working is white. Red is for failed or stuck. Nothing else gets color, and there are no per-tool colors.
- **No glow, gradients, blur materials, neon or colored shadows.** The notch is pure black, so it merges with the hardware.
- **No looping motion.** No pulses, spinners or sweeps. A cell changes only when a minute passes or an event arrives. One ease-out curve everywhere, no springs. Reduce Motion makes changes instant.
- **Cheap when idle.** No drawing while the lid is closed, the display sleeps or nothing is active. Animate layer colors on the render server; never re-lay out SwiftUI per tick.
- **State is never color alone.** Every row has a state word, and VoiceOver gets a summary.

## Localization

All user-facing strings live in `UI/Localization.swift`, in six languages: English, Turkish, Chinese, Hindi, Spanish and Arabic. Missing keys fall back to English, but a PR that adds a string should add it to every language. If you can't translate one, say so in the PR and we'll find a reviewer.

- Arabic is right to left. Use the environment's `layoutDirection` and leading/trailing, never left/right. In the notch, time flows toward the notch in both directions, so the grid mirrors.
- Never set Arabic text in SF Mono. Wrap Latin runs (folder names, tool names, percentages) in first-strong isolates.
- Digits are Western (0–9) in every language.

Adding a language: add a case to `Language` and a dictionary in `Localization.swift`.

## Privacy rules

These are not negotiable, because they are what users trust the app for:

- **No network code.** No `URLSession`, sockets, analytics, crash reporting or update checks. If a feature truly needs the network, it needs an issue and a design first: opt-in, off by default, one named host, nothing sent beyond what that provider needs.
- **Never store prompts or content.** The hook script records only the time, event name, folder, tool name, notification type, error type and end reason. Never the prompt, tool input or output, notification text or assistant messages. `HookBridgeTests` checks this; keep it passing and extend it if you touch the script.
- **`activity.json` holds dates and numbers only.** No session names, folders, tools or paths.
- **Read the minimum.** Take only the keys you need from other tools' files (for example only `cachedUsageUtilization` from `~/.claude.json`), never write them, and never read credentials or the Keychain.
- **Leave the user's settings alone.** Hook installs must keep the user's own hooks, back up `settings.json` before writing, and be undone completely by `--uninstall-hooks`.
- **Fail to normal.** If anything is missing or unreadable, AgentAwake shows "unknown" and the Mac sleeps as it normally would.

## Pull request checklist

- [ ] `swift build` and `swift test` pass.
- [ ] New behavior has tests, using the fakes instead of the real machine.
- [ ] No new dependencies and no network code.
- [ ] New strings exist in all six languages, and the UI works in Arabic.
- [ ] UI changes: screenshots or `--render-screenshot` output in the PR, checked with Reduce Motion on.
- [ ] README and CHANGELOG updated if users will notice the change.

## Releasing (maintainers)

From an up-to-date `main`:

```bash
./scripts/ship.sh 2.0.0
```

It checks that the tree is clean and in sync with `origin/main`, then tags `v2.0.0` and pushes the tag. The [release workflow](.github/workflows/release.yml) builds a universal binary, publishes the GitHub release with the zip and its SHA-256, signs and notarizes if the Apple Developer ID secrets are configured, and bumps the cask in [seneralkan/homebrew-tap](https://github.com/seneralkan/homebrew-tap). The secrets are listed at the top of the workflow file.

A beta can ship from any pushed branch: `./scripts/ship.sh 2.0.0-beta.1` publishes a GitHub prerelease and bumps the separate `agentawake@beta` cask (`brew install --cask seneralkan/tap/agentawake@beta`). The stable cask and the "latest" release don't move.

To build a release zip locally without publishing:

```bash
VERSION=2.0.0 ./scripts/release.sh
```
