# Phase 1: Model refactor (UI unchanged)

Back to [overview](./README.md).

## Goal

Replace the counter-based model (`SleepGuard` producing `[String: Int]`) with a per-session model, so the notch can later show each session's name, folder, state, last tool, duration, and owning app. `SleepGuard` becomes power-only and listens to `AgentMonitor`. The v1 panel keeps working exactly as before, with one deliberate color change (amber no longer means working). The minimum macOS moves to 14.

## Scope

**In**
- Minimum macOS 14 (see [Decisions](./README.md#decisions) §5).
- New types: `AgentSession`, `AgentSource` (protocol), `AgentMonitor`.
- Session state model (the state machine's states).
- Moving existing detection (`ProcessScanner`, `CursorBridge`, `HookBridge` markers) behind `AgentSource`.
- Narrowing `SleepGuard` to power management.
- Characterization tests and a test target in `Package.swift`.
- The amber token swap in the v1 panel ([Decisions](./README.md#decisions) §2).

**Out**
- Any other UI change (`StatusController` and `PanelView` otherwise stay as they are; the `Sessions` and `Usage` cards from [design.md](./design.md) §11 come later).
- Richer hook events and notch-driven state transitions (Phase 2).
- Usage tracking (Phase 3).

## Tasks

### Minimum macOS 14 (first commit)

- [x] `Package.swift`: `platforms: [.macOS(.v13)]` → `platforms: [.macOS(.v14)]`.
- [x] `Resources/Info.plist`: `LSMinimumSystemVersion` `13.0` → `14.0`.
- [ ] Build and run the v1 app on macOS 14 and on the current release; nothing else changes in this commit.

### Amber means "needs you" (separate commit, no behavior change)

Done here rather than in Phase 4 because it is a two-token color change with no behavior change, independent of the model work, and it must land before Phase 2 adds the amber `needsYou` state so the panel and the notch never disagree about what amber means.

- [x] `PanelView.swift`, `HeroState.statusColor`: `.working: Theme.accent` → `.working: Theme.text` (ink white lamp while blocking sleep).
- [x] `PanelView.swift`, agent row dot: `.fill(working ? Theme.accent : Theme.muted)` → `.fill(working ? Theme.text : Theme.muted)`.
- [x] Leave every other amber use as is: switches (`accentSwitch()`), the selected segment, the primary button. Those are the user's own selections and stay amber.
- [x] Re-render with `--render-screenshot` (all six languages) and check the hero lamp and dots are ink white. `docs/screenshot.png` is refreshed in Phase 4.

### Tests first

- [x] Add a test target to `Package.swift` (currently a single `executableTarget`).
- [x] Write tests that pin current `SleepGuard` behavior **before** refactoring:
  - [x] grace period (60 s after the last active agent),
  - [x] `ownsSetting` (never undo a manual `pmset disablesleep 1`; cleanup after a crash),
  - [x] battery floor (`batteryBlocked` on battery below `batteryFloor`),
  - [x] Cursor's `agent-` filter (hook script ignores `agent-*` session ids; `cursor-agent` only surfaces as `cursor` when `CursorBridge` sees a live turn).

### Model and sources

- [x] `Model/AgentSession.swift`: `id, tool, title, cwd, state, startedAt, lastEvent, pid, hostApp`.
- [x] Session state enum per the state machine: `working → waiting(needsYou) → done → idle`, plus `failed` / `stuck`. Notch animations will be driven only by this state.
- [x] `AgentSource` protocol for all detection sources.
- [x] Port v1 detection into sources:
  - [x] `ProcessSource`: wraps `ProcessScanner` (process name or versioned install path); fallback for gemini/aider/opencode.
  - [x] `CursorSource`: wraps the existing `CursorBridge`.
  - [x] Claude hook markers: keep `HookBridge`'s `busy/<session_id>` behavior working as a source.
- [x] `Core/AgentMonitor`: an `@Observable` class that merges sources into `[AgentSession]`. New types use the Observation framework; existing `ObservableObject` types (`SleepGuard` as the panel's `guardian`) may stay until they are touched.
- [x] Narrow `SleepGuard`: get "is any session active?" from `AgentMonitor`; keep grace, ownership, and battery logic as is; keep the 5 s poll for the power decision.
- [x] Keep `PanelView` / `StatusController` fed with the same data they show today (derive the existing counts from `AgentMonitor`).
- [x] Move files into the target layout (`Model/`, `Sources/`, `Core/`, `UI/MenuBar/`) as types are introduced.

## Acceptance criteria

- The app builds with `platforms: [.macOS(.v14)]`, declares `LSMinimumSystemVersion` 14.0, and runs on macOS 14 and the current release.
- Everything in the v1 panel works exactly as before, except that the hero lamp and the agent dots are ink white (`Theme.text`) while working. Switches, the selected segment and the primary button stay amber.
- Characterization tests pass before and after the refactor.
- `SleepGuard` no longer does detection itself; it consumes `AgentMonitor`.

## Risks / open questions

- Behavior drift in power logic: mitigated by writing the tests first.
- Mixing `@Observable` (`AgentMonitor`) with `ObservableObject` (`SleepGuard`) in one view is fine on macOS 14 but should not become permanent; migrate `SleepGuard` when Phase 2 touches the panel.
- Placement of `ClaudeSessionSource` (`~/.claude/sessions/*.json`) depends on the Phase 0 reliability finding; it is built in Phase 2.

## Depends on

[Phase 0](./phase-0-spike.md) (spike findings on `~/.claude/sessions/*.json`).

## Implementation notes

Done on branch `v2` (not committed). Everything except the macOS 14 run-through below is complete.

**Still open:** running the app interactively on macOS 14 and the current release. The build targets 14.0 (`Package.swift`, `Info.plist`, `scripts/build.sh --triple …-apple-macosx14.0`). It was verified on this machine only through `swift build`, `swift test`, `ARCHS=arm64 scripts/build.sh` and `--render-screenshot`. Running it live would touch the real `pmset`.

### File layout

```
Package.swift                     executable target + swift-testing test target
Sources/AgentAwake/
  App.swift                       entry point, --uninstall-hooks, --render-screenshot
  Model/AgentSession.swift        AgentSession, AgentState (working, needsYou(permission|input), done, idle, failed, stuck)
  Sources/AgentSource.swift       protocol: sessions(at:) -> [AgentSession]
  Sources/ProcessSource.swift     ProcessSource, ProcessScanner, ProcessTable (injectable proc_* access)
  Sources/ClaudeHookSource.swift  busy/<session_id> markers as sessions
  Sources/HookBridge.swift        hook script, install/uninstall, markers; all paths derive from an injectable home
  Sources/CursorSource.swift      Cursor turns as sessions
  Sources/CursorBridge.swift      transcript / store mtimes; injectable projects root
  Core/AgentMonitor.swift         @Observable; merges sources, derives the v1 panel counts, isAnyActive
  Core/SleepGuard.swift           power only (grace, ownership, battery floor, 5 s poll); consumes AgentMonitor
  Core/Power.swift                Pmset, Battery, PowerSystem protocol + LivePowerSystem
  Core/Notifier.swift             struct of closures (live / fake)
  UI/Localization.swift
  UI/MenuBar/                     StatusController, PanelView, MenuBarIcon, PanelPreview (demo state for screenshots)
Tests/AgentAwakeTests/
  Support/World.swift             fake machine: temp home, fake process table, FakePower, clock, temp-file defaults
  SleepGuardTests.swift           grace, ownership / crash cleanup, battery floor, errors, notifications, hero state
  DetectionTests.swift            process matching (incl. versioned installs), Claude markers, Cursor `agent-` filter
  HookBridgeTests.swift           hook script run with HOME=temp (incl. `agent-*` ids), install/uninstall merge
  AgentMonitorTests.swift         session list per source, state model, merge rules
```

### Running the tests

`swift test` (swift-testing: `import Testing`; XCTest is not needed and is not available with only the Command Line Tools). The test target imports the executable target with `@testable import AgentAwake`, so no library split was needed. Tests never touch the real system: every path is in a temp directory, `pmset` and the battery are faked, the process table is faked, and `UserDefaults` uses an absolute-path suite inside the temp home, so nothing lands in `~/Library/Preferences`. The hook script itself is run with `/bin/sh` and `HOME` set to the temp home.

The characterization tests (49) were written and passed against the v1 logic, with only injection seams added, before the model refactor. They passed unchanged after it; only the fixture's construction and the accessor path (`guardian.agents` → `guardian.monitor.agents`) changed. A mutation check (grace 60 → 61, battery `<` → `<=`) made them fail as expected. Total now: 59 tests.

### How v1 maps onto sessions

- `ProcessSource`: one session per matching process (`process:<pid>`, with `pid`). `.working`, except `cursor-agent`, which is `.idle` (liveness only).
- `ClaudeHookSource`: one `.working` session per marker (`claude:<session_id>`, `lastEvent` = marker mtime).
- `CursorSource`: one `.working` session per live agent (`cursor:<agent-id>`, `lastEvent` = newest fresh file).
- `AgentMonitor.refresh` applies v1's cross-source rules. With no `claude` process it clears the markers. Markers are read only while the hooks are installed. With the hooks installed, `claude` processes become `.idle`. It derives `agents` / `claudeWorking` / `cursorWorking` exactly as v1 did (`openCounts`).
- `SleepGuard.tick()` calls `monitor.refresh(now:)` and uses `monitor.isAnyActive` (`AgentState.keepsAwake`: working, needsYou, stuck). Grace, `ownsSetting`, battery floor and the 5 s poll are unchanged.

### Deviations

- The "waiting" state is named `AgentState.needsYou(.permission | .input)`, not `waiting(needsYou)`, to match design.md's vocabulary (`needsYou`, "Needs approval" / "Waiting for input"). It also avoids clashing with v1's `HeroState.waiting`, which means "agents open, nothing running".
- **`--render-screenshot` renders a fixed demo state** (`PanelPreview`): Claude 3 open / 2 working, Cursor 5 open / 2 working, on battery at 66%, floor 10%. v1 rendered from `SleepGuard.shared`. That ran a live tick, so it could call `sudo pmset` and then `exit(0)` without giving sleep back. The demo goes through the same seams with fakes and leaves nothing behind.
- `SleepGuard` no longer starts polling in `init`; `start()` does (the live `shared` instance calls it, so app behavior is the same). This lets tests drive `tick()` by hand.
- `claudeWorking` is 0 while the hooks are not installed. v1 left it at its last value, but the panel reads it only when the hooks are installed, so nothing visible changes.
- `AgentSource` is not `@MainActor`. Sources are stateless value types, and `AgentMonitor` (which is `@MainActor`) calls them.
- `AgentMonitor` takes its three sources as concrete types rather than `[any AgentSource]`, because v1's merge rules are cross-source: Claude markers are gated on a `claude` process, and the markers are cleared when there is none. Phase 2 can add sources next to them.
- Cask (`depends_on macos`), README "macOS 13+" and release notes are left for Phase 4 as planned. `.github/workflows/release.yml` pins no macOS 13 value (runner `macos-15`), so it is unchanged.

### Left for Phase 2

- `ClaudeSessionSource`, `HookEventSource`, `CodexSource`, and the state transitions (`needsYou`, `done`, `failed`, `stuck` are modelled but not yet produced by any source).
- Event-driven refresh (FSEvents / `DispatchSource`). The monitor is refreshed only by `SleepGuard`'s 5 s poll for now.
- Linking `claude` processes to their hook sessions (via `~/.claude/sessions/<pid>.json`). Today a working Claude session shows up as both an `.idle` process session and a `.working` hook session.
- Migrating `SleepGuard` from `ObservableObject` to `@Observable` when the panel is touched.

