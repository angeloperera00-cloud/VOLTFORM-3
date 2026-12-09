import SwiftUI

// MARK: - CustomPlanEditor
//
// The user's own weekly plan: training weekdays, a name per day, and
// exercises from the library with sets × reps. Embedded in onboarding
// ("I have my own plan") and in the sheet opened from Workout ▸ Program.

struct CustomPlanEditor: View {
    @Binding var plan: CustomPlan
    @State private var picking: PickerTarget?
    @State private var dayPendingRemoval: CustomPlanDay?

    private struct PickerTarget: Identifiable { let id: UUID }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            weekdayPicker

            if plan.days.isEmpty {
                Text("Choose the days you train, then add the exercises you do on each day.")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.voltTextMuted)
            }

            ForEach(plan.sortedDays) { day in
                dayCard(day)
            }
        }
        .sheet(item: $picking) { target in
            ExercisePickerView { ids in add(ids, toDay: target.id) }
        }
        .confirmationDialog(
            "Remove this day and its exercises?",
            isPresented: Binding(get: { dayPendingRemoval != nil }, set: { if !$0 { dayPendingRemoval = nil } }),
            titleVisibility: .visible
        ) {
            Button("Remove", role: .destructive) {
                if let day = dayPendingRemoval { plan.days.removeAll { $0.id == day.id } }
                dayPendingRemoval = nil
            }
        }
    }

    // MARK: Weekdays

    private var weekdayPicker: some View {
        HStack(spacing: 6) {
            ForEach(0..<7, id: \.self) { weekday in
                let selected = plan.days.contains { $0.weekday == weekday }
                Button { toggle(weekday) } label: {
                    Text(Self.shortName(weekday))
                        .font(.system(size: 13, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 40)
                        .background(selected ? Color.voltLime : Color.voltCard)
                        .foregroundStyle(selected ? Color.voltOnLime : Color.voltTextDark)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(Self.fullName(weekday)))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    private func toggle(_ weekday: Int) {
        if let day = plan.days.first(where: { $0.weekday == weekday }) {
            if day.exercises.isEmpty {
                plan.days.removeAll { $0.id == day.id }
            } else {
                dayPendingRemoval = day
            }
        } else {
            plan.days.append(CustomPlanDay(weekday: weekday, name: ""))
        }
    }

    // MARK: Day card

    private func dayCard(_ day: CustomPlanDay) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(Self.fullName(day.weekday).uppercased())
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Color.voltTextMuted)
                Spacer()
                if !day.exercises.isEmpty {
                    Text("\(day.exercises.count) exercises · about \(day.estimatedMinutes) min")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.voltTextMuted)
                }
            }

            TextField("Workout name (e.g. Push Day)", text: nameBinding(day.id))
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color.voltTextDark)
                .submitLabel(.done)

            ForEach(day.exercises) { exercise in
                exerciseRow(exercise, dayID: day.id)
                Divider()
            }

            Button {
                picking = PickerTarget(id: day.id)
            } label: {
                Label("Add exercise", systemImage: "plus.circle.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.voltLimeDeep)
            }
            .buttonStyle(.plain)
        }
        .voltCard()
    }

    private func exerciseRow(_ exercise: CustomPlanExercise, dayID: UUID) -> some View {
        let definition = exercise.definition
        let name = definition?.name ?? exercise.exerciseID
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(ExerciseImageLookup.assetName(for: name))
                    .resizable()
                    .scaledToFill()
                    .frame(width: 40, height: 40)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(LocalizedStringKey(name))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.voltTextDark)
                    if let group = definition?.muscleGroup {
                        Text(LocalizedStringKey(group.rawValue))
                            .font(.system(size: 11))
                            .foregroundStyle(Color.voltTextMuted)
                    }
                }
                Spacer()
                Button {
                    update(dayID) { $0.exercises.removeAll { $0.id == exercise.id } }
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.voltTextMuted)
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Remove"))
            }

            HStack(spacing: 14) {
                HStack(spacing: 8) {
                    Text("Sets")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.voltTextMuted)
                    stepButton("minus", enabled: exercise.sets > CustomPlanExercise.setRange.lowerBound) {
                        changeSets(exercise.id, dayID: dayID, by: -1)
                    }
                    Text("\(exercise.sets)")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(Color.voltTextDark)
                        .frame(minWidth: 18)
                    stepButton("plus", enabled: exercise.sets < CustomPlanExercise.setRange.upperBound) {
                        changeSets(exercise.id, dayID: dayID, by: 1)
                    }
                }
                Spacer()
                HStack(spacing: 8) {
                    Text("Reps")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.voltTextMuted)
                    TextField("8-12", text: repsBinding(exercise.id, dayID: dayID))
                        .font(.system(size: 15, weight: .semibold))
                        .multilineTextAlignment(.center)
                        .keyboardType(.numbersAndPunctuation)
                        .frame(width: 64, height: 32)
                        .background(Color.voltSoftGray)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
        }
    }

    private func stepButton(_ symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .bold))
                .frame(width: 30, height: 30)
                .background(Color.voltSoftGray)
                .foregroundStyle(enabled ? Color.voltTextDark : Color.voltTextMuted.opacity(0.4))
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    // MARK: Editing helpers

    private func update(_ dayID: UUID, _ change: (inout CustomPlanDay) -> Void) {
        guard let index = plan.days.firstIndex(where: { $0.id == dayID }) else { return }
        change(&plan.days[index])
    }

    private func add(_ exerciseIDs: [String], toDay dayID: UUID) {
        update(dayID) { day in
            for id in exerciseIDs {
                day.exercises.append(CustomPlanExercise(exerciseID: id))
            }
        }
    }

    private func changeSets(_ exerciseID: UUID, dayID: UUID, by delta: Int) {
        update(dayID) { day in
            guard let i = day.exercises.firstIndex(where: { $0.id == exerciseID }) else { return }
            let range = CustomPlanExercise.setRange
            day.exercises[i].sets = min(range.upperBound, max(range.lowerBound, day.exercises[i].sets + delta))
        }
    }

    private func nameBinding(_ dayID: UUID) -> Binding<String> {
        Binding(
            get: { plan.days.first { $0.id == dayID }?.name ?? "" },
            set: { value in update(dayID) { $0.name = String(value.prefix(40)) } }
        )
    }

    private func repsBinding(_ exerciseID: UUID, dayID: UUID) -> Binding<String> {
        Binding(
            get: { plan.days.first { $0.id == dayID }?.exercises.first { $0.id == exerciseID }?.reps ?? "" },
            set: { value in
                update(dayID) { day in
                    guard let i = day.exercises.firstIndex(where: { $0.id == exerciseID }) else { return }
                    day.exercises[i].reps = String(value.prefix(12))
                }
            }
        )
    }

    // MARK: Weekday names (Monday = 0)

    static func shortName(_ weekday: Int) -> String {
        Calendar.current.shortStandaloneWeekdaySymbols[(weekday + 1) % 7]
    }

    static func fullName(_ weekday: Int) -> String {
        Calendar.current.standaloneWeekdaySymbols[(weekday + 1) % 7]
    }
}

// MARK: - Exercise picker

struct ExercisePickerView: View {
    let onAdd: ([String]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var selected: [String] = []

    var body: some View {
        NavigationStack {
            List {
                ForEach(MuscleGroup.allCases) { group in
                    let items = matches(in: group)
                    if !items.isEmpty {
                        Section {
                            ForEach(items, id: \.id) { definition in
                                row(definition)
                            }
                        } header: {
                            Text(LocalizedStringKey(group.rawValue))
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Color.voltOffWhite)
            .searchable(text: $query, prompt: Text("Search exercises"))
            .navigationTitle(Text("Add exercise"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        onAdd(selected)
                        dismiss()
                    } label: {
                        Text(selected.isEmpty ? LocalizedStringKey("Add") : LocalizedStringKey("Add (\(selected.count))"))
                            .fontWeight(.semibold)
                    }
                    .disabled(selected.isEmpty)
                }
            }
            .tint(Color.voltLimeDeep)
        }
    }

    private func row(_ definition: ExerciseDefinition) -> some View {
        let isSelected = selected.contains(definition.id)
        return Button {
            if isSelected {
                selected.removeAll { $0 == definition.id }
            } else {
                selected.append(definition.id)
            }
        } label: {
            HStack(spacing: 12) {
                Image(ExerciseImageLookup.assetName(for: definition.name))
                    .resizable()
                    .scaledToFill()
                    .frame(width: 44, height: 44)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                Text(LocalizedStringKey(definition.name))
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.voltTextDark)
                Spacer()
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20))
                    .foregroundStyle(isSelected ? Color.voltLimeDeep : Color.voltTextMuted.opacity(0.5))
            }
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.voltCard)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func matches(in group: MuscleGroup) -> [ExerciseDefinition] {
        let all = ExerciseDatabase.all.filter { $0.muscleGroup == group }
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return all }
        return all.filter { definition in
            let localized = String(localized: String.LocalizationValue(definition.name))
            return localized.localizedCaseInsensitiveContains(q)
                || definition.name.localizedCaseInsensitiveContains(q)
                || definition.aliases.contains { $0.localizedCaseInsensitiveContains(q) }
        }
    }
}

// MARK: - Sheet (Workout ▸ Program)

struct CustomPlanEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State var plan: CustomPlan
    let onSave: (CustomPlan) -> Void

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                CustomPlanEditor(plan: $plan)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color.voltOffWhite)
            .navigationTitle(Text("Your plan"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(plan)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .tint(Color.voltLimeDeep)
        }
    }
}
