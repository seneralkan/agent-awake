# Phase 6: Desktop widget

Back to [overview](./README.md).

**Status:** implemented on `v2` (2026-12-08), for the 2.0 beta. Manual checks still open: Stage Manager and the "Show widgets" settings, a real click from another app, and plugging and unplugging a display.

## Goal

Put the notch's live view on the desktop as a widget you can place anywhere. It should update as live as the notch does: the minute grid moves, a row turns amber the moment an agent needs you, and the usage rings fill.

## Decision: an app-drawn panel, not WidgetKit (2026-12-07)

We build a borderless panel that the app draws itself. It sits at desktop level, under normal windows, and reuses the notch's SwiftUI views. We do not build a WidgetKit extension. The reasons:

| | WidgetKit extension | App-drawn desktop panel (chosen) |
|---|---|---|
| Live | No. Timeline snapshots, and the system budgets `reloadTimelines` from the app. Updates come at best about once a minute per event, and nothing animates | Yes. It uses the same model, the same minute tick and the same animations as the notch |
| Build | Needs a separate `.appex` that SwiftPM cannot produce (`Package.swift` has one executable target), so an Xcode project or hand-packaging | Plain SwiftPM, a new file under `UI/Desktop/` |
| Signing | The sandboxed extension reads data through an App Group, which in practice needs a Team ID and the paid Developer Program. Releases are ad-hoc signed today (`scripts/build.sh:44`) | Nothing new |
| Data | Shared container and a serialized snapshot | Reads `NotchModel` directly, so there is no second source of truth |
| Shows up in the Edit Widgets gallery | Yes | No. It is turned on from the menu bar panel |

We revisit WidgetKit once Developer ID signing and notarization exist (see Follow-ups). The data is already on disk (`ActivityTimeline.liveStoreURL`, `ActivityTimeline.swift:86`), so a WidgetKit version could read a snapshot written by the app.

## Scope

**In**
- **Setting.** `Desktop widget` with the options Off, Small, Medium and Large. **Off by default.**
- **Three sizes,** named after the WidgetKit families so users recognize them:
  - **Small, about 170×170:** awake status (`AwakeStatus`), working and needs-you counts, the most critical usage ring (`NotchModel.mostCritical`).
  - **Medium, about 364×170:** up to 4 session rows with their minute grid (`SessionRowView`, `NotchLayout.peekRowCap`) and a `+N more` line.
  - **Large, about 364×382:** the expanded notch content: sessions, the 7-day week card, usage and the awake row (`ExpandedView`, `NotchViews.swift:370`).
- **Placement.** The window level sits just above the desktop icons, so normal windows cover it the way they cover system widgets. It shows on every Space and stays put in Mission Control and Show Desktop.
- **Position.** Drag it anywhere on its background. It snaps to an 8pt grid and is clamped to `visibleFrame`, and its position is stored per display (`CGDirectDisplayID`), the same way as `pillOffset` (`NotchModel.swift:44`).
- **Interaction:**
  - Clicking a session row focuses its host app (`NotchActions.focus`, `NotchViews.swift:64`).
  - The right-click menu offers Size, Hide desktop widget and Settings….
- **Amber still means only "needs you."** The card uses `Theme.card` with a 16pt radius, not the notch shape.
- **Idle.** Unlike the notch, the widget stays visible when idle and shows "No sessions" with the awake status and the week card. Like a system widget, it is always there.
- **Cost.**
  - Drawing stops while the widget is fully covered (`NSWindow.occlusionState`), while the display sleeps, while the screen is locked and while Reduce Motion is on. Reduce Motion stops the cell animations only.
  - The minute tick runs only while the widget is visible and at least one session is active.
- **Displays.** One widget, on a chosen display (default: the main screen). If that display goes away, the widget moves to the main screen and comes back when the display returns.
- **Polish.**
  - Six languages.
  - VoiceOver labels through `NotchAccessibility`.
  - Increase Contrast support.
  - A `--demo-desktop [small|medium|large]` flag.
  - `--render-screenshot` also renders the three sizes, for the README and the site.

**Out**
- WidgetKit and an Edit Widgets gallery entry (Follow-ups).
- More than one widget at the same time.
- Free resizing. There are three fixed sizes only.
- Apple Watch. See the deferred section below.

## Implementation steps

1. **Spike (half a day), before anything else.** Check on macOS 14 and 15, with a throwaway window at `CGWindowLevelForKey(.desktopIconWindow) + 1`:
   - It receives clicks and drags.
   - It stays visible with Stage Manager on and off, with "Show widgets on desktop" on and off, and with "Click wallpaper to reveal desktop" on.
   - It stays in place in Mission Control and Show Desktop.
   - It is absent in full-screen spaces.
   - `occlusionState` flips when a window covers it.

   Write the results into this file. If clicks fail at that level, fall back to `.normal` with `.stationary`, plus a "Keep above windows" toggle.
2. **Settings.** In `NotchSettings` (`NotchModel.swift:7`), add `desktopWidget: DesktopWidgetSize?` (key `desktop.size`), `desktopDisplay: UInt32?` and `desktopOrigin(display:)` / `setDesktopOrigin(_:display:)` (key prefix `desktop.origin.`).
3. **Geometry.** In `NotchGeometry.swift`, add `DesktopWidgetGeometry`: one size per `DesktopWidgetSize`, the default origin (top-right of `visibleFrame` with a 24pt inset), and `clamp` and `snap`. It is pure and unit-tested, like `PillGeometry` (`NotchGeometry.swift:144`).
4. **Views.** In `UI/Desktop/DesktopWidgetView.swift`, add `DesktopWidgetView(model:surface:size:)`. It composes the existing `SessionRowView`, `MoreLine`, `WeekCard`, `UsageCard`, `UsageRing` and `AwakeRow`. Copy no view code. Where a notch view assumes the notch shape or black background, add a parameter instead of a fork.
5. **Controller.** In `UI/Desktop/DesktopWidgetController.swift`:
   - It owns one `NSPanel`: borderless, non-activating, `collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]`, `isMovableByWindowBackground`. It is hosted in `FirstMouseHostingView` (`NotchController.swift:651`), so the first click works.
   - It observes `settings.desktopWidget`, screen changes and occlusion.
   - It shares the `NotchModel` with the notch. It gets its own `NotchSurface(mode: .expanded, shown: true)` so hover state is not shared.
6. **Minute tick.** Today the tick runs only while a notch window is shown (`NotchController.scheduleMinute`, `NotchController.swift:135`). ~~Move it into a `MinuteTicker`~~ As built: `NotchController` owns the desktop widget as one more surface, so the one timer and the pause reasons (`setPaused`) cover it with no new type. `scheduleMinute` also runs while the widget is visible (not occluded).
7. **Wiring.** In `AppDelegate.applicationDidFinishLaunching` (`App.swift:35`), create and start the `DesktopWidgetController` next to the `NotchController`. Add `--demo-desktop` next to `--demo-notch` (`App.swift:46`).
8. **Settings row.** In `PanelView.swift:323`, below "Screens without a notch", add a `SegmentPicker`: Off / S / M / L.
9. **Strings.** In `Localization.swift`, add `desktopWidget`, `hideDesktopWidget` and `sizeSmall/Medium/Large` in all six languages (`Localization.swift:661`).
10. **Renders and docs.**
    - `NotchSnapshot` renders the three sizes.
    - Add a README section and a site section (`docs/index.html`, `#notch` cards), a CHANGELOG entry and a new design.md §16 "Desktop widget".

## Acceptance criteria

- With the setting Off, no desktop window exists: `NSApp.windows` contains no desktop panel. Idle CPU is unchanged from 2.0 (0.0% in `top -l 3`).
- Small, Medium and Large render at their sizes ±1pt, and the content matches the Scope list above.
- A session turning `needsYou` shows amber in the widget within 1 s. That is the same `@Observable` path as the notch, checked with `--demo-desktop` and a state switch.
- The minute grid shifts once per wall-clock minute while visible. With the widget fully covered by a window, no minute timer is scheduled (unit test on `MinuteTicker` subscriber visibility). With the notch hidden and the widget visible, the timer still runs.
- A dragged position persists across relaunch per display and is always inside `visibleFrame` (unit tests for `clamp` and `snap`, including a 600pt-tall screen).
- Disconnecting the chosen display moves the widget to the main screen. Reconnecting it restores the stored position.
- Clicking a session row focuses its host app. Clicks reach other windows while the widget is shown (an event test like `NotchEventTests`).
- All new strings exist in the 6 languages. A test asserts that no key is missing, like the existing localization checks.
- `swift build` is clean, and `swift test` passes: 169 existing tests plus the new ones (180 in all as built).

## Risks and mitigations

| Risk | Mitigation |
|---|---|
| A desktop-level window does not get clicks, or Stage Manager hides it | Spike step 1 first, with the documented fallback to `.normal` + `.stationary` and a "Keep above windows" toggle |
| Users expect it in the Edit Widgets gallery | Name and docs say "desktop widget (drawn by AgentAwake)". The FAQ explains why it is not WidgetKit yet: live updates and no signing |
| Battery cost of an always-visible live view | Occlusion and sleep pauses. `GridLayerView` is already CALayer-based (`ActivityGrid.swift:47`). Measure with `top` while covered, idle and with 3 active sessions |
| Two tick timers drift apart, or a double `model.now` writer | One shared `MinuteTicker` (step 6). `model.now` is written only by the ticker |
| Shared hover or expanded state leaks between notch and widget | Separate `NotchSurface` per surface. Interaction state already lives there (`NotchModel.swift:130`) |
| A notch view hard-codes the notch background or width | Parameterize the specific view (step 4). The `--render-screenshot` renders of the notch must stay pixel-identical, checked against the current renders |

## Verification

1. `swift build && swift test`.
2. `.build/debug/AgentAwake --demo-desktop large`: drag it, relaunch, check the position, cover it with a window and check that no tick runs. A debug log line for the ticker is enough.
3. Turn it on in a real session with Claude Code running. Trigger a permission prompt and confirm the row turns amber in both notch and widget.
4. Plug and unplug an external display. Toggle Stage Manager.
5. `top -l 3 -pid <pid>` with the widget covered, visible and idle, and visible with active sessions.
6. Render screenshots for all three sizes in all languages and check the Arabic one right to left (`design.md §10`).

## Deferred: Apple Watch (decision 2026-12-07)

Not now. Kept here so the reasoning isn't lost:
- **No direct path from Mac to Watch.** WatchConnectivity works only between iPhone and Watch, and Mac notifications do not reach the Watch. A Watch version means an iOS app plus a watchOS app.
- **It needs a transport.** That would be CloudKit (Apple's iCloud, with no server of our own) or local Bonjour from Mac to iPhone, which only works on the same network. A haptic "needs you" alert needs CloudKit subscription pushes or APNs.
- **It conflicts with "No network code"** (README Decisions) and needs the paid Developer Program plus App Store or TestFlight distribution.
- **Preconditions to revisit:** Developer ID signing and notarization in place, and an explicit decision to relax the network rule to "no server of ours, network opt-in". Then write a separate design note covering a CloudKit private database, an opt-in setting, what is synced (state and counts only, never prompts or paths) and a complication or Smart Stack widget.

## Follow-ups

- WidgetKit version (gallery and interactive buttons) after Developer ID and notarization. It can read a snapshot the app writes to a shared container.
- Several widgets, or one per display, if users ask.

## Results (2026-12-08)

- **Level:** the window lists at layer −2147483602 (desktop icons + 1) and is on screen; normal windows cover it (a screenshot of the area shows the window above it, a capture of the widget's own window shows the content).
- **Clicks and drags:** tested by sending events through `NSApp.sendEvent` (`DesktopWidgetTests`): a click on a Medium row focuses that session, a drag moves the widget, snaps it and stores the offset, and a drag is never a click.
- **Cost:** `top` shows 0.0% CPU for `--demo-desktop large` while covered.
- **Chrome changed from the plan:** black like the pill panel instead of `Theme.card`, so the week and usage cards inside keep their contrast (design.md §16).
- **Still to check by hand:** Stage Manager on and off, "Show widgets on desktop" and "Click wallpaper to reveal desktop" (macOS 14 and 15), a real click while another app is active, unplugging the widget's display.
