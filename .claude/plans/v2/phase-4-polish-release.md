# Phase 4: Polish and release

Back to [overview](./README.md). Visual spec: [design.md](./design.md).

## Goal

Make v2 shippable: click-to-focus, `done`/`failed` live activities, sound options, strings for all 6 languages, the new app icon, updated README and screenshots, Homebrew cask for macOS 14+, and release as AgentAwake 2.0.

## Scope

**In**
- Click a session to bring its terminal or IDE to the front.
- `done`/`failed` live activities and sound options.
- New strings in all 6 languages, with correct Arabic RTL in the notch.
- `--render-screenshot` support for notch views.
- New app icon (after the owner confirms the recommended variant).
- README, screen recording/GIF, Homebrew cask update, version 2.0.

**Out**
- Tab-level focusing in tmux/Ghostty/iTerm (second iteration).
- Approve/deny (Phase 5, v2.1).
- An in-app updater or update check (decided against; updates come from Homebrew and GitHub Releases).

## Tasks

- [x] Click to go there: `pid → parent process chain → NSRunningApplication` to find the terminal or IDE (`AgentSession.hostApp`) and bring it to the front.
- [x] Live activities: on an event (done, needs approval, limit approaching) the notch briefly expands on its own for 3 s, like a "live activity". Implement the `done` and `failed` ones here; they lead with the session's activity strip in the strip slot ([design.md](./design.md) live activity).
- [ ] Sound options (off by default).
- [ ] New strings for all 6 languages in `Localization` (`Language`: en, tr, zh, hi, es, ar). Arabic RTL (`layoutDirection`) must also work correctly in the notch (grid mirrored, newest cell next to the notch). Native-speaker review of the Arabic strings, including the `Last 7 days` card.
- [x] Extend `--render-screenshot` (`App.swift`, `renderScreenshots(to:)`) to render the notch views too.
- [ ] App icon: once the owner confirms a2 ([design.md](./design.md) §14), port `notchIcon` and a2's parameters from `.claude/plans/v2/design/icon/make-icon-v2.swift` into `scripts/make-icon.swift` in place of the v1 drawing, run it to regenerate `Resources/AppIcon.icns`, and copy the 1024 master to `docs/icon.png`. The menu bar icon stays v1's.
- [ ] README:
  - [ ] Headline: your agents live in the notch, and the Mac stays awake with the lid closed while they work; open source and private.
  - [ ] Requirements: macOS 14 or later. A line for macOS 13 users linking the last v1.x release.
  - [ ] Network: "No network by default. If you turn on usage tracking for a provider, AgentAwake talks only to that provider. No telemetry, no update checks." List each provider, what it reads and its host.
  - [ ] Refresh `docs/screenshot.png` (ink white working lamp, sessions, usage) and add a screen recording/GIF of the notch.
- [ ] Homebrew cask update (`packaging/homebrew`): point to 2.0 and add `depends_on macos: ">= :sonoma"`.
- [ ] Release notes: macOS 14 minimum (13 users stay on v1.x, with the link), no network by default, approve/deny planned for 2.1.
- [ ] Release version 2.0.

## Acceptance criteria

- Clicking a session brings its terminal or IDE to the front.
- `done` and `failed` trigger a 3 s live activity.
- All new strings exist in all 6 languages; the notch renders correctly in Arabic RTL.
- `--render-screenshot` outputs notch views alongside the panel.
- A default install makes no network connections (re-run the Phase 3 check on the release build).
- The new icon is in `Resources/AppIcon.icns` and `docs/icon.png`, or the owner has explicitly deferred it.
- 2.0 is published, the Homebrew cask points to it and declares macOS 14, and the README links the last v1.x release for macOS 13.

## Risks / open questions

- Animation CPU/battery cost: re-check the 0% idle / < 1% working budget with Instruments before release.
- macOS 13 users upgrading through Homebrew: the cask's `depends_on` keeps 2.0 off their machines; they stay on their installed v1.x.

## Depends on

[Phase 3](./phase-3-usage.md) (usage cards and alerts in the notch); [Phase 2](./phase-2-notch-mvp.md) (notch UI, session state).

## Implementation notes (UI)

Done on branch `v2` (not committed).

- Click to focus (`HostAppFocus`, `HostAppResolver` in `UI/Notch/NotchLogic.swift`): walks `proc_pidinfo(PROC_PIDTBSDINFO).pbi_ppid` from the session's pid (or a running process of its tool when there is no pid, Cursor by bundle id) up to the first `NSRunningApplication` that is a regular app, stopping at launchd, cycles and depth 32, and activates it. Best effort: through tmux the chain ends at the tmux server, so nothing is focused. Tested with a fake process table.
- Live activities: needs you, usage ≥ 95%, failed, done, usage ≥ 80%, in that priority. Each holds 3 s; a higher priority replaces the current one, others queue; the same kind within 3 s merges ("2 agents done"); nothing is shown while peek or expanded is open or a full-screen window is frontmost. Only session kinds merge.
- Localization: about 75 new keys in en, tr, zh, hi, es, ar (`L10n.f` formats with the language's locale; Arabic and Hindi use Western digits). Arabic is mirrored in the notch (agents on the right wing, newest cell next to the notch, rows mirrored), with SF Mono kept off Arabic words and numbers isolated. Native-speaker review of the Arabic (and its plural forms) is still needed, so that task stays unticked. Duration units are Latin `m/h/d` except in Arabic (`د/س/ي`).
- `--render-screenshot <dir>` now also writes `notch-collapsed/peek/expanded/needs-you/pill.png`, `notch-peek-ar.png` and `panel-<lang>.png` (dark strip mimicking the top of a screen, @2x, demo data, no `SleepGuard`/`pmset`). `docs/screenshot.png` and `docs/notch-*.png` were refreshed from it; no GIF yet.
- Sound options are not built.
