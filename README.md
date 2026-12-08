<p align="center">
  <img src="docs/icon.png" width="128" alt="AgentAwake icon">
</p>

<h1 align="center">AgentAwake</h1>

<p align="center">
  <b>Your agents live in the notch. Close the lid, they keep working.</b><br>
  A tiny native macOS app that shows, in the notch or on your desktop, what each AI coding agent is doing, which one needs you, and how much of your usage limit is left. While an agent works, your Mac stays awake, even with the lid closed, and sleep comes back when the work is done.
</p>

<p align="center">
  macOS 14+ · Apple silicon & Intel · No network access · 6 languages · MIT
</p>

<p align="center">
  <img src="docs/notch-expanded.png" width="520" alt="The expanded notch: agent sessions with their activity strips, the last 7 days of agent time, usage limits and the awake status">
</p>

Works with **Claude Code**, **Codex**, **Cursor**, **gemini**, **aider** and **opencode**. Pure Swift and SwiftUI, no dependencies, no telemetry.

> On macOS 13? AgentAwake 2 needs macOS 14. Use [v1.1.1](https://github.com/seneralkan/agent-awake/releases/tag/v1.1.1), which keeps the Mac awake the same way, without the notch.

---

## What it does

### Your agents in the notch

Each agent session gets a row, and each row is a strip of cells, one per minute. A cell gets brighter the more that agent did in that minute. Nothing loops or pulses: a cell changes only when a minute passes or the agent does something.

<p align="center">
  <img src="docs/notch-collapsed.png" width="420" alt="The collapsed notch: a small grid of agent activity next to the notch, with a usage ring on the other side">
</p>

**Reading a cell**

| Cell | Meaning |
|---|---|
| Empty | Not working in that minute |
| Dim | Working, but nothing visible happened (thinking, streaming, a long tool call) |
| Brighter, up to white | Busier: 1–4, 5–14, or 15 or more events in that minute (prompts, tool calls, file writes) |
| Amber | **Needs you**: a permission prompt or a question. One amber cell per minute it has been waiting |
| Red | The session failed, or has made no progress for 10 minutes |

Amber is the only accent color, and it means one thing: something is waiting for you. Rows that need you sort to the top.

- **Collapsed:** up to 3 sessions × the last 6 minutes next to the notch, and the fullest usage limit on the other side. With more sessions you see `+N`. When no agent is active, nothing is drawn.
- **Hover to peek:** one row per session with its last 12 minutes, name, tool, state and duration.
- **Click to expand:** all sessions, a **Last 7 days** heatmap of agent time per hour, your Claude and Codex usage limits, and whether the Mac is being kept awake. Click a session to jump to its terminal or IDE.
- **Live activities:** the notch opens on its own for 3 seconds when a session needs approval or input, finishes, or fails, and when a usage window reaches 80% or 95%.
- **No notch?** On external displays and older Macs, a small draggable pill at the top of the screen shows the same grid. Or keep it in the menu bar only.

<p align="center">
  <img src="docs/notch-peek.png" width="440" alt="Peek: one row per session with a 12-minute activity strip">
  &nbsp;
  <img src="docs/notch-needs-you.png" width="440" alt="A live activity: a session needs approval to run Bash">
</p>

### On your desktop, too

Turn on **Desktop widget** in Settings and the same live view sits on your desktop, under your windows, like a system widget. It updates the minute a cell changes, as the notch does, and stops drawing while a window covers it. Off by default.

<p align="center">
  <img src="docs/desktop-small.png" width="224" alt="The Small desktop widget: one agent needs you, a minute grid of three sessions and the Codex weekly limit at 84%">
  <img src="docs/desktop-medium.png" width="488" alt="The Medium desktop widget: three session rows with their activity strips, state and duration">
</p>

| Size | Shows |
|---|---|
| **Small** | What needs you, a minute grid of your busiest sessions, your fullest usage limit |
| **Medium** | Up to three session rows with their last 12 minutes. Click one to jump to its terminal or IDE |
| **Large** | Everything the expanded notch shows: every session, the last 7 days, usage limits |

Drag it anywhere: it snaps to an 8-point grid and remembers its spot on each display. Right-click to change the size, open Settings or hide it.

### Usage limits, from files already on your Mac

| Provider | Windows | Where the numbers come from |
|---|---|---|
| Claude | 5 hours, 7 days | Claude Code's own cached usage in `~/.claude.json`, shown with its age |
| Codex | 5 hours, weekly | The `rate_limits` Codex writes into its session files under `~/.codex/sessions` |
| Cursor | Billing month, in dollars (`$12.14 / $80`) | The spend Cursor caches for usage-based plans in its own settings database, shown with its age |

No sign-in, no Keychain access, no network requests. Each tool refreshes its own numbers; AgentAwake only reads what is already there. When a tool hasn't been used since its windows reset, the card says `no data since 12 Apr` instead of showing stale numbers. Request-based Cursor plans and plans without a spend limit don't cache a spend, so they aren't shown.

### Keeping the Mac awake, even with the lid closed

You start a long Claude Code or Codex run, close your MacBook and walk away. macOS goes to sleep, the agent freezes mid-task, and you come back to nothing.

The usual fix is to remember to type this before closing the lid:

```bash
sudo pmset -a disablesleep 1
```

…and to remember to turn it off afterwards, or your Mac never sleeps again and cooks itself in your bag.

`caffeinate`, Amphetamine-style toggles and power assertions **don't help here**. They stop *idle* sleep, but closing the lid triggers sleep anyway. `disablesleep` is the only switch that covers the lid.

AgentAwake flips that switch for you, only while it's needed:

| Situation | Sleep |
|---|---|
| A Claude Code session is working on a prompt | Blocked, the lid can be closed |
| A session needs you (permission prompt or question) | Normal: it can't continue until you answer, and it shows in amber |
| Claude Code is open, no turn running (or a turn just finished) | Normal |
| A Codex turn is running | Blocked |
| A Cursor agent is writing its session files | Blocked |
| A `gemini`, `aider` or `opencode` process is running | Blocked |
| No agents | Normal |
| On battery below your floor (10, 20 or 30%) | Normal, this always wins |
| **Block sleep while agents work** is off | Normal |

Sleep comes back 60 seconds after the last agent stops, so a quick follow-up prompt doesn't flip the setting back and forth. A session that has been silent for 3 hours stops counting, so a crashed or forgotten session can't keep the Mac awake forever.

### The menu bar

The moon in the menu bar is always there, notch or not. Its panel shows the same status with the main switch, the two setup steps until they're done, and three cards (Sessions, Usage and Settings) that open and close with a click on their title. Only Sessions is open at first, and the panel remembers what you leave open. A closed card keeps a one-line summary: the session count, or your fullest usage window.

<p align="center">
  <img src="docs/screenshot.png" width="340" alt="AgentAwake menu bar panel">
</p>

| Menu bar icon | Meaning |
|---|---|
| moon | Sleep works normally |
| moon + `>_` | An agent is working, so sleep is blocked |

## Features

- **Knows when an agent is working, not just open.** It follows each session's state (working, needs you, done, failed) from hooks and session files, instead of only checking whether a process exists.
- **Lid-close safe.** Uses `pmset disablesleep`, the only setting that survives closing the lid.
- **Gives sleep back.** 60 seconds after the last agent stops, sleep is restored, with an optional notification.
- **Never fights you.** It only reverts a setting it made. If you ran `pmset disablesleep 1` yourself, it leaves it alone.
- **Crash-safe.** It remembers that it owns the setting. After a crash or force-quit, the next launch gives sleep back once no agent is working.
- **Battery floor.** On battery below 10, 20 or 30% (default 20), sleep is allowed again so a closed laptop doesn't drain to zero.
- **One password prompt, ever.** A sudoers rule that allows exactly `pmset -a disablesleep 0` and `1`, nothing else.
- **No network.** AgentAwake 2.0 contains no networking code. No telemetry, no analytics, no update checks.
- **Light on battery.** No drawing while the lid is closed or the display sleeps, and nothing animates in a loop.
- **6 languages:** English, Türkçe, 中文, हिन्दी, Español, العربية. Follows your macOS language, switchable from the menu. Arabic is laid out right to left, and the activity grid flows right to left with it.

## Privacy: what it reads and writes

**Network: none.** AgentAwake 2.0 makes no network connections. You can check this with a firewall such as LuLu or Little Snitch, or with `nettop -p $(pgrep -x AgentAwake)`.

**Reads**

| What | Why |
|---|---|
| Running processes (names and executable paths, via `libproc`) | Detect agents |
| `~/.claude/sessions/*.json` | Claude Code session state, title, folder and process id. The `*.key` files next to them are never read |
| `~/Library/Application Support/AgentAwake/events/*.jsonl` | Events written by AgentAwake's own hook (below) |
| `~/.claude.json` | Only the `cachedUsageUtilization` key is used, for Claude usage. Never written, logged or copied |
| `~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl` | Codex turn start and end markers, timestamps and `rate_limits`. Nothing from them is stored |
| `~/.cursor/projects/*/agent-transcripts/…` and `…/sdk-agent-store/*/agents/agent-*/store.db-wal` | Modification times only, to see whether a Cursor agent is working. The contents are not read |
| `~/Library/Application Support/Cursor/User/globalStorage/state.vscdb` | Opened read-only, at most once a minute. Only two keys are read: `aiSettings.enterprisePlanUsageSnapshot` (the month's spend and limit) and `cursorAuth/stripeMembershipType` (the plan name). Login tokens and everything else in it are never read |
| Battery level and lid state (IOKit) | Battery floor, and the "awake with the lid closed" line |

**Writes**

| Path | When | What |
|---|---|---|
| `/etc/sudoers.d/agentawake` | Once, at setup, with your password | The one-line `pmset` rule shown in [First run](#first-run) |
| `~/.claude/settings.json` | When you set up the Claude Code hooks | Adds AgentAwake's hook entries and keeps everything else. A backup is saved first as `settings.json.agentawake-backup` |
| `~/.codex/hooks.json` | Only if you turn on the optional Codex hook | One `PermissionRequest` entry |
| `~/Library/Application Support/AgentAwake/claude-hook.sh` | At hook setup | The hook script, about 35 lines of POSIX shell and `sed`. Read it, it's short |
| `~/Library/Application Support/AgentAwake/events/` | By the hook script, while sessions run | One JSON line per hook event (see below). A session's file is deleted when the session ends, and any file untouched for 24 hours is deleted |
| `~/Library/Application Support/AgentAwake/activity.json` | At most once a minute | Agent-minutes per hour for the last 7 days. Dates and numbers only. **Clear activity history** in Settings deletes it |
| `~/Library/Preferences/com.jarvis.AgentAwake.plist` | When you change a setting | Your preferences |
| The system `disablesleep` setting | While an agent works | Through `pmset`, as described above |

**What the hook records.** For each Claude Code hook event, one line with the time, the event name, the working folder, and depending on the event the tool name (`Bash`, `Edit`…), the notification type, the error type or the end reason. Never your prompt, the tool's input or output, notification text or Claude's replies. This is covered by tests that feed those fields into the script and check they never reach the file.

## Install

### Homebrew

```bash
brew tap seneralkan/tap
brew trust seneralkan/tap        # Homebrew 7+ asks you to trust third-party taps once
brew install --cask agentawake
```

#### Upgrading from 1.x

`brew upgrade --cask agentawake` takes you to 2.0, which needs macOS 14 or later. If the upgrade stops with `sudo: sorry, you are not allowed to preserve the environment`, the 1.x cask's uninstall step ran into AgentAwake's own sudoers rule. Remove the rule and upgrade again. 2.0 asks you to set it up again on first launch:

```bash
sudo rm /etc/sudoers.d/agentawake
brew upgrade --cask agentawake
```

If you tried the beta, switch to the stable cask: `brew uninstall --cask agentawake@beta && brew install --cask agentawake`.

The first-launch note below applies to Homebrew installs too.

### Download

Grab `AgentAwake-x.y.z.zip` from [Releases](https://github.com/seneralkan/agent-awake/releases), unzip it, and drag `AgentAwake.app` to `/Applications` (or `~/Applications`).

#### "Apple could not verify AgentAwake…"

Releases are not yet signed with an Apple Developer ID or notarized, so macOS blocks the first launch. You only need to do one of these once:

**Option A: System Settings**

1. Open `AgentAwake.app` once and dismiss the warning.
2. Go to **System Settings → Privacy & Security**, scroll down, and click **Open Anyway** next to the AgentAwake message.
3. Confirm with your password. From now on it opens normally.

**Option B: Terminal**

```bash
xattr -dr com.apple.quarantine /Applications/AgentAwake.app
```

This removes the "downloaded from the internet" flag, so the app opens without the warning.

> On macOS 15 (Sequoia) and later, the old *right-click → Open* trick no longer bypasses this warning. Use one of the options above.
>
> Building from source avoids the warning entirely, because locally built apps aren't quarantined.

### Build from source

Requires the Xcode Command Line Tools (`xcode-select --install`). Full Xcode is not needed.

```bash
git clone https://github.com/seneralkan/agent-awake.git
cd agent-awake
./scripts/build.sh --install     # universal build → ~/Applications/AgentAwake.app, then launches it
```

### macOS 13

AgentAwake 2 requires macOS 14 (Sonoma). The Homebrew cask won't install 2.0 on macOS 13, and an installed 1.x keeps working. To install fresh, download [v1.1.1](https://github.com/seneralkan/agent-awake/releases/tag/v1.1.1).

## First run

Click the moon in the menu bar, then:

1. **Allow sleep control → Set up.** Enter your password once. This writes `/etc/sudoers.d/agentawake`:
   ```
   <you> ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1
   ```
   The rule is checked with `visudo` before it's installed. It allows those two exact commands and nothing else.
2. **Claude Code hooks → Set up** (recommended). This is what lets the notch show *needs approval*, *done* and *failed*, and lets an idle session stop blocking sleep. See [Claude Code hooks](#claude-code-hooks).
3. **Launch at login**, so you never have to think about it again.

**Optional: Codex "needs you".** Codex doesn't record approval requests in its session files. If you want Codex sessions to turn amber when they wait for an approval, turn on the Codex hook in Settings. It adds one `PermissionRequest` entry to `~/.codex/hooks.json`, and Codex asks you once (in `/hooks`) to trust it.

Upgrading from 1.x: if you had set up the hooks, AgentAwake moves them to the 2.0 event set at launch. You don't need to do anything.

## How it works

### Detecting agents

| Agent | Source | Working means |
|---|---|---|
| Claude Code | Hook events, plus `~/.claude/sessions/*.json` | A turn is running (`UserPromptSubmit` → `Stop`). Without hooks, the session file's `busy` / `idle` status; Claude Code versions without that file count while the process runs |
| Codex | The `codex` process, plus its newest `rollout-*.jsonl` | `task_started` → `task_complete`. Every new line in the rollout is activity. Older CLIs without turn markers count while the process runs |
| Cursor | Session files under `~/.cursor/projects` | A transcript or agent store was written in the last 90 seconds. Each write is activity |
| gemini, aider, opencode | Process name | The process is running |

The notch reacts to file changes through FSEvents, within about a second. The keep-awake decision runs on a separate 5-second poll.

The process match is exact and case-sensitive on purpose: the Claude **desktop app** (`Claude`) is not counted, but Claude Code sessions it launches (`claude`) are. Native installs whose process name is a version number are resolved from their path (`…/claude/versions/…`, `…/cursor-agent/versions/…/node`).

### Claude Code hooks

Setting up the hooks merges these entries into `~/.claude/settings.json`, all with `"async": true` so Claude Code never waits for them:

| Hook | Effect |
|---|---|
| `SessionStart` | Session folder |
| `UserPromptSubmit`, `PreToolUse`, `PostToolUse` | Working, and an activity tick |
| `PostToolUseFailure` | Activity tick. Three in a row: *No progress* |
| `PermissionRequest`, `Notification` | Needs you (approval or input) |
| `Stop` | Done |
| `StopFailure` | Failed |
| `SessionEnd` | The session's event file is deleted |

Your own hooks and settings are kept, even in the same entry. Running setup again is harmless. Note that the file is rewritten as pretty-printed JSON with sorted keys.

States change on their own too: a working session with no event for 10 minutes shows *No progress*, *Done* turns into *Idle* after 10 minutes, and any session silent for 3 hours stops keeping the Mac awake.

### Owning the sleep setting

- AgentAwake runs `sudo -n /usr/bin/pmset -a disablesleep 1` when an agent starts working and `… 0` when it's done. `-n` means sudo fails instead of prompting if the rule is missing.
- It records that it turned the setting on (`ownsSetting`). It only ever turns off a setting it turned on itself.
- That record survives a crash. On the next launch, if no agent is working, sleep is given back. Quitting the app normally also gives sleep back.
- The battery floor is checked on every poll. Below it, on battery, sleep is allowed again even while agents work.

## Configuration

Everything common is in the menu. Which process names count as agents can be changed with `defaults`:

```bash
# Exact, case-sensitive process names
defaults write com.jarvis.AgentAwake processNames -array claude codex gemini aider opencode cursor-agent

# Back to the default list
defaults delete com.jarvis.AgentAwake processNames
```

## FAQ

**Is it safe to leave a MacBook working with the lid closed?**
Mostly a question of heat and battery. A Mac working with the lid closed inside a bag gets hot, so leave it on a desk, ideally plugged in. The battery floor re-enables sleep, but a heavy run can still use a lot of battery before it kicks in. Lid-closed behavior can also vary a little between Mac models and macOS versions, so try it once before trusting it with an overnight run.

**Does `disablesleep` affect anything else?**
Yes, it is system-wide. While it's on, the Mac won't sleep for any reason, including Apple menu → Sleep. The display still turns off and the screen still locks. AgentAwake turns it on only while an agent works.

**Why does it need a sudoers rule?**
`pmset disablesleep` needs root. The rule lets AgentAwake run exactly two commands, `pmset -a disablesleep 0` and `pmset -a disablesleep 1`, without asking for your password every time. It can't run anything else as root.

**Why not just use `caffeinate` or Amphetamine?**
They prevent idle sleep, which is a different thing. Closing the lid puts the Mac to sleep regardless of power assertions. `disablesleep` is the switch that covers the lid.

**My Mac has no notch, or I use an external display.**
Choose **Pill** in Settings to get a small draggable bar at the top of the screen with the same grid, or **Menu bar only**. The pill shows on the display with the active menu bar. You can also turn the notch off entirely.

**Is the desktop widget a real macOS widget?**
No. AgentAwake draws it itself, on the desktop layer under your windows. A WidgetKit widget can't update live (macOS refreshes widgets on a budget, about once a minute at best) and sharing data with it needs an App Group, which in practice means a paid Apple Developer signing identity. You add it from AgentAwake's Settings instead of the Edit Widgets gallery. It is off by default.

**Does it slow down Claude Code?**
The hooks are `async`, so Claude Code doesn't wait for them, and each one appends a single line to a file.

**Why is my Claude usage a few minutes old?**
AgentAwake shows the figures Claude Code last cached in `~/.claude.json`, with their age. It doesn't ask Anthropic's servers itself, so it's only as fresh as Claude Code's last check.

**Why doesn't Codex ever turn amber?**
Codex doesn't write approval requests to its session files. Turn on the optional Codex hook (see [First run](#first-run)).

**Does it work with Cursor?**
Cursor agents are detected and shown, including runs inside the IDE. On a usage-based plan, the month's spend against your limit shows in the usage card. Cursor updates that number when it refreshes its own usage view. One Cursor run can occasionally show up as two rows, because Cursor's transcript and agent store use different ids for the same run.

**Does it send anything anywhere?**
No. There is no networking code in 2.0.

## Uninstall

With Homebrew:

```bash
brew uninstall --cask agentawake          # removes the Claude Code hooks, gives sleep back, deletes the sudoers rule
brew uninstall --zap --cask agentawake    # the same, plus app data and preferences
```

Manually:

```bash
~/Applications/AgentAwake.app/Contents/MacOS/AgentAwake --uninstall-hooks   # removes only AgentAwake's Claude Code and Codex hooks
pkill -x AgentAwake
rm -rf ~/Applications/AgentAwake.app "$HOME/Library/Application Support/AgentAwake"
sudo rm /etc/sudoers.d/agentawake
sudo pmset -a disablesleep 0
defaults delete com.jarvis.AgentAwake
```

`--uninstall-hooks` (which `brew uninstall` runs for you) also removes the optional Codex hook from `~/.codex/hooks.json`.

## How it compares

There are good lid-awake apps, such as [Sleepless](https://github.com/Aboudjem/Sleepless), [StayAwake](https://github.com/TY-teo/StayAwake), [LidAwake](https://github.com/TurboKach/LidAwake), [Clolid](https://github.com/pixexid/Clolid) and [KeepingYouAwake](https://github.com/newmarcel/KeepingYouAwake) (idle sleep only). They are switches you turn on and off. AgentAwake follows what your agents are actually doing and gets out of the way.

Notch apps for AI agents are a growing category too. AgentAwake's take is that it is free and open source, makes no network connections, and keeps the Mac awake with the lid closed while your agents work.

## Development

```bash
swift build          # debug build
swift test           # unit tests (swift-testing), no real pmset, hooks or agents involved
./scripts/build.sh   # universal app bundle in build/AgentAwake.app
```

The Command Line Tools are enough for all three. See [CONTRIBUTING.md](CONTRIBUTING.md) for the project layout, design rules and visual checks.

## Roadmap

- **2.1: approve or deny from the notch.** `Allow once` and `Deny` for Claude Code permission prompts, through Claude Code's `PermissionRequest` hook. Off by default, behind its own setting. If AgentAwake isn't running or doesn't answer in time, Claude Code shows its own prompt as usual. No "always allow", nothing decided without a click.
- **Later: focus the exact tab** in terminals like tmux, Ghostty and iTerm, not just the app.

## Contributing

Issues and pull requests are welcome. Please read [CONTRIBUTING.md](CONTRIBUTING.md) first, especially the privacy rules. Changes are listed in [CHANGELOG.md](CHANGELOG.md).

## License

[MIT](LICENSE). The v2 visual design follows the **unslop** method by Damir Sokolovsky ([@heydamir](https://x.com/heydamir)), [CC BY 4.0](https://heydamir.design/unslop).
