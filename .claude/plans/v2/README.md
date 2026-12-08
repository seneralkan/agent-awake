# AgentAwake v2: notch plan

> The visual/design spec lives in [./design.md](./design.md) and icon candidates in [./design/](./design/).
> This file is the product and engineering overview; the phase files below hold the tasks.

**Goal:** turn AgentAwake from "a menu bar tool that keeps the Mac awake" into a product where **your agents live in the notch**.
Keep-awake stays the core; on top of it come a live agent view, usage/limit tracking, and an animated notch.

## Phases

1. [Phase 0: Spike](./phase-0-spike.md): de-risk notch window behavior, the Claude usage source, and `~/.claude/sessions/*.json` reliability.
2. [Phase 1: Model refactor](./phase-1-model-refactor.md): raise the minimum to macOS 14, introduce `AgentSession` / `AgentSource` / `AgentMonitor`, narrow `SleepGuard` to power only; UI unchanged except the amber token swap.
3. [Phase 2: Notch MVP](./phase-2-notch-mvp.md): `NotchController` with collapsed/peek/open states, activity grid (agent-minutes), `ActivityTimeline` bucket store, 7-day card, pill fallback, richer hook events.
4. [Phase 3: Usage](./phase-3-usage.md): `UsageService` with Codex (local), then Claude, then Cursor (opt-in); usage cards and threshold alerts.
5. [Phase 4: Polish and release](./phase-4-polish-release.md): click-to-focus, `done`/`failed` live activities, sounds, 6-language strings, README, Homebrew cask, version 2.0.
6. [Phase 5: Approvals (v2.1)](./phase-5-approvals.md): Allow/Deny from the notch via a blocking `PermissionRequest` hook, off by default, with fail-to-normal; separate PR and security review.
7. [Phase 6: Desktop widget](./phase-6-desktop-widget.md): the live notch view as an app-drawn panel on the desktop (Small/Medium/Large), off by default; not WidgetKit. Apple Watch is deferred (reasons in the file). Ships in the 2.0 beta.

v2.0 = Phases 0–4 and 6, macOS 14+. Approve/deny ships in v2.1 (see [Decisions](#decisions)).

## Product definition

**One sentence:** your agents live in the notch; you see what they are doing and how much of your limit is left. While they work, the Mac does not sleep, even with the lid closed.

How we differ from NotchOne:

| | NotchOne | AgentAwake v2 |
|---|---|---|
| Price | $2.99/mo or $21 lifetime | Free, MIT, open source |
| Keep awake with lid closed | Yes | Yes; already the core and battle-tested (`pmset disablesleep`, ownership tracking, cleanup after a crash, battery floor) |
| Network | License check and updates | None by default. Opt-in per provider for usage data, and then only to that provider's own host. No telemetry, no update checks |
| Usage | Claude 5 h / 7 d | Claude 5 h / 7 d, Codex 5 h / weekly (local, no network), Cursor billing period |
| Approve/deny | Yes | v2.1, off by default (Phase 5) |

Positioning: the "agent monitor in the notch" category is getting crowded (NotchOne, AgentPeek, Hallmonitor…). Our edge is **open source + privacy + lid-close keep-awake that actually works**. Move this into the README headline.

## Current state (v1)

- `SleepGuard` (5 s poll) does both detection and power management, and its only output is `[String: Int]` counters (`agents`, plus `claudeWorking` / `cursorWorking`).
- `HookBridge`: the Claude hooks only write a `busy/<session_id>` marker file (working / not working).
- `CursorBridge`: looks at transcript and WAL mtimes under `~/.cursor/projects/*`.
- `ProcessScanner` (in `System.swift`): matches by process name or versioned install path.
- UI: `StatusController` + `PanelView` (menu bar panel).

**The real bottleneck:** the data model is counter-based. The notch needs, per **session**: name, folder, state, last tool, duration, and owning app.

## Findings (verified on this machine)

1. **`~/.claude/sessions/<pid>.json`**: Claude Code writes `status: busy|idle`, `cwd`, `name`, `entrypoint`, `kind`, and `updatedAt` for every session. That means per-session state without installing hooks. The file is undocumented, so it is used as a "best-effort source + hook fallback".
2. **Codex rollout files** (`~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl`) carry `rate_limits` on every `token_count` event: `used_percent` and `resets_at` for `primary` (300 min) and `secondary` (10080 min), plus `plan_type`. **Codex usage can be read with zero network.**
3. **Claude usage** is not available locally. Candidate sources (to be settled in the Phase 0 spike):
   - a) Passive capture, if the Claude Code statusline/hook JSON has a rate-limit field. Preferred, since it needs no network.
   - b) `api.anthropic.com/api/oauth/usage` (5 h / 7 d percentage and `resets_at`) using the OAuth token in the Keychain item `Claude Code-credentials`. **Undocumented**; opt-in only, and the token is never written to disk or logs.
4. **Cursor usage (resolved 2026-12-05, no network):** Cursor caches the usage-based plan's spend locally in `state.vscdb` → `aiSettings.enterprisePlanUsageSnapshot` (`periodStartMs`/`periodEndMs`, `fetchedAt`, `charts[].response` with `dailySpend[].spendCents` and `effectiveLimitCents`). v2.0 reads that key read-only, like Claude's cache, and shows `$spent / $limit` for the billing month. The original idea below is dropped: the cursor.com usage endpoint, using the session token in `~/Library/Application Support/Cursor/User/globalStorage/state.vscdb`. Undocumented and fragile; opt-in, at the end of Phase 3.

## Architecture

```
Sources/AgentAwake/
  Model/
    AgentSession.swift      id, tool, title, cwd, state, startedAt, lastEvent, pid, hostApp
    UsageSnapshot.swift     provider, windows[(label, usedPct, resetsAt)], plan, fetchedAt
  Sources/                  (detection, all conform to the AgentSource protocol)
    ClaudeSessionSource     ~/.claude/sessions/*.json + hook events
    HookEventSource         richer hook events (below)
    CursorSource            existing CursorBridge
    CodexSource             process + rollout file
    ProcessSource           fallback for gemini/aider/opencode
  Usage/
    UsageProvider (protocol)  ClaudeUsage, CodexUsage, CursorUsage
  Core/
    AgentMonitor            merges sources → [AgentSession] (@Observable, macOS 14)
    UsageService            schedules and caches providers
    ActivityTimeline        per-session minute buckets + 7-day hourly store
    SleepGuard              power only: listens to AgentMonitor
  UI/
    MenuBar/                existing StatusController + PanelView
    Notch/                  NotchController, NotchShape, NotchViews, ActivityGrid
```

Principles (each is detailed in the phase that implements it):

- **Narrow SleepGuard:** it asks `AgentMonitor` "is any session active?". The power logic (grace, ownership, battery) stays as is, and tests that pin current behavior are written first. → [Phase 1](./phase-1-model-refactor.md)
- **Event-driven + poll:** watch the hook event folder and `~/.claude/sessions` with `DispatchSource`/FSEvents so the notch reacts in ~100 ms. Keep the 5 s poll for the power decision. → [Phase 2](./phase-2-notch-mvp.md)
- **Richer hook script:** instead of a marker, append one JSON line per event (`events/<session>.jsonl`) with `event`, `ts`, `cwd`, `tool_name`, `notification message`; new hooks `Notification`, `PostToolUse`, `Stop`, `SessionStart`. Script stays POSIX sh + `sed`, no `jq`. → [Phase 2](./phase-2-notch-mvp.md)
- **State machine:** `working → waiting(needsYou) → done → idle`, plus `failed`/`stuck`. Notch animations are driven only by this state. → model in [Phase 1](./phase-1-model-refactor.md), transitions in [Phase 2](./phase-2-notch-mvp.md)

## Notch UI (summary)

Full visual spec, motion, and activity-grid details: [./design.md](./design.md).

- **Window:** borderless `NSPanel` above `.statusBar`, positioned from `NSScreen` auxiliary top areas and `safeAreaInsets.top` (macOS 12+ APIs; v2 requires macOS 14 anyway); clicks pass through outside the visible shape. → Phase 2
- **Three states:** collapsed (activity grid left: one row per agent, one cell per minute; most critical usage ring right; nothing drawn when no agents), peek on hover (one row per session), open on click (sessions, usage cards, awake status; settings go to the existing panel). → Phase 2, usage parts in Phase 3
- **Animation:** consistent with v1's unslop decisions (no glow, gradient, or neon); grid cells change color only, no looping animation; Reduce Motion makes color changes instant; CPU budget 0% idle, < 1% while working. → Phase 2; live activities in Phases 3–4
- **Screens without a notch:** a draggable pill at the top center, or menu bar only (v1 behavior); the menu bar always keeps working. → Phase 2
- **Click to go there:** find and raise the terminal/IDE via `pid → parent process chain → NSRunningApplication`. → Phase 4

## Usage and limits

| Provider | Source | Network | Refresh |
|---|---|---|---|
| Codex | latest `rate_limits` in the rollout jsonl | None | On file change |
| Claude | (a) passive hook/statusline, else (b) OAuth usage endpoint | (a) none; (b) opt-in, `api.anthropic.com` only | 5 min, plus after every `Stop` |
| Cursor | state.vscdb token + usage endpoint | Opt-in, `cursor.com` only | 15 min |
| API-key based (Anthropic/OpenAI console) | Admin API | Yes, opt-in | **Out of v2**; only if requested |

Rules:

- Tokens are held only in memory and re-read from the Keychain/db on every request. Never written to logs, UserDefaults, or files.
- The only thing v2 writes about activity is `~/Library/Application Support/AgentAwake/activity.json`: agent-minutes per hour for 7 days, counts only (no names, folders, tools or prompts), never sent anywhere, cleared from settings.
- If an endpoint changes, the provider silently drops to "unknown" and the UI shows "—". The app does not crash and the user is not bothered.
- Threshold alert: at 80% and 95% the notch opens briefly, with an optional sound. A reset countdown is shown.
- Network requests pause while the displays sleep or the lid is closed (nobody can see the figures) and refresh on wake.
- The README "no network access" claim becomes: "No network by default. If you turn on usage tracking for a provider, AgentAwake talks only to that provider. No telemetry, no update checks."

Implementation details per provider: [Phase 3](./phase-3-usage.md).

## Risks

| Risk | Mitigation |
|---|---|
| Undocumented files/endpoints change | Every source is independent and can drop to "unknown"; version-specific adapters |
| Notch window clashes with full screen or other notch apps | Test in the spike; setting to turn the notch off |
| Animation CPU/battery cost (ironic for a keep-awake product) | No drawing when idle, Core Animation layer animations paused when the lid is closed or the display sleeps, Instruments measurement |
| Token access scares users | Opt-in; state clearly what is read and where it goes; source is open |
| Scope creep (Phase 5) | v2.0 = Phases 0–4; approve/deny in v2.1, off by default |
| Dropping macOS 13 strands v1 users | They keep v1.x; the last v1 release stays on GitHub and the README links it |

## Decisions

Decided by the owner on 2026-12-04, or chosen on the owner's behalf where they asked for it. Each decision is already applied to the phase files.

### 1. Name: AgentAwake (decided by the owner)

The name stays. Keeping the Mac awake with the lid closed while agents work is the part competitors don't do well, and the name, bundle id, Homebrew cask and existing users all carry over. The notch is how v2 shows things, not what the product is. The README headline carries the notch.

### 2. Amber means "needs you" (approved by the owner)

Amber marks only what concerns the user: a session that needs approval or input, a usage window at 80% or more, and the user's own selections in the panel (selected segment, switch on). Working is ink white everywhere, including v1's panel hero lamp and agent dots. Spec: [design.md](./design.md) §3. The v1 token swap is a Phase 1 task, because it changes two colors and no behavior, and it should land before Phase 2 adds `needsYou` so the panel and the notch never disagree about what amber means.

### 3. Network: off by default, opt-in per provider, no telemetry, no update checks

- **Default: zero connections.** A fresh install, and an upgrade from v1, makes no network requests.
- **Opt-in per provider** under `Usage tracking` in Settings. Each switch says what it reads and the one host it asks: Claude → `api.anthropic.com`, Cursor → `cursor.com` (exact host recorded in Phase 3). Requests go to that host only, over HTTPS, and redirects to any other host are refused.
- **Codex never uses the network** (local rollout files).
- **Claude: passive first.** If the Phase 0 spike finds rate limits in the statusline or hook JSON, Claude usage ships passive-only and the OAuth endpoint is left out of v2.0: no Keychain token access, one less undocumented endpoint. Only if passive capture is not viable does path (b) ship, opt-in.
- **Nothing else, ever:** no telemetry, analytics, crash reporting or in-app update checks. Updates come from the Homebrew cask and GitHub Releases.

Why: v1 promises "no network access, no telemetry", and this keeps that promise word for word for everyone who doesn't flip a switch. Every connection the app makes is one the user turned on and can name. An in-app updater would be the only always-on connection and would need Sparkle, a signed feed and a key to protect, for nothing Homebrew doesn't already do.

### 4. Approve/deny: v2.1, off by default

- Ships in **v2.1**, after 2.0 is out, as its own PR with a security review.
- Behind a setting, `Answer approvals from the notch`, **off by default**. The blocking hook is installed only while it is on, and removed when it is turned off.
- Uses Claude Code's `PermissionRequest` hook only, which fires only when Claude would ask. Not `PreToolUse`: that fires on every tool call, so a blocking hook there would slow every step and widen what the socket can influence.
- **Fail-to-normal:** app not running, socket missing, connect timeout (250 ms), or no answer within the wait limit, and the hook returns no decision, so Claude shows its own prompt. Only `Allow once` and `Deny`. No "always allow", no remembered decisions, nothing decided without a click.

Why: it is the only feature that changes what an agent does, so it gets its own release, review and switch. 2.0 is already large (notch, sessions, usage). NotchOne has approvals, but parity can wait one release, and "watches, never acts" is a clean promise for 2.0.

### 5. Minimum macOS: 14 (Sonoma)

v2 requires macOS 14. v1.x stays the version for macOS 13.

Why: in December 2026 Apple ships security updates only for macOS 15 and later, so 13 and 14 are both out of support, and every notched MacBook (2021+) runs the current release. macOS 14 gives `@Observable` for `AgentMonitor` and `UsageService`, plus the newer SwiftUI animation APIs (`phaseAnimator`, `keyframeAnimator`, `animation(_:body:)`) for the shape transitions. NotchOne also requires 14. Not 15: it adds nothing v2 needs, and it would also cut off Macs whose last macOS is 14 (the 2018–2019 MacBook Air), where the keep-awake core and the pill still help. macOS 13 users keep v1.x: the last v1 release stays on GitHub, the README links it, and the cask declares `depends_on macos: ">= :sonoma"` so Homebrew won't install 2.0 there.

Tasks: `Package.swift` `platforms: [.macOS(.v14)]` and `Info.plist` `LSMinimumSystemVersion` `14.0` in [Phase 1](./phase-1-model-refactor.md); cask, README and release notes in [Phase 4](./phase-4-polish-release.md).

## Still open

1. **App icon:** a2 ("notch to the middle") is recommended in [design.md](./design.md) §14 and waits for the owner's confirmation before it replaces `scripts/make-icon.swift`'s drawing (Phase 4).
2. **Claude usage source:** passive capture or the OAuth endpoint. Settled by the [Phase 0](./phase-0-spike.md) spike with the rule in decision 3.
3. **Cursor usage in 2.0:** ships in 2.0 only if its endpoint is stable through Phase 3. Otherwise it moves to a 2.x release and doesn't block 2.0.
