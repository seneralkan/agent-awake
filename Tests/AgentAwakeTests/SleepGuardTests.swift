import Foundation
import Testing
@testable import AgentAwake

/// Pins v1 power behavior: grace period, ownership of the setting, battery floor, notifications, errors.
@MainActor
@Suite struct SleepGuardTests {
    let world = World()

    // MARK: Grace period

    @Test func blocksSleepWhileAnAgentRuns() {
        let guardian = world.makeGuard()
        world.launch("codex")
        guardian.tick()
        #expect(world.power.setCalls == [true])
        #expect(guardian.sleepDisabled)
        #expect(world.posts == [Language.en.t(.notifyBlocked)])
    }

    @Test func noAgentNeverTouchesTheSetting() {
        let guardian = world.makeGuard()
        guardian.tick()
        world.advance(120)
        guardian.tick()
        #expect(world.power.setCalls.isEmpty)
        #expect(!guardian.sleepDisabled)
    }

    @Test func keepsSleepBlockedForSixtySecondsAfterTheLastAgent() {
        let guardian = world.makeGuard()
        let pid = world.launch("codex")
        guardian.tick()
        world.quit(pid)

        world.advance(59)
        guardian.tick()
        #expect(world.power.setCalls == [true])

        world.advance(1) // exactly 60 s: no longer "recently active"
        guardian.tick()
        #expect(world.power.setCalls == [true, false])
        #expect(!guardian.sleepDisabled)
        #expect(world.posts.last == Language.en.t(.notifyRestored))
    }

    @Test func graceRestartsFromTheLastActiveTick() {
        let guardian = world.makeGuard()
        let pid = world.launch("codex")
        guardian.tick()
        world.advance(30)
        guardian.tick() // still active: grace restarts here
        world.quit(pid)
        world.advance(50)
        guardian.tick()
        #expect(world.power.setCalls == [true])
        world.advance(10)
        guardian.tick()
        #expect(world.power.setCalls == [true, false])
    }

    @Test func aQuickFollowUpWithinGraceDoesNotFlipTheSetting() {
        let guardian = world.makeGuard()
        let first = world.launch("codex")
        guardian.tick()
        world.quit(first)
        world.advance(40)
        guardian.tick()
        world.launch("codex")
        world.advance(5)
        guardian.tick()
        world.advance(55)
        guardian.tick()
        #expect(world.power.setCalls == [true])
    }

    @Test func disablingTheSwitchGivesSleepBackImmediately() {
        let guardian = world.makeGuard()
        world.launch("codex")
        guardian.tick()
        guardian.enabled = false // didSet ticks
        #expect(world.power.setCalls == [true, false])
        #expect(world.defaults.object(forKey: "enabled") as? Bool == false)
        guardian.tick()
        #expect(world.power.setCalls == [true, false])
    }

    // MARK: Ownership

    @Test func neverUndoesAManualDisablesleep() {
        world.power.sleepDisabled = true // set by the user, not by us
        let guardian = world.makeGuard()
        guardian.tick()
        #expect(world.power.setCalls.isEmpty)
        #expect(guardian.sleepDisabled)

        let pid = world.launch("codex")
        guardian.tick() // already disabled: we don't take it over
        world.quit(pid)
        world.advance(120)
        guardian.tick()
        #expect(world.power.setCalls.isEmpty)
        #expect(world.power.sleepDisabled)
    }

    @Test func cleansUpAfterACrashWhileSleepWasDisabled() {
        world.defaults.set(true, forKey: "ownsSetting") // persisted by a previous run that crashed
        world.power.sleepDisabled = true
        let guardian = world.makeGuard()
        guardian.tick()
        #expect(world.power.setCalls == [false])
        #expect(world.defaults.bool(forKey: "ownsSetting") == false)
        #expect(world.posts == [Language.en.t(.notifyRestored)])
    }

    @Test func ownershipIsPersistedWhenWeTakeTheSetting() {
        let guardian = world.makeGuard()
        world.launch("codex")
        guardian.tick()
        #expect(world.defaults.bool(forKey: "ownsSetting"))
    }

    @Test func restoreOnQuitOnlyWhenWeOwnIt() {
        let guardian = world.makeGuard()
        world.launch("codex")
        guardian.tick()
        guardian.restore()
        #expect(world.power.setCalls == [true, false])

        let other = World()
        other.power.sleepDisabled = true
        let manual = other.makeGuard()
        manual.restore()
        #expect(other.power.setCalls.isEmpty)
    }

    @Test func aStaleOwnershipFlagNeverUndoesALaterManualSetting() {
        let first = world.makeGuard()
        let pid = world.launch("codex")
        first.tick() // we take the setting
        world.quit(pid)
        // Crash or power loss: `restore()` never runs, and the setting is off again before the next launch.
        world.power.sleepDisabled = false
        let second = world.makeGuard()
        world.advance(300)
        second.tick()
        world.power.sleepDisabled = true // later, the user's own `pmset disablesleep 1`
        world.advance(5)
        second.tick()
        #expect(world.power.setCalls == [true])
        #expect(world.power.sleepDisabled)
    }

    @Test func externallyReenabledSleepIsTakenAgain() {
        let guardian = world.makeGuard()
        world.launch("codex")
        guardian.tick()
        world.power.sleepDisabled = false // someone ran `pmset disablesleep 0`
        guardian.tick()
        #expect(world.power.setCalls == [true, true])
    }

    // MARK: Failures

    @Test func failureWithoutPermissionAsksForSetup() {
        world.power.setSucceeds = false
        world.power.permission = false
        let guardian = world.makeGuard()
        world.launch("codex")
        guardian.tick()
        #expect(guardian.lastError == .permissionNeeded)
        #expect(!guardian.hasPermission)
        #expect(!guardian.sleepDisabled)
        #expect(world.posts.isEmpty)
        #expect(world.defaults.bool(forKey: "ownsSetting") == false)
    }

    @Test func failureWithPermissionReportsPmset() {
        world.power.setSucceeds = false
        let guardian = world.makeGuard()
        world.launch("codex")
        guardian.tick()
        #expect(guardian.lastError == .pmsetFailed)

        world.power.setSucceeds = true
        guardian.tick()
        #expect(guardian.lastError == nil)
        #expect(guardian.sleepDisabled)
    }

    @Test func installPermissionReportsTheDialogError() {
        world.power.installError = "User canceled."
        world.power.permission = false
        let guardian = world.makeGuard()
        guardian.installPermission()
        #expect(guardian.lastError == .installFailed("User canceled."))
        #expect(!guardian.hasPermission)
    }

    // MARK: Battery floor

    @Test func batteryBelowFloorAllowsSleep() {
        world.power.batteryStatus = BatteryStatus(onBattery: true, percent: 19)
        let guardian = world.makeGuard() // default floor 20
        world.launch("codex")
        guardian.tick()
        #expect(guardian.batteryBlocked)
        #expect(guardian.batteryPercent == 19)
        #expect(guardian.onBattery)
        #expect(world.power.setCalls.isEmpty)
    }

    @Test func batteryAtFloorStillBlocks() {
        world.power.batteryStatus = BatteryStatus(onBattery: true, percent: 20)
        let guardian = world.makeGuard()
        world.launch("codex")
        guardian.tick()
        #expect(!guardian.batteryBlocked)
        #expect(world.power.setCalls == [true])
    }

    @Test func lowChargeOnPowerAdapterStillBlocks() {
        world.power.batteryStatus = BatteryStatus(onBattery: false, percent: 5)
        let guardian = world.makeGuard()
        world.launch("codex")
        guardian.tick()
        #expect(!guardian.batteryBlocked)
        #expect(world.power.setCalls == [true])
    }

    @Test func droppingBelowFloorReleasesWithBatteryNotice() {
        let guardian = world.makeGuard()
        world.launch("codex")
        world.power.batteryStatus = BatteryStatus(onBattery: true, percent: 50)
        guardian.tick()
        world.power.batteryStatus = BatteryStatus(onBattery: true, percent: 15)
        world.advance(5)
        guardian.tick()
        #expect(world.power.setCalls == [true, false])
        #expect(world.posts.last == Language.en.t(.notifyBattery))
    }

    @Test func raisingTheFloorReleasesImmediately() {
        world.power.batteryStatus = BatteryStatus(onBattery: true, percent: 25)
        let guardian = world.makeGuard()
        world.launch("codex")
        guardian.tick()
        guardian.batteryFloor = 30 // didSet ticks
        #expect(world.power.setCalls == [true, false])
        #expect(world.defaults.integer(forKey: "batteryFloor") == 30)
    }

    // MARK: Notifications and settings

    @Test func notificationsOffPostsNothing() {
        world.defaults.set(false, forKey: "notifications")
        let guardian = world.makeGuard()
        world.launch("codex")
        guardian.tick()
        #expect(world.power.setCalls == [true])
        #expect(world.posts.isEmpty)
    }

    @Test func defaultsMatchV1() {
        let guardian = world.makeGuard()
        #expect(guardian.enabled)
        #expect(guardian.notificationsEnabled)
        #expect(guardian.batteryFloor == 20)
        #expect(SleepGuard.batteryFloorOptions == [10, 20, 30])
    }

    // MARK: Panel hero state

    @Test func heroState() {
        let guardian = world.makeGuard()
        guardian.tick()
        #expect(guardian.heroState == .idle)

        world.power.permission = false
        world.power.setSucceeds = false
        world.launch("codex")
        guardian.tick()
        #expect(guardian.heroState == .waiting) // agents present, sleep not blocked

        world.power.setSucceeds = true
        guardian.tick()
        #expect(guardian.heroState == .working)

        world.power.batteryStatus = BatteryStatus(onBattery: true, percent: 5)
        guardian.tick()
        #expect(guardian.heroState == .battery)

        guardian.enabled = false
        #expect(guardian.heroState == .paused)
    }
}
