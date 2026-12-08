# AgentAwake v2: design

The visual spec for the notch (an activity grid of agent-minutes), the pill fallback, the updated menu bar panel and the app icon. The product and engineering plan is in [README.md](./README.md) and the phase files. This document is a plan: no Swift source has been changed.

- Mockup: [design/notch-mockup.html](./design/notch-mockup.html), rendered to [design/notch-mockup.png](./design/notch-mockup.png)
- Icon candidates: [design/icon/](./design/icon/) (generator: `swift .claude/plans/v2/design/icon/make-icon-v2.swift`, sheets: `design/icon/preview.png`, refined A variants in `design/icon/preview-a.png`; recommended: a2)

> Method: **unslop** by Damir Sokolovsky ([@heydamir](https://x.com/heydamir)), licensed CC BY 4.0 (https://heydamir.design/unslop). The audit, direction and passes below follow it. Keep this credit in any copy or adaptation.

---

## 1. Audit

Rendered with `build/AgentAwake.app/Contents/MacOS/AgentAwake --render-screenshot <dir>` (all six languages) and checked against `docs/screenshot.png`.

**Menu bar panel (`PanelView.swift`): light slop.** v1 already has an ink ramp, one amber accent, sentence-case labels, 400/500 weights, a 4px rhythm and no glow. So this is polish mode: keep the palette, type and layout, and fix only these:

| Sign | Where | Fix |
|---|---|---|
| Mono font on Arabic words: `2 مفتوح · 1 قيد العمل` renders in a fallback with spaced-out, broken joins | `AgentsPanel.row`, `.font(.system(size: 11, design: .monospaced))` | Mono for Latin tool names and figures only. Arabic runs use the system font with `.monospacedDigit()` |
| Amber means two things: "agents working" (hero lamp, agent dots) and "your selection" (battery segment, switches). With a `needsYou` state coming, amber can't also mean "busy" | `HeroState.statusColor`, agent row dots | Amber means **you** (section 3). Working becomes ink white |
| Switch on and off states look the same in the off-screen render (grey track, white knob) | `accentSwitch()` | Check on a real display. If the `.tint` is ignored on macOS 13, use a small custom `ToggleStyle` with an amber track when on and `Theme.raised` when off |
| Rows don't line up: agent rows use 7pt dots with a 10 gap, settings rows use a 20pt icon box with a 10 gap | `AgentsPanel` vs `SettingRow` | One 20pt leading cell for every settings row. Session rows lead with their strip (section 11) |
| Counts per tool (`3 open · 2 working`) hide which session needs you | `AgentsPanel` | Replace with session rows, shared with the notch (section 11) |

**Menu bar icon (`MenuBarIcon.swift`): no slop.** A flat template crescent, plus a `>_` prompt while awake. Keep it (see Icon).

**App icon (`scripts/make-icon.swift`, `docs/icon.png`): heavy slop.** Purple-to-navy gradient tile, radial glow behind the moon, gradient-filled moon, neon teal prompt with a 40px glow, scattered stars, white top highlight. It also doesn't match the ink and amber panel. Redraw it flat (see Icon).

**Notch section of the v2 plan (README §5 and phase 2): risks to steer away from before anyone builds it.**

| Planned | Risk | Decision here |
|---|---|---|
| Each glyph "in its tool's color" | Half the tools have monochrome brands (Cursor, OpenAI/Codex), so their colors would be made up. Claude's clay orange sits next to amber and blurs the one attention signal. Color-only identity also fails for color-blind users | No per-tool color. The tool name is mono text in rows (section 5) |
| Peek "opens with a spring animation" | Overshoot and bounce on simple UI | One ease-out curve, no overshoot (section 7) |
| `TimelineView` + `Canvas` for glyph loops | Redraws in-process every frame. That's ironic for a battery-conscious, keep-awake product | No loops at all. The glyphs become an activity grid whose cells change only when a minute passes or an event arrives, as `CALayer` color tweens on the render server. The app process stays idle between events (sections 6 and 7) |

---

## 2. Direction

- **Product.** A Mac utility for people who run AI coding agents: it keeps the MacBook awake with the lid closed only while an agent is actually working, and shows in the notch what each agent is doing, which one is waiting for you, and how much of your usage limit is left.
- **Character.** Watchful, unhurried, exact.
- **World.** The night shift at a machine: the hardware-black bezel and notch, the rows of small indicator lights on the front of equipment in a dark room, a terminal left running. This world sets the ink-tinted neutrals (kept from v1), amber as the one call for attention, and pure black for anything that touches the notch.
- **Moments.** (1) The activity grid: one row per agent, one cell per minute, lit by what that agent did in that minute. It lives in the collapsed notch, in every session row, and as the 7-day heatmap in Expanded. It is the only thing near the menu bar that changes on its own, and it changes only when an agent does something. (2) The usage figures: a ring in the notch and thin bars with SF Mono figures and reset countdowns, set like an instrument readout. Usage is an amount against a limit, not activity over time, so it keeps its own form next to the grid.
- **Signature.** The cell, which replaces the round lamp of the first draft. A flat rounded square (radius 25% of its side), no glow, standing for one minute of one agent's work. It is ink, brighter the more the agent did, amber only while that agent needs you, and toned red when it failed. It appears in the notch grid, the session rows, the week heatmap, the pill, the awake row and the panel hero, and nowhere else.

The template check passes: rename the product and the screen stops fitting, because the notch shape, the grid of agent-minutes, the awake line and the agent names are its content.

### Why a grid

The idea comes from a contribution graph: small cells whose brightness is activity, read at a glance as a texture before any number. Only the idea is taken. There is no green, the steps are ink on hardware black, the time unit is a minute instead of a day, and rows are agent sessions instead of weekdays.

Two encodings were considered for the collapsed notch:

- **One cell per agent** (a row of lamps). It says who exists but not what they are doing, and it needs a looping animation to look alive. Rejected.
- **One row per agent, one column per minute.** Chosen. At a glance it shows who is busy, who has gone quiet, who is waiting and for how long, and who stopped. It looks alive because work arrives, not because something loops.

The newest column always sits at the edge nearest the notch, on both sides of the world: time flows toward the notch, left to right in English and right to left in Arabic. "Now" is next to the hardware, the most fixed point on the screen, and minutes leave at the outer edge.

---

## 3. Color

### The rule: amber means you

Everything an agent does is drawn in ink: the cells of the grid, the awake cell, usage under 80%. Amber marks the things that concern you: a session that needs your approval or input, a usage window you should plan around (80% and up), and in the panel, the choices you made (selected segment, switch on). Nothing else is amber. That keeps `needsYou` the only state that draws the eye in the notch.

### Tokens (extend `Theme` in `PanelView.swift`; existing values unchanged)

| Token | Value | Use |
|---|---|---|
| `notch` **new** | `#000000` | Notch shape and pill fill. Must be pure black to merge with the hardware. Never use the ink `page` color here |
| `page` | `#0B0D14` | Menu bar panel fill |
| `card` | `#11141C` | Cards in the panel, and the week and usage cards in the notch (on black) |
| `raised` | `#1A1E28` | Hovered row, segment track, inputs |
| `stroke` | `#EEF0F5` at 8% | Hairlines, card borders, pill border (10% on the pill, which floats over unknown content) |
| `track` **new** | `#EEF0F5` at 12% | Ring and bar tracks, and `cell0` |
| `text` | `#EEF0F5` | Primary text, `cell4`, the awake cell |
| `secondary` | `#A3A9B8` | Secondary text, state words, ring and bar fill under 80% |
| `muted` | `#7A8296` | Meta, tool names, durations, section labels, idle ring, `cell2` |
| `accent` | `#E0A84A` | Needs you, usage ≥ 80%, your selection |
| `onAccent` | `#1A1408` | Text on amber |
| `danger` | `#E5484D` | Failed or stuck cell, usage ≥ 95%, errors |
| `positive` | `#4CC38A` | Setup step done. Never in the grid |

Contrast on `#000`: muted 5.4:1, secondary 8.9:1, amber 9.9:1, danger 5.4:1. On `card`, muted is 4.8:1. All pass for 11pt meta text.

### Cell ramp **new**

Five steps from the ink ramp, chosen about 20 L* apart so each step reads apart from its neighbors on black. Three of them are existing tokens.

| Step | Value | Renders on #000 | L* | One minute of a session | One hour in the week heatmap (agent-minutes) |
|---|---|---|---|---|---|
| `cell0` | `track` (`#EEF0F5` at 12%) | `#1D1D1D` | 11 | Not working: idle, done, not started, or a wait you already answered | 0 |
| `cell1` **new** | `#434A5A` | same | 31 | Working, no events (thinking, streaming, a long tool call) | 1–15 |
| `cell2` | `muted` `#7A8296` | same | 54 | 1–4 events | 16–45 |
| `cell3` **new** | `#B3B9C6` | same | 75 | 5–14 events | 46–90 |
| `cell4` | `text` `#EEF0F5` | same | 95 | 15 or more events (the cap is 30) | 91 or more (more than one agent all hour) |
| needs you | `accent` `#E0A84A` | same | 73 | Every minute it has been waiting for you, while it still is | Never |
| failed | `danger` `#E5484D` | same | 54 | The newest cell of a failed or stuck session | Never |

- Adjacent ink steps differ by 20–23 L*, a contrast of 1.7 to 2.3:1 each. `cell0` is an alpha, so it stays visible on `card` and on the `raised` hover fill.
- Amber sits at the lightness of `cell3` and red at `cell2`, so they are told apart by hue. That's fine because they are states, and a state is never shown by the cell alone (state word in rows, live activity, VoiceOver label, needs-you rows sort first).
- No green in the grid, so it never reads as a borrowed contribution graph and `positive` keeps one meaning.

No gradients, glows, colored shadows or blur materials anywhere. The notch has no shadow: it's hardware. The pill and the menu bar panel get one neutral shadow because they float: `0 8 24 rgba(0,0,0,.35)` (`hasShadow` on the panel).

**Increase Contrast:** hairlines go to 16%, `cell0` goes to 20%, muted text uses `secondary`, and the pill border goes to 20%.

```swift
// Additions to Theme (plan, not applied)
static let notch = Color.black
static let track = Color(hex: 0xEEF0F5).opacity(0.12)
static let cell: [Color] = [track, Color(hex: 0x434A5A), muted, Color(hex: 0xB3B9C6), text]
```

---

## 4. Type

SF Pro (system) for the interface and SF Mono for figures and meta, as in v1. Weights 400 and 500 only. Hierarchy comes from size and color. Every figure is tabular (`.monospacedDigit()` or SF Mono).

| Role | Font | Size / line | Weight | Color |
|---|---|---|---|---|
| Panel hero title | SF Pro | 16 / 20 | 500 | text |
| Row title (session folder or name) | SF Pro | 13 / 16 | 400 | text |
| Live activity title | SF Pro | 13 / 16 | 500 | text |
| State word, awake line, body | SF Pro | 12 / 16 | 400 | secondary (amber for needs you, danger for failed) |
| Section label (`Sessions`, `Last 7 days`, `Usage`) | SF Pro | 11 / 16 | 500 | muted |
| Week day names | SF Pro | 11 / 16 | 400 | muted (`Today`: secondary) |
| Tool name, duration, reset countdown, hour axis, legend, overflow `+2`, collapsed figure | SF Mono | 11 / 16 | 400 | muted (collapsed figure and `+2`: secondary) |
| Usage percent | SF Mono | 12 / 16 | 500 | text |
| Provider name in a usage card | SF Pro | 13 / 20 | 500 | text |

The minimum size is 11, with no negative tracking and no uppercase labels. Arabic gets +1pt on every SF Pro role (section 10).

---

## 5. Notch geometry and layout

Everything sits on the 4pt grid. The 6pt cell and 2pt gap are used only inside the grid, whose 8pt pitch is on the grid.

### Measuring the notch

- `notchW = screen.frame.width − auxiliaryTopLeftArea.width − auxiliaryTopRightArea.width`
- `notchH = screen.safeAreaInsets.top`. This is about 32pt on a 14"/16" MacBook Pro at the default scaling, and the menu bar is the same height.
- Center the shape on `notchMidX`. Never hard-code sizes. The mockup uses 200 × 32 as a reference.

### Shape construction (`NotchShape`)

- The top edge is flush with the top of the screen.
- **Flares:** a concave 6pt radius where each side meets the top edge, so the shape grows out of the bezel instead of sitting on it. The flares lie outside the stated width.
- Straight sides, then the bottom corners: 10pt when collapsed, 20pt in peek, expanded and the live activity.
- Fill: `Theme.notch` (#000). No border, no shadow.
- Only the path animates (`animatableData` = width, height and bottom radius). The window never resizes during an animation (section 7).

### Collapsed

| | Value |
|---|---|
| Height | `notchH` (no extra height: the shape only grows sideways) |
| Wing width (each side) | `12 outer + content + 8 inner`, rounded up to 4. Both wings take the larger of the two, so the shape stays centered on the notch |
| Wings with the grid | **68 each, always, while anything is shown.** The grid is 46 wide (6 columns) or 48 with overflow (`+N` 14 · 4 · 4 columns 30), so the shape doesn't change width as agents come and go. Total `notchW + 136` (336 on the reference notch), 8 under the 76 cap per side. The wings cover the last app menu or the first status item, so they stay this small and appear only while something is active |
| Left wing (leading): the grid | Rows are sessions, at most 3. Columns are wall-clock minutes, 6 of them, so the grid shows the last 6 minutes. Cells 6 × 6, gap 2, radius 1.5. Grid height 6, 14 or 22 for 1, 2 or 3 rows, vertically centered in the band. Aligned to the inner edge: the newest column is 8 from the notch |
| Row order | Needs you, failed or stuck, working (earliest start first), done. Rows re-sort only when a session's state rank changes, never by activity, so rows don't swap every minute. The collapsed rows are the first three peek rows, in the same order |
| Overflow (4+ sessions) | The top 3 rows by that order. The grid drops to its 4 newest columns, and `+N` (SF Mono 11 secondary, amber if a hidden session needs you) sits at the outer end, 4 before the grid |
| Right wing (trailing) | Usage ring 14 × 14 (2pt stroke, `track` under the value) + 4 gap + figure `62%` (SF Mono 11 secondary), aligned to the outer edge. Shows the single most critical window across providers, meaning the highest percent. If usage is off or unknown, the right wing is empty and the wings stay symmetric |
| Bottom radius | 10 |

**Idle draws nothing.** With no session in working, needs you, done or failed, no shape is drawn and no window is on screen. Hovering the bare notch does nothing, which avoids clashing with other notch apps. The menu bar icon is the way in. Idle sessions appear only in lists.

### Peek (hover)

| | Value |
|---|---|
| Width | `max(collapsedWidth, 440)`. The same width as Expanded, so a click after hover only grows the shape downward |
| Height | `notchH + 4 + rows × 32 + 12` |
| Top band | Same content as collapsed, in the same positions, so nothing jumps |
| Rows | Shared `SessionRow` component: 32 tall, 8 inset from the shape edge, 8 inner padding, so content sits 16 from the edge. Hover fill `raised`, radius 12 (shape radius 20 minus the 8 inset) |
| Row columns | strip (12 cells, the last 12 minutes, 94 wide, newest cell at its trailing end) · 12 · title (13 text, truncates middle) · 8 · tool (SF Mono 11 muted, flexible) · state word (12 secondary, amber for needs you, danger for failed or no progress) · 8 · duration (SF Mono 11 muted, 48 wide, end aligned) |
| Width budget | 440 − 2 × 8 inset − 2 × 8 padding = 408: strip 94 · 12 · title up to 128 · 8 · tool · state ~84 · 8 · duration 48 |
| Row cap | 4 rows, then a 24-tall `+3 more` line (12 muted). Click it to expand |
| Bottom radius | 20 |

The strip takes the place of the 16pt glyph. Every strip starts at the same x, so the rows stack into one grid, and the newest cell of each strip touches its title. The collapsed grid is the newest 6 columns of the first 3 strips.

### Expanded (click)

Width `max(collapsedWidth, 440)`. From the top:

1. Band (`notchH`), same as collapsed.
2. `Sessions` label: 24 tall, text on the bottom with 4 below it, 16 from the leading edge.
3. Session rows, as in peek, up to 6, then the list scrolls inside a 6-row height.
4. 8 gap, then the `Last 7 days` label row (24), with the week's total at the trailing end in SF Mono 11 muted: `38h 20m agent time`.
5. **Week card**, the one rich moment of Expanded: 16 inset, radius 12, `card` fill, hairline, 12 padding.
   - Hour axis, 16 tall: `0`, `6`, `12`, `18` in SF Mono 11 muted, each starting over its column. 4 gap.
   - 7 day rows, oldest at the top and today at the bottom: day name column 40 (SF Pro 11 muted, `Today` in secondary), 4 gap, then 24 hour cells of 10 × 10, gap 4 (pitch 14), radius 2.5. The grid is 332 × 94.
   - Today's row stops at the current hour. Later hours are not drawn, so the row's end is "now".
   - Ink steps only (section 3). Amber and red never appear here: history is ink, amber is for now.
   - Footer, 8 below the grid, 16 tall: `Awake with the lid closed · 5h 10m` (12 secondary) at the start, and at the end the legend `0m` · five 10pt cells, gap 4 · `90m+` (SF Mono 11 muted). It names the unit instead of "less" and "more".
   - Hovering a cell replaces the footer text with that hour (`Tue 14:00–15:00 · 52m agent time`) for as long as the pointer stays. No tooltip window.
   - Card height 12 + 16 + 4 + 94 + 8 + 16 + 12 = 162.
6. 8 gap, then the `Usage` label (24).
7. Usage card: 16 inset, radius 12, `card` fill, hairline. One block per enabled provider, divided by hairlines. Each block has 12 padding and a provider row (13/500 text plus plan in SF Mono 11 muted), 4 gap, then one 24-tall row per window: `label 28 · bar (flex, 4 tall, radius 2) · percent 40 end-aligned · countdown 132 end-aligned`, with 8 column gaps.
8. 16 gap, then the awake row: 44 tall, top hairline, 16 side padding. Awake cell 8 (radius 2) · 8 · awake line (12 secondary) · `Settings` ghost button (24 tall, 10 side padding, radius 8, hairline). The button opens the menu bar panel.
9. Bottom radius 20. The bottom padding is the awake row itself.

### Live activity (event moment)

Width `max(collapsedWidth, 440)`, height `notchH + 4 + 36 + 12`. One row: 16 inset, then a 94-wide leading slot · 12 · two lines (title 13/500 text, detail 12 in amber for needs you, otherwise secondary) · tool in SF Mono 11 muted at the end. The leading slot is the session's 12-cell strip for session events (its newest cells amber or red), or a 94 × 4 usage bar (radius 2, amber at 80%, danger at 95%) for usage events. It lines up with the strips in peek, so a live activity reads as one peek row arriving. Bottom radius 20. Holds 3 s, then collapses. Clicking it opens Expanded.

### Interaction

- Hover intent: peek opens after the pointer rests 120 ms inside the shape (plus a 4pt tolerance below it). It closes 240 ms after the pointer leaves, unless the pointer moved into the peek.
- Click on collapsed or peek opens Expanded. Expanded closes on a click outside, on Esc, or on a second click on the band. It does not close on mouse-out.
- Click a session row: focus its terminal or IDE (Phase 4), then collapse.
- The window is the size of the largest state (Expanded). Hit testing passes through everywhere outside the current path.

---

## 6. Cells (`ActivityGrid`)

Replaces the `AgentGlyph` set of the first draft. The state is in the cell's color and in the row's state word, never in tool colors. See the scale sheet in the mockup.

### What a cell shows

A cell is one wall-clock minute of one session. Its step comes from the events in that minute (section 3). An event is one activity signal from the session's source (table below), counted at most once per 2-second slot, so a minute holds 0 to 30.

| State | Strip | In the collapsed notch |
|---|---|---|
| **working** | Each minute is at least `cell1`, even with no events, so a quiet strip means "thinking", not "stopped". The newest cell fills in as events arrive and can only step up within its minute | Yes |
| **needsYou** | The newest cell and every further minute of waiting are amber, so the amber run is how long it has waited (up to the visible columns). When it stops needing you, those cells go back to the ink step of their events, usually `cell0`. Amber never stays on screen for something you already answered | Yes, always the top row |
| **done** | The strip stops advancing and keeps its history | For 3 s: the row dims to 40% at once, holds, fades out, and the rows below re-center |
| **failed / stuck** | The newest cell is `danger`, minutes since it stopped are `cell0`. Re-applied every minute, so the red cell stays newest. Stuck (`No progress`) means working with no event for 10 minutes | Yes, until dismissed or the session ends |
| **idle** | All `cell0` | **No**, lists only |

Tools seen only as a process (gemini, aider, opencode) show `cell1` for each minute the process is working, unless the optional CPU signal below is built.

### Sizes

| Where | Cell | Gap | Radius | Columns × rows | Bucket |
|---|---|---|---|---|---|
| Collapsed notch, pill | 6 | 2 | 1.5 | 6 × up to 3 (4 columns with overflow) | 1 min |
| Session rows in peek, expanded, live activity | 6 | 2 | 1.5 | 12 × 1 | 1 min |
| Menu bar panel rows | 6 | 2 | 1.5 | 6 × 1 | 1 min |
| Week heatmap | 10 | 4 | 2.5 | 24 hours × 7 days | 1 h |
| Awake row, panel hero | 8 | – | 2 | 1, shows the state | – |

The rings in the notch and on the panel never animate on load and never spin. When a value changes, the figure crossfades (160 ms) and the arc moves to the new value with the standard curve (240 ms).

### What feeds the cells

`AgentMonitor` turns every source signal into an `ActivityEvent(session, at, kind)`, where `kind` is `.tick` or `.state(AgentState)`, and hands it to `ActivityTimeline`, which owns the buckets.

| Tool | Counts as a tick | Drives the state |
|---|---|---|
| Claude Code, hooks (`events/<session>.jsonl`, one JSON line per hook, with `ts`) | `UserPromptSubmit`, `PreToolUse`, `PostToolUse`, `PostToolUseFailure` | `UserPromptSubmit` → working; `PermissionRequest` → needs you (permission, immediate); `Notification` (`elicitation_dialog`, `agent_needs_input`) → needs you (input; `idle_prompt` changes nothing); any later event clears needs you (Deny fires no hook); `Stop` → done; repeated `PostToolUse` errors on one step → stuck; `SessionStart` → title and folder |
| Claude Code, `~/.claude/sessions/<pid>.json` (best effort) | None (`updatedAt` only moves on status or name changes, not during a turn) | `status: busy / idle`, title, folder; keyed by `sessionId` |
| Cursor | An mtime change of `agent-transcripts/*/*.jsonl` (with or without the `agent-` prefix) or `sdk-agent-store/*/agents/agent-*/store.db-wal`, seen through FSEvents | Working while a file is fresh within 90 s (v1 rule) |
| Codex | Each line appended to the session's `rollout-*.jsonl`, read from the last offset | Working while lines arrive. Needs you from Codex's `PermissionRequest` hook in `~/.codex/hooks.json` (opt-in, the user trusts it once in Codex); rollouts record no approvals |
| gemini, aider, opencode | Optional: CPU time of the process tree per minute from `proc_pid_rusage`, ≥ 0.5 s → `cell2`, ≥ 3 s → `cell3`, ≥ 10 s → `cell4` | Process alive → working (v1 rule) |

**Buckets and retention**

- Buckets are wall-clock minutes aligned to :00, so every row and the week heatmap advance together on one timer.
- An event lands in the minute of its own timestamp (the hook's `ts`, the file's mtime, otherwise arrival time), so a late read still lands in the right cell.
- Live strips are in memory only: per session a ring of 12 minute buckets `{ticks: UInt8, working: Bool, needsYou: Bool}` plus the last 2-second slot. The ring is dropped when the session leaves the list.
- The week is per day: 24 `UInt16` agent-minutes (one working minute of one session counts 1; waiting minutes don't count) plus lid-closed awake minutes. Today and the 6 days before are kept; older days are deleted when the day changes.
- **Stored locally only**, in `~/Library/Application Support/AgentAwake/activity.json`, written at most once a minute and on quit. It holds counts only: no session names, folders, tool names, prompts or paths. It is never sent anywhere. `Clear activity history` in Settings deletes it.
- Lid-closed minutes are minutes where `SleepGuard` held sleep off and the clamshell was closed (`AppleClamshellState` on `IOPMrootDomain`). If that can't be read, the footer line is hidden.
- Collection keeps running with the lid closed, which is the product's core case. Only drawing stops. Opening the lid shows what happened while it was closed, with no catch-up animation.

---

## 7. Motion

**One curve everywhere:** `cubic-bezier(0.22, 1, 0.36, 1)`, which is `.timingCurve(0.22, 1, 0.36, 1, duration:)` in SwiftUI and `CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)` in Core Animation. No springs and no overshoot.

| What | Duration |
|---|---|
| Row hover, button press, toggle | 160 ms |
| Collapsed → peek (path grows), peek → collapsed | 240 ms |
| Peek or collapsed → expanded, live activity open | 360 ms |
| Expanded or live activity → collapsed | 240 ms (closing is faster than opening) |
| Content inside a growing shape | Opacity 0 → 1 and a 6pt rise, 160 ms, starting 80 ms after the path, rows staggered 40 ms (max 6) |
| A cell steps up because an event arrived | Fill color, 160 ms |
| The minute turns | Every cell takes the value of the next newer bucket: fill color crossfade, 240 ms, all cells at once. Cells never move. The new newest cell starts at `cell0` or `cell1` |
| The newest cell changes state (to amber, to red, back to ink) | Fill color, 240 ms |
| A session joins | The first one grows the shape (240 ms). Later ones: the new row fades in (160 ms) and the other rows move 4pt with a transform (240 ms) to stay centered |
| A session leaves (done) | Opacity to 40% (240 ms), hold 3 s, fade out (240 ms), rows re-center (240 ms). The last one shrinks the shape away (240 ms) |

**No loops.** Nothing in the grid repeats on its own. A cell changes only because a minute passed or an event arrived. Working looks alive because work arrives. Needs you draws the eye because it is the only color in a black and ink grid, its row moves to the top, and its amber run grows one cell for each minute it waits. The first draft's dot sweep and capped lamp hop are removed.

**What animates:** the shape path, opacity, cell fill color, small transforms (6pt rise, 4pt row re-center).
**What never animates:** window frames and SwiftUI layout sizes (the window is sized once to the largest state), cell positions, colors pulsing, glows, blur, rotation or spinners, the usage ring on load, parallax, anything in the menu bar panel except hover and press feedback.

**CPU budget.**
- Idle: 0%. No window, no timers, no animations.
- Working: under 1% average CPU over 60 s with 3 sessions on an M1, measured with Instruments or `top -pid`.
- How: cells are plain `CALayer`s inside one `NSViewRepresentable` (`ActivityGridLayer`). A change is one implicit `backgroundColor` animation on one layer, run by the render server. SwiftUI never re-lays out on a tick. Updates coalesce to at most one commit per 250 ms per grid. One wall-clock-aligned minute timer (tolerance 1 s) drives the shift. No `TimelineView(.animation)` and no `Canvas`.
- Stop drawing (set values without animation and suspend the minute timer) when: the display sleeps (`NSWorkspace.screensDidSleepNotification`), **the lid is closed** (the built-in display is gone, which is the core use case and when nobody can see the notch), the session is locked, or the window is occluded (`NSWindow.occlusionState`). `ActivityTimeline` keeps counting; it is event-driven and costs nothing between events. On wake, draw the current values without animation.

**Reduce Motion** (`NSWorkspace.shared.accessibilityDisplayShouldReduceMotion`, observed live):
- Cell changes are instant, with no tween. Rows join and leave without moving: the grid re-centers in one step.
- Shape changes become a 160 ms crossfade between the two states. The path doesn't grow and nothing rises.
- Live activities still appear (they carry information), as a crossfade.

**Event moments (live activities)**
- Triggers, in priority order: needs approval or input, usage ≥ 95%, failed, finished, usage ≥ 80%.
- One at a time, 3 s each, queued. Events of the same kind within 3 s merge (`2 sessions finished`).
- Not shown while peek or expanded is open: the rows update in place instead.
- In a full-screen Space only needs you and usage ≥ 95% auto-expand. The others update the collapsed grid silently.
- Each threshold fires once per window per reset, so 80% doesn't fire again until that window resets.
- Sound is off by default and stays an option (Phase 4).

---

## 8. Copy (English)

No exclamation marks, no hype, no trailing periods on short strings. Durations: `<1m`, `14m`, `1h 05m`, `2d 3h`. Times use the system 24h/12h setting.

**Session state words (row)**

| State | Word | Duration column |
|---|---|---|
| working | `Working` | elapsed since this turn started |
| needsYou (permission) | `Needs approval` | how long it has waited |
| needsYou (input) | `Waiting for input` | how long it has waited |
| done | `Done` | total time of the turn |
| failed | `Failed` | when it stopped |
| stuck | `No progress` | time since the last change |
| idle | `Idle` | time since the last activity |

The title is the session name if Claude gives one, otherwise the last folder of `cwd`. The tool shows in mono: `claude`, `codex`, `cursor`, `gemini`, `aider`, `opencode`.

**Live activities**

| Event | Line 1 | Line 2 |
|---|---|---|
| Needs approval | `billing-migration` | `Needs approval · Bash` (tool from the hook; plain `Needs approval` if unknown) |
| Waiting for input | `billing-migration` | `Waiting for your input` |
| Finished | `api-gateway` | `Finished · 31m` |
| Several finished | `2 sessions finished` | `api-gateway, docs-site` |
| Failed | `infra` | `Stopped with an error` |
| Usage 80% | `Claude 5h at 80%` | `Resets in 1h 12m` |
| Usage 95% | `Claude 5h at 95%` | `Resets in 22m` |

**Week card**

| Where | Text |
|---|---|
| Section label | `Last 7 days` |
| Total | `38h 20m agent time` |
| Day names | System short weekday (`Mon`, `Tue`), the last row `Today` |
| Footer | `Awake with the lid closed · 5h 10m`. Hidden when the clamshell state can't be read |
| Footer with no history yet | `No agent time yet` |
| Legend | `0m` and `90m+` |
| Cell hover | `Tue 14:00–15:00 · 52m agent time` |

**Awake line (expanded footer and panel hero subtitle)**

| Situation | Text |
|---|---|
| Blocking sleep, on battery | `Awake · 2 agents working · battery floor 20%` |
| Blocking sleep, on power | `Awake · 1 agent working · on power` |
| Nothing working | `Sleep allowed · no agents working` |
| Only waiting sessions | `Sleep allowed · 1 agent needs you` |
| Battery floor reached | `Sleep allowed · battery 18%, below the 20% floor` |
| Paused | `Paused · sleep works normally` |

**Usage**

- Section label `Usage`. Provider names `Claude`, `Codex`, `Cursor`, with the plan in mono when known (`max`, `plus`).
- Window labels in mono: `5h` and `7d`. Codex's weekly window is labeled `7d` too, because it's the same 10080-minute window and the same thing gets the same name. Cursor's is `bill`.
- Countdown: `resets in 1h 48m` under 24h, `resets Mon 09:00` after. Cursor uses `renews in 12d`.
- Unknown: `—` in place of the percent, countdown `not available`.
- Off: one row, `Usage off` with a `Turn on` link to Settings.

**Menu bar panel hero (adds one state to v1)**

- Needs you: title `1 agent needs you`, subtitle `billing-migration · Needs approval`, hero cell amber.
- Existing titles stay. `Agents at work` now gets an ink white cell instead of the amber lamp.
- Sessions empty state: `No agent sessions`, then 12 muted: `Claude Code, Codex, Cursor, gemini, aider and opencode appear here when they start`.

New settings strings: `Show agents in the notch`, `Screens without a notch` (`Pill` / `Menu bar only`), `Clear activity history` with the note `Agent time per hour for the last 7 days, kept on this Mac`, `Usage tracking`, and per provider: `Claude usage · reads your Claude Code sign-in, asks api.anthropic.com` (or, if Phase 0 picks the passive source, `Claude usage · reads Claude Code's status, no network`), `Codex usage · reads local session files, no network`, `Cursor usage · reads your Cursor sign-in, asks cursor.com`. v2.1 (Phase 5, off by default): `Answer approvals from the notch`, with the buttons `Allow once` and `Deny`.

---

## 9. Screens without a notch: the pill

- Shown on the display that has the active menu bar, when `Screens without a notch` is `Pill`.
- Position: horizontally centered, 6pt below the menu bar (24pt on non-notch displays), so it never covers menu titles. You can drag it down as far as the Expanded panel under it still fits above the Dock (the top 120pt at least, on a short screen). The position is remembered per display, and a double-click returns it to the center.
- Size: 28 tall, radius 14, 12 side padding. Content: the grid (3 rows × 6 columns, 46 × 22, the same rules and overflow as the collapsed notch) · 8 · 1 × 12 hairline divider · 8 · ring + figure. 128 wide with usage. If usage is off, there's no divider and no ring.
- Fill `notch` (#000), 1pt border at 10%, shadow `0 8 24 rgba(0,0,0,.35)`. It floats over unknown content, so it needs an edge, which the notch doesn't.
- Hover opens the same peek panel 8pt below the pill (radius 20, black, same border and shadow). Click opens Expanded there. Live activities grow the pill downward into the same row layout.
- Idle: the pill is hidden, the same rule as the notch.
- `Menu bar only` keeps v1 behavior. The menu bar item always exists in every mode.

---

## 10. Right to left (Arabic)

- Set `.environment(\.layoutDirection, .rightToLeft)` on the notch and pill content, as the panel already does.
- **Time flows right to left.** The grid follows the reading direction, so in Arabic the oldest minute is on the right and the newest on the left.
- **Mirror the wings.** Agents sit on the leading wing (right), usage on the trailing wing (left). The shape itself is symmetric, so only its content flips. In the right wing the newest column is on its left side, so "now" still touches the notch. `+N` sits at the outer (right) end in a left-to-right isolate.
- Rows mirror: the strip on the right with its newest cell on its left, touching the title; durations at the left end. Usage bars fill from the right. The ring starts at 12 o'clock and fills counter-clockwise.
- Week card: day names on the right, hour 0 on the right and 23 on the left, today's row ending on the left at the current hour. The legend runs from `0m` on the right to `90m+` on the left. The day column stays 40, which fits Arabic day names at 12pt.
- Cells are symmetric, so nothing inside them flips.
- **Never set Arabic words in SF Mono.** That causes the broken spacing seen in the v1 panel. Arabic state words, labels and the awake line use the system font (SF Arabic) at +1pt: rows 14, secondary 13, labels 12. Rows stay 32 tall, which fits 14pt Arabic with room for the marks.
- Wrap Latin runs (folder names, tool names, `62%`, `5h`, durations) in first-strong isolates (`\u{2068}…\u{2069}`) so punctuation and `%` stay on the right side. Use a left-to-right isolate (`\u{2066}…\u{2069}`) for signed or percent figures and `+N`.
- Digits: Western (0–9) throughout, matching v1's `%d` strings. Never mix in Arabic-Indic digits.
- Copy: `يعمل` (working), `بانتظار موافقتك` (needs approval), `بانتظار ردّك` (waiting for input), `انتهى` (done), `فشل` (failed), `لا تقدّم` (no progress), `خامل` (idle). Week card: `آخر 7 أيام`, `اليوم`, total `38 س 20 د من عمل الوكلاء`, footer `مستيقظ والغطاء مغلق · 5 س 10 د`. Duration unit `د` and `س` (`14 د`, `1 س 05 د`). Use Arabic punctuation `،`. Phase 4 needs a native review of these strings.
- Letter spacing on Arabic is always 0.

---

## 11. Updated menu bar panel

The panel keeps its width (340), padding (16), radius (16), card style and footer. Changes:

1. **Hero lamp becomes the hero cell:** the same size and place as v1's lamp, drawn as a rounded square (radius 25% of its side). Ink white when blocking sleep, amber when any session needs you, `danger` for the battery floor, a 1.5pt `muted` outline when idle or paused. The hero subtitle is the awake line from section 8.
2. **`Agents` card becomes `Sessions`:** the same `SessionRow` as the notch, 32 tall, with a 6-cell strip (46 wide, the last 6 minutes) leading every row. Up to 5 rows, then `+2 more` (12 muted). The tool name is the first thing dropped when the title needs the room. The empty state is in section 8. This removes the per-tool counts.
3. **New `Usage` card** between Sessions and Settings, using the same component as Expanded (12 card padding, 24 window rows). It is hidden while every provider is off. A `Usage tracking` row in Settings opens the opt-in list.
4. **Settings card:** add `Show agents in the notch` (switch) and `Screens without a notch` (segment `Pill` / `Menu bar only`, the same `SegmentPicker` as the battery floor) under `Block sleep while agents work`, and `Clear activity history` (ghost button) at the end. Keep the order: what the app does first, then preferences.
5. **Fixes from the audit:** Arabic not in mono, one 20pt leading cell for every settings row (session rows lead with their strip instead), switch state verified on a real display.
6. **Sizes in use:** 11, 12, 13 and 16 only. The setup checkmark keeps its 9pt glyph inside the 22pt circle.
7. Hover and press feedback stays at 160 ms on the one curve. Replace v1's `.easeInOut(duration: 0.18)` and `0.15` with the shared `Motion` constants.
8. **Collapsible cards (post-review):** Sessions, Usage and Settings each open and close from their header (section label, a chevron at the end, the whole row is the target). Only Sessions is open at first; the open set is kept in `NotchSettings.openSections`. A closed header keeps a summary before the chevron: Sessions shows the count in SF Mono 11 secondary, led by a 6pt amber cell while a session needs you; Usage shows the fullest window (`Codex 84%`, colored by `Theme.usage`); Settings shows nothing. The `Block sleep while agents work` switch moves to the end of the hero, so the main control stays in reach with Settings closed. The setup card moves above Sessions. Opening and closing is instant: the panel window resizes to its content, and an animated height would fight that.

```swift
// Shared motion constants (plan, not applied)
enum Motion {
    static func ease(_ seconds: Double) -> Animation { .timingCurve(0.22, 1, 0.36, 1, duration: seconds) }
    static let feedback = 0.16, peek = 0.24, expand = 0.36, close = 0.24, liveHold = 3.0
    static let cellStep = 0.16, cellShift = 0.24
}
```

---

## 12. Accessibility

- VoiceOver: the collapsed shape is one group summarized as `3 agents. billing-migration, codex, needs approval, waiting 2 minutes. api-gateway, claude, working, busy. notch-ui, cursor, working, quiet. Claude 5 hour usage 62 percent`. The activity word comes from the last 3 minutes: `busy` (mostly `cell3` and up), `active` (`cell2`), `quiet` (`cell1`).
- Each strip is one element, not 12: `Activity, last 12 minutes, busy`. The week card is one element per day (`Tuesday, 9 hours 40 minutes of agent time, busiest at 14:00`) plus the footer.
- A live activity posts an announcement (`NSAccessibility.post(.announcementRequested)`) only for needs you and usage ≥ 95%.
- Keyboard: Expanded takes key focus. Arrow keys move between rows, Return focuses that session's app, Esc collapses.
- Reduce Motion and Increase Contrast as in sections 3 and 7. State is never shown by color alone: every row has a state word, needs-you and failed rows sort to the top, and the summary names every state.

---

## 13. Differences from the phase files, to reconcile

The phase files were written in parallel. Where they disagree, this document is the visual decision.

Reconciled in [Phase 2](./phase-2-notch-mvp.md) (updated with this revision):

- No per-tool color; the tool name is mono text in rows (section 1).
- One ease-out curve for peek, no spring or overshoot (section 7).
- No `TimelineView` + `Canvas`: cells are `CALayer`s changed by color tweens, drawing stops when the lid is closed or the display sleeps (section 7).
- The glyph set (`AgentGlyph`, dot sweep, capped lamp hop) is replaced by the activity grid (`ActivityGrid` + `ActivityTimeline`) with no loops (sections 6 and 7).
- Amber now means "needs you", not "working". This changes v1's hero lamp and agent dots (section 3). **Approved by the owner**; the v1 token swap is a task in [Phase 1](./phase-1-model-refactor.md).

Still to update by their owners:

- [README.md](./README.md): the notch summary says "glyphs left" and "state-driven glyphs", and the architecture lists `AgentGlyph`. It becomes "activity grid left", `ActivityGrid` in `UI/Notch/`, and `ActivityTimeline` in `Core/`. The privacy rules should add the local `activity.json` (counts only).
- [Phase 3](./phase-3-usage.md): the usage live activity uses the 94pt bar in the leading slot (section 5).
- [Phase 4](./phase-4-polish-release.md): `done` and `failed` live activities use the session strip in the leading slot. The Arabic week-card strings join the native review.
- Section 14, icon: a2 draws the round amber lamp, which this revision retires as the signature in favor of the cell. The icon owner decides whether to keep the round lamp (a dot may survive 16px better) or square it into a cell with a 25% radius so the icon matches the notch.

---

## 14. Icon

The v1 icon fails the unslop logo rule: gradient tile, glow, neon, sparkle-like stars. The new one must be a flat glyph from the product's idea in solid colors from the existing palette. Every candidate uses only ink-ramp colors plus the one amber, has no gradient or glow, and keeps the macOS 824/1024 body with a neutral contact shadow.

Generator: `.claude/plans/v2/design/icon/make-icon-v2.swift`, in the style of `scripts/make-icon.swift`. Run it from the project root with `swift .claude/plans/v2/design/icon/make-icon-v2.swift`. It writes only into `.claude/plans/v2/design/icon/`. The shipped icon is drawn by `scripts/make-icon.swift`; its `final` block here is the same drawing and must stay in sync.

| File | What |
|---|---|
| `final.png` | **The shipped app icon**, 1024px master (a2 with a square cell; identical to `docs/icon.png`) |
| `preview-final.png` | The final icon at 1024/512/128/64/32/16px on a dark and a light desktop, 32 and 16px repeated at 128px nearest-neighbor |
| `candidate-a2.png` | a2 as approved, with the round lamp |
| `candidate-a1.png`, `candidate-a3.png` | The other two refinements of A |
| `preview-a.png` | A and a1–a3, one row each, at 512/128/64/32/16px on a dark and a light desktop. The 32 and 16px renditions are repeated at 128px, nearest-neighbor, to judge their pixels |
| `candidate-a.png`, `candidate-b.png`, `candidate-c.png` | Round 1 candidates, kept for reference |
| `candidate-{a,b,c}-menubar-idle@2x.png`, `…-awake@2x.png`, `preview.png` | Round 1 menu bar studies and sheet. Reference only: the menu bar icon is decided (below) |

### Round 1 (summary)

- **A, lamp in the notch** (chosen direction): the tile is the screen at night (`#262B38`, a dim step of the ink ramp), the notch hangs from its top edge in hardware black, and one amber lamp sits in its left wing, where the collapsed notch draws its first glyph. *An agent living in your notch, and the light is on.* Weaknesses: a small tab over a large empty lower body, and the lamp shrinks to about 3px at 32 and under 2px at 16, where it blurs into the black.
- **B, lid closed, still awake**: a closed MacBook front with a lamp above it. Reads as a sunrise over a laptop. Dropped.
- **C, v1 flattened**: flat amber crescent and ink `>_`. Sharpest at 16px but says nothing about the notch, and a moon means sleep. Dropped as the app icon; its menu bar glyph is v1's and stays.

### Round 2: refining A

The owner chose A and asked for it more minimal. Each refinement is exactly three flat shapes, tile, notch and lamp, and changes three things against A:

- **No flares.** At icon scale the concave flares were clipped by the tile corners into small nubs, and they vanish below 128px. The notch has square shoulders. Where it is wider than the tile's straight top edge (452 of 824), its shoulders follow the tile's corner curve, as a real notch sits in the screen's rounded corner.
- **A bigger notch and lamp**, sized so the lamp is still a 2–3px dot at 16px.
- **One placement rule for the lamp:** it sits the same distance from the notch's left side, top and bottom. It stays in the left wing, where the first glyph is drawn.

| | Notch (w × h, bottom radius, on the 824 body) | Lamp diameter | Lamp at 32 / 16px | Reads as |
|---|---|---|---|---|
| A (round 1) | 452 × 212, r 84, flares 30 | 92 | 3 / 1.4px, blurs into the black | A tab over an empty tile |
| a1, wider notch | 512 × 300, r 112 | 128 | 4 / 2px | A, cleaned up. Still two thirds empty |
| **a2, notch to the middle** | **600 × 412, r 160** | **184** | **5.8 / 2.9px** | **Notch above, screen below, in equal halves** |
| a3, close-up | 648 × 492, r 200 | 208 | 6.5 / 3.3px | A window or a camera more than a notch |

All three keep A's tile (`#262B38`), `#000` for the notch and `#E0A84A` for the lamp.

### Recommendation: a2

- **App icon: a2, "notch to the middle".** The notch hangs exactly to the tile's center line, so the icon is two equal fields instead of a small tab over empty space, which fixes A's main weakness without adding anything. It is still clearly a notch: wide, flat-bottomed, flush with the top edge. The lamp is twice A's size, so it survives at 32px as a round amber dot and at 16px as an amber pixel inside a black block, which is the silhouette that matters in Finder lists and Spotlight. a3 is a little stronger at 16px but stops reading as a notch; a1 is the safest but keeps most of A's empty field.
- **Menu bar: v1's crescent + `>_`, unchanged** (decided). On notch Macs the product lives in the notch itself, so a notch glyph beside the real notch would be redundant, and at 18pt it reads as a tray.

### Final: a2 with a square cell

The owner approved a2 with one change: the round lamp becomes the grid's **cell**, the notch design's signature (section 6). Everything else is a2: tile `#262B38`, notch `#000` 600 × 412 with bottom radius 160 and square shoulders, flat solid colors, no gradient or glow, the 824/1024 body and the neutral contact shadow.

- **The cell:** `#E0A84A`, side 184 (a2's lamp diameter), corner radius 46, i.e. 25% of the side like the 6pt cell's 1.5. Same placement rule as the lamp: equal distance (114) from the notch's left side, top and bottom. About 5.75px at 32 and 2.9px at 16, where it stays a distinct amber block inside the black notch.
- **One cell, not a strip.** A tiny strip of 2–3 faint ink cells (`cell1`, `cell2`) leading into the amber cell was rendered and compared at 1024/128/32/16px. It reads well at 128px, but the cells have to shrink to fit (120–144 instead of 184): at 32px the gaps close, and at 16px the strip smears into one grey-to-amber bar. The single cell is the clearest at 16–32px and the most minimal.
- **Shipped:** ported into `scripts/make-icon.swift` (replacing the v1 drawing). Regenerate from the project root with `swift scripts/make-icon.swift`, which writes `build/AppIcon-1024.png` and `Resources/AppIcon.icns` (all ten renditions, 16–512 @1x/@2x), then `cp build/AppIcon-1024.png docs/icon.png`.
- **Menu bar:** unchanged, v1's crescent + `>_`.

---

## 15. Checklist

- [x] Direction written, and every section follows it
- [x] All spacing on the 4pt grid. Rows 32, bands `notchH`, gaps 4/8/12/16, cell pitch 8 (6 + 2) and 14 (10 + 4)
- [x] Strips, titles, tool names and durations each sit in one aligned column (fixed 94 strip, 48 duration column)
- [x] One ink ramp, three text roles, one accent (amber means you), toned semantic colors. The five cell steps come from the same ramp, about 20 L* apart
- [x] No green in the grid, no per-tool color
- [x] No hue gradients, gradient text, glows, colored shadows or blobs, in the UI or the icon
- [x] No emoji. Cells are drawn shapes, and panel icons stay SF Symbols at one size
- [x] SF Pro + SF Mono, weights 400/500, no uppercase tracked labels, no italic
- [x] RTL: time flows right to left, mirrored wings, rows and week card, isolates, Western digits, no mono on Arabic, zero tracking
- [x] No exclamation marks, no trailing periods on short strings, no unverified claims
- [x] Figures tabular, durations and countdowns in one format
- [x] Nested radii: shape 20 → row 12 at 8 inset; pill 14; card 12; cells 25% of their side
- [x] No looping motion at all. Cells change only when a minute passes or an event arrives. One curve. No animated layout, cells never move
- [x] Idle notch draws nothing. Drawing stops with the lid closed; counting doesn't
- [x] Activity history is local, counts only, 7 days, and can be cleared

## 16. Desktop widget (Phase 6)

The notch's live view on the desktop, for people who want it in sight without hovering. Same model, same cells, same rule for amber. It is a panel the app draws itself, not WidgetKit, because WidgetKit cannot update live (see [phase-6-desktop-widget.md](./phase-6-desktop-widget.md)).

- **Chrome:** the pill panel's: black (`Theme.notch`) with a 1pt hairline at 10% (20% with Increase Contrast), radius 20, the system window shadow. No other surface color, so the cards inside (week, usage) keep their contrast.
- **Small, 176 × 176, 16 inset:** headline (awake cell 8 + the hero title, wrapping to two lines, `+N` trailing), the minute grid of up to 3 sessions at a larger metric (9pt cells, 3pt gap, radius 2.25; 12 columns fill 141 of the 144 inside), then the fullest usage window (ring · `Provider window` · percent) or the awake line when usage is off.
- **Medium, 440 × 176:** headline with the usage wing trailing (40 with the 16 top inset), 3 session rows (the compact row: the tool name is dropped first), then a 24pt line: `+N more`, or the awake line.
- **Large, 440 × Expanded's body:** `ExpandedView` as is, growing with the sessions; the window keeps its top-left.
- **Headline:** what needs you first (`1 agent needs you`), then Paused, Low battery, Agents at work, All quiet. Amber only through the cell and the rows.
- **Place:** one level above the Finder's desktop icons, so windows cover it. Every Space; still in Mission Control and Show Desktop; not on full-screen Spaces. Default: top right of the visible frame, 24 in. Drags snap to 8 and stay inside the visible frame; the spot is stored per display as an offset from the screen's top-left.
- **Interaction:** a press that moves more than 3pt drags; otherwise it is a click (a row focuses its app, Settings opens the panel). Right-click or Control-click: Small, Medium, Large, Settings…, Hide desktop widget. The window never takes the keyboard.
- **Cost:** shares the notch's minute timer and pauses; the timer runs while the widget is visible, and a window covering it counts as not visible (`occlusionState`).

---

Part of this document's method: unslop by Damir Sokolovsky ([@heydamir](https://x.com/heydamir)), CC BY 4.0.
