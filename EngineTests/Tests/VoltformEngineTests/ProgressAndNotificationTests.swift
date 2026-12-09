import XCTest
@testable import VoltformEngine

final class ProgressEngineTests: XCTestCase {
    var utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()
    let day0 = Date(timeIntervalSince1970: 1_800_000_000)

    func testNewUserStartsAtZero() {
        XCTAssertEqual(ProgressEngine.totalXP(events: [], calendar: utc), 0)
        XCTAssertEqual(ProgressEngine.level(forXP: 0), 1)
    }

    func testRulesAreCappedAndRewardConsistency() {
        let full = XPEvent(date: day0, completedSets: 20, plannedSets: 20, isManualLog: false)
        XCTAssertEqual(ProgressEngine.award(for: full, previousWorkout: nil, rewardedToday: 0), 150)

        let huge = XPEvent(date: day0, completedSets: 60, plannedSets: 20, isManualLog: false)
        XCTAssertEqual(ProgressEngine.award(for: huge, previousWorkout: nil, rewardedToday: 0), 150, "extra volume earns nothing extra")

        let half = XPEvent(date: day0, completedSets: 10, plannedSets: 20, isManualLog: false)
        XCTAssertEqual(ProgressEngine.award(for: half, previousWorkout: nil, rewardedToday: 0), 125)

        let manual = XPEvent(date: day0, completedSets: 4, plannedSets: 4, isManualLog: true)
        XCTAssertEqual(ProgressEngine.award(for: manual, previousWorkout: nil, rewardedToday: 0), 60)

        let third = (0..<3).map { XPEvent(date: day0.addingTimeInterval(Double($0) * 3600), completedSets: 10, plannedSets: 10, isManualLog: false) }
        XCTAssertEqual(ProgressEngine.totalXP(events: third, calendar: utc), 300, "only two workouts a day earn XP")

        let comeback = [XPEvent(date: day0, completedSets: 10, plannedSets: 10, isManualLog: false),
                        XPEvent(date: day0.addingTimeInterval(20 * 86400), completedSets: 10, plannedSets: 10, isManualLog: false)]
        XCTAssertEqual(ProgressEngine.totalXP(events: comeback, calendar: utc), 350, "return bonus after 14+ days")
    }

    func testLevels() {
        XCTAssertEqual(ProgressEngine.level(forXP: 2499), 1)
        XCTAssertEqual(ProgressEngine.level(forXP: 2500), 2)
        XCTAssertEqual(ProgressEngine.levelProgress(forXP: 2600).current, 100)
    }
}

final class NotificationPlannerTests: XCTestCase {
    var utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    // 2027-01-15 10:00 UTC
    lazy var now: Date = utc.date(from: DateComponents(year: 2027, month: 1, day: 15, hour: 10))!

    func report(_ records: [TrainingRecord]) -> TwinRecoveryReport {
        MuscleRecoveryEngine.evaluate(records: records, profile: RecoveryProfile(), at: now)
    }

    func record(endedAgoHours h: Double, _ exercises: [TrainedExercise]) -> TrainingRecord {
        TrainingRecord(id: "r\(h)", name: "W", endDate: now.addingTimeInterval(-h * 3600), durationMinutes: 45,
                       intensity: .moderate, isManualLog: false, exercises: exercises)
    }

    func testGreyNudgeOnlyOnceAndOnlyWithoutData() {
        let empty = report([])
        let first = RecoveryNotificationPlanner.plan(report: empty, now: now, preferences: .standard, dataNudgeAlreadySent: false, calendar: utc)
        XCTAssertEqual(first.filter { $0.kind == .insufficientData }.count, 1)
        let again = RecoveryNotificationPlanner.plan(report: empty, now: now, preferences: .standard, dataNudgeAlreadySent: true, calendar: utc)
        XCTAssertTrue(again.isEmpty, "never repeat the grey nudge")
    }

    func testReadyAlertsAreGroupedDeduplicatedAndOutsideQuietHours() {
        let push = [TrainedExercise(name: "Barbell Bench Press", completedSets: 5),
                    TrainedExercise(name: "Dumbbell Shoulder Press", completedSets: 4),
                    TrainedExercise(name: "Triceps Pushdown", completedSets: 4)]
        let plans = RecoveryNotificationPlanner.plan(report: report([record(endedAgoHours: 1, push)]), now: now,
                                                     preferences: .standard, dataNudgeAlreadySent: true, calendar: utc)
        let ready = plans.filter { $0.kind == .ready }
        XCTAssertFalse(ready.isEmpty)
        XCTAssertTrue(ready.flatMap(\.groups).contains(.chest))
        XCTAssertEqual(Set(plans.map(\.id)).count, plans.count, "no duplicate identifiers")
        XCTAssertEqual(Set(ready.flatMap(\.groups)).count, ready.flatMap(\.groups).count, "each group alerted once")
        for plan in plans {
            let hour = utc.component(.hour, from: plan.fireDate)
            XCTAssertFalse(hour >= 22 || hour < 8, "\(plan.id) at \(hour):00 is inside quiet hours")
            XCTAssertTrue(plan.id.hasPrefix(RecoveryNotificationPlanner.identifierPrefix))
        }
    }

    func testInactivityAlertScheduledForTheDayAGroupTurnsBlue() {
        let legs = [TrainedExercise(name: "Back Squat", completedSets: 4)]
        let plans = RecoveryNotificationPlanner.plan(report: report([record(endedAgoHours: 24 * 20, legs)]), now: now,
                                                     preferences: .standard, dataNudgeAlreadySent: true, calendar: utc)
        let inactive = plans.filter { $0.kind == .inactive }
        XCTAssertEqual(inactive.count, 1)
        XCTAssertTrue(inactive[0].groups.contains(.thighs))
        let crossing = now.addingTimeInterval(10 * 86400 - 0)
        XCTAssertGreaterThanOrEqual(inactive[0].fireDate, crossing.addingTimeInterval(-3600))
        XCTAssertEqual(utc.component(.hour, from: inactive[0].fireDate), 18)
    }

    func testAlreadyBlueGroupsAreNotRealerted() {
        let legs = [TrainedExercise(name: "Back Squat", completedSets: 4)]
        let plans = RecoveryNotificationPlanner.plan(report: report([record(endedAgoHours: 24 * 45, legs)]), now: now,
                                                     preferences: .standard, dataNudgeAlreadySent: true, calendar: utc)
        XCTAssertTrue(plans.filter { $0.kind == .inactive }.isEmpty)
    }

    func testPreferencesDisableCategories() {
        var prefs = NotificationPreferences.standard
        prefs.recoveryReady = false
        prefs.inactivity = false
        prefs.dataNudge = false
        let plans = RecoveryNotificationPlanner.plan(report: report([record(endedAgoHours: 1, [TrainedExercise(name: "Cable Fly", completedSets: 5)])]),
                                                     now: now, preferences: prefs, dataNudgeAlreadySent: false, calendar: utc)
        XCTAssertTrue(plans.isEmpty)
    }

    func testQuietHoursShift() {
        let late = utc.date(from: DateComponents(year: 2027, month: 1, day: 15, hour: 23, minute: 30))!
        let shifted = RecoveryNotificationPlanner.shiftOutOfQuietHours(late, preferences: .standard, calendar: utc)
        XCTAssertEqual(utc.dateComponents([.day, .hour], from: shifted), DateComponents(day: 16, hour: 8))
        let early = utc.date(from: DateComponents(year: 2027, month: 1, day: 16, hour: 3))!
        XCTAssertEqual(utc.component(.hour, from: RecoveryNotificationPlanner.shiftOutOfQuietHours(early, preferences: .standard, calendar: utc)), 8)
        let fine = utc.date(from: DateComponents(year: 2027, month: 1, day: 16, hour: 12))!
        XCTAssertEqual(RecoveryNotificationPlanner.shiftOutOfQuietHours(fine, preferences: .standard, calendar: utc), fine)
    }
}

final class LegacyXPTests: XCTestCase {
    let day0 = Date(timeIntervalSince1970: 1_800_000_000)

    func testWorkoutsBeforeCutoverKeepTheirOriginalXP() {
        // Old rules: live workout = 50 + volume/10, manual log = 40.
        let old1 = XPEvent(date: day0, completedSets: 12, plannedSets: 12, isManualLog: false, volumeKg: 4200)  // 470
        let old2 = XPEvent(date: day0.addingTimeInterval(3600), completedSets: 4, plannedSets: 4, isManualLog: true) // 40
        let old3 = XPEvent(date: day0.addingTimeInterval(7200), completedSets: 10, plannedSets: 10, isManualLog: false, volumeKg: 3000) // 350 (no daily cap under old rules)
        let cutover = day0.addingTimeInterval(86400)
        let new1 = XPEvent(date: cutover.addingTimeInterval(3600), completedSets: 10, plannedSets: 10, isManualLog: false, volumeKg: 9000) // 150
        let total = ProgressEngine.totalXP(events: [old1, old2, old3, new1], legacyCutover: cutover)
        XCTAssertEqual(total, 470 + 40 + 350 + 150)
    }

    func testSeededXPIsNeverRecreated() {
        // A profile that only has the fabricated seed and no workouts ends at 0.
        XCTAssertEqual(ProgressEngine.totalXP(events: [], legacyCutover: day0), 0)
    }

    func testDerivedXPFollowsDeletion() {
        let a = XPEvent(date: day0, completedSets: 10, plannedSets: 10, isManualLog: false, volumeKg: 2000)
        let b = XPEvent(date: day0.addingTimeInterval(86400 * 3), completedSets: 10, plannedSets: 10, isManualLog: false)
        let cutover = day0.addingTimeInterval(86400)
        XCTAssertEqual(ProgressEngine.totalXP(events: [a, b], legacyCutover: cutover), 250 + 150)
        XCTAssertEqual(ProgressEngine.totalXP(events: [b], legacyCutover: cutover), 150)
    }
}

final class MuscleBalanceTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func record(_ daysAgo: Double, _ exercises: [TrainedExercise]) -> TrainingRecord {
        TrainingRecord(id: "\(daysAgo)", name: "W", endDate: now.addingTimeInterval(-daysAgo * 86400), durationMinutes: 45,
                       intensity: .moderate, isManualLog: false, exercises: exercises)
    }

    func testNoDataMeansNoClaims() {
        let report = MuscleBalanceEngine.analyze(records: [], now: now)
        XCTAssertFalse(report.hasEnoughData)
        XCTAssertTrue(report.comparisons.allSatisfy { $0.assessment == .notEnoughData })
        XCTAssertTrue(report.leastTrained.isEmpty)
        XCTAssertTrue(report.mostTrained.isEmpty)
    }

    func testPushHeavyTrainingIsFlaggedAgainstBack() {
        let push = [TrainedExercise(name: "Barbell Bench Press", completedSets: 5), TrainedExercise(name: "Cable Fly", completedSets: 4)]
        let records = [2.0, 5, 9, 12].map { record($0, push) }
        let report = MuscleBalanceEngine.analyze(records: records, now: now)
        XCTAssertTrue(report.hasEnoughData)
        let chestBack = report.comparisons.first { $0.kind == .chestBack }!
        XCTAssertEqual(chestBack.assessment, .firstHeavier)
        XCTAssertEqual(report.mostTrained.first, .chest)
        XCTAssertTrue(report.leastTrained.contains(.thighs))
        XCTAssertTrue(report.leastTrained.contains(.calves))
        XCTAssertFalse(report.leastTrained.contains(.chest))
        XCTAssertFalse(MuscleBalanceEngine.suggestions(for: report).isEmpty)
    }

    func testBalancedUpperLowerSplit() {
        let upper = [TrainedExercise(name: "Barbell Bench Press", completedSets: 4), TrainedExercise(name: "Barbell Row", completedSets: 4),
                     TrainedExercise(name: "Overhead Press", completedSets: 3), TrainedExercise(name: "Rear Delt Fly", completedSets: 3)]
        let lower = [TrainedExercise(name: "Back Squat", completedSets: 4), TrainedExercise(name: "Romanian Deadlift", completedSets: 4),
                     TrainedExercise(name: "Standing Calf Raise", completedSets: 3)]
        let records = [1.0, 3, 6, 8, 10, 13].enumerated().map { i, d in record(d, i.isMultiple(of: 2) ? upper : lower) }
        let report = MuscleBalanceEngine.analyze(records: records, now: now)
        XCTAssertEqual(report.comparisons.first { $0.kind == .upperLower }!.assessment, .balanced)
        XCTAssertEqual(report.comparisons.first { $0.kind == .chestBack }!.assessment, .balanced)
    }

    func testUnilateralSideDifferenceOnlyFromSidedData() {
        let leftRows = [TrainedExercise(name: "One-Arm Dumbbell Row", completedSets: 6, side: .left)]
        let report = MuscleBalanceEngine.analyze(records: [1.0, 4, 7].map { record($0, leftRows) }, now: now)
        XCTAssertTrue(report.sideComparisons.contains { $0.region == .latissimus && $0.heavierSide == .left })
        let both = MuscleBalanceEngine.analyze(records: [1.0, 4, 7].map { record($0, [TrainedExercise(name: "Barbell Row", completedSets: 6)]) }, now: now)
        XCTAssertTrue(both.sideComparisons.isEmpty, "bilateral exercises never create a left/right claim")
    }

    func testOldWorkoutsOutsideWindowIgnored() {
        let report = MuscleBalanceEngine.analyze(records: [record(40, [TrainedExercise(name: "Back Squat", completedSets: 5)])], now: now)
        XCTAssertEqual(report.workouts, 0)
    }
}

final class SorenessStoreTests: XCTestCase {
    func testReportsExpireAfter72Hours() {
        let defaults = UserDefaults(suiteName: "soreness-test-\(UUID().uuidString)")!
        let store = SorenessStore(defaults: defaults)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        store.record(.high, for: [.quadriceps, .hamstrings], now: now)
        XCTAssertEqual(store.recent(now: now.addingTimeInterval(3600))[.quadriceps], .high)
        XCTAssertNil(store.recent(now: now.addingTimeInterval(73 * 3600))[.quadriceps])
        store.record(nil, for: [.quadriceps], now: now.addingTimeInterval(60))
        XCTAssertNil(store.recent(now: now.addingTimeInterval(120))[.quadriceps])
        XCTAssertEqual(store.recent(now: now.addingTimeInterval(120))[.hamstrings], .high)
    }
}
