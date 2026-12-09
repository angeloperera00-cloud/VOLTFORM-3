import Foundation

// Estimates driven by the profile's own height, weight, sex and training
// level (BMI-based body-fat and lean-mass estimates, labelled "Est." in the
// UI). It does not invent per-muscle scores, symmetry, posture or a
// "metabolic age".
// The interface is designed so a real Vision/CoreML pipeline can replace the
// internals later: feed it frames, return the same BodyScanResult shape.
enum BodyAnalysisEngine {

    static func analyze(profile: UserProfile) -> BodyScanResult {
        let heightM = max(profile.heightCm, 100) / 100
        let bmi = profile.weightKg / (heightM * heightM)

        // --- Body fat estimate ---
        var bodyFat: Double
        switch profile.gender {
        case .male: bodyFat = max(8, min(34, bmi * 1.05 - 8))
        case .female: bodyFat = max(14, min(42, bmi * 1.05 + 2))
        case .other: bodyFat = max(10, min(38, bmi * 1.05 - 3))
        }
        switch profile.fitnessLevel {
        case .beginner: bodyFat += 1
        case .intermediate: break
        case .advanced: bodyFat = max(6, bodyFat - 3)
        }

        let highFat = profile.gender == .female ? bodyFat > 32 : bodyFat > 22
        let lowFat = profile.gender == .female ? bodyFat < 22 : bodyFat < 14

        // --- Somatotype / composition classification ---
        let bodyType: BodyType
        switch true {
        case bmi >= 30:
            bodyType = .overweight
        case bmi >= 27 && profile.fitnessLevel == .advanced && !highFat:
            bodyType = .muscular
        case bmi >= 26.5:
            bodyType = .endomorph
        case bmi < 25 && highFat:
            bodyType = .skinnyFat
        case bmi < 19.5:
            bodyType = .ectomorph
        case lowFat && profile.fitnessLevel != .beginner:
            bodyType = bmi >= 23.5 ? .athletic : .lean
        case profile.fitnessLevel == .advanced:
            bodyType = .athletic
        default:
            bodyType = .mesomorph
        }

        // --- Lean mass estimate ---
        var muscleMass = profile.weightKg * (1 - bodyFat / 100) * (profile.gender == .male ? 0.62 : 0.55)
        if profile.fitnessLevel == .advanced { muscleMass *= 1.05 }

        // No invented measurements: metabolic age, per-muscle development,
        // symmetry and posture cannot be derived from height and weight, so
        // they are left unavailable (0 / empty). Posture is filled in only
        // from a real Vision body-pose measurement of the user's photo.
        return BodyScanResult(
            date: .now,
            bodyType: bodyType,
            bodyFatPercent: (bodyFat * 10).rounded() / 10,
            muscleMassKg: (muscleMass * 10).rounded() / 10,
            metabolicAge: 0,
            postureScore: 0,
            symmetryScore: 0,
            strongest: [],
            weakest: [],
            suggestedFocus: [],
            muscleDistribution: [:]
        )
    }
}
