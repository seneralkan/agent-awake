# Phase 2: Notch MVP

Back to [overview](./README.md). Visual spec: [design.md](./design.md).

## Goal

Agents show up in the notch with the right state, fast, as an activity grid: one row per session, one cell per minute, brighter the more the agent did, amber only while it needs you. Ship `NotchController` with collapsed / peek / open states, session rows with activity strips, the 7-day activity heatmap, a pill fallback for screens without a notch, and the richer hook events and activity buckets that feed it all.

## Scope

**In**
- Notch window and the three states (`UI/Notch/`: `NotchController`, `NotchShape`, `NotchViews`, `ActivityGrid`).
- `Core/ActivityTimeline`: per-session minute buckets in memory and the 7-day hour store on disk, fed by `AgentMonitor`.
- Session rows with 12-minute strips; the `Last 7 days` heatmap in Expanded.
- The needs-you live activity (the one event moment in this phase).
- Pill fallback on screens without a notch; menu-bar-only option.
- Richer hook events (`Notification`, `PostToolUse`, `SessionStart`, plus `Stop`) and hook install migration.
- `ClaudeSessionSource`, `HookEventSource`, `CodexSource` (process + rollout file), Cursor activity ticks from `CursorSource`.
- Event-driven updates via `DispatchSource`/FSEvents.

**Out**
- Usage cards, usage ring, usage live activities and threshold alerts (Phase 3).
- Click-to-focus, `done`/`failed` live activities, sound options (Phase 4).
- Approve/deny (Phase 5).

## Tasks

### Hook events (`HookBridge`)

- [x] Change the hook script from writing a `busy/<session_id>` marker to appending one JSON line per event to `events/<session>.jsonl`, with `event`, `ts` (epoch seconds, from `date +%s`), `cwd`, `tool_name`, `notification message`.
- [x] Keep the script POSIX sh + `sed` (no dependencies); do not use `jq`.
- [x] Add hooks:
  - [x] `Notification` → "waiting for you" (permission/input) state,
  - [x] `PostToolUse` → last tool, an activity tick, and an error counter (detect being stuck on the same step),
  - [x] `Stop` → done,
  - [x] `SessionStart` → session title and folder.
- [x] Keep `UserPromptSubmit` and `PreToolUse` (both are working + activity ticks).
- [x] `HookBridge.install()` extends the hook set while preserving existing entries in `~/.claude/settings.json`; migrate old AgentAwake entries.
- [x] Trim `events/*.jsonl`: delete a session's file when the session leaves the list, and any file untouched for 24 h.

### Sources and state

- [x] `ClaudeSessionSource`: reads `~/.claude/sessions/*.json` (`status: busy|idle`, `cwd`, `name`, `entrypoint`, `kind`, `updatedAt`) as a best-effort source, with hook events as fallback (per Phase 0 results). A change of `updatedAt` is an activity tick.
- [x] `HookEventSource`: reads `events/<session>.jsonl` from the last offset.
- [x] `CodexSource`: process + rollout file. Each line appended to the session's `rollout-*.jsonl` is an activity tick. Needs you only if Phase 0 finds an approval record in the rollout; otherwise Codex never goes amber.
- [x] `CursorSource`: turn each observed mtime change of `agent-transcripts/agent-*/agent-*.jsonl` and `sdk-agent-store/*/agents/agent-*/store.db-wal` into an activity tick (FSEvents, not a poll); working state keeps the v1 90 s freshness rule.
- [ ] Optional, only if cheap: `ProcessSource` samples the CPU time of gemini/aider/opencode process trees once a minute (`proc_pid_rusage`) and reports it as an activity level (≥ 0.5 s, ≥ 3 s, ≥ 10 s → `cell2`–`cell4`). Without it those rows show `cell1` while the process works.
- [x] Drive the state machine in `AgentMonitor`: `working → waiting(needsYou) → done → idle`, plus `failed` / `stuck` (`stuck` = working with no tick for 10 minutes, or repeated `PostToolUse` errors on one step).
- [x] `AgentMonitor` emits `ActivityEvent(sessionID, at: Date, kind: .tick | .state(AgentState))` for every source signal, stamped with the signal's own time (hook `ts`, file mtime, else arrival).
- [x] Watch the hook event folder, `~/.claude/sessions`, the Cursor project folders and the active Codex rollout with `DispatchSource`/FSEvents so the notch reacts in ~100 ms. The 5 s poll stays for `SleepGuard`'s power decision.

### Activity buckets (`ActivityTimeline`)

Spec: [design.md](design.md) §6 "What feeds the cells".

- [x] `Core/ActivityTimeline`, fed only by `AgentMonitor`'s `ActivityEvent`s.
- [x] Wall-clock minute buckets aligned to :00. Per session a ring of 12 `{ticks: UInt8, working: Bool, needsYou: Bool}`; ticks de-duplicated to one per 2-second slot (cap 30 per minute). In memory only; dropped when the session leaves the list.
- [x] Map a bucket to a cell step: `cell0` not working; `cell1` working with 0 ticks; `cell2` 1–4; `cell3` 5–14; `cell4` 15+; amber for needs-you minutes while the session still needs you (they fall back to their ink step when it stops); `danger` for the newest cell of a failed or stuck session.
- [x] Week store: per day 24 `UInt16` agent-minutes (one working minute of one session = 1; waiting minutes don't count) plus lid-closed awake minutes. Keep today + 6 days, drop older days at day change.
- [x] Persist only the week store, to `~/Library/Application Support/AgentAwake/activity.json`, at most once a minute and on quit. Counts only: no session names, folders, tool names, prompts or paths. No network.
- [x] Lid-closed minutes: count minutes where `SleepGuard` holds sleep off and `AppleClamshellState` (`IOPMrootDomain`) is closed. If it can't be read, report "unknown" and the UI hides the line.
- [x] Keep collecting while the lid is closed or the display sleeps; only drawing stops.
- [x] Unit tests: minute alignment, 2 s de-duplication, late events landing in their own minute, amber clearing on resolution, day rollover and pruning, the file holding no strings other than date keys.

### Notch window (`NotchController`)

- [x] `NSPanel`, borderless, one level above `.statusBar`, with `canJoinAllSpaces + fullScreenAuxiliary + stationary`.
- [x] Notch geometry from `NSScreen.auxiliaryTopLeftArea` / `auxiliaryTopRightArea` and `safeAreaInsets.top` (macOS 12+ APIs; v2 requires macOS 14, see [Decisions](./README.md#decisions)). Nothing hard-coded.
- [x] Window sized once to the largest state (Expanded); capture mouse events only inside the visible shape (`NotchShape`); the rest passes clicks through.

### Three states (`NotchViews`)

- [x] **Collapsed** ([design.md](design.md) §5): black shape with wings of 68pt each while anything is shown (cap 76). Left (leading) wing: the grid, up to 3 session rows × 6 minute columns, cell 6, gap 2, radius 1.5, newest column 8pt from the notch, rows vertically centered. Row order: needs you, failed/stuck, working (earliest start), done; re-sort only on state-rank changes. 4+ sessions: top 3 rows, 4 columns, `+N` at the outer end (amber if a hidden session needs you). Right wing reserved for the usage ring (Phase 3). With no active sessions, draw nothing and show no window.
- [x] **Peek (hover):** 440 wide, opens downward on the single ease-out curve from [design.md](design.md) §7, no spring or overshoot. Shared `SessionRow`: 12-cell strip (94) · title · tool (mono) · state word · duration. Up to 4 rows, then `+N more`.
- [x] **Open (click):** 440 wide. Session rows (up to 6, then scroll), the `Last 7 days` card (7 days × 24 hours, cell 10, gap 4, today's row ending at the current hour, total agent time, lid-closed line, `0m`–`90m+` legend, hover readout in the footer), and the awake row with the awake cell (e.g. "Awake · 2 agents working · battery floor 20%"). Settings link to the existing panel (`PanelView`). Usage cards are added in Phase 3.
- [x] **Needs-you live activity:** on `Notification`, grow to one row for 3 s: the session's strip in the 94pt leading slot, title, `Needs approval · Bash` in amber, tool. Queued and merged as in [design.md](design.md) §7; not shown while peek or open is showing.

### Cells (`ActivityGrid`)

- [x] One `NSViewRepresentable` (`ActivityGridLayer`) of plain `CALayer` cells, used by the collapsed grid, rows, live activity, pill and week card. No per-tool color; the tool name shows as mono text in rows. No glow, gradient, neon or green. Visual spec: [design.md](design.md) §3 (cell ramp) and §6.
- [x] Colors: `cell0` = `track` (`#EEF0F5` at 12%), `cell1` `#434A5A`, `cell2` `muted` `#7A8296`, `cell3` `#B3B9C6`, `cell4` `text` `#EEF0F5`; `accent` for needs you; `danger` for failed/stuck. Add `notch`, `track` and the cell ramp to `Theme`.
- [x] Motion, all on the one curve, color only, cells never move: an event steps the newest cell up (160 ms); at each minute every cell takes the next newer bucket's color (240 ms crossfade); state changes of the newest cell (240 ms). Rows joining or leaving re-center with a 4pt transform (240 ms); a done row dims to 40%, holds 3 s, fades out.
- [x] No loops of any kind: no sweep, no hop, no pulse.
- [ ] One wall-clock-aligned minute timer (tolerance 1 s) per app, not per grid; coalesce layer updates to one commit per 250 ms.
- [x] Reduce Motion on → color changes are instant, rows re-center in one step, shape changes crossfade (160 ms).
- [ ] Stop drawing (no animations, minute timer suspended) when the lid is closed, the display sleeps, the screen is locked or the window is occluded; redraw current values without animation on wake.
- [x] VoiceOver: one summary for the collapsed shape, one element per strip (`Activity, last 12 minutes, busy`), one per week day ([design.md](design.md) §12).

### Screens without a notch and settings

- [x] External monitors and older Macs: offer either a draggable pill at the top center of the screen (28 tall, the same 3 × 6 grid, divider, ring), or menu bar only (v1 behavior). Chosen in settings.
- [x] Setting to turn the notch off (mitigation for clashes with full screen or other notch apps).
- [x] `Clear activity history` in settings deletes `activity.json` and resets the week card.
- [x] Menu bar (`StatusController` + `PanelView`) always keeps working.
- [x] Add new strings to `Localization` (`L10nKey`): settings, state words, `Last 7 days`, `Today`, `agent time`, `Awake with the lid closed`, `No agent time yet`, `Clear activity history`. Full translation pass is in Phase 4.

## Acceptance criteria

- Claude and Cursor sessions appear in the notch with the correct state within 1 s, each as a row in the grid.
- A Claude tool call or a Cursor transcript write brightens that session's newest cell within 1 s; a working session with no events shows `cell1`, not an empty cell.
- When a session needs you, its row moves to the top and its newest cell turns amber within 1 s; each further minute of waiting adds an amber cell; after you answer, no amber cell remains for that session.
- With 4 or more sessions, the collapsed notch shows 3 rows, 4 columns and `+N`; the wings never exceed 76pt per side (68 by design).
- Nothing is drawn in the notch when no agents are active.
- The `Last 7 days` card survives an app restart; `activity.json` contains only dates and integers; `Clear activity history` empties it.
- Existing hook entries in `~/.claude/settings.json` survive install; old AgentAwake entries are migrated.
- No looping animation exists anywhere in the notch. With Reduce Motion on, cell changes are instant.
- CPU 0% idle, < 1% average over 60 s while 3 sessions work (Instruments). No drawing and no animation while the lid is closed, while buckets keep counting.
- On a screen without a notch, the pill or menu-bar-only mode works per setting.

## Risks / open questions

- `~/.claude/sessions/*.json` is undocumented and may change; every source must be able to drop to "unknown" independently (version-specific adapters).
- Event signals differ in kind (hook calls, file writes, rollout lines), so the same step can mean slightly different amounts of work per tool. The 2 s de-duplication evens this out; tune the step thresholds after a week of real use.
- Codex approval requests may not be visible in the rollout; then Codex can't show needs you.
- Clamshell state via `IOPMrootDomain` needs checking on macOS 13–15; the lid-closed line is optional.
- Notch window may clash with full-screen apps or other notch apps; tested in Phase 0, plus the off switch.
- Animation CPU/battery cost would be ironic for a keep-awake product; the grid has no loops, so cost scales with events, not frames.
- Decided: v2 requires macOS 14 ([Decisions](./README.md#decisions) §5). New Phase 2 types use `@Observable`; migrate `SleepGuard` from `ObservableObject` when the panel is touched.

## Depends on

[Phase 1](./phase-1-model-refactor.md) (`AgentSession`, `AgentSource`, `AgentMonitor`); [Phase 0](./phase-0-spike.md) findings on notch geometry, `~/.claude/sessions`, and Codex approval records.

## Implementation notes (data layer)

Done on branch `v2` (not committed): everything under "Hook events", "Sources and state" (except the optional CPU sampling) and "Activity buckets". The notch UI (`NotchController`, views, `ActivityGridLayer`, settings rows) is not built yet; it builds on the API below. `swift build` (also clean in Swift 6 language mode), `swift test` (118 tests) and `ARCHS=arm64 scripts/build.sh` pass.

### Files

```
Model/AgentSession.swift        + lastTool, stateSince, turnStartedAt, displayTitle, rank
Model/ActivityEvent.swift       ActivityEvent(sessionID, at, kind: .tick | .state(AgentState))
Sources/HookBridge.swift        v2 hook script, Claude install/migrate/uninstall, opt-in Codex hook, HookEvent, HookSettingsFile
Sources/EventLogReader.swift    incremental .jsonl reader (complete lines only, offset per file, re-reads replaced files)
Sources/ClaudeHookSource.swift  HookSessionState (the state machine) + ClaudeHookSource (events/<id>.jsonl)
Sources/ClaudeSessionSource.swift  ~/.claude/sessions/*.json, keyed by sessionId, kill(pid, 0)
Sources/CodexSource.swift       codex processes ↔ newest rollouts, rollout lines as ticks, Codex PermissionRequest hook
Sources/CursorSource.swift      + CursorBridge.swift: both transcript layouts, mtime ticks, project folder
Core/AgentMonitor.swift         merge rules, notchSessions, timeline feeding, FSEvents watching
Core/ActivityTimeline.swift     strips, cells, week store, activity.json
Core/FileWatch.swift            FSEvents (file-level, recursive), main-queue callback
UI/NotchPreview.swift           deterministic demo scene
```

### API for the notch UI

Everything is `@MainActor` and `@Observable` (macOS 14 Observation): read the properties inside a SwiftUI `body` (or `withObservationTracking`) and the view updates. The live objects hang off `SleepGuard.shared`: `SleepGuard.shared.monitor` (an `AgentMonitor`) and `SleepGuard.shared.monitor.timeline` (an `ActivityTimeline`). `SleepGuard.start()` (called by `shared`) starts file watching; nothing else needs to be started for sessions.

`AgentMonitor`
- `sessions: [AgentSession]`: every session, source order. `notchSessions`: no idle ones, in notch row order (needs you, failed/stuck, working by earliest turn start, done); use this for the collapsed grid, peek and expanded rows. `needsYou`: the needs-you subset (top rows, `+N` amber rule, hero).
- `isAnyActive`, `hooksInstalled`, `codexHookInstalled`, and the v1 counters `agents`, `claudeWorking`, `cursorWorking` (the panel keeps working unchanged).
- `installHooks() -> String?` (also migrates v1), `setCodexHook(_ on: Bool) -> String?` for the opt-in "Codex needs you" switch (Codex asks the user to trust the hook once in `/hooks`).
- `refresh(now:)` (5 s poll, from `SleepGuard`) and `refreshFiles(now:)` (FSEvents, ~0.3 s latency) are called for you.

`AgentSession` (per row)
- `id` (`claude:<sessionId>`, `codex:<uuid>`, `cursor:<id>`, `process:<pid>`), `tool` (mono label: `claude`, `codex`, `cursor`, `gemini`, …), `displayTitle` (name → last folder of `cwd` → tool), `cwd`, `pid`.
- `state: AgentState` (`working`, `needsYou(.permission | .input)`, `done`, `idle`, `failed`, `stuck`) and `stateSince`: when it entered that state. Durations (design.md §8): working → `now - (turnStartedAt ?? stateSince)`; needs you → `now - stateSince` (how long it waited); done → `stateSince - turnStartedAt`; failed → `stateSince`; stuck → time since `lastEvent`.
- `lastTool` (`Bash`, `Edit`, Codex `shell`…): "Needs approval · Bash" and the tool column.
- `done` stays `done` for 10 minutes (then `idle`); the 3 s dim-and-fade in the collapsed notch is the UI's job, using `stateSince`. A failed session stays failed until its next event or until it ends.
- Live activities: detect transitions by diffing `notchSessions` between updates (`id` + `state`), e.g. a session newly in `needsYou` → the needs-you live activity.

`ActivityTimeline` (`monitor.timeline`)
- `cells(for: session, now:) -> [Cell]`: 12 cells, oldest first, newest = current minute. `Cell` is `.ink(0...4)` (`cell0`…`cell4`), `.needsYou` (amber) or `.danger` (red). The amber and red rules of design.md §6 are already applied. For the collapsed grid take `.suffix(6)` (or `.suffix(4)` with overflow).
- `buckets(for: id, now:) -> [Bucket]` if raw data is needed (`ticks` 0–30, `working`, `needsYou`, `step`).
- `week(now:) -> [WeekDay]`: 7 days, oldest first, today last; `WeekDay.date`, `day.hours[0..<24]` (agent-minutes), `day.lidClosed`, `day.total`. `ActivityTimeline.weekStep(minutes:)` maps an hour to 0–4 (0, 1–15, 16–45, 46–90, 91+). `weekTotal(now:)` ("38h 20m agent time"), `weekLidClosed(now:)`, and `lidClosedKnown` (hide the lid-closed line while false).
- `clear()` for `Clear activity history` (deletes `activity.json`).
- The UI owns the minute timer: re-read `cells` on each wall-clock minute (and on observation changes). The timeline changes only on events and refreshes; it has no timer of its own.

Demo / preview data: `NotchPreview.make(now: NotchPreview.referenceDate, calendar:)` returns a `Scene` with `monitor`, `timeline`, `usage` and `now`. It holds seven sessions (claude needs approval · Bash, claude working, codex working, cursor working, claude failed, gemini process working, claude just done), filled 12-minute strips, a 7-day heatmap with a lid-closed night, and Claude/Codex usage (Codex 7d at 84%). It reads and writes nothing; render notch screenshots from it, passing `scene.now` wherever a view takes `now`. `--render-screenshot` still renders the v1 panel from `PanelPreview`.

### Hook script and files

- The script (`~/Library/Application Support/AgentAwake/claude-hook.sh`, same name as v1) reads the event name from stdin and appends `{"ts":…,"event":"…","cwd":"…","tool":"…","type":"…","error":"…","reason":"…"}` to `events/<session_id>.jsonl`. `tool` only on tool and permission events, `type` (`notification_type`) only on `Notification`, `error` only on `StopFailure`, `reason` only on `SessionEnd`. Never the prompt, `tool_input`, tool output, notification message or `last_assistant_message` (tested by feeding them in). Values are taken from the first `"key":"value"` pair and cut at a quote or backslash, so a line is always valid JSON.
- Ids: no `/`, no leading `.`, Cursor's `agent-…` ignored. Files are trimmed to the newest 500 lines past 256 KB by the script; the app deletes a session's file on `SessionEnd`, when the session leaves (no `claude` process; or every `claude` process has a sessions file and this id has none), and after 24 h untouched.
- Install: all ten events (`SessionStart`, `UserPromptSubmit`, `PreToolUse`, `PostToolUse`, `PostToolUseFailure`, `PermissionRequest`, `Notification`, `Stop`, `StopFailure`, `SessionEnd`) with `"async": true`, matcher `*` on tool events. Our handlers are recognized by the script name; install removes every old AgentAwake handler (v1 `busy`/`idle`) and adds the current set, leaving the user's handlers, even in the same entry. Writes only when something changes, after copying the file to `settings.json.agentawake-backup`. The app calls `HookBridge.live.upgradeIfNeeded()` at launch, which migrates v1 installs only (it does nothing if the hooks were never installed). Uninstall removes only our handlers, the event files, and the script (kept while the Codex hook still uses it).
- Codex hook (opt-in, off by default): `PermissionRequest` in `~/.codex/hooks.json` (same JSON shape as Claude's, per the Codex hooks docs), command `'<script>' codex`, writing `events/codex/<session_id>.jsonl` with `transcript` (the rollout path) so it can be matched by rollout file name when the hook's session id differs from the rollout UUID.

### State and merge rules

- Claude: one `claude:<sessionId>` session per id from `~/.claude/sessions/*.json` (live pid via `kill(pid, 0)`, `*.key` files never read) and/or hook events. The sessions file gives title, folder and pid; hooks give the state. The file wins only when it is more than 2 s newer than the last hook event and disagrees about whether a turn runs (an Esc-interrupted turn fires no `Stop`, so `busy → idle` ends it). A `claude` process whose pid has a sessions file is merged into that session (fixes the Phase 1 double entry). Remaining `claude` processes (older versions) keep the v1 rule.
- State machine (`HookSessionState`): `UserPromptSubmit`/`PreToolUse`/`PostToolUse` → working; `PermissionRequest` → needs you (permission) immediately; `Notification` `permission_prompt` → permission, `elicitation_dialog`/`elicitation_url_dialog`/`agent_needs_input` → input; any later event clears needs you; `Stop` → done; `StopFailure` → failed; 3 `PostToolUseFailure` in a row → stuck until a success; working with no event for 10 min → stuck; anything that keeps the Mac awake but silent for 3 h → idle (v1's stale rule).
- Ticks: Claude `UserPromptSubmit`, `PreToolUse`, `PostToolUse`, `PostToolUseFailure` (hook `ts`); every Codex rollout line (line `timestamp`); every Cursor mtime increase (the new mtime).
- Codex: N running `codex` processes are matched to the N newest rollouts written in the last 24 h (today's and yesterday's folders); unmatched processes stay process sessions (working, v1). State from `task_started` → working, `task_complete` → done, `turn_aborted` → idle; without turn markers (old CLIs) working while open. Stuck after 10 min of silence while working. Needs you while the newest Codex `PermissionRequest` is newer than the rollout's last line.
- Cursor: both transcript layouts (`agent-<uuid>/agent-<uuid>.jsonl` and `<uuid>/<uuid>.jsonl`; `subagents/` ignored), store agents unchanged, v1 90 s freshness. `cwd` is resolved best effort from the project folder name (`Users-me-my-app` → `/Users/me/my.app`). Tool label stays `cursor` for Grok Build.

### Deviations

- `HookEventSource` is `ClaudeHookSource` (it replaced the marker source, same place). The `busy/` markers are gone; their v1 behavior (working while a turn runs, `agent-` filter, 3 h stale, cleared with no `claude` process) is kept on top of the event files and pinned by the same characterization tests, rewritten to write events instead of markers.
- `~/.claude/sessions` is not a tick source (spike: `updatedAt` only moves on status or name changes), contrary to the original task text.
- Codex needs-you comes from the opt-in Codex hook, not the rollout (spike §4). The hook's file format follows the Codex docs but was not run against a real Codex (not installed here). The UI still needs a switch for `setCodexHook`.
- Codex "active rollout" watching is done by watching `~/.codex/sessions` recursively, not one file.
- `claudeWorking` now counts Claude sessions that keep the Mac awake (hooks or sessions file), not hook markers.
- A Claude session whose sessions file shows `busy` keeps the Mac awake even without hooks, and one showing `idle` doesn't; v1 kept the Mac awake for every `claude` process without hooks. Processes without a sessions file keep the v1 rule.
- `done` turns `idle` after 10 minutes (not specified in design.md).
- `activity.json` also stores `countedThrough` (an integer minute index) so minutes re-read from hook files after a restart are not counted twice. It still holds only date keys and integers.
- Lid-closed minutes need `SleepGuard` to own the setting (`sleepDisabled && ownsSetting`), so a manual `pmset disablesleep 1` isn't counted. `PowerSystem` gained `lidClosed()`.
- The optional CPU sampling for gemini/aider/opencode is not built; their rows show `cell1` while working.

### Open (data side)

- Cursor transcripts and store agents use different ids for the same run, so one Cursor run can show as two rows (v1 counted them the same way).
- Live checks not done (they would touch the real hooks and `pmset`): FSEvents latency on a real session, the migration on a real v1 `settings.json`, the Codex hook against a real Codex.

## Implementation notes (UI)

Done on branch `v2` (not committed). The notch, pill, cells, settings rows and the reworked menu bar panel are built on the data-layer API above. `swift build` has no warnings, `swift test` passes 150 tests (32 new in `Tests/AgentAwakeTests/NotchTests.swift`), and `ARCHS=arm64 scripts/build.sh` builds.

### Files

```
UI/Theme.swift                 Theme tokens (moved out of PanelView) + notch/track/cell ramp, Motion (one curve, durations), Typo (SF Pro / SF Mono, Arabic +1pt, no mono on Arabic words)
UI/Notch/NotchGeometry.swift   ScreenInfo, NotchLayout (all sizes, deterministic heights), NotchGeometry (from auxiliaryTopLeft/RightArea + safeAreaInsets), PillGeometry
UI/Notch/NotchLogic.swift      pure logic: row lists and overflow, durations, usage countdowns, awake line, LiveActivity + queue, transition diffing, VoiceOver text, HostAppResolver
UI/Notch/NotchModel.swift      NotchSettings (show in notch, screens without a notch, pill offsets), NotchModel (what every view reads), NotchSurface (per-window mode/hover)
UI/Notch/NotchShape.swift      animatable shape: concave 6pt top flares, bottom radius
UI/Notch/ActivityGrid.swift    one NSViewRepresentable of plain CALayer cells (collapsed grid, rows, live activity, pill, week card)
UI/Notch/NotchViews.swift      collapsed band, usage ring, session rows, peek, expanded (rows, Last 7 days, usage, awake row), live activity, pill
UI/Notch/NotchController.swift windows per screen, click-through, hover/click/Esc, minute timer, pausing, live-activity queue, click to focus
UI/Notch/NotchSnapshot.swift   off-screen renders for --render-screenshot
```

### How it works

- One `NotchPanel` (non-activating `NSPanel`, level `statusBar + 1`, `canJoinAllSpaces + fullScreenAuxiliary + stationary`) per screen with a notch, sized once to the largest Expanded height for that screen (452 × 732 here, integer origin). Only the SwiftUI content animates (`NotchShape` width/height/radius on `cubic-bezier(0.22,1,0.36,1)`, 160/240/360 ms). Screens are re-read on `didChangeScreenParametersNotification`.
- Click-through: `ignoresMouseEvents` is true except while the pointer is over the visible shape (hit-tested from the same layout math that sizes the shape; global + local `mouseMoved` monitors). Hover 120 ms → peek, leave 240 ms → collapse, click → expanded (window becomes key), click outside or Esc → collapsed. ↑/↓/Return move between rows and focus in Expanded.
- Nothing is drawn and the window is ordered out when no session is shown and no live activity runs.
- Cells: `GridLayerView` diffs rows by session id. Each minute the newest-first colors crossfade (240 ms); event changes step in 160 ms; rows joining/leaving fade and re-center (240 ms); done rows dim to 40% and leave after 3 s. Reduce Motion: color changes and re-centering are instant.
- One minute timer for the app (`NotchController.scheduleMinute`, aligned to :00, tolerance 1 s), running only while something is shown. It and all animations stop on `screensDidSleep` and `com.apple.screenIsLocked`; when the lid closes the built-in screen goes away and its window with it; on wake the current values are drawn without animation. Idle CPU measured at 0.0% with the demo running.
- Pill (screens without a notch, `Pill` mode): 28 tall under the menu bar, centered, draggable down to where Expanded under it would leave the screen, offset remembered per display, double-click resets. Peek/expanded open below it.
- Settings: `Show agents in the notch` (`notch.show`), `Screens without a notch: Pill / Menu bar only` (`notch.withoutNotch`), `Clear activity history` (`timeline.clear()`), `Codex approvals` (`setCodexHook`), `Usage tracking` (per provider). `SleepGuard` moved to `@Observable`; the panel uses `@Bindable`.
- VoiceOver: the collapsed shape is one element ("2 agents. billing-migration, codex, needs approval, waiting 2 minutes. api-gateway, claude, working, busy. Claude 5 hour usage 62 percent"), one element per strip and per week day; needs-you and 95% live activities are announced.
- `--demo-notch [collapsed|peek|expanded|needs-you]` runs the live controller on `NotchPreview` data with no `SleepGuard`, `pmset`, hooks or usage files.

### Deviations

- Layer updates are not coalesced into 250 ms commits; FSEvents already coalesces (~0.3 s) and each update is one `CATransaction`. (Task left unticked.)
- Window occlusion is not observed; drawing pauses on display sleep, lock and lid close only. (Task left unticked.)
- Reduce Motion: shape changes use a 160 ms linear animation, not a crossfade.
- The Expanded list also shows idle sessions below the active ones (so a session can still be focused after it finishes); the collapsed grid and peek show only `notchSessions`.
- The awake cell is amber while a session needs you.
- In pill mode a live activity opens the panel under the pill instead of growing the pill.

### Manual checks still needed on a real notch

Hover/click-through over other apps, key focus and Esc, full-screen apps (live activities are suppressed while a full-screen window is frontmost), Spaces switching, external displays and pill dragging, lid close/open, macOS 14, and CPU over 60 s with 3 working sessions. `screencapture` failed in this environment, so the screenshots come from the off-screen renderer.
