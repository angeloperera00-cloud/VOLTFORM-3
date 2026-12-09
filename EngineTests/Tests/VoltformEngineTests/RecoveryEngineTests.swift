import XCTest
@testable import VoltformEngine

// Scenario tests mirroring the directive's mandatory QA list (§33).

final class RecoveryEngineTests: XCTestCase {

    // Fixed clock so results never depend on when the suite runs.
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let profile = RecoveryProfile(fitnessLevel: .intermediate, statedSleep: .sevenToEight, soreness: .low, hydration: .moderate)

    func hours(_ h: Double) -> TimeInterval { h * 3600 }
    func days(_ d: Double) -> TimeInterval { d * 86400 }

    func record(_ name: String, endedAgo seconds: TimeInterval, _ exercises: [TrainedExercise],
                minutes: Int = 50, intensity: WorkoutIntensity = .moderate, manual: Bool = false) -> TrainingRecord {
        TrainingRecord(id: "\(name)-\(seconds)", name: name, endDate: now.addingTimeInterval(-seconds),
                       durationMinutes: minutes, intensity: intensity, isManualLog: manual, exercises: exercises)
    }

    var chestDay: [TrainedExercise] {
        [TrainedExercise(name: "Barbell Bench Press", completedSets: 4, topWeightKg: 80),
         TrainedExercise(name: "Incline Dumbbell Press", completedSets: 3, topWeightKg: 30),
         TrainedExercise(name: "Cable Fly", completedSets: 3, topWeightKg: 20)]
    }

    var legDay: [TrainedExercise] {
        [TrainedExercise(name: "Back Squat", completedSets: 4, topWeightKg: 100),
         TrainedExercise(name: "Romanian Deadlift", completedSets: 3, topWeightKg: 80),
         TrainedExercise(name: "Leg Press", completedSets: 3, topWeightKg: 160),
         TrainedExercise(name: "Standing Calf Raise", completedSets: 3, topWeightKg: 60)]
    }

    func evaluate(_ records: [TrainingRecord], at date: Date? = nil, profile: RecoveryProfile? = nil) -> TwinRecoveryReport {
        MuscleRecoveryEngine.evaluate(records: records, profile: profile ?? self.profile, at: date ?? now)
    }

    func pct(_ report: TwinRecoveryReport, _ raw: String) -> Double? {
        report.state(for: MuscleID(rawValue: raw)!)?.percentage
    }

    // MARK: Identity

    func testThirtyFourStableMuscleIDsRoundTrip() {
        XCTAssertEqual(MuscleID.allCases.count, 34)
        XCTAssertEqual(Set(MuscleID.allCases.map(\.rawValue)).count, 34)
        for id in MuscleID.allCases {
            XCTAssertEqual(MuscleID(rawValue: id.rawValue), id, id.rawValue)
        }
        for required in ["chest_left", "chest_right", "deltoid_anterior_left", "biceps_right", "abdominals",
                         "lower_back", "latissimus_left", "quadriceps_right", "hamstrings_left", "calves_right",
                         "tibialis_left", "adductors_right", "obliques_left", "trapezius_right"] {
            XCTAssertNotNil(MuscleID(rawValue: required), required)
        }
        XCTAssertNil(MuscleID(rawValue: "chest"))
        XCTAssertNil(MuscleID(rawValue: "abdominals_left"))
        XCTAssertEqual(RecoveryGroup.allCases.count, 8)
        XCTAssertEqual(Set(RecoveryGroup.allCases.flatMap(\.muscleIDs)).count, 34, "every muscle in exactly one group")
    }

    func testEveryExistingExerciseNameIsMapped() {
        // Every name AIProgramEngine / ExerciseImageLookup can put on an ExerciseLog.
        let names = ["Arnold Press", "Back Squat", "Barbell Bench Press", "Barbell Row", "Bent-Over Row", "Biceps Curl",
                     "Cable Crunch", "Cable Fly", "Cable Row", "Close Grip Bench Press", "Deadlift", "Dumbbell Shoulder Press",
                     "EZ-Bar Curl", "EZ Bar Curl", "Face Pull", "Flat Dumbbell Press", "Front Squat", "Goblet Squat",
                     "Hammer Curl", "Hanging Leg Raise", "Hip Thrust", "Incline Barbell Press", "Incline Dumbbell Curl",
                     "Incline Dumbbell Press", "Lat Pulldown", "Lateral Raise", "Leg Curl", "Leg Extension", "Leg Press",
                     "One-Arm Dumbbell Row", "Overhead Press", "Overhead Triceps Extension", "Plank", "Pull-Up", "Pull Up",
                     "Push-Up Burnout", "Rear Delt Fly", "Romanian Deadlift", "Rope Pushdown", "Russian Twist",
                     "Seated Cable Row", "Seated Calf Raise", "Skull Crusher", "Standing Calf Raise",
                     "Straight Arm Pulldown", "Triceps Pushdown", "Walking Lunges", "Weighted Dip"]
        for name in names {
            let def = ExerciseDatabase.definition(named: name)
            XCTAssertNotNil(def, name)
            XCTAssertFalse(def?.primary.isEmpty ?? true, name)
            XCTAssertFalse(def?.instructions.isEmpty ?? true, name)
        }
        XCTAssertEqual(Set(ExerciseDatabase.all.map(\.id)).count, ExerciseDatabase.all.count, "ids unique")
        let bench = ExerciseDatabase.definition(named: "Barbell Bench Press")!
        XCTAssertEqual(bench.primaryRegions, [.chest])
        XCTAssertEqual(Set(bench.secondaryRegions), [.triceps, .deltoidAnterior])
        let pullUp = ExerciseDatabase.definition(named: "Pull-Up")!
        XCTAssertEqual(pullUp.primaryRegions, [.latissimus])
        XCTAssertTrue(pullUp.secondaryRegions.contains(.biceps) && pullUp.secondaryRegions.contains(.forearms))
    }

    // MARK: New user

    func testNewUserIsGreyNeverHundredPercent() {
        let report = evaluate([])
        XCTAssertFalse(report.hasAnyTrainingData)
        XCTAssertNil(report.overallPercentage)
        XCTAssertEqual(report.readiness.level, .newUser)
        for id in MuscleID.allCases {
            let state = report.state(for: id)!
            XCTAssertEqual(state.status, .insufficientData, id.rawValue)
            XCTAssertNil(state.percentage)
            XCTAssertTrue(state.forecast.isEmpty, "no invented forecast for grey")
        }
        for group in RecoveryGroup.allCases {
            XCTAssertEqual(report.group(group).status, .insufficientData)
        }
    }

    // MARK: Chest workout

    func testChestWorkoutUpdatesChestAndSecondariesOnly() {
        let report = evaluate([record("Push", endedAgo: hours(1), chestDay)])
        let chest = pct(report, "chest_left")!
        XCTAssertEqual(chest, pct(report, "chest_right")!)
        XCTAssertLessThan(chest, 30, "10 hard chest sets an hour ago → high estimated fatigue")
        XCTAssertEqual(report.group(.chest).status, .highFatigue)

        let triceps = pct(report, "triceps_left")!
        let frontDelt = pct(report, "deltoid_anterior_left")!
        XCTAssertGreaterThan(triceps, chest, "secondary muscles less fatigued than the primary")
        XCTAssertGreaterThan(frontDelt, chest)

        for untouched in ["quadriceps_left", "hamstrings_right", "calves_left", "latissimus_left", "glutes_right", "biceps_left"] {
            XCTAssertEqual(report.state(for: MuscleID(rawValue: untouched)!)?.status, .insufficientData, untouched)
        }
        XCTAssertNotNil(report.group(.chest).readyAt)
        XCTAssertEqual(report.group(.chest).limitingMuscle?.region, .chest)
    }

    // MARK: Leg workout

    func testLegWorkoutHitsQuadsGlutesHamstringsCalves() {
        let report = evaluate([record("Legs", endedAgo: hours(2), legDay)])
        for raw in ["quadriceps_left", "glutes_right", "hamstrings_left", "calves_right", "adductors_left"] {
            XCTAssertNotNil(pct(report, raw), raw)
            XCTAssertLessThan(pct(report, raw)!, 80, raw)
        }
        XCTAssertEqual(report.state(for: MuscleID(rawValue: "chest_left")!)?.status, .insufficientData)
        XCTAssertEqual(report.state(for: MuscleID(rawValue: "tibialis_left")!)?.status, .insufficientData,
                       "no tibialis work recorded")
    }

    // MARK: Repeated workouts accumulate

    func testRepeatedSessionsAccumulateFatigue() {
        let single = evaluate([record("Push B", endedAgo: hours(20), chestDay)])
        let repeated = evaluate([record("Push A", endedAgo: hours(44), chestDay),
                                 record("Push B", endedAgo: hours(20), chestDay)])
        let singleChest = pct(single, "chest_left")!
        let repeatedChest = pct(repeated, "chest_left")!
        XCTAssertLessThan(repeatedChest, singleChest, "leftover fatigue from the first session stacks")
        XCTAssertGreaterThan(repeated.group(.chest).readyAt!, single.group(.chest).readyAt!)
    }

    func testRecoveryRisesOverTimeAndReachesReadyAtPredictedTime() {
        let records = [record("Push", endedAgo: hours(1), chestDay)]
        let report = evaluate(records)
        let state = report.group(.chest)
        let forecast = state.forecast.map(\.percentage)
        XCTAssertEqual(forecast.count, 7)
        XCTAssertEqual(zip(forecast, forecast.dropFirst()).filter { $0.0 > $0.1 + 1e-9 }.count, 0, "never decreases without training")
        XCTAssertEqual(forecast.last!, 100, accuracy: 0.001)

        let readyAt = state.readyAt!
        let atReady = evaluate(records, at: readyAt).group(.chest).percentage!
        let hourBefore = evaluate(records, at: readyAt.addingTimeInterval(-3600)).group(.chest).percentage!
        XCTAssertGreaterThanOrEqual(atReady, 80)
        XCTAssertLessThan(hourBefore, 80)
    }

    func testHigherEffortMeansSlowerRecovery() {
        func at(rpe: Double) -> Double {
            let ex = chestDay.map { var e = $0; e.averageRPE = rpe; return e }
            return pct(evaluate([record("Push", endedAgo: hours(24), ex)]), "chest_left")!
        }
        XCTAssertLessThan(at(rpe: 10), at(rpe: 7))
    }

    func testPoorSleepAndBeginnerLevelSlowRecovery() {
        let records = [record("Push", endedAgo: hours(30), chestDay)]
        let rested = pct(evaluate(records, profile: RecoveryProfile(fitnessLevel: .advanced, recentSleepHours: 8.5)), "chest_left")!
        let tired = pct(evaluate(records, profile: RecoveryProfile(fitnessLevel: .beginner, recentSleepHours: 5.5)), "chest_left")!
        XCTAssertLessThan(tired, rested)
    }

    func testReportedSorenessOnlyAffectsThatMuscle() {
        let records = [record("Full", endedAgo: hours(24), chestDay + legDay)]
        let base = evaluate(records)
        let sore = evaluate(records, profile: RecoveryProfile(sorenessReports: [.quadriceps: .high]))
        XCTAssertLessThan(pct(sore, "quadriceps_left")!, pct(base, "quadriceps_left")!)
        XCTAssertEqual(pct(sore, "chest_left")!, pct(base, "chest_left")!, accuracy: 1e-9)
    }

    // MARK: Edit / delete

    func testEditingAndDeletingRecalculate() {
        let heavy = evaluate([record("Push", endedAgo: hours(12), chestDay)])
        let lighter = evaluate([record("Push", endedAgo: hours(12), [TrainedExercise(name: "Cable Fly", completedSets: 2)])])
        XCTAssertGreaterThan(pct(lighter, "chest_left")!, pct(heavy, "chest_left")!)
        XCTAssertEqual(evaluate([]).group(.chest).status, .insufficientData, "deleting the only workout returns to grey")
    }

    // MARK: Unilateral, custom, manual

    func testUnilateralSideIsTrackedIndependently() {
        let row = TrainedExercise(name: "One-Arm Dumbbell Row", completedSets: 4, topWeightKg: 30, side: .left)
        let report = evaluate([record("Row", endedAgo: hours(2), [row])])
        XCTAssertNotNil(pct(report, "latissimus_left"))
        XCTAssertEqual(report.state(for: MuscleID(rawValue: "latissimus_right")!)?.status, .insufficientData)
    }

    func testCustomExerciseFallsBackToLoggedGroup() {
        let custom = TrainedExercise(name: "My Garage Machine Pull", fallbackGroup: .back, completedSets: 4)
        let report = evaluate([record("Custom", endedAgo: hours(2), [custom])])
        XCTAssertNotNil(pct(report, "latissimus_left"))
        XCTAssertNotNil(pct(report, "trapezius_right"))
        XCTAssertEqual(report.group(.chest).status, .insufficientData)
    }

    func testTrivialSecondaryInvolvementDoesNotCountAsTraining() {
        // 2 sets of leg curls credit calves 0.2 × 2 = 0.4 effective sets — below the 1-set floor.
        let report = evaluate([record("Curl", endedAgo: hours(2), [TrainedExercise(name: "Leg Curl", completedSets: 2)])])
        XCTAssertEqual(report.state(for: MuscleID(rawValue: "calves_left")!)?.status, .insufficientData)
    }

    // MARK: Inactivity & return to training

    func testInactivityLevelsAndReadiness() {
        func report(daysAgo: Double) -> TwinRecoveryReport {
            evaluate([record("Legs", endedAgo: days(daysAgo), legDay)])
        }
        let r14 = report(daysAgo: 14)
        XCTAssertEqual(r14.group(.thighs).status, .recovered)
        XCTAssertEqual(r14.group(.thighs).percentage!, 100, accuracy: 0.001)
        XCTAssertEqual(r14.group(.thighs).activity, .reminder)
        XCTAssertEqual(r14.readiness.level, .gentleReturn)

        let r30 = report(daysAgo: 30)
        XCTAssertEqual(r30.group(.thighs).status, .inactive)
        XCTAssertNil(r30.group(.thighs).percentage, "blue is categorical, never a percentage")
        XCTAssertTrue(r30.group(.thighs).forecast.isEmpty)
        XCTAssertEqual(r30.readiness.level, .rebuild)

        XCTAssertEqual(report(daysAgo: 60).group(.thighs).activity, .extendedInactivity)
        let r90 = report(daysAgo: 90)
        XCTAssertEqual(r90.group(.thighs).activity, .returnToTraining)
        XCTAssertEqual(r90.readiness.level, .returnToTraining)
        XCTAssertTrue(r90.readiness.recommendsGradualReturn)

        let r365 = report(daysAgo: 365)
        XCTAssertEqual(r365.group(.thighs).status, .inactive)
        XCTAssertEqual(r365.readiness.daysSinceLastWorkout, 365)
        XCTAssertEqual(r365.group(.chest).status, .inactive, "never-trained muscle over a long tracked span is blue")
    }

    func testOnlyUntrainedMusclesTurnBlue() {
        // Legs once, 35 days ago; chest & arms every 3 days since.
        var records = [record("Legs", endedAgo: days(35), legDay)]
        let arms = [TrainedExercise(name: "Biceps Curl", completedSets: 3), TrainedExercise(name: "Triceps Pushdown", completedSets: 3)]
        for d in stride(from: 33.0, through: 1, by: -3) {
            records.append(record("Upper \(d)", endedAgo: days(d), chestDay + arms))
        }
        let report = evaluate(records)
        XCTAssertEqual(report.group(.thighs).status, .inactive)
        XCTAssertEqual(report.group(.calves).status, .inactive)
        XCTAssertTrue(report.group(.chest).status.hasPercentage)
        XCTAssertTrue(report.group(.arms).status.hasPercentage)
        XCTAssertEqual(report.readiness.level, .regular, "user is training — not marked inactive overall")
    }

    func testNeverTrainedMuscleIsGreyUntilHistoryIsLong() {
        let short = evaluate([record("Push", endedAgo: days(10), chestDay)])
        XCTAssertEqual(short.group(.calves).status, .insufficientData)
        let long = evaluate([record("Push old", endedAgo: days(40), chestDay), record("Push", endedAgo: days(2), chestDay)])
        XCTAssertEqual(long.group(.calves).status, .inactive)
    }

    func testRhythmAwareReducedActivity() {
        // Calves every 10 days: day 8 shouldn't be "reduced activity".
        let calf = [TrainedExercise(name: "Standing Calf Raise", completedSets: 4)]
        let records = [40.0, 30, 20, 8].map { record("Calves \($0)", endedAgo: days($0), calf) }
        XCTAssertEqual(evaluate(records).group(.calves).activity, .active)
    }

    // MARK: Status thresholds

    func testStatusThresholds() {
        XCTAssertEqual(MuscleStatus.forPercentage(100), .recovered)
        XCTAssertEqual(MuscleStatus.forPercentage(80), .recovered)
        XCTAssertEqual(MuscleStatus.forPercentage(79.6), .recovered, "classified on the rounded value shown")
        XCTAssertEqual(MuscleStatus.forPercentage(79.4), .mostlyRecovered)
        XCTAssertEqual(MuscleStatus.forPercentage(60), .mostlyRecovered)
        XCTAssertEqual(MuscleStatus.forPercentage(59), .recovering)
        XCTAssertEqual(MuscleStatus.forPercentage(30), .recovering)
        XCTAssertEqual(MuscleStatus.forPercentage(29), .highFatigue)
        XCTAssertEqual(MuscleStatus.forPercentage(0), .highFatigue)
        XCTAssertEqual(MuscleStatus.recovered.hex, 0xD0FF59)
        XCTAssertEqual(MuscleStatus.inactive.hex, 0x60A5FA)
        XCTAssertEqual(MuscleStatus.insufficientData.hex, 0x808080)
    }

    func testGroupShowsLeastRecoveredMember() {
        let report = evaluate([record("Arms", endedAgo: hours(3), [TrainedExercise(name: "Biceps Curl", completedSets: 5)])])
        let arms = report.group(.arms)
        XCTAssertEqual(arms.percentage, pct(report, "biceps_left"))
        XCTAssertEqual(arms.limitingMuscle?.region, .biceps)
        XCTAssertGreaterThan(pct(report, "forearms_left")!, arms.percentage!)
    }

    func testChronicLowRecoveryWarning() {
        let records = (0..<6).map { record("Push \($0)", endedAgo: days(Double($0)) + hours(1), chestDay + chestDay) }
        XCTAssertTrue(evaluate(records).group(.chest).chronicLowRecovery)
        XCTAssertFalse(evaluate([record("Push", endedAgo: hours(1), chestDay)]).group(.chest).chronicLowRecovery)
    }

    func testFutureDatedWorkoutsAreIgnored() {
        let future = TrainingRecord(id: "f", name: "Future", endDate: now.addingTimeInterval(hours(5)), durationMinutes: 40,
                                    intensity: .moderate, isManualLog: false, exercises: chestDay)
        XCTAssertEqual(evaluate([future]).group(.chest).status, .insufficientData)
    }

    // MARK: Performance

    func testTwoYearsOfHistoryEvaluatesQuickly() {
        var records: [TrainingRecord] = []
        for d in stride(from: 730.0, through: 1, by: -1.75) {
            records.append(record("S\(d)", endedAgo: days(d), Int(d) % 2 == 0 ? chestDay : legDay))
        }
        let start = Date()
        _ = evaluate(records)
        let elapsed = Date().timeIntervalSince(start)
        print("Evaluated \(records.count) workouts in \(Int(elapsed * 1000)) ms")
        XCTAssertLessThan(elapsed, 2.0)
    }
}
