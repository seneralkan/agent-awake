# Phase 3: Usage

Back to [overview](./README.md).

## Goal

Show how much of each provider's limit is left: Codex first (local, no network), then Claude, then Cursor (opt-in). Add usage cards to the open notch, the most critical usage ring to the collapsed notch, and threshold alerts. The network rules are fixed in [Decisions](./README.md#decisions) §3: no connections by default, opt-in per provider, each provider talks only to its own host, no telemetry, no update checks.

## Scope

**In**
- `Model/UsageSnapshot.swift`, `UsageProvider` protocol, `Core/UsageService`.
- Providers in order: `CodexUsage`, `ClaudeUsage`, `CursorUsage`.
- `Usage tracking` settings with one opt-in switch per provider.
- Usage cards, usage ring, threshold alerts, reset countdown.
- README network wording update.

**Out**
- API-key based usage (Anthropic/OpenAI console Admin API): out of v2, only if requested.
- Telemetry, analytics, crash reporting, in-app update checks: never.
- Live activities for `done`/`failed` (Phase 4).

## Tasks

### Model and service

- [x] `Model/UsageSnapshot.swift`: `provider, windows[(label, usedPct, resetsAt)], plan, fetchedAt`.
- [x] `Usage/UsageProvider` protocol.
- [x] `Core/UsageService` (`@Observable`): schedules and caches providers. Only enabled providers are scheduled.
- [x] If an endpoint or format changes, the provider silently drops to "unknown" and the UI shows "—". No crash, no prompt to the user.

### Network rules (Claude path (b) and Cursor)

- [ ] Every provider is off on a fresh install and after an upgrade from v1. Codex has no network code at all.
- [ ] One `URLSession` per network provider, `URLSessionConfiguration.ephemeral` (no cookie store, no disk cache), HTTPS only.
- [ ] Host allowlist per provider: Claude → `api.anthropic.com`, Cursor → the cursor.com host recorded when the provider is built. Any request or redirect to another host is refused (`urlSession(_:task:willPerformHTTPRedirection:…)` returns `nil` off-host).
- [ ] Generic `User-Agent: AgentAwake/<version>`; no device, user or install identifier is sent beyond the provider's own token.
- [ ] Pause scheduled requests while the displays sleep or the lid is closed; refresh once on wake.
- [x] No other network code in the app: no update check, no telemetry, no crash reporter.

### Codex (local, no network)

- [x] `CodexUsage`: read the latest `rate_limits` from `~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl` (`token_count` events): `primary` (300 min) and `secondary` (10080 min) with `used_percent` and `resets_at`, plus `plan_type`.
- [x] Refresh on file change.

### Claude

- [x] `ClaudeUsage`, using the source chosen in Phase 0:
  - [x] (a) passive capture from Claude Code statusline/hook JSON. If Phase 0 found it viable, this is the only Claude source in v2.0: no network, no Keychain access.
  - [ ] (b) only if (a) is not viable: `api.anthropic.com/api/oauth/usage` (5 h / 7 d percentage and `resets_at`) with the OAuth token from the Keychain item `Claude Code-credentials`. **Undocumented; opt-in only.**
- [ ] Refresh every 5 min while enabled, plus after every `Stop` hook event.

### Cursor (opt-in, last)

- [ ] `CursorUsage`: session token from `~/Library/Application Support/Cursor/User/globalStorage/state.vscdb` + cursor.com usage endpoint. Undocumented and fragile; opt-in.
- [ ] Refresh every 15 min while enabled.
- [ ] Shows the Cursor billing period.
- [ ] Ships in 2.0 only if the endpoint stays stable through this phase; otherwise hide the switch and move it to a 2.x release without blocking 2.0.

### Token handling (Claude (b) and Cursor)

- [ ] Tokens are held only in memory and re-read from the Keychain/db on every request.
- [ ] Never written to logs, UserDefaults, or files.

### Settings and UI

- [x] `Usage tracking` row in Settings opens the per-provider list. Each switch states what it reads and which host it asks (strings in [design.md](./design.md) §8): `Claude usage · reads your Claude Code sign-in, asks api.anthropic.com` (or `reads Claude Code's status, no network` if passive), `Codex usage · reads local session files, no network`, `Cursor usage · reads your Cursor sign-in, asks cursor.com`.
- [x] Collapsed notch: most critical usage ring on the right (e.g. Claude 5 h 62%).
- [x] Open notch: usage cards, one per window, with percentage, time to reset, and a thin bar.
- [x] Threshold alert: at 80% and 95% the notch briefly opens on its own as a live activity, with an optional sound. The usage bar takes the 94pt strip slot ([design.md](./design.md) live activity). Show a reset countdown.
- [x] New strings via `Localization` (`L10nKey`).

### Docs

- [ ] Update the README "no network access" claim to: "No network by default. If you turn on usage tracking for a provider, AgentAwake talks only to that provider. No telemetry, no update checks."

## Acceptance criteria

- With every usage switch off, the app makes zero network connections during a full working session (checked with `nettop -p <pid>` or `lsof -i -a -p <pid>`, and in a firewall like Little Snitch or LuLu).
- With one provider on, the only connections go to that provider's allowlisted host; a redirect to another host is refused (unit test with a stub server).
- Codex usage (5 h / weekly) shows with zero network access.
- Claude usage (5 h / 7 d) shows via the source chosen in Phase 0; the network path exists only if (a) was not viable, and only when opted in.
- Cursor usage shows only when opted in, or is deferred to 2.x per the rule above.
- A broken or changed endpoint shows "—" without crashing or bothering the user.
- No token appears in logs, UserDefaults, or files.
- Threshold alerts fire at 80% and 95%.

## Risks / open questions

- Undocumented files/endpoints change: each provider is independent and drops to "unknown".
- Token access can scare users: opt-in, explicit disclosure of what is read and which host is asked, open source.
- Still open: Cursor in 2.0 or 2.x (depends on endpoint stability).

## Depends on

[Phase 2](./phase-2-notch-mvp.md) (notch UI, `Stop` hook events); [Phase 0](./phase-0-spike.md) (Claude usage source decision).

## Implementation notes (data layer)

Done on branch `v2` (not committed). v2.0 has **no network code at all**: both providers read local files, so the Network rules and Token handling sections have nothing to implement (no `URLSession`, no Keychain, no OAuth endpoint). The usage UI (ring, cards, settings rows, live activity) is not built yet.

### Files

```
Model/UsageSnapshot.swift   UsageProviderID (.claude, .codex), UsageWindow, UsageSnapshot, UsageAlert
Usage/UsageProvider.swift   UsageProvider protocol, CodexUsage, ClaudeUsage
Core/UsageService.swift     @Observable service: settings, polling, snapshots, threshold alerts
```

### API for the UI

- Create once: `let usage = UsageService.live(); usage.start()` (e.g. in `AppDelegate` next to `SleepGuard.shared`; it is not wired into the app yet, so nothing is read until the UI owns it). `start()` reads immediately and then checks every 15 s (mtime only; files are parsed only when they change).
- `usage.snapshots[.claude]` / `[.codex]`: `UsageSnapshot` with `windows` (`label` `5h`/`7d`, `minutes`, `usedPercent` 0–100, `resetsAt`), `plan` (Codex `plus`/`pro`…; Claude `nil`, not in the cached data), and `fetchedAt` (show the age for Claude, whose cache can be minutes old). A missing snapshot means unknown: show `—`. Windows whose `resetsAt` has passed are already dropped.
- `usage.mostCritical -> (provider, window)?`: the fullest window, for the collapsed ring.
- `usage.isEnabled(_:)` / `usage.setEnabled(_:_:)`: the per-provider switches (`usage.claude`, `usage.codex` in defaults). **Default on**: reading local files is not a network connection, so README Decision 3 ("zero connections by default") holds. Strings per design.md §8: `Claude usage · reads Claude Code's status, no network`, `Codex usage · reads local session files, no network`.
- Threshold alerts: `usage.onAlert = { alert in … }` fires once per window crossing of 80% and 95% (`UsageAlert.provider`, `.window`, `.threshold`, `.at`). A jump straight past 95 fires only 95; a new window (new `resetsAt`) can fire again. `usage.alerts` keeps the last 20. Firing state is in memory, so a window already above 80% fires once after an app restart.
- Preview: `NotchPreview.make().usage` (Claude 5h 62% / 7d 41%, Codex 5h 23% / 7d 84%), or `usage.showPreview([UsageSnapshot])`.

### Sources

- Codex (`CodexUsage`): the newest `token_count` line with `rate_limits` in the last 512 KB of the newest rollouts (`primary` and `secondary` → labels from `window_minutes`: 300 → `5h`, 10080 → `7d`; 299 in old CLIs → `5h`). Lines with a `limit_id` other than `codex` are skipped. `fetchedAt` is the line's timestamp.
- Claude (`ClaudeUsage`): passive only, `~/.claude.json` → `cachedUsageUtilization` (`fetchedAtMs`; `utilization.five_hour` / `seven_day` → `utilization_precise`, else `utilization`; ISO 8601 `resets_at` with microseconds). Only that key is read; the file is never written, logged or copied.

### Deviations

- Refresh is a 15 s mtime check for both providers instead of "on file change" (Codex) and "5 min plus after every `Stop`" (Claude): one cheap timer, and Claude's cache only changes when Claude Code writes it.
- Cursor usage is not in v2.0 (it needs the network); the provider, its switch and its strings move to a 2.x release.
- The optional statusline tee for fresher Claude numbers (spike decision 1) is not built.

## Implementation notes (UI)

Done on branch `v2` (not committed). `AppDelegate` creates `UsageService.live()`, starts it, and stops it on quit.

- Collapsed ring (`UsageRing`, 14pt): the `mostCritical` window, amber at 80% and up, red at 95%; the percentage sits next to it. Mirrored in Arabic.
- Expanded and the menu bar panel share `UsageCard`: one block per provider (name + plan in mono), one row per window (`5h`/`7d`, thin bar, percentage, `resets in 1h 48m` or `resets Sun 22:57`), `—` and "not available" when unknown, "updated N ago" when a Claude snapshot is old.
- Threshold alerts: `usage.onAlert` pushes a live activity (80% = warning, 95% = critical) with the usage bar in the 94pt strip slot and the reset countdown. No sound (Phase 4 sound options are not built).
- Settings: `Usage tracking` opens per-provider switches for Claude and Codex with the design.md §8 notes. The usage card hides when every provider is off. Cursor has no switch (not in v2.0).
- All new strings exist in the 6 languages.
