import XCTest
@testable import VoltformEngine

final class CustomPlanTests: XCTestCase {

    private func samplePlan() -> CustomPlan {
        CustomPlan(days: [
            CustomPlanDay(weekday: 3, name: "Legs", exercises: [
                CustomPlanExercise(exerciseID: "back_squat", sets: 4, reps: "6-8"),
                CustomPlanExercise(exerciseID: "romanian_deadlift", sets: 3, reps: "8-10"),
            ]),
            CustomPlanDay(weekday: 0, name: "Push", exercises: [
                CustomPlanExercise(exerciseID: "barbell_bench_press", sets: 4, reps: "8-10"),
                CustomPlanExercise(exerciseID: "lateral_raise", sets: 3, reps: "12-15"),
            ]),
            CustomPlanDay(weekday: 5, name: "Empty", exercises: []),
        ])
    }

    func testJSONRoundTripKeepsEverything() {
        let plan = samplePlan()
        XCTAssertEqual(CustomPlan(json: plan.json), plan)
    }

    func testEmptyOrBrokenJSONGivesEmptyPlan() {
        XCTAssertTrue(CustomPlan(json: "").isEmpty)
        XCTAssertTrue(CustomPlan(json: "{not json").isEmpty)
    }

    func testDaysAreOrderedAndEmptyDaysAreNotTrainingDays() {
        let plan = samplePlan()
        XCTAssertEqual(plan.trainingDays.map(\.name), ["Push", "Legs"])
        XCTAssertEqual(plan.day(forWeekday: 3)?.name, "Legs")
        XCTAssertNil(plan.day(forWeekday: 5), "a day without exercises is a rest day")
        XCTAssertNil(plan.day(forWeekday: 1))
    }

    func testEstimatedMinutesAndGroups() {
        let push = samplePlan().day(forWeekday: 0)!
        XCTAssertEqual(push.totalSets, 7)
        XCTAssertEqual(push.estimatedMinutes, 25)   // 8 + 7 × 2.5 = 25.5 → 25
        XCTAssertEqual(push.muscleGroups, [.chest, .shoulders])
    }

    func testEveryLibraryExerciseHasAGroup() {
        for definition in ExerciseDatabase.all {
            _ = definition.muscleGroup
        }
        XCTAssertEqual(ExerciseDatabase.definition(id: "barbell_bench_press")?.muscleGroup, .chest)
        XCTAssertEqual(ExerciseDatabase.definition(id: "back_squat")?.muscleGroup, .legs)
        XCTAssertEqual(ExerciseDatabase.definition(id: "lat_pulldown")?.muscleGroup, .back)
    }

    func testWeekdayIndexIsMondayBased() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Rome")!
        // 7 Dec 2026 is a Monday.
        let monday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 12))!
        XCTAssertEqual(CustomPlan.weekdayIndex(of: monday, calendar: calendar), 0)
        let sunday = calendar.date(byAdding: .day, value: 6, to: monday)!
        XCTAssertEqual(CustomPlan.weekdayIndex(of: sunday, calendar: calendar), 6)
    }
}

final class WorkoutReminderPlannerTests: XCTestCase {

    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Rome")!
        return c
    }()

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private let push = WorkoutSummary(name: "Push", exerciseCount: 5, minutes: 50)
    private let legs = WorkoutSummary(name: "Legs", exerciseCount: 4, minutes: 45)

    func testTrainingDaysOnlyAtChosenTime() {
        // Monday 7 Dec 2026, 09:00; plan trains Monday and Thursday.
        let reminders = WorkoutReminderPlanner.plan(
            schedule: [0: push, 3: legs], now: date(7, 9), hour: 18, minute: 0,
            trainedToday: false, calendar: calendar)
        XCTAssertEqual(reminders.map(\.fireDate), [date(7, 18), date(10, 18)])
        XCTAssertEqual(reminders.map(\.workout.name), ["Push", "Legs"])
        XCTAssertEqual(reminders.first?.id, "voltform.workout.2026-12-07")
    }

    func testTodaySkippedWhenAlreadyTrainedOrTimePassed() {
        let trained = WorkoutReminderPlanner.plan(
            schedule: [0: push], now: date(7, 9), hour: 18, minute: 0, trainedToday: true, calendar: calendar)
        XCTAssertTrue(trained.isEmpty, "next Monday is beyond the 7-day horizon")

        let late = WorkoutReminderPlanner.plan(
            schedule: [0: push, 1: legs], now: date(7, 19), hour: 18, minute: 0, trainedToday: false, calendar: calendar)
        XCTAssertEqual(late.map(\.fireDate), [date(8, 18)])
    }

    func testTodayOverrideUsesRecoveryAdjustedWorkout() {
        let swapped = WorkoutSummary(name: "Pull", exerciseCount: 6, minutes: 55)
        let reminders = WorkoutReminderPlanner.plan(
            schedule: [0: push], today: swapped, now: date(7, 9), hour: 18, minute: 30,
            trainedToday: false, calendar: calendar)
        XCTAssertEqual(reminders.first?.workout, swapped)
        XCTAssertEqual(reminders.first?.fireDate, date(7, 18, 30))
    }

    func testNoScheduleNoReminders() {
        XCTAssertTrue(WorkoutReminderPlanner.plan(
            schedule: [:], now: date(7, 9), hour: 18, minute: 0, trainedToday: false, calendar: calendar).isEmpty)
    }
}

final class NotificationPreferencesCompatibilityTests: XCTestCase {

    func testOldSettingsKeepValuesAndGainDailyDefaults() throws {
        let old = #"{"recoveryReady":false,"inactivity":true,"dataNudge":true,"quietStartHour":23,"quietEndHour":7}"#
        let prefs = try JSONDecoder().decode(NotificationPreferences.self, from: Data(old.utf8))
        XCTAssertFalse(prefs.recoveryReady)
        XCTAssertEqual(prefs.quietStartHour, 23)
        XCTAssertEqual(prefs.quietEndHour, 7)
        XCTAssertTrue(prefs.dailyWorkout)
        XCTAssertEqual(prefs.dailyWorkoutHour, 18)
        XCTAssertEqual(prefs.dailyWorkoutMinute, 0)
    }

    func testRoundTrip() throws {
        var prefs = NotificationPreferences()
        prefs.dailyWorkout = false
        prefs.dailyWorkoutHour = 7
        prefs.dailyWorkoutMinute = 45
        let back = try JSONDecoder().decode(NotificationPreferences.self, from: JSONEncoder().encode(prefs))
        XCTAssertEqual(back, prefs)
    }
}
