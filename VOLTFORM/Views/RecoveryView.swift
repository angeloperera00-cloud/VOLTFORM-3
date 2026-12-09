import SwiftUI
import SwiftData

struct RecoveryView: View {
    @Environment(\.modelContext) private var context
    @Query private var profiles: [UserProfile]
    @Query(sort: \WorkoutSession.startDate, order: .reverse) private var sessions: [WorkoutSession]
    @Query(sort: \DailyRecoveryCheckIn.date, order: .reverse) private var checkIns: [DailyRecoveryCheckIn]
    @Query(sort: \BodyScanResult.date, order: .reverse) private var scans: [BodyScanResult]

    @State private var now = Date()
    @State private var showCheckIn = false
    @State private var selectedGroup: RecoveryGroup?

    private var profile: UserProfile? { profiles.first }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("Recovery")
                        .font(.system(size: 26, weight: .bold))
                        .foregroundStyle(Color.voltTextDark)
                    Spacer()
                    Button { showCheckIn = true } label: {
                        Label("Check in", systemImage: "plus")
                            .font(.system(size: 13, weight: .semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(Color.voltLime)
                            .foregroundStyle(Color.voltOnLime)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }

                if let profile {
                    let report = TwinRecovery.report(profile: profile, sessions: sessions, at: now)

                    overviewCard(profile: profile, report: report)

                    if let guidance = guidanceText(for: report) {
                        guidanceCard(guidance)
                    }

                    Text("Muscle Recovery Forecast")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(Color.voltTextDark)
                        .padding(.top, 4)

                    VStack(spacing: 12) {
                        ForEach(RecoveryGroup.allCases) { group in
                            Button { selectedGroup = group } label: {
                                MuscleRecoveryCard(group: group, state: report.group(group))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Text("Recovery percentages are estimates based on your recorded training. They are not medical measurements or clearance to exercise.")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.voltTextMuted)
                        .padding(.top, 4)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .background(Color.voltOffWhite)
        .onAppear { now = Date() }
        .sheet(isPresented: $showCheckIn) {
            RecoveryCheckInSheet {
                now = Date()
            }
            .presentationDetents([.medium])
        }
        .sheet(item: $selectedGroup) { group in
            MuscleGroupDetailView(group: group)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
    }

    private func overviewCard(profile: UserProfile, report: TwinRecoveryReport) -> some View {
        let overall = report.overallPercentage
        let sleepAvg = RecoveryEngine.sleepThreeDayAverage(checkIns: checkIns, fallback: profile.sleepAverage.hours)

        return VStack(spacing: 16) {
            HStack(spacing: 20) {
                if let overall {
                    RecoveryRing(percentage: overall, size: 104, caption: MuscleStatus.forPercentage(overall).shortLabel,
                                 tint: MuscleStatus.forPercentage(overall).color)
                } else {
                    ZStack {
                        Circle().stroke(Color.voltSoftGray, lineWidth: 10)
                        VStack(spacing: 2) {
                            Text("—")
                                .font(.system(size: 26, weight: .bold))
                                .foregroundStyle(Color.voltTextDark)
                            Text(report.hasAnyTrainingData ? MuscleStatus.inactive.shortLabel : MuscleStatus.insufficientData.shortLabel)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(Color.voltTextMuted)
                        }
                    }
                    .frame(width: 104, height: 104)
                    .accessibilityElement(children: .combine)
                }
                VStack(alignment: .leading, spacing: 12) {
                    overviewRow(icon: "moon.fill", label: "Sleep", value: VoltFormat.hoursMinutes(sleepAvg), delta: "3-day avg", deltaColor: .voltTextMuted)
                    overviewRow(icon: "drop.fill", label: "Hydration", value: profile.hydration.rawValue, delta: profile.hydration == .good ? "+3%" : (profile.hydration == .low ? "+6% slower" : "—"), deltaColor: profile.hydration == .good ? .voltLimeDeep : .voltWarning)
                    overviewRow(icon: "waveform.path.ecg", label: "Soreness", value: profile.soreness.rawValue, delta: profile.soreness == .low ? "-2%" : (profile.soreness == .high ? "+20% slower" : "+5%"), deltaColor: profile.soreness == .low ? .voltLimeDeep : .voltWarning)
                }
            }
        }
        .voltCard()
    }

    /// Grey: how to get an estimate. Long break: gradual return. Otherwise nothing.
    private func guidanceText(for report: TwinRecoveryReport) -> (icon: String, title: String, body: String)? {
        switch report.readiness.level {
        case .newUser:
            return (icon: "plus.circle.fill",
                    title: String(localized: "No workouts recorded yet"),
                    body: String(localized: "Record a workout — including ones done outside VOLTFORM — and each muscle group will get its own recovery estimate."))
        case .gentleReturn, .rebuild, .returnToTraining:
            let days = report.readiness.daysSinceLastWorkout ?? 0
            return (icon: "arrow.uturn.up.circle.fill",
                    title: String(localized: "\(days) days since your last recorded workout"),
                    body: String(localized: "Recovery from past workouts and current conditioning are different things. Start with lighter sessions and fewer sets, and build back up gradually. Trained elsewhere? Log it so your Twin stays accurate."))
        case .regular:
            return nil
        }
    }

    private func guidanceCard(_ guidance: (icon: String, title: String, body: String)) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: guidance.icon)
                .font(.system(size: 18))
                .foregroundStyle(Color.voltLime)
            VStack(alignment: .leading, spacing: 4) {
                Text(guidance.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.voltTextDark)
                Text(guidance.body)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.voltTextMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .voltCard()
        .accessibilityElement(children: .combine)
    }

    private func overviewRow(icon: String, label: String, value: String, delta: String, deltaColor: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.voltTextDark)
                .frame(width: 24, height: 24)
                .background(Color.voltSoftGray)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            Text(LocalizedStringKey(label))
                .font(.system(size: 13))
                .foregroundStyle(Color.voltTextMuted)
            Spacer()
            Text(value)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Color.voltTextDark)
            Text(delta)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(deltaColor)
        }
    }
}

// MARK: - Daily check-in sheet

struct RecoveryCheckInSheet: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var profiles: [UserProfile]

    let onSave: () -> Void

    @State private var sleepHours: Double = 7.5
    @State private var soreness: SorenessLevel = .low
    @State private var hydration: HydrationLevel = .good

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Daily Check in")
                .font(.system(size: 21, weight: .bold))
                .foregroundStyle(Color.voltTextDark)

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Sleep last night")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.voltTextDark)
                    Spacer()
                    Text(VoltFormat.hoursMinutes(sleepHours))
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Color.voltLimeDeep)
                }
                Slider(value: $sleepHours, in: 4...11, step: 0.25)
                    .tint(Color.voltLime)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Soreness")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.voltTextDark)
                PillSegmentedControl(
                    options: SorenessLevel.allCases.map(\.rawValue),
                    selection: Binding(
                        get: { SorenessLevel.allCases.firstIndex(of: soreness) ?? 0 },
                        set: { soreness = SorenessLevel.allCases[$0] }
                    )
                )
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Hydration")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.voltTextDark)
                PillSegmentedControl(
                    options: HydrationLevel.allCases.map(\.rawValue),
                    selection: Binding(
                        get: { HydrationLevel.allCases.firstIndex(of: hydration) ?? 2 },
                        set: { hydration = HydrationLevel.allCases[$0] }
                    )
                )
            }

            PrimaryButton(title: "Save Check in") {
                let checkIn = DailyRecoveryCheckIn(date: .now, sleepHours: sleepHours, hydration: hydration, soreness: soreness)
                context.insert(checkIn)
                if let profile = profiles.first {
                    profile.soreness = soreness
                    profile.hydration = hydration
                    // Same bucket the Home sleep sheet writes, so every screen
                    // feeds the recovery engine the same sleep value.
                    profile.sleepAverage = SleepAverage.bucket(forHours: sleepHours)
                }
                try? context.save()
                onSave()
                dismiss()
            }
        }
        .padding(24)
        .presentationBackground(Color.voltOffWhite)
    }
}

#Preview {
    RecoveryView()
        .modelContainer(PreviewSupport.container)
}
