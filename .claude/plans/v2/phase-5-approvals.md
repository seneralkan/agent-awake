# Phase 5 (v2.1): Approve/deny from the notch

Back to [overview](./README.md).

## Goal

Let the user answer Claude Code permission prompts from the notch with Allow/Deny and a diff preview, without ever approving anything on the user's behalf. Ships in **v2.1**, after 2.0, behind a setting that is **off by default** ([Decisions](./README.md#decisions) §4).

## Scope

**In**
- Setting `Answer approvals from the notch`, off by default. The blocking hook exists in `~/.claude/settings.json` only while it is on.
- A blocking Claude Code `PermissionRequest` hook that queries the app over a Unix socket with short timeouts.
- `Allow once` / `Deny` and a diff preview in the notch.
- Fail-to-normal behavior.

**Out**
- v2.0. This is its own release.
- `PreToolUse` as a blocking hook: it fires on every tool call, so blocking there would slow every step and widen what the socket can influence. `PermissionRequest` fires only when Claude would ask.
- "Always allow", remembered decisions, rules, or any automatic answer.
- Codex, Cursor and other tools (Claude Code only in 2.1).

## Tasks

- [ ] Setting `Answer approvals from the notch` (off by default) in the Settings card, with one line saying what it does. Turning it on installs the `PermissionRequest` hook via `HookBridge` (preserving the user's other entries); turning it off removes it.
- [ ] Hook script (POSIX sh, no new dependencies): send the request to the app's socket with macOS `nc -U`, connect timeout 250 ms, then wait for the answer up to a fixed limit (default 30 s, kept below the hook's `timeout` in `settings.json` so Claude never kills it).
- [ ] **Fail-to-normal, not fail-open:** app not running, socket missing, connect timeout, wait limit reached, or a malformed reply → the hook exits with no decision and Claude shows its own normal approval prompt. Nothing is ever approved on the user's behalf.
- [ ] Socket: in `~/Library/Application Support/AgentAwake/`, directory `0700`, socket `0600`; reject peers whose uid differs (`getpeereid`); one request per connection; cap the request size; answer only for a session that is currently in `needsYou`.
- [ ] Notch: show `Allow once` / `Deny` and a diff preview for the waiting session (`needsYou` state), in the live activity and the session row. Esc or closing the notch sends no decision.
- [ ] Tests: allow, deny, app quit, app hung, socket deleted, timeout, malformed reply, peer with another uid, setting off (no hook installed).
- [ ] Ship as a separate PR with a separate security review, then release 2.1.

## Acceptance criteria

- With the setting off (the default), `~/.claude/settings.json` contains no blocking AgentAwake hook and Claude behaves exactly as in 2.0.
- With it on, `Allow once` and `Deny` from the notch reach Claude Code correctly.
- With the app quit, unresponsive, timing out, or replying garbage, Claude shows its normal approval prompt and no decision is returned.
- A connection from another user is rejected.
- Reviewed in its own PR, released as 2.1.

## Risks / open questions

- Security-sensitive area: the only feature that changes what an agent does. Hence off by default, `PermissionRequest` only, fail-to-normal, uid check, and a separate review.
- While the hook waits, Claude's own prompt is not shown yet. The 30 s limit bounds that delay; tune it during implementation, and consider making the wait end early when the user is typing in the terminal.
- The `PermissionRequest` hook's input and output format is Claude Code's and can change; pin the versions tested and fall back to no decision on anything unexpected.

## Depends on

[Phase 2](./phase-2-notch-mvp.md) (hook events, `needsYou` state, notch UI); ships after [Phase 4](./phase-4-polish-release.md) (v2.0).
