import Foundation
import Testing
@testable import AgentAwake

/// Minute buckets, the 2-second rate limit, cell rules, the week store and `activity.json`.
@MainActor
@Suite struct ActivityTimelineTests {
    let world = World()

    init() {
        // 2026-12-04 10:00:00 UTC: a minute and hour boundary, so offsets are easy to read.
        world.clock = Date(timeIntervalSince1970: 1_796_378_400)
    }

    private func tick(_ timeline: ActivityTimeline, _ id: String = "s", at seconds: TimeInterval) {
        timeline.record(ActivityEvent(sessionID: id, at: world.clock + seconds, kind: .tick))
    }

    private func session(_ state: AgentState, id: String = "s", since: TimeInterval? = nil) -> AgentSession {
        AgentSession(id: id, tool: "claude", state: state, stateSince: since.map { world.clock + $0 })
    }

    @Test func stepsFollowTheDesignThresholds() {
        #expect(ActivityTimeline.step(ticks: 0, working: false) == 0)
        #expect(ActivityTimeline.step(ticks: 0, working: true) == 1)
        #expect([1, 4].map { ActivityTimeline.step(ticks: $0, working: true) } == [2, 2])
        #expect([5, 14].map { ActivityTimeline.step(ticks: $0, working: true) } == [3, 3])
        #expect([15, 30].map { ActivityTimeline.step(ticks: $0, working: true) } == [4, 4])
        #expect([0, 1, 15, 16, 45, 46, 90, 91].map(ActivityTimeline.weekStep) == [0, 1, 1, 2, 2, 3, 3, 4])
    }

    @Test func ticksLandInClockAlignedMinutes() {
        let timeline = world.makeTimeline()
        world.advance(150) // 10:02:30
        tick(timeline, at: -150) // 10:00:00
        tick(timeline, at: -91)  // 10:00:59
        tick(timeline, at: -90)  // 10:01:00
        tick(timeline, at: -1)   // 10:02:29
        let buckets = timeline.buckets(for: "s", now: world.clock)
        #expect(buckets.count == 12)
        #expect(buckets.suffix(3).map(\.ticks) == [2, 1, 1])
        #expect(buckets.suffix(3).allSatisfy { $0.working })
        #expect(buckets.prefix(9).allSatisfy { $0 == ActivityTimeline.Bucket() })
    }

    @Test func eventsCountOncePerTwoSecondSlotAndAtMostThirtyPerMinute() {
        let timeline = world.makeTimeline()
        world.advance(59)
        tick(timeline, at: -59) // 10:00:00
        tick(timeline, at: -58.5) // same slot
        tick(timeline, at: -58) // 10:00:01, same slot
        tick(timeline, at: -57) // 10:00:02, next slot
        #expect(timeline.buckets(for: "s", now: world.clock).last?.ticks == 2)
        for second in stride(from: 0.0, to: 60, by: 0.5) { tick(timeline, at: second - 59) }
        #expect(timeline.buckets(for: "s", now: world.clock).last?.ticks == ActivityTimeline.maxTicksPerMinute)
    }

    @Test func lateEventsLandInTheirOwnMinuteAndOldOnesAreDropped() {
        let timeline = world.makeTimeline()
        world.advance(300)
        tick(timeline, at: -200) // 10:01:40, read late at 10:05:00
        tick(timeline, at: -12 * 60) // outside the 12-minute window
        let buckets = timeline.buckets(for: "s", now: world.clock)
        #expect(buckets[buckets.count - 5].ticks == 1)
        #expect(buckets.reduce(0) { $0 + $1.ticks } == 1)
        // A clock running a little ahead lands in the current minute.
        tick(timeline, at: 90)
        #expect(timeline.buckets(for: "s", now: world.clock).last?.ticks == 1)
    }

    @Test func workingMinutesWithoutEventsAreCellOne() {
        let timeline = world.makeTimeline()
        timeline.observe([session(.working)], now: world.clock)
        world.advance(60)
        timeline.observe([session(.working)], now: world.clock)
        #expect(timeline.cells(for: session(.working), now: world.clock).suffix(3) == [.ink(0), .ink(1), .ink(1)])
    }

    @Test func amberCoversTheWaitAndClearsWhenAnswered() {
        let timeline = world.makeTimeline()
        tick(timeline, at: 5)
        timeline.observe([session(.working)], now: world.clock + 10)
        let waiting = session(.needsYou(.permission), since: 70) // 10:01:10
        for minute in 1...3 { timeline.observe([waiting], now: world.clock + Double(minute * 60 + 15)) }
        let now = world.clock + 195 // 10:03:15
        let cells = timeline.cells(for: waiting, now: now)
        #expect(cells.suffix(4) == [.ink(2), .needsYou, .needsYou, .needsYou])
        #expect(timeline.buckets(for: "s", now: now).suffix(3).allSatisfy { $0.needsYou })
        // Answered: back to the ink step of the events (no amber left anywhere).
        let answered = session(.working, since: 190)
        #expect(!timeline.cells(for: answered, now: now).contains(.needsYou))
        #expect(timeline.cells(for: answered, now: now).suffix(4) == [.ink(2), .ink(0), .ink(0), .ink(0)])
    }

    @Test func failedAndStuckShowRedOnlyInTheNewestCell() {
        let timeline = world.makeTimeline()
        tick(timeline, at: 1)
        let failed = session(.failed, since: 10)
        world.advance(120)
        timeline.observe([failed], now: world.clock)
        #expect(timeline.cells(for: failed, now: world.clock).suffix(3) == [.ink(2), .ink(0), .danger])
        #expect(timeline.cells(for: session(.stuck), now: world.clock).last == .danger)
    }

    @Test func stripsOfSessionsThatLeftAreDropped() {
        let timeline = world.makeTimeline()
        tick(timeline, "a", at: 1)
        tick(timeline, "b", at: 1)
        timeline.observe([session(.working, id: "a")], now: world.clock + 2)
        #expect(timeline.strips.keys.sorted() == ["a"])
    }

    @Test func weekCountsAgentMinutesNotWaitingMinutes() {
        let timeline = world.makeTimeline()
        timeline.observe([session(.working, id: "a"), session(.working, id: "b"), session(.needsYou(.input), id: "c")],
                         now: world.clock)
        timeline.observe([session(.working, id: "a")], now: world.clock + 30) // same minute: counted once
        timeline.observe([session(.working, id: "a")], now: world.clock + 60)
        let today = timeline.week(now: world.clock).last!
        #expect(today.day.hours[10] == 3)
        #expect(timeline.weekTotal(now: world.clock) == 3)
        #expect(timeline.week(now: world.clock).count == 7)
    }

    @Test func dayRolloverKeepsSevenDays() {
        let timeline = world.makeTimeline()
        timeline.observe([session(.working)], now: world.clock)
        world.advance(6 * 86400)
        timeline.observe([session(.working)], now: world.clock)
        #expect(timeline.week(now: world.clock).first?.day.total == 1)
        #expect(timeline.weekTotal(now: world.clock) == 2)
        world.advance(86400)
        timeline.observe([session(.working)], now: world.clock)
        #expect(timeline.days.count == 2)
        #expect(timeline.weekTotal(now: world.clock) == 2)
    }

    @Test func persistsCountsOnlyAndSurvivesARestartWithoutDoubleCounting() throws {
        let timeline = world.makeTimeline()
        tick(timeline, "claude:secret-session", at: 3)
        timeline.observe([session(.working, id: "claude:secret-session")], now: world.clock + 3)
        timeline.recordAwake(at: world.clock, holdingSleep: true, lidClosed: true)
        timeline.saveIfDue(now: world.clock)

        let text = try String(contentsOf: world.activityFile, encoding: .utf8)
        #expect(!text.contains("secret"))
        let object = try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        #expect(object.keys.sorted() == ["countedThrough", "days", "version"])
        let days = try #require(object["days"] as? [String: Any])
        #expect(days.keys.sorted() == ["2026-12-04"])

        // Restart: the same minute is re-read from the hook files but not counted again.
        let reloaded = world.makeTimeline()
        #expect(reloaded.week(now: world.clock).last?.day.hours[10] == 1)
        #expect(reloaded.week(now: world.clock).last?.day.lidClosed == 1)
        reloaded.record(ActivityEvent(sessionID: "claude:secret-session", at: world.clock + 3, kind: .tick))
        #expect(reloaded.week(now: world.clock).last?.day.hours[10] == 1)
        reloaded.observe([session(.working, id: "x")], now: world.clock + 60)
        #expect(reloaded.week(now: world.clock).last?.day.hours[10] == 2)
    }

    @Test func savesAtMostOnceAMinute() throws {
        let timeline = world.makeTimeline()
        timeline.observe([session(.working)], now: world.clock)
        timeline.saveIfDue(now: world.clock)
        let first = try Data(contentsOf: world.activityFile)
        timeline.observe([session(.working, id: "b")], now: world.clock + 10)
        timeline.saveIfDue(now: world.clock + 10)
        #expect(try Data(contentsOf: world.activityFile) == first)
        timeline.saveIfDue(now: world.clock + 60)
        #expect(try Data(contentsOf: world.activityFile) != first)
    }

    @Test func clearEmptiesTheWeekAndDeletesTheFile() {
        let timeline = world.makeTimeline()
        timeline.observe([session(.working)], now: world.clock)
        timeline.save(now: world.clock)
        #expect(FileManager.default.fileExists(atPath: world.activityFile.path))
        timeline.clear()
        #expect(timeline.weekTotal(now: world.clock) == 0)
        #expect(!FileManager.default.fileExists(atPath: world.activityFile.path))
    }

    @Test func lidClosedMinutesNeedSleepHeldAndAReadableClamshell() {
        let timeline = world.makeTimeline()
        timeline.recordAwake(at: world.clock, holdingSleep: true, lidClosed: nil)
        #expect(!timeline.lidClosedKnown)
        timeline.recordAwake(at: world.clock, holdingSleep: false, lidClosed: true)
        #expect(timeline.lidClosedKnown)
        timeline.recordAwake(at: world.clock + 5, holdingSleep: true, lidClosed: true)
        timeline.recordAwake(at: world.clock + 10, holdingSleep: true, lidClosed: true) // same minute
        timeline.recordAwake(at: world.clock + 65, holdingSleep: true, lidClosed: true)
        timeline.recordAwake(at: world.clock + 125, holdingSleep: true, lidClosed: false)
        #expect(timeline.weekLidClosed(now: world.clock) == 2)
    }

    @Test func guardRecordsLidClosedMinutesWhileItHoldsSleep() {
        let guardian = world.makeGuard()
        world.power.lid = true
        world.launch("codex")
        guardian.tick()
        world.advance(60)
        guardian.tick()
        #expect(guardian.monitor.timeline.weekLidClosed(now: world.clock) == 2)
        #expect(guardian.monitor.timeline.lidClosedKnown)
    }

    @Test func monitorFeedsHookTicksAndWorkingMinutes() {
        world.installHooks()
        let timeline = world.makeTimeline()
        let monitor = world.makeMonitor(timeline: timeline)
        world.launch("claude")
        world.hookEvent("s", "UserPromptSubmit", at: world.clock + 1)
        world.hookEvent("s", "PreToolUse", at: world.clock + 4)
        world.hookEvent("s", "PostToolUse", at: world.clock + 4)
        world.hookEvent("s", "PermissionRequest", at: world.clock + 9)
        world.advance(20)
        monitor.refresh(now: world.clock)
        let s = monitor.sessions.first { $0.id == "claude:s" }!
        #expect(s.state == .needsYou(.permission))
        let bucket = timeline.buckets(for: "claude:s", now: world.clock).last!
        #expect(bucket.ticks == 2)
        #expect(bucket.working)
        #expect(bucket.needsYou)
        #expect(timeline.cells(for: s, now: world.clock).last == .needsYou)
    }

    @Test func previewSceneIsDeterministic() {
        let a = NotchPreview.make(calendar: world.calendar)
        let b = NotchPreview.make(calendar: world.calendar)
        #expect(a.monitor.sessions == b.monitor.sessions)
        #expect(a.monitor.notchSessions.first?.state == .needsYou(.permission))
        let gateway = a.monitor.sessions.first { $0.id == "claude:demo-gateway" }!
        #expect(a.timeline.cells(for: gateway, now: a.now) == b.timeline.cells(for: gateway, now: b.now))
        #expect(a.timeline.cells(for: gateway, now: a.now).suffix(3) == [.ink(3), .ink(4), .ink(3)])
        #expect(a.timeline.weekTotal(now: a.now) > 0)
        #expect(a.usage.mostCritical?.window.usedPercent == 84)
    }
}
