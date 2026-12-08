# Phase 0: Spike (1–2 days)

Back to [overview](./README.md).

## Goal

Close the open risks before building: notch window behavior, which Claude usage source works, and how reliable `~/.claude/sessions/*.json` is.

## Scope

**In**
- Notch panel behavior: notch geometry, full-screen apps, multiple monitors, Spaces, on macOS 14 (the v2 minimum) and the current macOS release.
- Claude usage: whether path (a) passive hook/statusline capture is viable, and the response format of path (b) the OAuth usage endpoint as the fallback.
- Reliability of the `status` field in `~/.claude/sessions/*.json`.

**Out**
- Production code. Spike code is throwaway; real implementation starts in Phase 1.
- Cursor usage endpoint (handled at the end of Phase 3).

## Tasks

- [x] Throwaway borderless `NSPanel` above `.statusBar` with `canJoinAllSpaces + fullScreenAuxiliary + stationary`; compute notch geometry from `NSScreen.auxiliaryTopLeftArea` / `auxiliaryTopRightArea` and `safeAreaInsets.top`.
- [ ] Check panel behavior with full-screen apps, across Spaces, and with multiple monitors (including screens without a notch).
- [ ] Run the panel checks on macOS 14 and on the current macOS release (v2 requires 14, see [Decisions](./README.md#decisions)).
- [ ] Check click-through: mouse events captured only inside the visible shape, the rest passes clicks through.
- [ ] Check for clashes with other notch apps (see Risks in the overview).
- [x] Claude usage path (a): inspect Claude Code statusline and hook JSON for a rate-limit field (5 h / 7 d percentage and reset time). Record which Claude Code versions carry it, how often it updates, and whether capturing it needs AgentAwake's own statusline command (which would replace the user's statusline) or works from a hook.
- [x] Claude usage path (b), as the fallback only: read the OAuth token from the Keychain item `Claude Code-credentials` (in memory only) and call `api.anthropic.com/api/oauth/usage` (undocumented); record the response format (5 h / 7 d percentage, `resets_at`) and the exact host and path.
- [x] `~/.claude/sessions/<pid>.json`: how many Claude Code versions have written it, and whether `busy`/`idle` transitions are accurate. Record fields seen (`status`, `cwd`, `name`, `entrypoint`, `kind`, `updatedAt`).
- [x] Codex: check whether `rollout-*.jsonl` records approval requests (command/patch approval). If not, Codex sessions can never show the amber needs-you cell; record that in design.md §6.
- [x] Write findings into the "Spike results" section below.

## Acceptance criteria

- Each of the three questions above has a written answer in "Spike results".
- A decision on Claude usage, by the rule in [Decisions](./README.md#decisions) §3: if path (a) is viable without taking over the user's statusline, Claude usage is passive-only and path (b) stays out of v2.0. Otherwise path (b) ships, opt-in, to `api.anthropic.com` only.
- A decision on whether `~/.claude/sessions/*.json` is good enough as a best-effort source with hook fallback.
- Notch panel behavior confirmed on macOS 14 and the current release.

## Risks / open questions

- Undocumented files and endpoints can change between Claude Code versions; note versions tested.
- Path (b) touches the user's OAuth token: during the spike too, never write it to disk or logs.
- If path (a) only works through a statusline command, weigh that against path (b): replacing the user's statusline is not acceptable as a default. Wrapping it (call theirs, pass its output through) is a possible middle ground to note.

## Depends on

Nothing. This is the first phase.

## Spike results

Run on 2026-12-04, MacBook Pro built-in display only, macOS 26.5.1 (25F80), Swift 6.0.3 CLT, Claude Code 2.1.336 (2.1.334–2.1.336 installed). Throwaway code: scratchpad `spike/` (`notch.swift`, `winlist.swift`, `clamshell.swift`); nothing in the repo besides this file.

### 1. Claude usage source

**Hooks: no.** No hook event carries `rate_limits` (hooks reference, checked every event's input; 2.1.336). The only rate-limit trace is `StopFailure` with `error: "rate_limit"`, which says a limit was hit, not how much is used.

**Statusline: yes, documented.** The statusline command's stdin JSON has:

```json
"rate_limits": {
  "five_hour": { "used_percentage": 23.5, "resets_at": 1738425600 },
  "seven_day": { "used_percentage": 41.2, "resets_at": 1738857600 },
  "spend_limit": { "used_percentage": 62.8, "resets_at": 1740787200, "used_usd": 314.12, "limit_usd": 500, "period": "monthly" }
}
```

- `used_percentage` 0–100, `resets_at` Unix epoch **seconds**. Only for claude.ai Pro/Max/Ultra (or a gateway spend limit), only after the session's first API response; each window may be absent, and a window is dropped once its `resets_at` passes. `spend_limit` needs 2.1.251+ (gateway only); the docs give no minimum version for `five_hour`/`seven_day` (present in 2.1.334–2.1.336, string table checked).
- Updates: on session start/resume, each new assistant message, `/compact`, permission-mode change, at a window's `resets_at`, plus optional `refreshInterval`; debounced 300 ms. So it is per-turn fresh, but only while some session runs.
- Capture needs AgentAwake to be the `statusLine.command`. This user has no `statusLine` today. A wrapper is possible: AgentAwake's script tees stdin to its own file, then runs the user's previous command with the same stdin and prints its output unchanged (restore the old value on uninstall). With an empty output, Claude Code still hides footer hints such as `? for shortcuts`, so even "invisible" capture changes the UI slightly.

**Found during the spike: Claude Code caches the usage endpoint's answer on disk.** `~/.claude.json` → `cachedUsageUtilization` (same version range; key present in 2.1.334 and 2.1.336 binaries):

```json
"cachedUsageUtilization": {
  "fetchedAtMs": 1796410407687, "accountUuid": "…",
  "utilization": {
    "five_hour": { "utilization": 69, "utilization_precise": 68.5, "resets_at": "2026-12-04T21:49:59.727254+00:00", … },
    "seven_day": { "utilization": 53, "utilization_precise": 52.4, "resets_at": "2026-12-06T06:59:59.727279+00:00", … },
    "seven_day_opus": null, "seven_day_sonnet": null, "seven_day_oauth_apps": null, "extra_usage": { "is_enabled": false, … },
    "limits": [ { "kind": "session", "group": "session", "percent": 69, "resets_at": "…", "is_active": true, "percent_precise": 68.5 },
                { "kind": "weekly_all", "group": "weekly", "percent": 53, … } ]
  }
}
```

- Zero network, zero credentials for AgentAwake: Claude Code fetched it, AgentAwake only reads a file it can already read. Note: `resets_at` here is an ISO 8601 string, not epoch seconds.
- Freshness is the weak spot: written when Claude Code fetches `/api/oauth/usage` (code throttles the write to at most once per 60 s, `cn=60000`). Observed one write at session start (21:53:27), then **no** refresh in the following ~9 minutes of continuous work (to 22:02), nor when another session started at 21:57. Treat as "as of `fetchedAtMs`" data; refresh triggers beyond session start were not pinned down.
- Undocumented and lives inside a large, often-rewritten config file: read it on FSEvents change, parse defensively, never write it.

**Path (b), `/api/oauth/usage`: not called** (per spike rules, no token read). What is known, unverified: `GET https://api.anthropic.com/api/oauth/usage`, headers `Authorization: Bearer <claude.ai OAuth access token>` and `anthropic-beta: oauth-2025-04-20`; response is the `utilization` object above (`five_hour`/`seven_day` with `utilization` 0–100 and ISO `resets_at`, plus per-model 7-day windows and `extra_usage`). Sources: the 2.1.336 binary (path strings `/api/oauth/usage`, `?skip_spend=1` variants, the zod schema for the response) and third-party clients ([claude-usage](https://docs.rs/crate/claude-usage/0.2.3/source/README.md), [cship](https://docs.rs/crate/cship/1.7.1/source/src/usage_limits.rs), [ai-usagebar](https://docs.rs/ai-usagebar/0.5.1/src/ai_usagebar/anthropic/types.rs.html)). The API also returns `anthropic-ratelimit-unified-5h-reset` / `-7d-reset` / `-status` headers on normal inference responses, which is how Claude Code fills the statusline.

**Decision (README §3 rule):** passive is viable without taking over the statusline, via `cachedUsageUtilization`. So Claude usage ships **passive-only in v2.0 and path (b) stays out**. Staleness is handled in the UI (show age; drop a window whose `resets_at` has passed). The statusline tee/wrapper is an optional, off-by-default "live Claude limits" switch for Phase 3, not a default.

### 2. Claude Code hook events (hooks reference, 2.1.336)

Common stdin fields on every event: `session_id`, `transcript_path`, `cwd`, `hook_event_name`; most also `permission_mode`, `prompt_id` (after first input), `effort.level`, `agent_id`/`agent_type` inside subagents.

| Event | Extra fields AgentAwake needs | Use |
|---|---|---|
| `SessionStart` | `source` (`startup`/`resume`/`clear`/`compact`/`fork`), optional `model`, `session_title` | title, folder |
| `UserPromptSubmit` | `prompt` (do not store), optional `session_title` | → working, tick |
| `PreToolUse` | `tool_name`, `tool_input`, `tool_use_id` | tick, last tool |
| `PostToolUse` | `tool_name`, `tool_use_id`, `tool_response`, `duration_ms` | tick, clears needs-you |
| `PostToolUseFailure` | `tool_name`, `error`, `is_interrupt`, `duration_ms` | stuck heuristic |
| `PermissionRequest` | `tool_name`, `tool_input`, `permission_suggestions` (no `tool_use_id`) | → needs-you **immediately** |
| `Notification` | `message`, `title?`, `notification_type`: `permission_prompt` (fires only after ~6 s without typing), `idle_prompt` (~60 s after the turn ended), `elicitation_dialog`, `elicitation_url_dialog`, `agent_needs_input`, plus auth/quota/plugin types | needs-you fallback |
| `Stop` | `last_assistant_message`, `stop_hook_active`, `background_tasks`, `session_crons` | → done (not fired on user interrupt) |
| `StopFailure` | `error` (`rate_limit`, `server_error`, …), `error_details` | → failed |
| `SessionEnd` | `reason` (`clear`/`resume`/`logout`/`prompt_input_exit`/`other`) | remove session |

- `PermissionRequest` exists and is the right needs-you signal: `Notification`/`permission_prompt` is delayed ~6 s and suppressed while the user types. A non-blocking `PermissionRequest` hook that prints nothing makes no decision, so Claude shows its own prompt (fail-to-normal by construction). v2.1 reuses the same event in blocking mode.
- Clearing needs-you: `PermissionDenied` fires only for auto-mode classifier denials, not when the user clicks Deny, so clear on the next event of that session (`PostToolUse`/`PostToolUseFailure`/`Stop`/`UserPromptSubmit`).
- **`"async": true`** on command hooks runs them in the background with no timeout enforcement and no effect on Claude. Use it on every AgentAwake hook, especially `PreToolUse`/`PostToolUse`. `SessionEnd` has a 1.5 s shared budget, which the append-one-line script meets.

### 3. `~/.claude/sessions/<pid>.json`

- Fields seen (all three live files, 2.1.336, native CLI and the VS Code extension binary): `pid`, `sessionId`, `cwd`, `startedAt` (epoch ms), `procStart` (ctime string, UTC), `version`, `peerProtocol`, `peerFeatures`, `kind` (`interactive`), `entrypoint` (`t3-code`, `claude-vscode`), `pidDomain`, `asksForConvertedSkills`, `messagingSocketPath` (`/tmp/cc-socks/<pid>.sock`), `name`, `nameSource` (`auto`/`derived`), `nameSince`, `updatedAt`, `status`, `statusUpdatedAt`. A sibling `<pid>.<sha256>.key` (mode 0600) exists per session; AgentAwake must not read it.
- Transitions watched with a 1 s poll: a new session's file first appears **without `status`**, then `idle` (4 s later), then `busy` 2 s after the prompt was sent; `busy → idle` seen at turn end. Accurate at the turn level, and a parent stays `busy` while its subagent works.
- **`updatedAt` is not a heartbeat:** it changes only with status/name. This session stayed `busy` for ~9 minutes of continuous tool calls (twice: pid 79324 21:44–21:53, pid 7833 21:53–22:02) with a constant `updatedAt`. design.md §6 ("a change of `updatedAt` counts as a tick") would give zero ticks; ticks must come from hooks or the transcript's mtime.
- Stale files: none. 8 sessions ran today and only live ones have files; a session that exited (68617) and one killed by a server restart (79324) both had their files removed. A SIGKILL was not tested, so still check `kill -0 pid` and compare `procStart` against the live process (PID reuse).
- The same `sessionId` came back under a new pid (79324 → 7833) after the restart: key sessions by `sessionId`, not pid.
- Verdict: good enough as a best-effort source for state, title and folder with zero install. Hooks remain needed for ticks and needs-you.

### 4. Codex

- Rollouts (50 files, CLI 0.48–0.119, newest from April 2026; `codex` is not installed now). Event types: `session_meta`, `turn_context`, `compacted`, `response_item` (`message`, `reasoning`, `function_call`, `function_call_output`, `custom_tool_call(_output)`, `web_search_call`, `ghost_snapshot`), `event_msg` (`token_count`, `agent_reasoning`, `agent_message`, `user_message`, `task_started`, `task_complete`, `exec_command_end`, `patch_apply_end`, `turn_aborted`, `thread_rolled_back`, `context_compacted`, `error`).
- **No approval events are recorded** (no `exec_approval_request` / `apply_patch_approval_request`). Only a weak hint: a `function_call` with `with_escalated_permissions: true` (or `sandbox_permissions: "require_escalated"`) under `approval_policy: on-request` and no `function_call_output` yet probably waits for approval, but the gap also includes run time.
- `rate_limits` on `token_count` confirmed: `primary {used_percent, window_minutes: 300, resets_at (epoch s)}`, `secondary {…, window_minutes: 10080, …}`, plus `credits {has_credits, unlimited, balance}` and `plan_type` (can be `null`).
- `notify` in `config.toml` fires **only** `agent-turn-complete` (JSON argv: `type`, `thread-id`, `turn-id`, `cwd`, `input-messages`, `last-assistant-message`). Not useful for needs-you.
- **Codex now has hooks** (`~/.codex/hooks.json` or `[hooks]` in `config.toml`, on by default, feature key `hooks`; [docs](https://learn.chatgpt.com/docs/hooks)): `SessionStart`, `UserPromptSubmit`, `PreToolUse`, `PermissionRequest`, `PostToolUse`, `Stop`, `SessionEnd`, more; common fields `session_id`, `transcript_path`, `cwd`, `hook_event_name`, `model`; `async: true` supported. **Needs-you for Codex is feasible via its `PermissionRequest` hook**, not via the rollout. Caveat: user-level hooks must be reviewed and trusted in Codex once before they run. Minimum Codex version not stated; not testable here.

### 5. Cursor

- The desktop app has been renamed **Grok Build** (`/Applications/Grok Build.app`, bundle id still `com.todesktop.230313mzl4w4u92`, 3.33.17; `cursor.com/docs` redirects to `docs.grok.com`). Paths stay `~/.cursor/…`. Agent runs also appear as `cursor-agent … worker start` processes.
- Files still exist: 36 `projects/*/agent-transcripts`. Layout is mostly `agent-transcripts/<uuid>/<uuid>.jsonl` (older ones `agent-<uuid>/agent-<uuid>.jsonl`), plus `…/subagents/<uuid>.jsonl` and `compaction/`. `sdk-agent-store/<hash>/index.db(-wal|-shm)` and `…/agents/agent-<id>/store.db`; `store.db-wal` is gone after the turn (checkpointed), so checking `store.db` too (as `CursorBridge` does) is required. Latest mtimes (17:44 transcript and subagents, 17:46 `store.db`) match the last run; no Cursor turn ran during the spike, so live mtime updates were not observed.
- Hooks: `~/.cursor/hooks.json` (`{"version": 1, "hooks": {…}}`; none installed here). Events: `sessionStart`/`sessionEnd` (fire-and-forget), `beforeSubmitPrompt`, `preToolUse`/`postToolUse`/`postToolUseFailure`, `beforeShellExecution`/`afterShellExecution`, `beforeMCPExecution`/`afterMCPExecution`, `afterFileEdit`, `afterAgentResponse`, `stop` (`status`: `completed`/`aborted`/`error`), and others. Common fields: `conversation_id`, `generation_id`, `hook_event_name`, `workspace_roots`, `cursor_version`, `transcript_path`, `model`, `user_email` (do not store). Good for activity and done/failed. **No event says "waiting for the user's approval"**, so Cursor needs-you stays unavailable. The CLI/TUI uses a separate `.grok/hooks/` config.
- Usage endpoint (Phase 3, public sources only, unverified): community tools call `cursor.com/api/usage?user=<id>` and dashboard endpoints with the `WorkosCursorSessionToken` cookie; official usage data is Admin/Analytics API, teams only. With the rebrand, expect the host to move.

### 6. Notch panel

- Geometry from `NSScreen`: notch x 771…956 (185 pt), height `safeAreaInsets.top` = 32; panel 336×32 centred → x 695.5. **AppKit rounded the frame to x 695, w 337**: use integral origins (`floor`) and even widths.
- Levels (CG layer): Menubar 24 (`.mainMenu`), status items/Control Center 25 (`.statusBar`), `.popUpMenu` 101. `.statusBar + 1` gives layer **26**, frontmost of everything in the top 40 pt (`CGWindowListCopyWindowInfo`, index 0). `.mainMenu + 1` = 25 ties with status items and only wins by ordering. **Use `.statusBar + 1`**; menu bar menus (101) still open above it.
- `screencapture` failed ("could not create image from rect"; `CGPreflightScreenCaptureAccess() == false`: no Screen Recording permission for this terminal), so the drawing was not checked visually. Window placement, level, visibility and `isOnActiveSpace` were checked from the window list. Full-screen apps, Spaces, multiple monitors and macOS 14 were **not** tested: one built-in display and macOS 26.5.1 only, and switching Spaces would disturb the user. These stay open for Phase 2 (manual pass on a macOS 14 machine or VM).
- Click-through (design, not tested, since moving the mouse needs Accessibility): keep `ignoresMouseEvents = true`. Watch the pointer with `NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved)` plus a local monitor (mouse events need no Accessibility, only key events do). When `NSEvent.mouseLocation` enters the `NotchShape` path (hit-test in screen coords), set `ignoresMouseEvents = false`; set it back on exit. A tracking area alone fails because a window that ignores mouse events gets no tracking events.

### 7. Clamshell

- `ioreg -r -k AppleClamshellState -d 4` → `IOPMrootDomain`: `"AppleClamshellState" = No`, `"AppleClamshellCausesSleep" = No`, `"SleepDisabled" = Yes` (AgentAwake holding sleep off).
- Swift: `IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))` then `IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, nil, 0)?.takeRetainedValue() as? Bool`. Tested: returns `false` (open). `nil` means not readable (desktop Mac), so hide the line. Poll it each minute in the bucket timer; no notification is needed.

### Decisions for Phase 2/3

1. **Claude usage: passive-only in v2.0; path (b) (OAuth endpoint and Keychain) stays out.** Primary source: `~/.claude.json` → `cachedUsageUtilization` (`five_hour`/`seven_day` → `utilization`, ISO `resets_at`, `fetchedAtMs`), read on file change, shown with its age, a window hidden once its `resets_at` passes. Optional later: an off-by-default statusline tee that wraps the user's own command for per-turn freshness (`rate_limits.*.used_percentage`, epoch `resets_at`).
2. **Claude hooks to install (all `"async": true`, append one JSON line):** `SessionStart`, `UserPromptSubmit`, `PreToolUse`, `PostToolUse`, `PostToolUseFailure`, `PermissionRequest` (non-blocking, needs-you signal only), `Notification` (`permission_prompt`, `idle_prompt`, `elicitation_dialog`, `elicitation_url_dialog`, `agent_needs_input`), `Stop`, `StopFailure`, `SessionEnd`. Record `session_id`, `cwd`, `transcript_path`, `hook_event_name`, `tool_name`, `notification_type`, `error`/`reason`, `ts`. Never store `prompt`, `tool_input` or `last_assistant_message`.
3. **`~/.claude/sessions/*.json`: keep as best-effort source** for state/title/folder, keyed by `sessionId`, validated with `kill -0` and `procStart`. It is not a tick source. **design.md §6 needs an update**: drop "a change of `updatedAt`" as a tick, and use hook events and transcript mtime instead.
4. **Codex needs-you: feasible, but only via Codex hooks** (`PermissionRequest` in `~/.codex/hooks.json`, opt-in, user trusts it once in Codex). The rollout has no approval events, so without the hook Codex never shows amber. **design.md §6 Codex row needs this update.** Codex usage from rollout `rate_limits` is confirmed as planned.
5. **Cursor:** keep the mtime source and accept both transcript layouts (`<uuid>/<uuid>.jsonl` and `agent-<uuid>/…`), ignoring `subagents/`. Optional `~/.cursor/hooks.json` for activity and done/failed. No needs-you for Cursor. Handle the "Grok Build" rename in app detection and copy.
6. **Window level: `.statusBar + 1`**, collection behavior `[.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]`, integral frame. Click-through via global and local `mouseMoved` monitors that toggle `ignoresMouseEvents` on a `NotchShape` hit-test.
7. **Still open for Phase 2 (manual):** full screen, Spaces, external and non-notch displays, macOS 14, clashes with other notch apps, and a visual check once Screen Recording is granted to the test terminal.
8. **Clamshell:** read `AppleClamshellState` from `IOPMrootDomain` once a minute; hide the lid-closed line when it is `nil`.
