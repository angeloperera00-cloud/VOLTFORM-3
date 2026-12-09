import SwiftUI
import SwiftData

/// Detail for one Recovery group: current estimate, every muscle inside it,
/// the forecast, exactly which workouts and factors produced the number,
/// recent training, and a suggested next step. The interactive 3D view
/// slots into the header once the processed Twin assets are in the project.
struct MuscleGroupDetailView: View {
    let group: RecoveryGroup

    @Environment(\.dismiss) private var dismiss
    @Query private var profiles: [UserProfile]
    @Query(sort: \WorkoutSession.startDate, order: .reverse) private var sessions: [WorkoutSession]

    @State private var soreness: SorenessLevel?
    @State private var sorenessRevision = 0
    @State private var twinLoadFailed = false

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                header
                if let profile = profiles.first {
                    let _ = sorenessRevision
                    let report = TwinRecovery.report(profile: profile, sessions: sessions)
                    let state = report.group(group)
                    twinCard(report: report, model: TwinModel.resolve(stored: profile.twinModelRaw, gender: profile.gender))
                    summaryCard(state, report: report)
                    sorenessCard
                    musclesCard(report: report, now: report.evaluatedAt)
                    if state.status.hasPercentage, !state.forecast.isEmpty {
                        forecastCard(state)
                    }
                    explanationCard(state)
                    historyCard(state)
                    suggestionCard(state, report: report)
                }
                Text("Estimates are based on your recorded training and modelling assumptions. They aren't medical measurements or clearance to exercise.")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.voltTextMuted)
            }
            .padding(20)
        }
        .background(Color.voltOffWhite)
    }

    // MARK: Header

    private var header: some View {
        HStack {
            Text(group.localizedName)
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(Color.voltTextDark)
            Spacer()
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.voltTextDark)
                    .frame(width: 44, height: 44)
                    .background(Color.voltCard)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Close"))
        }
    }

    // MARK: 3D

    private func twinCard(report: TwinRecoveryReport, model: TwinModel) -> some View {
        Group {
            if twinLoadFailed {
                MusclePreviewThumbnail(group: group, status: report.group(group).status)
                    .frame(height: 220)
            } else {
                DigitalTwinView(
                    model: model,
                    colors: report.twinColors(highlighting: group),
                    facing: group.preferredFacing,
                    onLoadFailed: { twinLoadFailed = true }
                )
                .frame(height: 300)
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("3D view with \(group.localizedName) highlighted"))
                .accessibilityHint(Text("Drag to rotate, pinch to zoom."))
            }
        }
    }

    // MARK: Soreness

    private var sorenessCard: some View {
        let options: [SorenessLevel?] = [nil, .low, .moderate, .high]
        return VStack(alignment: .leading, spacing: 10) {
            sectionTitle(String(localized: "How does it feel today?"))
            HStack(spacing: 8) {
                ForEach(options.indices, id: \.self) { index in
                    let option = options[index]
                    Button {
                        soreness = option
                        SorenessStore().record(option, for: group.regions)
                        sorenessRevision += 1
                    } label: {
                        Text(sorenessLabel(option))
                            .font(.system(size: 12, weight: .semibold))
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .background(soreness == option ? Color.voltLime : Color.voltSoftGray)
                            .foregroundStyle(soreness == option ? Color.voltOnLime : Color.voltTextDark)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(soreness == option ? .isSelected : [])
                }
            }
            Text("Optional. Soreness you report adjusts this group's estimate for 72 hours.")
                .font(.system(size: 11))
                .foregroundStyle(Color.voltTextMuted)
        }
        .voltCard()
        .onAppear {
            let recent = SorenessStore().recent()
            soreness = group.regions.compactMap { recent[$0] }.max(by: { $0.recoveryMultiplier < $1.recoveryMultiplier })
        }
    }

    private func sorenessLabel(_ level: SorenessLevel?) -> String {
        switch level {
        case nil: return String(localized: "None")
        case .low?: return String(localized: "Low")
        case .moderate?: return String(localized: "Moderate")
        case .high?: return String(localized: "High")
        }
    }

    // MARK: Summary

    private func summaryCard(_ state: AggregateRecoveryState, report: TwinRecoveryReport) -> some View {
        HStack(alignment: .center, spacing: 16) {
            MusclePreviewThumbnail(group: group, status: state.status)
                .frame(width: 84, height: 84)
            VStack(alignment: .leading, spacing: 6) {
                if let percentage = state.percentage {
                    Text("\(Int(percentage.rounded()))%")
                        .font(.system(size: 32, weight: .bold))
                        .foregroundStyle(state.status.color)
                }
                Text(state.status.label)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(state.percentage == nil ? state.status.color : Color.voltTextDark)
                Text(summaryText(state, report: report))
                    .font(.system(size: 12))
                    .foregroundStyle(Color.voltTextMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .voltCard()
        .accessibilityElement(children: .combine)
    }

    private func summaryText(_ state: AggregateRecoveryState, report: TwinRecoveryReport) -> String {
        switch state.status {
        case .insufficientData:
            return String(localized: "There isn't enough recorded training to estimate this group yet. Log a workout that trains it — including one done outside VOLTFORM.")
        case .inactive:
            if let days = state.daysSinceTrained {
                return String(localized: "No recorded training for \(Int(days)) days. This reflects recorded activity only — not injury or muscle loss.")
            }
            return String(localized: "No training recorded for this group yet.")
        default:
            var parts: [String] = []
            if let limiting = state.limitingMuscle, state.members.count > 1 {
                parts.append(String(localized: "Shows the least recovered muscle: \(limiting.region.localizedName)."))
            }
            if let readyAt = state.readyAt {
                parts.append(String(localized: "Estimated to reach 80% \(VoltFormat.readyBy(readyAt))."))
            }
            return parts.joined(separator: " ")
        }
    }

    // MARK: Muscles

    private func musclesCard(report: TwinRecoveryReport, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle(String(localized: "Muscles"))
            ForEach(group.regions, id: \.self) { region in
                let ids = region.muscleIDs
                let states = ids.compactMap { report.state(for: $0) }
                let representative = states.first
                HStack(spacing: 10) {
                    Circle()
                        .fill(report.aggregate(of: [region]).status.color)
                        .frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(region.localizedName)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Color.voltTextDark)
                        Text(volumeText(representative, now: now))
                            .font(.system(size: 11))
                            .foregroundStyle(Color.voltTextMuted)
                    }
                    Spacer()
                    Text(sideText(states))
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Color.voltTextDark)
                        .multilineTextAlignment(.trailing)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .voltCard()
    }

    private func sideText(_ states: [MuscleRecoveryState]) -> String {
        let values = states.map { $0.percentage.map { "\(Int($0.rounded()))%" } ?? $0.status.shortLabel }
        if states.count == 2, values[0] != values[1] {
            return String(localized: "L \(values[0]) · R \(values[1])")
        }
        return values.first ?? "—"
    }

    private func volumeText(_ state: MuscleRecoveryState?, now: Date) -> String {
        guard let state, !state.recentContributions.isEmpty else {
            return String(localized: "No training in the last 28 days")
        }
        let week = state.recentContributions
            .filter { now.timeIntervalSince($0.date) <= 7 * 86400 }
            .reduce(0) { $0 + $1.effectiveSets }
        let month = state.recentContributions.reduce(0) { $0 + $1.effectiveSets }
        return String(localized: "7 days: \(Self.oneDecimal(week)) sets · 28 days: \(Self.oneDecimal(month)) sets")
    }

    // MARK: Forecast

    private func forecastCard(_ state: AggregateRecoveryState) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle(String(localized: "7-day forecast"))
            Text("Assumes no further training for this group.")
                .font(.system(size: 11))
                .foregroundStyle(Color.voltTextMuted)
            SparklineChart(points: state.forecast.map { TrendPoint(date: $0.date, value: $0.percentage) },
                           tint: state.status.color)
                .frame(height: 70)
            HStack(spacing: 0) {
                ForEach(state.forecast) { point in
                    VStack(spacing: 2) {
                        Text(point.date.formatted(.dateTime.weekday(.abbreviated)))
                            .font(.system(size: 10, weight: .medium))
                        Text("\(Int(point.percentage.rounded()))%")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(MuscleStatus.forPercentage(point.percentage).color)
                    }
                    .foregroundStyle(Color.voltTextMuted)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .voltCard()
    }

    // MARK: Explanation

    private func explanationCard(_ state: AggregateRecoveryState) -> some View {
        let limiting = state.limitingMuscle.flatMap { id in state.members.first { $0.id == id } }
        let contributions = limiting?.activeContributions ?? []

        return VStack(alignment: .leading, spacing: 12) {
            sectionTitle(String(localized: "How this estimate works"))
            if contributions.isEmpty {
                Text(state.status.hasPercentage
                     ? String(localized: "No recent workout is still affecting this group, so it's estimated as recovered.")
                     : String(localized: "An estimate needs at least one recorded workout that trains this group within the last 30 days."))
                    .font(.system(size: 12))
                    .foregroundStyle(Color.voltTextMuted)
            } else {
                ForEach(contributions, id: \.self) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(item.recordName) · \(VoltFormat.relativeDay(item.date))")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.voltTextDark)
                        Text(String(localized: "\(Self.oneDecimal(item.effectiveSets)) effective sets → \(Int((item.initialFatigue * 100).rounded()))% estimated fatigue, clearing over about \(Int(item.windowHours.rounded())) h"))
                            .font(.system(size: 12))
                            .foregroundStyle(Color.voltTextMuted)
                        let adjustments = item.factors.filter { abs($0.multiplier - 1) >= 0.005 && $0.kind != .volume }
                        if !adjustments.isEmpty {
                            Text(adjustments.map(Self.factorText).joined(separator: " · "))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Color.voltTextMuted)
                        }
                    }
                }
                Text("Fatigue from each workout fades steadily over its window; overlapping workouts add up.")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.voltTextMuted)
            }
        }
        .voltCard()
    }

    private static func factorText(_ factor: RecoveryFactor) -> String {
        let percent = Int(((factor.multiplier - 1) * 100).rounded())
        let signed = percent > 0 ? "+\(percent)%" : "\(percent)%"
        let name: String
        switch factor.kind {
        case .volume: name = String(localized: "Volume")
        case .fitnessLevel: name = String(localized: "Experience")
        case .sleep: name = String(localized: "Sleep")
        case .soreness: name = String(localized: "Soreness")
        case .reportedSoreness: name = String(localized: "Reported soreness")
        case .hydration: name = String(localized: "Hydration")
        case .accumulatedLoad: name = String(localized: "Weekly load")
        case .sessionDuration: name = String(localized: "Session length")
        }
        return "\(name) \(signed)"
    }

    // MARK: History

    private struct HistoryEntry: Identifiable {
        let id: String
        let name: String
        let date: Date
        var exercises: [String]
    }

    private func historyCard(_ state: AggregateRecoveryState) -> some View {
        var byRecord: [String: HistoryEntry] = [:]
        for member in state.members {
            for item in member.recentContributions {
                var entry = byRecord[item.recordID]
                    ?? HistoryEntry(id: item.recordID, name: item.recordName, date: item.date, exercises: [])
                for exercise in item.exercises where !entry.exercises.contains(exercise) {
                    entry.exercises.append(exercise)
                }
                byRecord[item.recordID] = entry
            }
        }
        let entries = byRecord.values.sorted { $0.date > $1.date }

        return VStack(alignment: .leading, spacing: 10) {
            sectionTitle(String(localized: "Last 28 days"))
            if entries.isEmpty {
                Text("No workouts in the last 28 days trained this group.")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.voltTextMuted)
            } else {
                ForEach(Array(entries.prefix(8))) { entry in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(LocalizedStringKey(entry.name))
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Color.voltTextDark)
                            Spacer()
                            Text(entry.date.formatted(date: .abbreviated, time: .omitted))
                                .font(.system(size: 11))
                                .foregroundStyle(Color.voltTextMuted)
                        }
                        Text(entry.exercises.joined(separator: ", "))
                            .font(.system(size: 11))
                            .foregroundStyle(Color.voltTextMuted)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .voltCard()
    }

    // MARK: Suggestion

    private func suggestionCard(_ state: AggregateRecoveryState, report: TwinRecoveryReport) -> some View {
        let advice: String
        var exercises: [ExerciseDefinition] = []

        switch state.status {
        case .highFatigue, .recovering:
            advice = String(localized: "Consider training a different muscle group today, or keep this one to a light session.")
        case .mostlyRecovered:
            advice = String(localized: "Light to moderate work is reasonable. Save heavy sets until it's estimated ready.")
        case .recovered, .inactive, .insufficientData:
            exercises = suggestedExercises(state)
            advice = report.readiness.recommendsGradualReturn || state.status == .inactive
                ? String(localized: "Ease back in: lighter weights and about 2 sets per exercise for your first sessions.")
                : String(localized: "Ready for a session. Good options for this group:")
        }

        return VStack(alignment: .leading, spacing: 10) {
            sectionTitle(String(localized: "Suggested next"))
            Text(advice)
                .font(.system(size: 13))
                .foregroundStyle(Color.voltTextDark)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(exercises, id: \.id) { exercise in
                HStack(spacing: 10) {
                    Image(systemName: "dumbbell.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.voltLime)
                    Text(LocalizedStringKey(exercise.name))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.voltTextDark)
                }
            }
            Text("Normal muscle soreness is expected. If something hurts, skip it and rest.")
                .font(.system(size: 11))
                .foregroundStyle(Color.voltTextMuted)
        }
        .voltCard()
    }

    /// One exercise per region, least-trained region first.
    private func suggestedExercises(_ state: AggregateRecoveryState) -> [ExerciseDefinition] {
        let monthlySets: [MuscleRegion: Double] = Dictionary(uniqueKeysWithValues: group.regions.map { region -> (MuscleRegion, Double) in
            let member = state.members.first { $0.id.region == region }
            return (region, member?.recentContributions.reduce(0) { $0 + $1.effectiveSets } ?? 0)
        })
        var picked: [ExerciseDefinition] = []
        for region in group.regions.sorted(by: { (monthlySets[$0] ?? 0) < (monthlySets[$1] ?? 0) }) {
            if let exercise = ExerciseDatabase.exercises(primarilyTraining: region).first(where: { candidate in
                !picked.contains(where: { $0.id == candidate.id })
            }) {
                picked.append(exercise)
            }
            if picked.count == 3 { break }
        }
        return picked
    }

    // MARK: Helpers

    private func sectionTitle(_ text: String) -> some View {
        Text(LocalizedStringKey(text))
            .font(.system(size: 15, weight: .bold))
            .foregroundStyle(Color.voltTextDark)
            .accessibilityAddTraits(.isHeader)
    }

    private static func oneDecimal(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1)))
    }
}
