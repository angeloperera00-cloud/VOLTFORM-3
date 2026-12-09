import Foundation

// MARK: - MuscleRecoveryEngine
//
// Estimates recovery independently for every tracked muscle (34 MuscleIDs).
// Everything is local, deterministic and explainable — no external service.
//
// For each workout and each muscle:
//
//   effectiveSets = Σ completedSets × involvement(exercise, muscle) × loadFactor
//                   loadFactor = RPE/RIR factor when recorded, otherwise
//                                relative-load factor (vs. your recent best on
//                                that exercise) × session intensity factor
//   fatigue       = 1 − e^(−effectiveSets / saturationSets)          (0…1)
//   window (h)    = baseHours(region)
//                   × volume      (0.7 + 0.5 × fatigue)
//                   × experience  (FitnessLevel)
//                   × sleep       (3-day check-in average, else stated sleep)
//                   × soreness    (per-muscle report if recent, else global)
//                   × hydration
//                   × accumulated (7-day effective sets vs. weekly capacity)
//                   × duration    (long sessions)
//
// Fatigue fades linearly to zero across its window. Fatigue from every
// workout still inside its window is summed, so repeated sessions on the
// same muscle stack:
//
//   recovery% = 100 × (1 − min(1, Σ remainingFatigue))
//
// IMPORTANT: these are estimated fitness indicators built on modelling
// assumptions. They are not clinically measured muscle recovery and not
// medical clearance to exercise.

// MARK: - Inputs

struct TrainedExercise: Hashable {
    var name: String
    /// Legacy group stored on the log; used when `name` is a custom exercise.
    var fallbackGroup: MuscleGroup?
    var completedSets: Int
    /// Heaviest working set in kg, nil or 0 for bodyweight / unknown.
    var topWeightKg: Double?
    var averageRPE: Double?
    var averageRIR: Double?
    /// For unilateral exercises when the side is known; nil = both sides.
    var side: MuscleSide?

    init(name: String, fallbackGroup: MuscleGroup? = nil, completedSets: Int, topWeightKg: Double? = nil,
         averageRPE: Double? = nil, averageRIR: Double? = nil, side: MuscleSide? = nil) {
        self.name = name
        self.fallbackGroup = fallbackGroup
        self.completedSets = completedSets
        self.topWeightKg = topWeightKg
        self.averageRPE = averageRPE
        self.averageRIR = averageRIR
        self.side = side
    }
}

struct TrainingRecord: Hashable, Identifiable {
    var id: String
    var name: String
    var endDate: Date
    var durationMinutes: Int
    var intensity: WorkoutIntensity
    var isManualLog: Bool
    var exercises: [TrainedExercise]
}

struct RecoveryProfile {
    var fitnessLevel: FitnessLevel
    /// Average of recent sleep check-ins (or HealthKit), nil if none recent.
    var recentSleepHours: Double?
    var statedSleep: SleepAverage
    var soreness: SorenessLevel
    var hydration: HydrationLevel
    /// User-reported soreness per region within the last 72 hours.
    var sorenessReports: [MuscleRegion: SorenessLevel]

    init(fitnessLevel: FitnessLevel = .intermediate, recentSleepHours: Double? = nil, statedSleep: SleepAverage = .sevenToEight,
         soreness: SorenessLevel = .low, hydration: HydrationLevel = .moderate, sorenessReports: [MuscleRegion: SorenessLevel] = [:]) {
        self.fitnessLevel = fitnessLevel
        self.recentSleepHours = recentSleepHours
        self.statedSleep = statedSleep
        self.soreness = soreness
        self.hydration = hydration
        self.sorenessReports = sorenessReports
    }

    var effectiveSleep: SleepAverage {
        guard let hours = recentSleepHours else { return statedSleep }
        return SleepAverage.bucket(forHours: hours)
    }
}

extension SleepAverage {
    /// Same bucketing the Home sleep sheet uses, so both agree.
    static func bucket(forHours hours: Double) -> SleepAverage {
        if hours >= 8.25 { return .eightPlus }
        if hours >= 6.5 { return .sevenToEight }
        return .fiveToSix
    }
}

// MARK: - Configuration (every tunable assumption lives here)

struct RecoveryConfiguration {
    /// Hours for a moderate session to fully clear before modifiers.
    var baseRecoveryHours: [MuscleRegion: Double] = [
        .chest: 48, .deltoidAnterior: 42, .deltoidLateral: 36, .deltoidPosterior: 36,
        .biceps: 36, .triceps: 36, .forearms: 24,
        .abdominals: 24, .obliques: 24,
        .trapezius: 36, .latissimus: 48, .lowerBack: 60,
        .glutes: 60, .quadriceps: 60, .hamstrings: 60, .adductors: 48,
        .calves: 36, .tibialis: 24
    ]
    /// Sets at which fatigue reaches ~63% (1 − 1/e). Larger = more sets needed.
    var saturationSets: Double = 6
    /// A muscle receiving less than this in a workout is not counted as trained.
    var minimumEffectiveSets: Double = 1.0
    var sessionIntensityFactor: [WorkoutIntensity: Double] = [.light: 0.8, .moderate: 1.0, .intense: 1.15]
    var longSessionMinutes = 70
    var veryLongSessionMinutes = 100
    /// Accumulated-load multiplier reaches 1 + this when weekly sets double capacity.
    var maxAccumulatedLoadPenalty: Double = 0.25
    /// Look-back for "your recent best" when judging relative load.
    var relativeLoadLookbackDays: Double = 120

    var readyThreshold: Double = 80
    var forecastDays = 7
    var chronicLowSamples = 5
    var chronicLowThreshold: Double = 60
    /// Longest horizon searched for a "ready at" time.
    var readySearchHours = 14 * 24

    var activity = ActivityThresholds()

    static let standard = RecoveryConfiguration()
}

// MARK: - Outputs

enum MuscleStatus: String, CaseIterable, Codable {
    case recovered          // green  80–100 %
    case mostlyRecovered    // yellow 60–79 %
    case recovering         // orange 30–59 %
    case highFatigue        // red     0–29 %
    case inactive           // blue   extended period without recorded training
    case insufficientData   // grey   no meaningful estimate possible

    static func forPercentage(_ percentage: Double) -> MuscleStatus {
        let value = Int(percentage.rounded())
        switch value {
        case 80...: return .recovered
        case 60..<80: return .mostlyRecovered
        case 30..<60: return .recovering
        default: return .highFatigue
        }
    }

    /// Blue and grey are categorical states, never percentages.
    var hasPercentage: Bool { self != .inactive && self != .insufficientData }

    var hex: UInt {
        switch self {
        case .recovered: return 0xD0FF59
        case .mostlyRecovered: return 0xFACC15
        case .recovering: return 0xFB923C
        case .highFatigue: return 0xEF4444
        case .inactive: return 0x60A5FA
        case .insufficientData: return 0x808080
        }
    }

    /// English label; also the String Catalog key.
    var englishLabel: String {
        switch self {
        case .recovered: return "Recovered"
        case .mostlyRecovered: return "Mostly recovered"
        case .recovering: return "Recovering"
        case .highFatigue: return "High estimated fatigue"
        case .inactive: return "No recent training"
        case .insufficientData: return "Not enough data"
        }
    }
}

enum RecoveryFactorKind: String, Codable, CaseIterable {
    case volume, fitnessLevel, sleep, soreness, reportedSoreness, hydration, accumulatedLoad, sessionDuration
}

struct RecoveryFactor: Hashable {
    let kind: RecoveryFactorKind
    let multiplier: Double
}

struct ForecastPoint: Hashable, Identifiable {
    let date: Date
    let percentage: Double
    var id: Date { date }
}

/// One workout's effect on one muscle — the building block of every
/// explanation shown to the user.
struct StimulusContribution: Hashable {
    let recordID: String
    let recordName: String
    let date: Date
    let exercises: [String]
    let effectiveSets: Double
    let initialFatigue: Double
    let windowHours: Double
    let factors: [RecoveryFactor]

    func remainingFatigue(at date: Date) -> Double {
        guard date >= self.date else { return 0 }
        let elapsed = date.timeIntervalSince(self.date) / 3600
        return initialFatigue * max(0, 1 - elapsed / windowHours)
    }

    var clearsAt: Date { date.addingTimeInterval(windowHours * 3600) }
}

struct MuscleRecoveryState {
    let id: MuscleID
    let status: MuscleStatus
    /// nil for blue / grey states.
    let percentage: Double?
    let lastTrained: Date?
    let daysSinceTrained: Double?
    /// When the estimate first reaches the ready threshold (80 %); nil if already there.
    let readyAt: Date?
    let fullyRecoveredAt: Date?
    /// Projection assuming no further training. Empty for blue / grey.
    let forecast: [ForecastPoint]
    /// Under 60 % at each of the last five daily samples.
    let chronicLowRecovery: Bool
    let activity: ActivityLevel
    /// Workouts still holding fatigue right now (what explains the number).
    let activeContributions: [StimulusContribution]
    /// Every counted workout for this muscle in the last 28 days.
    let recentContributions: [StimulusContribution]
}

/// Transparent aggregate for a group of muscles (one Recovery card, or a
/// legacy six-group bucket): the group shows its LEAST recovered member.
struct AggregateRecoveryState {
    let members: [MuscleRecoveryState]
    let status: MuscleStatus
    let percentage: Double?
    /// Member that sets the group's number.
    let limitingMuscle: MuscleID?
    let lastTrained: Date?
    let daysSinceTrained: Double?
    let readyAt: Date?
    let forecast: [ForecastPoint]
    let chronicLowRecovery: Bool
    let activity: ActivityLevel

    init(members: [MuscleRecoveryState]) {
        self.members = members
        let numeric = members.filter { $0.percentage != nil }
        let limiting = numeric.min { ($0.percentage ?? 0) < ($1.percentage ?? 0) }
        let mostRecent = members.compactMap(\.lastTrained).max()

        lastTrained = mostRecent
        daysSinceTrained = members.compactMap(\.daysSinceTrained).min()

        if let limiting, let value = limiting.percentage {
            status = MuscleStatus.forPercentage(value)
            percentage = value
            limitingMuscle = limiting.id
            readyAt = numeric.compactMap(\.readyAt).max()
            chronicLowRecovery = numeric.contains(where: \.chronicLowRecovery)
            // Point-wise minimum keeps the forecast consistent with `percentage`.
            let series = numeric.map(\.forecast).filter { !$0.isEmpty }
            if let first = series.first {
                forecast = first.indices.map { index in
                    ForecastPoint(date: first[index].date,
                                  percentage: series.map { $0.indices.contains(index) ? $0[index].percentage : 100 }.min() ?? 100)
                }
            } else {
                forecast = []
            }
        } else {
            status = members.contains { $0.status == .inactive } ? .inactive : .insufficientData
            percentage = nil
            limitingMuscle = nil
            readyAt = nil
            chronicLowRecovery = false
            forecast = []
        }

        // Group activity follows its most recently trained member.
        let recentMember = members
            .filter { $0.daysSinceTrained != nil }
            .min { ($0.daysSinceTrained ?? .infinity) < ($1.daysSinceTrained ?? .infinity) }
        activity = recentMember?.activity ?? members.map(\.activity).min() ?? .noData
    }
}

struct TwinRecoveryReport {
    let evaluatedAt: Date
    let muscles: [MuscleID: MuscleRecoveryState]
    let groups: [RecoveryGroup: AggregateRecoveryState]
    let readiness: TrainingReadiness
    let hasAnyTrainingData: Bool

    init(evaluatedAt: Date, muscles: [MuscleID: MuscleRecoveryState], readiness: TrainingReadiness,
         hasAnyTrainingData: Bool) {
        self.evaluatedAt = evaluatedAt
        self.muscles = muscles
        self.readiness = readiness
        self.hasAnyTrainingData = hasAnyTrainingData
        var groups: [RecoveryGroup: AggregateRecoveryState] = [:]
        for group in RecoveryGroup.allCases {
            groups[group] = AggregateRecoveryState(members: group.muscleIDs.compactMap { muscles[$0] })
        }
        self.groups = groups
    }

    func state(for id: MuscleID) -> MuscleRecoveryState? { muscles[id] }

    func group(_ group: RecoveryGroup) -> AggregateRecoveryState {
        groups[group] ?? AggregateRecoveryState(members: [])
    }

    func aggregate(of regions: [MuscleRegion]) -> AggregateRecoveryState {
        AggregateRecoveryState(members: regions.flatMap(\.muscleIDs).compactMap { muscles[$0] })
    }

    func legacyGroup(_ group: MuscleGroup) -> AggregateRecoveryState {
        aggregate(of: group.regions)
    }

    /// Mean of the eight groups that have an estimate; nil when none do.
    var overallPercentage: Double? {
        let values = RecoveryGroup.allCases.compactMap { self.group($0).percentage }
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +) / Double(values.count)
    }

    func groups(with status: MuscleStatus) -> [RecoveryGroup] {
        RecoveryGroup.allCases.filter { group($0).status == status }
    }
}

// MARK: - Engine

enum MuscleRecoveryEngine {

    static func evaluate(
        records: [TrainingRecord],
        profile: RecoveryProfile,
        at now: Date,
        configuration config: RecoveryConfiguration = .standard
    ) -> TwinRecoveryReport {
        let past = records
            .filter { $0.endDate <= now }
            .sorted { $0.endDate < $1.endDate }

        let stimuli = buildStimuli(records: past, profile: profile, config: config)
        let firstTrainingDate = stimuli.values.flatMap { $0 }.map(\.date).min()
        let trackingSpanDays = firstTrainingDate.map { now.timeIntervalSince($0) / 86400 }

        var muscles: [MuscleID: MuscleRecoveryState] = [:]
        for id in MuscleID.allCases {
            muscles[id] = state(for: id, stimuli: stimuli[id] ?? [], trackingSpanDays: trackingSpanDays,
                                now: now, config: config)
        }

        let lastWorkout = past.last(where: { record in
            record.exercises.contains { $0.completedSets > 0 }
        })?.endDate
        let readiness = TrainingReadinessEngine.assess(lastWorkout: lastWorkout, now: now,
                                                       thresholds: config.activity)

        return TwinRecoveryReport(evaluatedAt: now, muscles: muscles, readiness: readiness,
                                  hasAnyTrainingData: firstTrainingDate != nil)
    }

    // MARK: Per-muscle state

    private static func state(
        for id: MuscleID,
        stimuli: [StimulusContribution],
        trackingSpanDays: Double?,
        now: Date,
        config: RecoveryConfiguration
    ) -> MuscleRecoveryState {
        let lastTrained = stimuli.last?.date
        let daysSince = lastTrained.map { now.timeIntervalSince($0) / 86400 }
        let activity = MuscleActivityEngine.level(stimulusDates: stimuli.map(\.date), now: now,
                                                  thresholds: config.activity)
        let recent = stimuli.filter { now.timeIntervalSince($0.date) <= 28 * 86400 }

        // Grey: never trained, and not tracked long enough to call it inactive.
        // Blue: never trained over a long tracked period, or not trained recently.
        guard let daysSince else {
            let longTracked = (trackingSpanDays ?? 0) >= config.activity.inactiveDays
            return MuscleRecoveryState(
                id: id, status: longTracked ? .inactive : .insufficientData, percentage: nil,
                lastTrained: nil, daysSinceTrained: nil, readyAt: nil, fullyRecoveredAt: nil,
                forecast: [], chronicLowRecovery: false,
                activity: longTracked ? MuscleActivityEngine.level(forDays: trackingSpanDays ?? 0, thresholds: config.activity) : .noData,
                activeContributions: [], recentContributions: []
            )
        }
        if daysSince >= config.activity.inactiveDays {
            return MuscleRecoveryState(
                id: id, status: .inactive, percentage: nil, lastTrained: lastTrained,
                daysSinceTrained: daysSince, readyAt: nil, fullyRecoveredAt: nil, forecast: [],
                chronicLowRecovery: false, activity: activity, activeContributions: [],
                recentContributions: recent
            )
        }

        // Only workouts whose fatigue window reaches the sampled range matter
        // (oldest sample is the chronic-low look-back), which keeps the hourly
        // ready-time search cheap even with years of history.
        let earliestSample = now.addingTimeInterval(-Double(config.chronicLowSamples) * 86400)
        let stimuli = stimuli.filter { $0.clearsAt > earliestSample }

        let current = recovery(at: now, stimuli: stimuli)
        let active = stimuli.filter { $0.remainingFatigue(at: now) > 0 }

        var readyAt: Date? = nil
        if current < config.readyThreshold {
            for hour in 1...config.readySearchHours {
                let date = now.addingTimeInterval(Double(hour) * 3600)
                if recovery(at: date, stimuli: stimuli) >= config.readyThreshold {
                    readyAt = date
                    break
                }
            }
        }
        let fullyRecoveredAt = active.map(\.clearsAt).max()

        let forecast = (0..<config.forecastDays).map { day -> ForecastPoint in
            let date = now.addingTimeInterval(Double(day) * 86400)
            return ForecastPoint(date: date, percentage: recovery(at: date, stimuli: stimuli))
        }

        let samples = (0..<config.chronicLowSamples).map { day in
            recovery(at: now.addingTimeInterval(-Double(day) * 86400), stimuli: stimuli)
        }
        let chronicLow = samples.count == config.chronicLowSamples
            && samples.allSatisfy { $0 < config.chronicLowThreshold }

        return MuscleRecoveryState(
            id: id, status: .forPercentage(current), percentage: current, lastTrained: lastTrained,
            daysSinceTrained: daysSince, readyAt: readyAt, fullyRecoveredAt: fullyRecoveredAt,
            forecast: forecast, chronicLowRecovery: chronicLow, activity: activity,
            activeContributions: active, recentContributions: recent
        )
    }

    static func recovery(at date: Date, stimuli: [StimulusContribution]) -> Double {
        let fatigue = stimuli.reduce(0) { $0 + $1.remainingFatigue(at: date) }
        return 100 * (1 - min(1, fatigue))
    }

    // MARK: Stimuli

    private struct RawStimulus {
        let record: TrainingRecord
        var effectiveSets: Double
        var exercises: [String]
    }

    private static func buildStimuli(
        records: [TrainingRecord],
        profile: RecoveryProfile,
        config: RecoveryConfiguration
    ) -> [MuscleID: [StimulusContribution]] {
        var raw: [MuscleID: [RawStimulus]] = [:]
        var bestLoads: [String: [(date: Date, weight: Double)]] = [:]

        for record in records {
            var perMuscle: [MuscleID: (sets: Double, exercises: [String])] = [:]

            for exercise in record.exercises where exercise.completedSets > 0 {
                let definition = ExerciseDatabase.definition(named: exercise.name)
                let involvement = definition?.involvement ?? exercise.fallbackGroup?.regionWeights ?? [:]
                guard !involvement.isEmpty else { continue }

                let key = definition?.id ?? exercise.name.lowercased()
                let factor = loadFactor(for: exercise, record: record, previousLoads: bestLoads[key] ?? [], config: config)
                if let weight = exercise.topWeightKg, weight > 0 {
                    bestLoads[key, default: []].append((record.endDate, weight))
                }

                let sets = Double(exercise.completedSets) * factor
                for (region, weight) in involvement {
                    let targets: [MuscleID]
                    if region.isBilateral, definition?.isUnilateral == true,
                       let side = exercise.side, side != .center {
                        targets = [MuscleID(region: region, side: side)]
                    } else {
                        targets = region.muscleIDs
                    }
                    for target in targets {
                        var entry = perMuscle[target] ?? (0, [])
                        entry.sets += sets * weight
                        if !entry.exercises.contains(exercise.name) { entry.exercises.append(exercise.name) }
                        perMuscle[target] = entry
                    }
                }
            }

            for (id, entry) in perMuscle where entry.sets >= config.minimumEffectiveSets {
                raw[id, default: []].append(RawStimulus(record: record, effectiveSets: entry.sets, exercises: entry.exercises))
            }
        }

        var result: [MuscleID: [StimulusContribution]] = [:]
        for (id, list) in raw {
            // Rolling 7-day effective-set total (list is chronological).
            var windowStart = 0
            var weeklySets = 0.0
            var contributions: [StimulusContribution] = []
            contributions.reserveCapacity(list.count)
            for stimulus in list {
                weeklySets += stimulus.effectiveSets
                let weekStart = stimulus.record.endDate.addingTimeInterval(-7 * 86400)
                while list[windowStart].record.endDate <= weekStart {
                    weeklySets -= list[windowStart].effectiveSets
                    windowStart += 1
                }
                contributions.append(contribution(for: stimulus, muscle: id, weeklySets: weeklySets, profile: profile, config: config))
            }
            result[id] = contributions
        }
        return result
    }

    private static func contribution(
        for stimulus: RawStimulus,
        muscle: MuscleID,
        weeklySets: Double,
        profile: RecoveryProfile,
        config: RecoveryConfiguration
    ) -> StimulusContribution {
        let fatigue = 1 - exp(-stimulus.effectiveSets / config.saturationSets)
        let base = config.baseRecoveryHours[muscle.region] ?? 48

        let capacity = Double(profile.fitnessLevel.weeklySetsPerMuscle)
        let overload = min(1, max(0, weeklySets / capacity - 1))

        let duration = stimulus.record.durationMinutes
        let durationFactor = duration > config.veryLongSessionMinutes ? 1.10 : (duration > config.longSessionMinutes ? 1.05 : 1.0)

        let reported = profile.sorenessReports[muscle.region]
        let factors: [RecoveryFactor] = [
            RecoveryFactor(kind: .volume, multiplier: 0.7 + 0.5 * fatigue),
            RecoveryFactor(kind: .fitnessLevel, multiplier: profile.fitnessLevel.recoveryMultiplier),
            RecoveryFactor(kind: .sleep, multiplier: profile.effectiveSleep.recoveryMultiplier),
            reported.map { RecoveryFactor(kind: .reportedSoreness, multiplier: $0.recoveryMultiplier) }
                ?? RecoveryFactor(kind: .soreness, multiplier: profile.soreness.recoveryMultiplier),
            RecoveryFactor(kind: .hydration, multiplier: profile.hydration.recoveryMultiplier),
            RecoveryFactor(kind: .accumulatedLoad, multiplier: 1 + config.maxAccumulatedLoadPenalty * overload),
            RecoveryFactor(kind: .sessionDuration, multiplier: durationFactor)
        ]
        let window = factors.reduce(base) { $0 * $1.multiplier }

        return StimulusContribution(
            recordID: stimulus.record.id, recordName: stimulus.record.name, date: stimulus.record.endDate,
            exercises: stimulus.exercises, effectiveSets: stimulus.effectiveSets,
            initialFatigue: fatigue, windowHours: window, factors: factors
        )
    }

    /// How hard the logged sets were, relative to a moderate working set.
    static func loadFactor(
        for exercise: TrainedExercise,
        record: TrainingRecord,
        previousLoads: [(date: Date, weight: Double)],
        config: RecoveryConfiguration
    ) -> Double {
        let rpe = exercise.averageRPE ?? exercise.averageRIR.map { 10 - $0 }
        if let rpe {
            switch rpe {
            case 9.5...: return 1.15
            case 8.5..<9.5: return 1.05
            case 7.5..<8.5: return 1.0
            case 6.5..<7.5: return 0.9
            default: return 0.75
            }
        }

        let sessionFactor = config.sessionIntensityFactor[record.intensity] ?? 1.0
        guard let weight = exercise.topWeightKg, weight > 0 else { return sessionFactor }

        let lookbackStart = record.endDate.addingTimeInterval(-config.relativeLoadLookbackDays * 86400)
        let best = previousLoads.filter { $0.date >= lookbackStart && $0.date < record.endDate }.map(\.weight).max()
        guard let best, best > 0 else { return sessionFactor }

        let relative = weight / best
        let relativeFactor: Double
        switch relative {
        case 0.9...: relativeFactor = 1.05
        case 0.75..<0.9: relativeFactor = 1.0
        case 0.6..<0.75: relativeFactor = 0.9
        default: relativeFactor = 0.8
        }
        return relativeFactor * sessionFactor
    }
}
