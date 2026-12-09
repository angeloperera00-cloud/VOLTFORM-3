import SwiftUI
import Observation

@Observable
final class OnboardingStateManager {
    var step: Int = 1

    /// Optional — left empty, the app calls the user "Athlete".
    var name: String = ""

    var goal: FitnessGoal? = nil
    var level: FitnessLevel? = nil
    var trainingDays: Int? = nil

    /// VOLTFORM's plan or the user's own routine (chosen in step 4).
    var planMode: PlanMode? = nil
    var customPlan = CustomPlan()

    var age: String = "25"
    var height: String = "180"
    var weight: String = "75"
    var gender: Gender = .male

    var dreamBody: BodyType? = nil

    var sleep: SleepAverage = .sevenToEight
    var soreness: SorenessLevel = .low
    var hydration: HydrationLevel = .good

    var didScan = false

    func next() {
        withAnimation(.easeInOut(duration: 0.35)) { step += 1 }
    }

    func back() {
        guard step > 1 else { return }
        withAnimation(.easeInOut(duration: 0.35)) { step -= 1 }
    }

    func buildProfile() -> UserProfile {
        let ownPlan = planMode == .custom
        let days = ownPlan && !customPlan.isEmpty ? customPlan.trainingDays.count : (trainingDays ?? 4)
        let profile = UserProfile(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            age: Int(age) ?? 24,
            heightCm: Double(height) ?? 180,
            weightKg: Double(weight) ?? 82,
            gender: gender,
            goal: goal ?? .buildMuscle,
            fitnessLevel: level ?? .intermediate,
            trainingDaysPerWeek: days,
            dreamBody: dreamBody ?? .athletic,
            sleepAverage: sleep,
            soreness: soreness,
            hydration: hydration,
            currentBodyType: .athletic
        )
        profile.planMode = planMode ?? .voltform
        if ownPlan { profile.customPlanJSON = customPlan.json }
        return profile
    }
}
