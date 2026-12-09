import SwiftUI
import SwiftData

struct WorkoutView: View {
    @Environment(\.modelContext) private var context
    @Query private var profiles: [UserProfile]
    @Query(sort: \WorkoutSession.startDate, order: .reverse) private var sessions: [WorkoutSession]
    @Query(sort: \BodyScanResult.date, order: .reverse) private var scans: [BodyScanResult]

    @State private var segment = 0
    @State private var activeSession: WorkoutSession?
    @State private var selectedExercises: Set<String> = []
    @State private var showPlanEditor = false

    private var profile: UserProfile? { profiles.first }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Workout")
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(Color.voltTextDark)
                .padding(.horizontal, 20)
                .padding(.top, 12)

            PillSegmentedControl(options: ["Today", "Program", "History"], selection: $segment)
                .padding(.horizontal, 20)

            ScrollView(showsIndicators: false) {
                VStack(spacing: 14) {
                    if let profile {
                        switch segment {
                        case 0: todaySection(profile: profile)
                        case 1: programSection(profile: profile)
                        default: historySection
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.voltOffWhite)
        .fullScreenCover(item: $activeSession) { session in
            WorkoutSessionView(session: session)
        }
        .sheet(isPresented: $showPlanEditor) {
            if let profile {
                CustomPlanEditorSheet(plan: profile.customPlan) { plan in
                    profile.customPlan = plan
                    profile.planMode = .custom
                    planChanged(profile)
                }
            }
        }
    }

    // MARK: Plan mode

    private func planChanged(_ profile: UserProfile) {
        try? context.save()
        NotificationService.reschedule(profile: profile, sessions: sessions, scan: scans.first)
    }

    private func planMenu(profile: UserProfile) -> some View {
        Menu {
            Picker(selection: Binding(
                get: { profile.planMode },
                set: { mode in
                    profile.planMode = mode
                    planChanged(profile)
                    if mode == .custom && profile.customPlan.isEmpty { showPlanEditor = true }
                }
            )) {
                Text("VOLTFORM plan").tag(PlanMode.voltform)
                Text("My own plan").tag(PlanMode.custom)
            } label: {
                Text("Plan")
            }
        } label: {
            HStack(spacing: 4) {
                Text("Change plan")
                Image(systemName: "chevron.down")
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Color.voltTextMuted)
        }
    }

    private var setUpPlanCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Set up your plan")
                .font(.system(size: 21, weight: .bold))
                .foregroundStyle(Color.voltTextDark)
            Text("Add the days you train and the exercises you do. VOLTFORM tracks your recovery for them.")
                .font(.system(size: 13))
                .foregroundStyle(Color.voltTextMuted)
            PrimaryButton(title: "Set up your plan", icon: "list.bullet.clipboard", style: .lime) {
                showPlanEditor = true
            }
        }
        .voltCard()
    }

    // MARK: Today

    private func todaysDayPlan(profile: UserProfile) -> DayPlan {
        let recoveries = RecoveryEngine.allRecoveries(profile: profile, sessions: sessions, scan: scans.first)
        return AIProgramEngine.todaysPlan(profile: profile, scan: scans.first, recoveries: recoveries, sessions: sessions)
    }

    private func todaysSession(named name: String) -> WorkoutSession? {
        sessions.first { $0.name == name && Calendar.current.isDateInToday($0.startDate) }
    }

    @ViewBuilder
    private func todaySection(profile: UserProfile) -> some View {
        if profile.usesCustomPlan && profile.customPlan.isEmpty {
            setUpPlanCard
        } else {
            switch todaysDayPlan(profile: profile) {
            case .lift(let workout):
                liftTodaySection(workout: workout)
            case .cardio(let type, let minutes):
                cardioTodaySection(type: type, minutes: minutes)
            case .rest:
                restTodaySection(ownPlan: profile.usesCustomPlan)
            }
        }
    }

    private func cardioTodaySection(type: CardioType, minutes: Int) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(LocalizedStringKey(type.rawValue))
                        .font(.system(size: 21, weight: .bold))
                        .foregroundStyle(Color.voltTextDark)
                    Text("\(minutes) min · Zone 2 effort")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.voltTextMuted)
                }
                Spacer()
                Image(systemName: type.icon)
                    .font(.system(size: 32))
                    .foregroundStyle(Color.voltLimeDeep)
            }
            Text("Your AI program scheduled cardio today. Lifting muscles get a chance to recover.")
                .font(.system(size: 13))
                .foregroundStyle(Color.voltTextMuted)
        }
        .voltCard()
    }

    private func restTodaySection(ownPlan: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Recovery Day")
                        .font(.system(size: 21, weight: .bold))
                        .foregroundStyle(Color.voltTextDark)
                }
                Spacer()
                Image(systemName: "moon.zzz.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(Color.voltLimeDeep)
            }
            Text(ownPlan
                 ? LocalizedStringKey("No workout in your plan today. Rest up, or log training you did elsewhere.")
                 : LocalizedStringKey("Muscle grows while you rest. Your AI program planned this on purpose."))
                .font(.system(size: 13))
                .foregroundStyle(Color.voltTextMuted)
        }
        .voltCard()
    }

    private func liftTodaySection(workout: PlannedWorkout) -> some View {
        let session = todaysSession(named: workout.name)

        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(LocalizedStringKey(workout.name))
                            .font(.system(size: 21, weight: .bold))
                            .foregroundStyle(Color.voltTextDark)
                        Text("\(workout.durationMinutes) min · \(workout.exercises.count) Exercises · \(workout.muscles.map(\.rawValue).joined(separator: " · "))")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.voltTextMuted)
                    }
                    Spacer()
                    if session?.isCompleted == true {
                        Text("Done")
                            .font(.system(size: 11, weight: .bold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.voltLime)
                            .foregroundStyle(Color.voltOnLime)
                            .clipShape(Capsule())
                    }
                }

                Divider()

                VStack(spacing: 0) {
                    ForEach(Array(workout.exercises.enumerated()), id: \.element.id) { index, exercise in
                        if let session {
                            let done = isExerciseDone(exercise.name, in: session)
                            Button {
                                guard !session.isCompleted else { return }
                                beginOrContinue(workout: workout, session: session)
                            } label: {
                                WorkoutExerciseRow(
                                    index: index + 1,
                                    name: exercise.name,
                                    detail: "\(exercise.sets) sets × \(exercise.repRange)",
                                    isCompleted: done,
                                    imageName: exercise.imageName
                                )
                            }
                            .buttonStyle(.plain)
                            .disabled(session.isCompleted)
                        } else {
                            let selected = selectedExercises.contains(exercise.name)
                            Button {
                                if selected {
                                    selectedExercises.remove(exercise.name)
                                } else {
                                    selectedExercises.insert(exercise.name)
                                }
                            } label: {
                                WorkoutExerciseRow(
                                    index: index + 1,
                                    name: exercise.name,
                                    detail: "\(exercise.sets) sets × \(exercise.repRange)",
                                    isCompleted: selected,
                                    imageName: exercise.imageName
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if workout.cardioFinisherMinutes > 0, let cardioType = workout.cardioType {
                    HStack(spacing: 8) {
                        Image(systemName: cardioType.icon)
                            .font(.system(size: 13))
                            .foregroundStyle(Color.voltLimeDeep)
                        Text("Finisher: \(workout.cardioFinisherMinutes) min \(cardioType.rawValue.lowercased())")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Color.voltTextMuted)
                    }
                    .padding(.top, 2)
                }

                if session?.isCompleted != true {
                    PrimaryButton(
                        title: session == nil ? "Start Workout" : "Continue Workout",
                        icon: "play.fill",
                        style: .lime
                    ) {
                        beginOrContinue(workout: workout, session: session)
                    }
                }
            }
            .voltCard()
        }
        .onAppear {
            if session == nil && selectedExercises.isEmpty {
                selectedExercises = Set(workout.exercises.map(\.name))
            }
        }
    }

    private func beginOrContinue(workout: PlannedWorkout, session: WorkoutSession?) {
        if let session, !session.isCompleted {
            activeSession = session
        } else {
            activeSession = StorageService.startSession(from: workout, context: context)
        }
    }

    private func isExerciseDone(_ name: String, in session: WorkoutSession?) -> Bool {
        guard let session else { return false }
        return session.exercises.first(where: { $0.name == name })?.isDone ?? false
    }

    // MARK: Program

    @ViewBuilder
    private func programSection(profile: UserProfile) -> some View {
        if profile.usesCustomPlan {
            customProgramSection(profile: profile)
        } else {
            aiProgramSection(profile: profile)
        }
    }

    private func customProgramSection(profile: UserProfile) -> some View {
        let plan = profile.customPlan
        return VStack(spacing: 14) {
            HStack {
                Text("Your plan")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Color.voltTextDark)
                Spacer()
                planMenu(profile: profile)
            }
            .voltCard()

            if plan.isEmpty {
                setUpPlanCard
            } else {
                VStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { weekday in
                        let entry: DayPlan = plan.day(forWeekday: weekday)
                            .map { DayPlan.lift(AIProgramEngine.customWorkout($0, goal: profile.goal)) } ?? DayPlan.rest
                        weekRow(day: CustomPlanEditor.shortName(weekday), plan: entry)
                        if weekday < 6 { Divider().padding(.leading, 56) }
                    }
                }
                .background(Color.voltCard)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .shadow(color: .black.opacity(0.04), radius: 10, x: 0, y: 5)

                PrimaryButton(title: "Edit plan", icon: "pencil", style: .lime) {
                    showPlanEditor = true
                }

                Text("Recovery estimates come from the exercises you log, so they follow your own plan too.")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.voltTextMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func aiProgramSection(profile: UserProfile) -> some View {
        let recoveries = RecoveryEngine.allRecoveries(profile: profile, sessions: sessions, scan: scans.first)
        let program = AIProgramEngine.program(profile: profile, scan: scans.first, sessions: sessions, recoveries: recoveries)

        return VStack(spacing: 14) {
            // Split header
            HStack {
                Text("AI Program · \(program.split.rawValue)")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Color.voltTextDark)
                Spacer()
                planMenu(profile: profile)
            }
            .voltCard()

            // Weekly schedule
            VStack(spacing: 0) {
                ForEach(Array(program.week.enumerated()), id: \.offset) { _, entry in
                    weekRow(day: entry.day, plan: entry.plan)
                    if entry.day != "Sun" { Divider().padding(.leading, 56) }
                }
            }
            .background(Color.voltCard)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .shadow(color: .black.opacity(0.04), radius: 10, x: 0, y: 5)

            // Cardio & core prescriptions
            HStack(spacing: 12) {
                prescriptionCard(icon: program.cardio.type.icon, title: "Cardio", value: "\(program.cardio.sessionsPerWeek)× / week", detail: "\(program.cardio.minutes) min \(program.cardio.type.rawValue)")
                prescriptionCard(icon: "figure.core.training", title: "Core", value: "\(program.core.sessionsPerWeek)× / week", detail: "Built into lift days")
            }

            // Coach notes
            VStack(alignment: .leading, spacing: 12) {
                Text("Coach Notes")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Color.voltTextDark)
                ForEach(Array(program.coachNotes.enumerated()), id: \.offset) { _, note in
                    Text(note)
                        .font(.system(size: 13))
                        .foregroundStyle(Color.voltTextMuted)
                }
            }
            .voltCard()
        }
    }

    private func weekRow(day: String, plan: DayPlan) -> some View {
        HStack(spacing: 14) {
            Text(day)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Color.voltTextMuted)
                .frame(width: 42, alignment: .leading)

            switch plan {
            case .lift(let workout):
                Image(systemName: "dumbbell.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.voltOnLime)
                    .frame(width: 30, height: 30)
                    .background(Color.voltLime)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(LocalizedStringKey(workout.name))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.voltTextDark)
                    Text(workout.muscles.map(\.rawValue).joined(separator: " · "))
                        .font(.system(size: 11))
                        .foregroundStyle(Color.voltTextMuted)
                }
                Spacer()
                Text("\(workout.durationMinutes) min")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.voltTextMuted)
            case .cardio(let type, let minutes):
                Image(systemName: type.icon)
                    .font(.system(size: 13))
                    .foregroundStyle(Color.voltTextDark)
                    .frame(width: 30, height: 30)
                    .background(Color.voltSoftGray)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(LocalizedStringKey(type.rawValue))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.voltTextDark)
                    Text("Cardio")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.voltTextMuted)
                }
                Spacer()
                Text("\(minutes) min")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.voltTextMuted)
            case .rest:
                Image(systemName: "moon.zzz.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.voltTextMuted)
                    .frame(width: 30, height: 30)
                    .background(Color.voltSoftGray)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                Text("Rest & Recovery")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.voltTextMuted)
                Spacer()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }

    private func prescriptionCard(icon: String, title: String, value: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.voltOnLime)
                    .frame(width: 26, height: 26)
                    .background(Color.voltLime.opacity(0.9))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                Text(LocalizedStringKey(title))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.voltTextMuted)
            }
            Text(value)
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(Color.voltTextDark)
            Text(detail)
                .font(.system(size: 11))
                .foregroundStyle(Color.voltTextMuted)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.voltCard)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(0.04), radius: 10, x: 0, y: 5)
    }

    // MARK: History

    private var historySection: some View {
        let completed = sessions.filter(\.isCompleted)
        return VStack(spacing: 12) {
            if completed.isEmpty {
                Text("No workouts logged yet.")
                    .font(.system(size: 14))
                    .foregroundStyle(Color.voltTextMuted)
                    .padding(.top, 32)
            }
            ForEach(completed) { session in
                HStack(spacing: 14) {
                    Image(systemName: session.muscles.first?.icon ?? "dumbbell.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(Color.voltOnLime)
                        .frame(width: 44, height: 44)
                        .background(Color.voltLime)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(LocalizedStringKey(session.name))
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color.voltTextDark)
                        Text("\(session.startDate.formatted(.dateTime.weekday(.wide).day().month())) · \(session.durationMinutes) min · \(session.totalCompletedSets) sets")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.voltTextMuted)
                    }
                    Spacer()
                    Text(session.muscles.map(\.rawValue).joined(separator: ", "))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Color.voltTextMuted)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 90, alignment: .trailing)
                }
                .voltCard()
            }
        }
    }
}

#Preview {
    WorkoutView()
        .modelContainer(PreviewSupport.container)
}
