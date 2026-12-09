import SwiftUI
import SwiftData

struct BodyView: View {
    @Query private var profiles: [UserProfile]
    @Query(sort: \BodyScanResult.date, order: .reverse) private var scans: [BodyScanResult]
    @Query(sort: \WorkoutSession.startDate, order: .reverse) private var sessions: [WorkoutSession]

    @State private var tab = 0
    @State private var facing: TwinFacing = .front
    @State private var selectedMuscle: MuscleID?
    @State private var detailGroup: RecoveryGroup?
    @State private var twinLoadFailed = false

    private var profile: UserProfile? { profiles.first }
    private var latestScan: BodyScanResult? { scans.first }

    private var report: TwinRecoveryReport? {
        guard let profile else { return nil }
        return TwinRecovery.report(profile: profile, sessions: sessions)
    }

    var body: some View {
        ZStack {
            Color.voltBlack.ignoresSafeArea()

            VStack(alignment: .leading, spacing: 20) {
                Text("Your Twin")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(.white)

                PillSegmentedControl(options: ["Overview", "Muscle Balance", "Posture"], selection: $tab, dark: true)

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 16) {
                        switch tab {
                        case 0: overviewTab
                        case 1: balanceTab
                        default: postureTab
                        }
                    }
                    .padding(.bottom, 20)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 20)
        }
        .sheet(item: $detailGroup) { group in
            MuscleGroupDetailView(group: group)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
    }

    private var twinModel: TwinModel {
        guard let profile else { return .male }
        return TwinModel.resolve(stored: profile.twinModelRaw, gender: profile.gender)
    }

    // MARK: Overview

    private var overviewTab: some View {
        VStack(spacing: 26) {
            HStack(alignment: .top, spacing: 14) {
                VStack(spacing: 8) {
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .fill(Color.voltDarkCard)
                        if twinLoadFailed {
                            AnatomicalBodyFigureView()
                                .padding(9)
                                .scaleEffect(1.04)
                        } else {
                            DigitalTwinView(
                                model: twinModel,
                                colors: report?.twinColors() ?? [:],
                                facing: facing,
                                selected: selectedMuscle,
                                onSelect: { selectedMuscle = $0 },
                                onLoadFailed: { twinLoadFailed = true }
                            )
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(Text("3D Digital Twin coloured by estimated muscle recovery"))
                            .accessibilityHint(Text("Drag to rotate, pinch to zoom, tap a muscle for details. The muscle list below has the same information."))
                            facingControls
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 355)
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                }

                // Only values with a real source: the latest scan (estimates,
                // labelled as such) and recorded training. "—" otherwise.
                VStack(spacing: 10) {
                    bodyStatRow(title: String(localized: "Body Type"), value: latestScan?.bodyType.rawValue ?? "—")
                    bodyStatRow(title: String(localized: "Est. Body Fat"), value: latestScan.map { String(format: "%.0f%%", $0.bodyFatPercent) } ?? "—")
                    bodyStatRow(title: String(localized: "Est. Lean Mass"), value: latestScan.map { String(format: "%.1f kg", $0.muscleMassKg) } ?? "—")
                    bodyStatRow(title: String(localized: "Workouts (7d)"), value: "\(workoutsThisWeek)")
                    bodyStatRow(title: String(localized: "Groups ready"), value: groupsReadyText)
                }
                .frame(width: 128)
            }

            if let report, let selectedMuscle, let state = report.state(for: selectedMuscle) {
                selectedMuscleCard(selectedMuscle, state: state)
            }

            if let report {
                TwinGroupStatusCard(report: report)
            }

            weeklyActivityCard
        }
    }

    private var facingControls: some View {
        HStack(spacing: 6) {
            ForEach([TwinFacing.front, .back, .left], id: \.self) { option in
                Button {
                    facing = option
                } label: {
                    Text(facingLabel(option))
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 10)
                        .frame(minHeight: 30)
                        .background(facing == option ? Color.voltLime : Color.white.opacity(0.08))
                        .foregroundStyle(facing == option ? Color.voltOnLime : .white.opacity(0.8))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(facing == option ? .isSelected : [])
            }
        }
        .padding(.bottom, 10)
    }

    private func facingLabel(_ facing: TwinFacing) -> String {
        switch facing {
        case .front: return String(localized: "facing.front", defaultValue: "Front")
        case .back: return String(localized: "facing.back", defaultValue: "Back")
        case .left, .right: return String(localized: "facing.side", defaultValue: "Side")
        }
    }

    private func selectedMuscleCard(_ id: MuscleID, state: MuscleRecoveryState) -> some View {
        DarkWorkoutCard {
            HStack(spacing: 12) {
                Circle().fill(state.status.color).frame(width: 12, height: 12)
                VStack(alignment: .leading, spacing: 3) {
                    Text(id.localizedName)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(state.percentage.map { "\(Int($0.rounded()))% · \(state.status.label)" } ?? state.status.label)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(state.status.color)
                }
                Spacer()
                Button {
                    detailGroup = id.region.recoveryGroup
                } label: {
                    Text("Details")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 12)
                        .frame(minHeight: 32)
                        .background(Color.voltLime)
                        .foregroundStyle(Color.voltOnLime)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var completedSessions: [WorkoutSession] { sessions.filter(\.isCompleted) }

    private var workoutsThisWeek: Int {
        let start = Date.now.addingTimeInterval(-7 * 86400)
        return completedSessions.filter { ($0.endDate ?? $0.startDate) >= start }.count
    }

    private var groupsReadyText: String {
        guard let report, report.hasAnyTrainingData else { return "—" }
        return "\(report.groups(with: .recovered).count)/\(RecoveryGroup.allCases.count)"
    }

    private func bodyStatRow(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(LocalizedStringKey(title))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))
            Text(value)
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(.white)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.voltDarkCard)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    /// Real weekly activity against the user's own training-days target.
    private var weeklyActivityCard: some View {
        let target = max(1, profile?.trainingDaysPerWeek ?? 3)
        let done = workoutsThisWeek
        let trainedGroups = report.map { report in
            RecoveryGroup.allCases.filter { (report.group($0).daysSinceTrained ?? .infinity) < 7 }.count
        } ?? 0

        return DarkWorkoutCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Last 7 days")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                    Spacer()
                    Text("\(done) / \(target)")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(Color.voltLime)
                }
                Text(done == 0
                     ? String(localized: "No workouts recorded in the last 7 days. Trained elsewhere? Log it to keep your Twin accurate.")
                     : String(localized: "\(done) of your \(target) planned sessions · \(trainedGroups) of 8 muscle groups trained"))
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.5))
                    .fixedSize(horizontal: false, vertical: true)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.1))
                        Capsule()
                            .fill(Color.voltLime)
                            .frame(width: geo.size.width * CGFloat(min(1, Double(done) / Double(target))))
                    }
                }
                .frame(height: 8)
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Muscle Balance
    //
    // Built only from recorded workouts: how training volume has been spread
    // across muscle groups. It describes training distribution, never the
    // body's actual size or symmetry.

    private var balanceReport: TrainingBalanceReport {
        MuscleBalanceEngine.analyze(records: sessions.compactMap(TwinRecovery.record(from:)), now: .now)
    }

    private var balanceTab: some View {
        let report = balanceReport
        return VStack(spacing: 14) {
            DarkWorkoutCard {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Training balance · last \(report.windowDays) days")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                    Text("Based on the volume you've recorded — not a measurement of muscle size or body symmetry.")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.5))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if report.hasEnoughData {
                distributionCard(report)
                comparisonsCard(report)
                if !report.sideComparisons.isEmpty { sidesCard(report) }
                balanceRow(title: String(localized: "Most trained"), groups: report.mostTrained, color: .voltLime)
                if !report.leastTrained.isEmpty {
                    balanceRow(title: String(localized: "Little recorded activity"), groups: report.leastTrained, color: MuscleStatus.inactive.color)
                    suggestionsCard(report)
                }
            } else {
                emptyBalanceCard(workouts: report.workouts)
            }
        }
    }

    private func distributionCard(_ report: TrainingBalanceReport) -> some View {
        let maxSets = max(1, report.setsByGroup.values.max() ?? 1)
        return DarkWorkoutCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Volume by muscle group")
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.5))
                ForEach(RecoveryGroup.allCases) { group in
                    let sets = report.setsByGroup[group] ?? 0
                    HStack(spacing: 10) {
                        Text(group.localizedName)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white.opacity(0.75))
                            .frame(width: 76, alignment: .leading)
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.08))
                                Capsule()
                                    .fill(Color.voltLime)
                                    .frame(width: geo.size.width * CGFloat(sets / maxSets))
                            }
                        }
                        .frame(height: 8)
                        Text("\(Int(sets.rounded()))")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white.opacity(0.7))
                            .frame(width: 30, alignment: .trailing)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(Text("\(group.localizedName), \(Int(sets.rounded())) effective sets, \(report.sessionsByGroup[group] ?? 0) sessions"))
                }
                Text("Effective sets: completed sets weighted by how much each exercise involves the muscle (modelling assumptions).")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.4))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func comparisonsCard(_ report: TrainingBalanceReport) -> some View {
        DarkWorkoutCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Training distribution")
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.5))
                ForEach(report.comparisons, id: \.kind) { comparison in
                    let names = comparisonNames(comparison.kind)
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(names.0) vs \(names.1)")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white)
                            Text("\(Int(comparison.firstSets.rounded())) · \(Int(comparison.secondSets.rounded())) sets")
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.45))
                        }
                        Spacer()
                        Text(assessmentText(comparison.assessment, names: names))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(comparison.assessment == .balanced ? Color.voltLime : (comparison.assessment == .notEnoughData ? .white.opacity(0.45) : Color.voltGold))
                            .multilineTextAlignment(.trailing)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func comparisonNames(_ kind: BalanceComparisonKind) -> (String, String) {
        switch kind {
        case .upperLower: return (String(localized: "Upper body"), String(localized: "Lower body"))
        case .chestBack: return (String(localized: "Chest"), String(localized: "Back"))
        case .frontRearDelts: return (String(localized: "Front delts"), String(localized: "Rear delts"))
        case .quadsHamstrings: return (String(localized: "Quads"), String(localized: "Hamstrings"))
        case .armsShoulders: return (String(localized: "Arms"), String(localized: "Shoulders"))
        case .coreMajor: return (String(localized: "Core"), String(localized: "Major groups"))
        }
    }

    private func assessmentText(_ assessment: BalanceAssessment, names: (String, String)) -> String {
        switch assessment {
        case .balanced: return String(localized: "Balanced")
        case .firstHeavier: return String(localized: "More \(names.0)")
        case .secondHeavier: return String(localized: "More \(names.1)")
        case .notEnoughData: return String(localized: "Not enough data")
        }
    }

    private func sidesCard(_ report: TrainingBalanceReport) -> some View {
        DarkWorkoutCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Left / right (single-arm and single-leg work)")
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.5))
                ForEach(report.sideComparisons, id: \.region) { side in
                    Text(String(localized: "\(side.region.localizedName): more recorded volume on the \(side.heavierSide == .left ? String(localized: "left") : String(localized: "right"))"))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
        }
    }

    private func balanceRow(title: String, groups: [RecoveryGroup], color: Color) -> some View {
        DarkWorkoutCard {
            VStack(alignment: .leading, spacing: 10) {
                Text(LocalizedStringKey(title))
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.5))
                FlowChips(items: groups.map(\.localizedName), color: color)
            }
        }
    }

    private func suggestionsCard(_ report: TrainingBalanceReport) -> some View {
        DarkWorkoutCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "lightbulb.fill")
                        .foregroundStyle(Color.voltLime)
                    Text("Ideas to round out your training")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                }
                ForEach(MuscleBalanceEngine.suggestions(for: report), id: \.group) { item in
                    Text("\(item.group.localizedName): \(item.exercise.name)")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.8))
                }
                Text("Your plan adds a set for these groups until they've been trained more often.")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.4))
            }
        }
    }

    private func emptyBalanceCard(workouts: Int) -> some View {
        DarkWorkoutCard {
            VStack(spacing: 10) {
                Image(systemName: "chart.bar.xaxis")
                    .font(.system(size: 28))
                    .foregroundStyle(Color.voltLime)
                Text("Not enough training data yet")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                Text("Record at least 3 workouts in 4 weeks — including ones done outside VOLTFORM — to see how your training is distributed.")
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.5))
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        }
    }

    // MARK: Posture

    @State private var figureSide = 0

    // Posture values are shown only when they were measured by Vision body-
    // pose detection on the user's own photo. The figure is a generic
    // illustration, labelled as such. Nothing here is a medical assessment.
    private var postureTab: some View {
        VStack(spacing: 14) {
            if PostureStore.entries.isEmpty {
                postureUnmeasuredCard
            } else {
                postureScoreCard
            }
            postureFigureCard
            if let entry = PostureStore.latest {
                aiConfidenceCard(entry: entry)
            }
            Text("Posture values are estimated from your photo with on-device body-pose detection. They're for general guidance only — not a medical or clinical posture assessment.")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.4))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var postureUnmeasuredCard: some View {
        DarkWorkoutCard {
            VStack(alignment: .leading, spacing: 8) {
                Text("No posture measurement yet")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                Text("Take a front-facing body scan photo to estimate your shoulder and hip alignment. Until then, the illustration below explains what's checked.")
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.55))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var postureScoreCard: some View {
        let entries = PostureStore.entries
        let today = entries.last?.score ?? 0
        let lastWeek = lastWeekScore(entries: entries)
        let best = max(entries.map(\.score).max() ?? today, today)
        let delta = lastWeek.map { today - $0 }

        return DarkWorkoutCard {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("ALIGNMENT ESTIMATE")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.5))
                    HStack(alignment: .lastTextBaseline, spacing: 4) {
                        Text("\(today)")
                            .font(.system(size: 40, weight: .bold))
                            .foregroundStyle(Color.voltLime)
                        Text("/100")
                            .font(.system(size: 15))
                            .foregroundStyle(.white.opacity(0.4))
                    }
                    Text(postureBadgeText(for: today))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.voltLime)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.voltLime.opacity(0.14))
                        .clipShape(Capsule())
                    Text(postureAdvice)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.7))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 7) {
                    postureStatLine("TODAY", today, highlight: true)
                    if let lastWeek { postureStatLine("LAST WEEK", lastWeek) }
                    postureStatLine("BEST", best)
                    PostureSparkline(entries: entries)
                        .frame(height: 44)
                        .padding(.top, 2)
                    if let delta, delta != 0 {
                        Text("\(delta > 0 ? "↑" : "↓") \(abs(delta)) pts this week")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(delta > 0 ? Color.voltLime : Color.voltGold)
                    }
                }
                .frame(width: 128)
            }
        }
    }

    private func postureStatLine(_ title: String, _ value: Int, highlight: Bool = false) -> some View {
        HStack {
            Text(LocalizedStringKey(title))
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))
            Spacer()
            Text("\(value)")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(highlight ? Color.voltLime : .white)
        }
    }

    private func postureBadgeText(for score: Int) -> String {
        score >= 85 ? "Great Posture" : (score >= 70 ? "Good Posture" : "Needs Work")
    }

    private var postureAdvice: String {
        guard let e = PostureStore.latest else {
            return "Run a new body scan to unlock detailed posture measurements"
        }
        if abs(e.shoulderTiltDegrees) >= 2.5, let side = e.lowerShoulder {
            return "\(side) shoulder sits slightly lower. Face pulls and rows will help improve alignment"
        }
        if abs(e.pelvicTiltDegrees) >= 2.5 {
            return "Slight pelvic tilt detected. Core and glute work will help level your hips"
        }
        return "Solid alignment. Keep training your core and upper back"
    }

    private func lastWeekScore(entries: [PostureStore.Entry]) -> Int? {
        guard let latest = entries.last else { return nil }
        let cutoff = latest.date.addingTimeInterval(-5 * 24 * 3600)
        return entries.last(where: { $0.date <= cutoff })?.score
    }

    private var postureFigureCard: some View {
        DarkWorkoutCard {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 6) {
                    ForEach(Array(["Front", "Back", "Side"].enumerated()), id: \.offset) { index, label in
                        Button {
                            withAnimation(.easeInOut(duration: 0.25)) {
                                figureSide = index
                            }
                        } label: {
                            Text(LocalizedStringKey(label))
                                .font(.system(size: 12, weight: .semibold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7)
                                .background(figureSide == index ? Color.voltLime : Color.white.opacity(0.08))
                                .foregroundStyle(figureSide == index ? Color.voltOnLime : .white.opacity(0.7))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }

                Text("Illustration — not a picture of your body")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.45))
                PostureFigure(side: figureSide)
                    .frame(height: 300)
                    .frame(maxWidth: .infinity)
                    .id(figureSide)
                    .transition(.asymmetric(
                        insertion: .move(edge: .trailing).combined(with: .opacity),
                        removal: .move(edge: .leading).combined(with: .opacity)
                    ))
                    .gesture(
                        DragGesture(minimumDistance: 30)
                            .onEnded { value in
                                let horizontal = value.translation.width
                                let vertical = value.translation.height
                                guard abs(horizontal) > abs(vertical) else { return }
                                withAnimation(.easeInOut(duration: 0.25)) {
                                    if horizontal < 0 {
                                        figureSide = (figureSide + 1) % 3   // swipe left -> next
                                    } else {
                                        figureSide = (figureSide + 2) % 3   // swipe right -> previous
                                    }
                                }
                            }
                    )

                VStack(alignment: .leading, spacing: 0) {
                    Text("KEY INSIGHTS")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.5))
                        .padding(.bottom, 10)

                    if let e = PostureStore.latest {
                        insightRow(
                            title: "Head Tilt",
                            value: (e.headTiltDegrees ?? 0) < 4 ? "Good" : "Tilted",
                            flagged: (e.headTiltDegrees ?? 0) >= 4
                        )
                        Divider().background(Color.white.opacity(0.08))
                        insightRow(
                            title: "Shoulders",
                            value: abs(e.shoulderTiltDegrees) < 2.5 ? "Level" : (e.lowerShoulder.map { "\($0) lower" } ?? "Uneven"),
                            flagged: abs(e.shoulderTiltDegrees) >= 2.5
                        )
                        Divider().background(Color.white.opacity(0.08))
                        insightRow(
                            title: "Hips",
                            value: abs(e.pelvicTiltDegrees) < 2.5 ? "Level" : "Tilted",
                            flagged: abs(e.pelvicTiltDegrees) >= 2.5
                        )
                        Divider().background(Color.white.opacity(0.08))
                        insightRow(
                            title: "Knees",
                            value: e.kneeAlignmentLabel,
                            flagged: e.kneeAlignmentLabel != "Good"
                        )
                        Divider().background(Color.white.opacity(0.08))
                        insightRow(
                            title: "Ankles",
                            value: e.ankleAlignmentLabel,
                            flagged: e.ankleAlignmentLabel != "Good"
                        )
                    } else {
                        Text("Run a new scan to see measured insights here")
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.5))
                    }
                }
            }
        }
    }

    private func insightRow(title: String, value: String, flagged: Bool) -> some View {
        HStack {
            Text(LocalizedStringKey(title))
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.white)
            Spacer()
            Text(value)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(flagged ? Color.voltGold : Color.voltLime)
        }
        .padding(.vertical, 12)
    }

    private func aiConfidenceCard(entry: PostureStore.Entry) -> some View {
        DarkWorkoutCard {
            HStack(spacing: 12) {
                Image(systemName: "checkmark.shield.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(Color.voltLime)
                VStack(alignment: .leading, spacing: 6) {
                    Text("AI CONFIDENCE")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.5))
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.1))
                            Capsule()
                                .fill(Color.voltLime)
                                .frame(width: geo.size.width * CGFloat(entry.confidence))
                        }
                    }
                    .frame(height: 6)
                }
                Text("\(Int(entry.confidence * 100))%")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.white)
            }
        }
    }

    private var noScanPlaceholder: some View {
        DarkWorkoutCard {
            VStack(spacing: 12) {
                Image(systemName: "camera.viewfinder")
                    .font(.system(size: 30))
                    .foregroundStyle(Color.voltLime)
                Text("No scan yet")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                Text("Run a body scan to unlock this section.")
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.5))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        }
    }
}

// MARK: - Posture components

private struct PostureSparkline: View {
    let entries: [PostureStore.Entry]

    var body: some View {
        let scores = entries.suffix(8).map { Double($0.score) }
        GeometryReader { geo in
            if scores.count >= 2, let minS = scores.min(), let maxS = scores.max() {
                let range = Swift.max(maxS - minS, 1)
                let stepX = geo.size.width / CGFloat(scores.count - 1)
                let points = scores.enumerated().map { i, s in
                    CGPoint(
                        x: CGFloat(i) * stepX,
                        y: 5 + (geo.size.height - 10) * (1 - CGFloat((s - minS) / range))
                    )
                }
                ZStack {
                    Path { p in p.addLines(points) }
                        .stroke(Color.voltLime, lineWidth: 2)
                    ForEach(points.indices, id: \.self) { i in
                        Circle()
                            .fill(Color.voltLime)
                            .frame(width: 5, height: 5)
                            .position(points[i])
                    }
                }
            } else {
                Text("More scans build your trend")
                    .font(.system(size: 9))
                    .foregroundStyle(.white.opacity(0.35))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

private struct PostureFigure: View {
    let side: Int   // 0 front, 1 back, 2 side

    // All positions measured from the actual asset pixels — do not eyeball-edit.
    private static let pairMarkers: [[(CGFloat, CGFloat)]] = [
        [ // front
            (0.26, 0.185), (0.71, 0.185),    // shoulders
            (0.39, 0.475), (0.59, 0.475),    // hips
            (0.30, 0.705), (0.69, 0.705),    // knees
            (0.27, 0.945), (0.76, 0.945)     // ankles
        ],
        [ // back
            (0.31, 0.185), (0.70, 0.185),
            (0.39, 0.475), (0.59, 0.475),
            (0.30, 0.705), (0.68, 0.705),
            (0.24, 0.945), (0.75, 0.945)
        ]
    ]

    // Side view: single plumb-line markers (ear, shoulder, hip, knee, ankle)
    private static let sideMarkers: [(CGFloat, CGFloat)] = [
        (0.58, 0.08), (0.43, 0.185), (0.48, 0.47), (0.46, 0.70), (0.51, 0.945)
    ]

    private var imageName: String {
        ["PostureBodyFront", "PostureBodyBack", "PostureBodySide"][side]
    }

    var body: some View {
        HStack(spacing: 8) {
            RulerTicks()
                .frame(width: 10)

            GeometryReader { geo in
                ZStack {
                    Image(imageName)
                        .resizable()
                        .scaledToFit()
                        .frame(width: geo.size.width, height: geo.size.height)

                    if side == 2 {
                        // Plumb line through the side profile
                        Path { p in
                            p.move(to: CGPoint(x: 0.47 * geo.size.width, y: 0.05 * geo.size.height))
                            p.addLine(to: CGPoint(x: 0.47 * geo.size.width, y: 0.97 * geo.size.height))
                        }
                        .stroke(Color.voltLime.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))

                        ForEach(Self.sideMarkers.indices, id: \.self) { i in
                            Circle()
                                .fill(Color.voltLime)
                                .frame(width: 9, height: 9)
                                .overlay(Circle().stroke(Color.white.opacity(0.8), lineWidth: 1))
                                .position(x: Self.sideMarkers[i].0 * geo.size.width, y: Self.sideMarkers[i].1 * geo.size.height)
                        }
                    } else {
                        let markers = Self.pairMarkers[side]

                        Path { p in
                            p.move(to: CGPoint(x: 0.49 * geo.size.width, y: 0.06 * geo.size.height))
                            p.addLine(to: CGPoint(x: 0.49 * geo.size.width, y: 0.97 * geo.size.height))
                        }
                        .stroke(Color.voltLime.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))

                        ForEach([0, 2, 4, 6], id: \.self) { i in
                            Path { p in
                                p.move(to: CGPoint(x: markers[i].0 * geo.size.width, y: markers[i].1 * geo.size.height))
                                p.addLine(to: CGPoint(x: markers[i + 1].0 * geo.size.width, y: markers[i + 1].1 * geo.size.height))
                            }
                            .stroke(Color.voltLime.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        }

                        ForEach(markers.indices, id: \.self) { i in
                            Circle()
                                .fill(Color.voltLime)
                                .frame(width: 9, height: 9)
                                .overlay(Circle().stroke(Color.white.opacity(0.8), lineWidth: 1))
                                .position(x: markers[i].0 * geo.size.width, y: markers[i].1 * geo.size.height)
                        }
                    }
                }
            }
        }
        .animation(.easeInOut(duration: 0.2), value: side)
    }
}

private struct RulerTicks: View {
    var body: some View {
        GeometryReader { geo in
            let count = 28
            ForEach(0..<count, id: \.self) { i in
                Rectangle()
                    .fill(Color.white.opacity(0.22))
                    .frame(width: i % 4 == 0 ? 9 : 5, height: 1)
                    .position(x: 5, y: geo.size.height * CGFloat(i) / CGFloat(count - 1))
            }
        }
    }
}

#Preview {
    BodyView()
        .modelContainer(PreviewSupport.container)
}
