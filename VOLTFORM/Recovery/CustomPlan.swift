import Foundation

// MARK: - Plan mode

/// How the user trains: VOLTFORM's generated plan, or their own weekly routine.
enum PlanMode: String, Codable, CaseIterable {
    case voltform
    case custom
}

// MARK: - CustomPlan
//
// The user's own weekly routine ("I have my own plan" in onboarding, or
// Workout ▸ Program ▸ Plan). Stored as JSON on UserProfile, so existing stores
// migrate without a schema change. Exercises reference ExerciseDatabase ids,
// so logged sessions feed the recovery engine with exact muscle involvement.

struct CustomPlan: Codable, Hashable {
    var days: [CustomPlanDay] = []

    init(days: [CustomPlanDay] = []) {
        self.days = days
    }

    /// Decodes stored JSON; empty or unreadable JSON gives an empty plan.
    init(json: String) {
        guard !json.isEmpty, let data = json.data(using: .utf8),
              let plan = try? JSONDecoder().decode(CustomPlan.self, from: data) else {
            self.init()
            return
        }
        self = plan
    }

    var json: String {
        guard let data = try? JSONEncoder().encode(self) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    /// Days Monday → Sunday.
    var sortedDays: [CustomPlanDay] { days.sorted { $0.weekday < $1.weekday } }

    /// Days that have at least one exercise.
    var trainingDays: [CustomPlanDay] { sortedDays.filter { !$0.exercises.isEmpty } }

    var isEmpty: Bool { trainingDays.isEmpty }

    /// The training day for a weekday (Monday = 0 … Sunday = 6), if any.
    func day(forWeekday index: Int) -> CustomPlanDay? {
        trainingDays.first { $0.weekday == index }
    }

    /// Monday = 0 … Sunday = 6, matching AIProgramEngine's week.
    static func weekdayIndex(of date: Date, calendar: Calendar = .current) -> Int {
        (calendar.component(.weekday, from: date) + 5) % 7
    }
}

struct CustomPlanDay: Codable, Hashable, Identifiable {
    var id = UUID()
    /// Monday = 0 … Sunday = 6.
    var weekday: Int
    var name: String
    var exercises: [CustomPlanExercise] = []

    var totalSets: Int { exercises.reduce(0) { $0 + $1.sets } }

    /// Rough session length: a short warm-up plus about 2.5 minutes per set
    /// including rest, rounded to 5 minutes.
    var estimatedMinutes: Int {
        guard totalSets > 0 else { return 0 }
        let raw = 8 + Double(totalSets) * 2.5
        return max(15, Int((raw / 5).rounded()) * 5)
    }

    /// Coarse muscle groups trained, in exercise order, without duplicates.
    var muscleGroups: [MuscleGroup] {
        var seen: [MuscleGroup] = []
        for exercise in exercises {
            if let group = exercise.definition?.muscleGroup, !seen.contains(group) {
                seen.append(group)
            }
        }
        return seen
    }
}

struct CustomPlanExercise: Codable, Hashable, Identifiable {
    var id = UUID()
    /// ExerciseDatabase id, e.g. "barbell_bench_press".
    var exerciseID: String
    var sets: Int = 3
    /// Free text such as "8-12", "10" or "30 s".
    var reps: String = "8-12"

    var definition: ExerciseDefinition? { ExerciseDatabase.definition(id: exerciseID) }

    static let setRange = 1...10
}

// MARK: - Coarse group for an exercise

extension ExerciseDefinition {
    /// The app's six-group label for this exercise: the group that contains
    /// its strongest primary region (tibialis counts as legs).
    var muscleGroup: MuscleGroup {
        guard let top = primary.max(by: { $0.value < $1.value })?.key else { return .legs }
        return MuscleGroup.allCases.first { $0.regionWeights[top] != nil } ?? .legs
    }
}
