# Changelog

All notable changes to AgentAwake are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow [Semantic Versioning](https://semver.org/).

## [Unreleased] - 2.0.0

AgentAwake 2 puts your agents in the MacBook notch. Keeping the Mac awake with the lid closed stays the core.

### Added

- **Agents in the notch**, as an activity grid: one row per agent session, one cell per minute, brighter the more the agent did in that minute. Amber only when a session needs you (a permission prompt or a question), red when it failed or made no progress for 10 minutes. Nothing is drawn when no agent is active.
- **Peek** on hover: one row per session with a 12-minute activity strip, title, tool, state and duration.
- **Expanded** view on click: the session list, a **Last 7 days** heatmap of agent time per hour (with time spent awake with the lid closed), usage limits, and the awake status.
- **Usage limits** from local files only: Claude 5-hour and 7-day (Claude Code's cache in `~/.claude.json`) Codex 5-hour and weekly (`rate_limits` in Codex rollout files), and Cursor's monthly spend against the plan limit (`$12.14 / $80`, from the snapshot Cursor caches in its own settings database, opened read-only). Alerts at 80% and 95%. A tool that hasn't been used since its windows reset shows `no data since <date>`.
- **Live activities**: the notch opens for 3 seconds when a session needs approval or input, finishes or fails, and when a usage window crosses 80% or 95%.
- **Click a session** to bring its terminal or IDE to the front.
- **Desktop widget** (off by default): the same live view on the desktop in three sizes, Small, Medium and Large. Drawn by AgentAwake on the desktop layer under your windows (not WidgetKit, so it updates as live as the notch), draggable with an 8pt snap and remembered per display, with a right-click menu for size, Settings and Hide. It stops drawing while a window covers it. `--demo-desktop [small|medium|large]` shows it with demo data.
- **Pill** for screens without a notch: a small draggable bar at the top of the screen with the same grid. Menu-bar-only mode and a switch to turn the notch off.
- **Per-session state** for every agent: working, needs you, done, failed, no progress, idle.
- Claude Code sessions are read from `~/.claude/sessions/*.json`, so title, folder and busy/idle state are available even without hooks.
- Codex turns are read from rollout files (`task_started` → `task_complete`), so an open but idle Codex session no longer keeps the Mac awake.
- Optional **Codex hook** (`PermissionRequest` in `~/.codex/hooks.json`, off by default) so Codex sessions can show "needs you".
- **Clear activity history** in Settings.
- File-system events (FSEvents) drive the notch, so it reacts within about a second. The keep-awake decision keeps its 5-second poll.
- Unit tests (swift-testing) for detection, the session state machine, hook install and migration, the activity store, usage parsing and the sleep guard. Run with `swift test`.
- New app icon.

### Changed

- **Requires macOS 14 (Sonoma).** macOS 13 users stay on [1.1.1](https://github.com/seneralkan/agent-awake/releases/tag/v1.1.1). The Homebrew cask declares `depends_on macos: :sonoma`.
- The Claude Code hook script now appends one JSON line per event to `events/<session_id>.jsonl` instead of touching `busy/<session_id>` markers. It listens to ten events: `SessionStart`, `UserPromptSubmit`, `PreToolUse`, `PostToolUse`, `PostToolUseFailure`, `PermissionRequest`, `Notification`, `Stop`, `StopFailure` and `SessionEnd`, all `"async": true`.
- Existing 1.x hook installs are migrated automatically at launch. Your own hooks in `~/.claude/settings.json` are kept.
- A Claude Code session without hooks now follows the busy/idle status in its session file instead of counting as working for as long as the process runs. Claude Code versions without that file keep the 1.x rule.
- Amber now means only "needs you" (and your own selections in the panel). Working is shown in white.
- Source tree split into `Core/`, `Model/`, `Sources/`, `Usage/` and `UI/`.

### Removed

- macOS 13 (Ventura) support.
- The `busy/` marker folder from 1.x. It is deleted when the hooks are installed or migrated.

### Privacy

- AgentAwake 2.0 contains no networking code: no usage endpoints, no telemetry, no analytics, no update checks. Usage limits come from files Claude Code, Codex and Cursor already write on your Mac.
- The hook script records the time, event name, working folder, and where relevant the tool name, notification type, error type or end reason. Never the prompt, tool input or output, notification text or Claude's replies. Event files are deleted when the session ends, or after 24 hours.
- `activity.json` stores agent-minutes per hour for the last 7 days: dates and numbers only, no session names, folders, tools or prompts. It never leaves the Mac and can be cleared from Settings.
- `~/.claude.json` is only read, and only its `cachedUsageUtilization` key is used. The Keychain is never accessed.

## [1.1.1] - 2026-12-04

### Fixed

- Cursor runs the hooks in `~/.claude/settings.json` too, with `agent-…` session ids. Those are now ignored, so Cursor sessions no longer inflate the Claude Code count or keep Claude marked as busy.

## [1.1.0] - 2026-12-03

### Added

- Cursor agent detection, from live session files under `~/.cursor/projects` and from `cursor-agent` workers while a turn is active.

### Changed

- Quieter panel design.

## [1.0.3] - 2026-11-27

### Fixed

- Detect Claude Code native installs, whose process name is the version number (`~/.local/share/claude/versions/<version>`).

## [1.0.2] - 2026-11-23

### Fixed

- The panel window now always matches its content size. It used to leave an empty frame after the setup card disappeared.

### Changed

- Local builds take their version from the git tag.

## [1.0.1] - 2026-11-23

### Changed

- Releases are automated: `scripts/ship.sh` tags a version, and the release workflow builds the app, publishes the GitHub release and bumps the Homebrew cask.
- The Homebrew cask is synced with the tap (livecheck, caveats), and the README documents `brew trust`.

## [1.0.0] - 2026-11-23

Initial release: a menu bar app that keeps the Mac awake, even with the lid closed, while an AI coding agent works, and gives sleep back when it's done. Battery floor, crash-safe ownership of the `disablesleep` setting, optional Claude Code hooks, 6 languages.

[Unreleased]: https://github.com/seneralkan/agent-awake/compare/v1.1.1...HEAD
[1.1.1]: https://github.com/seneralkan/agent-awake/compare/v1.1.0...v1.1.1
[1.1.0]: https://github.com/seneralkan/agent-awake/compare/v1.0.3...v1.1.0
[1.0.3]: https://github.com/seneralkan/agent-awake/compare/v1.0.2...v1.0.3
[1.0.2]: https://github.com/seneralkan/agent-awake/compare/v1.0.1...v1.0.2
[1.0.1]: https://github.com/seneralkan/agent-awake/compare/v1.0.0...v1.0.1
[1.0.0]: https://github.com/seneralkan/agent-awake/releases/tag/v1.0.0
