import Foundation

// MARK: - Exercise → muscle mapping
//
// Every standard exercise carries primary and secondary muscle involvement,
// so finishing a workout updates every affected muscle without the user
// picking muscles by hand. Involvement weights are modelling assumptions
// (share of one hard set credited to a region), NOT laboratory-measured
// EMG activation values. Tune them here; nothing else hardcodes them.

enum ExerciseCategory: String, Codable, CaseIterable {
    case compound, isolation, core, bodyweight
}

enum Equipment: String, Codable, CaseIterable {
    case barbell, dumbbell, ezBar = "ez_bar", cable, machine, bench, pullUpBar = "pull_up_bar", dipStation = "dip_station", bodyweight
}

enum ExerciseMetric: String, Codable, CaseIterable {
    case sets, reps, weight, duration, rpe, rir
}

struct ExerciseDefinition: Hashable {
    /// Stable, language-independent identifier, e.g. "barbell_bench_press".
    let id: String
    /// Canonical English name — matches the names stored on ExerciseLog and
    /// used by AIProgramEngine, and doubles as the String Catalog key.
    let name: String
    let aliases: [String]
    let category: ExerciseCategory
    let equipment: [Equipment]
    let primary: [MuscleRegion: Double]
    let secondary: [MuscleRegion: Double]
    /// One side worked per logged set (e.g. one-arm row). Unilateral sets are
    /// credited to the side recorded on the log, or split evenly when unknown.
    let isUnilateral: Bool
    let metrics: [ExerciseMetric]
    let instructions: String

    /// Combined involvement used by the recovery engine.
    var involvement: [MuscleRegion: Double] {
        primary.merging(secondary) { max($0, $1) }
    }

    var primaryRegions: [MuscleRegion] {
        MuscleRegion.allCases.filter { primary[$0] != nil }
    }

    var secondaryRegions: [MuscleRegion] {
        MuscleRegion.allCases.filter { secondary[$0] != nil }
    }
}

enum ExerciseDatabase {

    static let all: [ExerciseDefinition] = [
        // MARK: Chest
        def("barbell_bench_press", "Barbell Bench Press", .compound, [.barbell, .bench],
            primary: [.chest: 1.0], secondary: [.triceps: 0.5, .deltoidAnterior: 0.5],
            "Lower the bar to mid-chest with control, then press up while keeping your shoulder blades pinned."),
        def("incline_barbell_press", "Incline Barbell Press", .compound, [.barbell, .bench],
            primary: [.chest: 1.0, .deltoidAnterior: 0.6], secondary: [.triceps: 0.5],
            "On a 30–45° bench, lower the bar to the upper chest and press back over the shoulders."),
        def("incline_dumbbell_press", "Incline Dumbbell Press", .compound, [.dumbbell, .bench],
            primary: [.chest: 1.0, .deltoidAnterior: 0.6], secondary: [.triceps: 0.4],
            "Press the dumbbells up and slightly together from an incline bench, lowering to a deep stretch."),
        def("flat_dumbbell_press", "Flat Dumbbell Press", .compound, [.dumbbell, .bench],
            primary: [.chest: 1.0], secondary: [.triceps: 0.4, .deltoidAnterior: 0.5],
            "Lower the dumbbells beside the chest with elbows about 45° from the torso, then press up."),
        def("cable_fly", "Cable Fly", .isolation, [.cable],
            primary: [.chest: 1.0], secondary: [.deltoidAnterior: 0.3],
            "With a soft bend in the elbows, bring the handles together in a wide hugging arc."),
        def("weighted_dip", "Weighted Dip", .compound, [.dipStation],
            primary: [.chest: 0.8, .triceps: 0.8], secondary: [.deltoidAnterior: 0.5],
            "Lean slightly forward, lower until the shoulders are just below the elbows, then press up."),
        def("push_up", "Push-Up Burnout", .bodyweight, [.bodyweight],
            primary: [.chest: 1.0], secondary: [.triceps: 0.5, .deltoidAnterior: 0.4, .abdominals: 0.2],
            "Keep a straight line from head to heels and lower the chest to just above the floor.",
            aliases: ["Push-Up", "Push Up"]),

        // MARK: Shoulders
        def("overhead_press", "Overhead Press", .compound, [.barbell],
            primary: [.deltoidAnterior: 1.0], secondary: [.deltoidLateral: 0.5, .triceps: 0.5, .trapezius: 0.3, .abdominals: 0.2],
            "Brace the trunk and press the bar from the collarbones to overhead, moving the head back out of the way."),
        def("dumbbell_shoulder_press", "Dumbbell Shoulder Press", .compound, [.dumbbell, .bench],
            primary: [.deltoidAnterior: 1.0], secondary: [.deltoidLateral: 0.5, .triceps: 0.5, .trapezius: 0.2],
            "Press the dumbbells from shoulder height to overhead without arching the lower back."),
        def("arnold_press", "Arnold Press", .compound, [.dumbbell, .bench],
            primary: [.deltoidAnterior: 1.0, .deltoidLateral: 0.6], secondary: [.triceps: 0.4],
            "Start palms-in at chin height and rotate the palms forward as you press overhead."),
        def("lateral_raise", "Lateral Raise", .isolation, [.dumbbell],
            primary: [.deltoidLateral: 1.0], secondary: [.trapezius: 0.3, .deltoidAnterior: 0.2],
            "Raise the dumbbells out to the sides to shoulder height, leading with the elbows."),
        def("rear_delt_fly", "Rear Delt Fly", .isolation, [.dumbbell],
            primary: [.deltoidPosterior: 1.0], secondary: [.trapezius: 0.4],
            "Hinge forward and open the arms out wide, squeezing the back of the shoulders."),
        def("face_pull", "Face Pull", .isolation, [.cable],
            primary: [.deltoidPosterior: 1.0], secondary: [.trapezius: 0.5],
            "Pull the rope toward your eyes, separating the hands and finishing with the elbows high."),

        // MARK: Back
        def("deadlift", "Deadlift", .compound, [.barbell],
            primary: [.glutes: 1.0, .hamstrings: 0.9, .lowerBack: 1.0],
            secondary: [.quadriceps: 0.5, .trapezius: 0.5, .forearms: 0.5, .latissimus: 0.3, .adductors: 0.4],
            "Brace, keep the bar close to the legs and stand up by driving the floor away; keep the back neutral."),
        def("lat_pulldown", "Lat Pulldown", .compound, [.cable, .machine],
            primary: [.latissimus: 1.0], secondary: [.biceps: 0.5, .deltoidPosterior: 0.3, .forearms: 0.3, .trapezius: 0.3],
            "Pull the bar to the upper chest by driving the elbows down and back."),
        def("pull_up", "Pull-Up", .compound, [.pullUpBar],
            primary: [.latissimus: 1.0], secondary: [.biceps: 0.6, .forearms: 0.5, .deltoidPosterior: 0.3, .trapezius: 0.3, .abdominals: 0.2],
            "From a dead hang, pull until the chin clears the bar, then lower under control.",
            aliases: ["Pull Up"]),
        def("seated_cable_row", "Seated Cable Row", .compound, [.cable],
            primary: [.latissimus: 0.9, .trapezius: 0.8], secondary: [.biceps: 0.5, .deltoidPosterior: 0.5, .forearms: 0.3, .lowerBack: 0.2],
            "Sit tall and row the handle to the lower ribs, squeezing the shoulder blades together.",
            aliases: ["Cable Row"]),
        def("barbell_row", "Barbell Row", .compound, [.barbell],
            primary: [.latissimus: 0.9, .trapezius: 0.8],
            secondary: [.biceps: 0.5, .deltoidPosterior: 0.5, .lowerBack: 0.5, .forearms: 0.4, .hamstrings: 0.2],
            "Hinge to roughly 45°, keep the back flat and row the bar to the lower ribs.",
            aliases: ["Bent-Over Row", "Bent Over Row"]),
        def("one_arm_dumbbell_row", "One-Arm Dumbbell Row", .compound, [.dumbbell, .bench],
            primary: [.latissimus: 1.0, .trapezius: 0.6], secondary: [.biceps: 0.5, .deltoidPosterior: 0.4, .forearms: 0.3],
            "Support yourself on a bench and row the dumbbell toward the hip, keeping the torso square.",
            unilateral: true),
        def("straight_arm_pulldown", "Straight Arm Pulldown", .isolation, [.cable],
            primary: [.latissimus: 1.0], secondary: [.triceps: 0.2],
            "With nearly straight arms, sweep the bar down to the thighs using the lats."),
        def("shrug", "Shrug", .isolation, [.dumbbell, .barbell],
            primary: [.trapezius: 1.0], secondary: [.forearms: 0.3],
            "Lift the shoulders straight up toward the ears, pause, and lower slowly."),
        def("back_extension", "Back Extension", .isolation, [.bench],
            primary: [.lowerBack: 1.0], secondary: [.glutes: 0.5, .hamstrings: 0.5],
            "Hinge at the hips over the pad and rise until the body forms a straight line."),

        // MARK: Arms
        def("biceps_curl", "Biceps Curl", .isolation, [.dumbbell],
            primary: [.biceps: 1.0], secondary: [.forearms: 0.4],
            "Keep the elbows by your sides and curl without swinging the torso."),
        def("ez_bar_curl", "EZ-Bar Curl", .isolation, [.ezBar],
            primary: [.biceps: 1.0], secondary: [.forearms: 0.4],
            "Curl the EZ bar on its angled grips, keeping the upper arms still.",
            aliases: ["EZ Bar Curl"]),
        def("hammer_curl", "Hammer Curl", .isolation, [.dumbbell],
            primary: [.biceps: 0.8, .forearms: 0.8], secondary: [:],
            "Curl with palms facing each other, keeping the wrists neutral."),
        def("incline_dumbbell_curl", "Incline Dumbbell Curl", .isolation, [.dumbbell, .bench],
            primary: [.biceps: 1.0], secondary: [.forearms: 0.3],
            "Lie back on an incline bench with the arms hanging and curl from a full stretch."),
        def("triceps_pushdown", "Triceps Pushdown", .isolation, [.cable],
            primary: [.triceps: 1.0], secondary: [:],
            "Keep the elbows pinned to your sides and press the bar down to full lockout."),
        def("rope_pushdown", "Rope Pushdown", .isolation, [.cable],
            primary: [.triceps: 1.0], secondary: [:],
            "Push the rope down and spread the ends apart at the bottom."),
        def("overhead_triceps_extension", "Overhead Triceps Extension", .isolation, [.dumbbell, .cable],
            primary: [.triceps: 1.0], secondary: [:],
            "Lower the weight behind the head with elbows pointing up, then extend fully."),
        def("skull_crusher", "Skull Crusher", .isolation, [.ezBar, .bench],
            primary: [.triceps: 1.0], secondary: [:],
            "Lower the bar toward the forehead by bending only at the elbows, then extend."),
        def("close_grip_bench_press", "Close Grip Bench Press", .compound, [.barbell, .bench],
            primary: [.triceps: 1.0], secondary: [.chest: 0.6, .deltoidAnterior: 0.4],
            "Use a shoulder-width grip and keep the elbows tucked as you press."),
        def("wrist_curl", "Wrist Curl", .isolation, [.dumbbell, .barbell],
            primary: [.forearms: 1.0], secondary: [:],
            "Rest the forearms on your thighs and curl the weight using only the wrists."),

        // MARK: Core
        def("hanging_leg_raise", "Hanging Leg Raise", .core, [.pullUpBar],
            primary: [.abdominals: 1.0], secondary: [.obliques: 0.5, .forearms: 0.3],
            "Hang from the bar and raise the legs by curling the pelvis up, without swinging."),
        def("cable_crunch", "Cable Crunch", .core, [.cable],
            primary: [.abdominals: 1.0], secondary: [.obliques: 0.4],
            "Kneel and crunch the ribs toward the hips, keeping the hips still."),
        def("plank", "Plank", .core, [.bodyweight],
            primary: [.abdominals: 1.0], secondary: [.obliques: 0.5, .lowerBack: 0.2, .deltoidAnterior: 0.2],
            "Hold a straight line from head to heels on the forearms, bracing the trunk.",
            metrics: [.sets, .duration]),
        def("russian_twist", "Russian Twist", .core, [.bodyweight],
            primary: [.obliques: 1.0], secondary: [.abdominals: 0.6],
            "Lean back with a braced trunk and rotate the shoulders from side to side."),

        // MARK: Glutes & thighs
        def("back_squat", "Back Squat", .compound, [.barbell],
            primary: [.quadriceps: 1.0, .glutes: 0.9],
            secondary: [.adductors: 0.6, .hamstrings: 0.3, .lowerBack: 0.4, .abdominals: 0.3],
            "Brace, sit down between the hips to at least parallel, and drive back up through the mid-foot."),
        def("front_squat", "Front Squat", .compound, [.barbell],
            primary: [.quadriceps: 1.0, .glutes: 0.7], secondary: [.adductors: 0.5, .abdominals: 0.4, .lowerBack: 0.3],
            "Hold the bar on the front of the shoulders with elbows high and squat with an upright torso."),
        def("goblet_squat", "Goblet Squat", .compound, [.dumbbell],
            primary: [.quadriceps: 1.0, .glutes: 0.7], secondary: [.adductors: 0.5, .abdominals: 0.3],
            "Hold a dumbbell at the chest and squat deep, keeping the chest up."),
        def("leg_press", "Leg Press", .compound, [.machine],
            primary: [.quadriceps: 1.0, .glutes: 0.6], secondary: [.adductors: 0.4, .hamstrings: 0.2],
            "Lower the sled until the knees reach about 90° without the lower back lifting off the pad."),
        def("walking_lunges", "Walking Lunges", .compound, [.dumbbell, .bodyweight],
            primary: [.quadriceps: 1.0, .glutes: 0.9], secondary: [.adductors: 0.4, .hamstrings: 0.3, .calves: 0.2],
            "Step forward into a lunge, lower the back knee toward the floor, then step through."),
        def("romanian_deadlift", "Romanian Deadlift", .compound, [.barbell, .dumbbell],
            primary: [.hamstrings: 1.0, .glutes: 0.8], secondary: [.lowerBack: 0.6, .forearms: 0.3, .adductors: 0.3],
            "With soft knees, push the hips back and lower the bar along the legs until the hamstrings stretch."),
        def("hip_thrust", "Hip Thrust", .compound, [.barbell, .bench],
            primary: [.glutes: 1.0], secondary: [.hamstrings: 0.5, .adductors: 0.3, .quadriceps: 0.2],
            "With the upper back on a bench, drive the hips up until the torso is level, squeezing the glutes."),
        def("leg_curl", "Leg Curl", .isolation, [.machine],
            primary: [.hamstrings: 1.0], secondary: [.calves: 0.2],
            "Curl the pad toward the glutes and lower slowly."),
        def("leg_extension", "Leg Extension", .isolation, [.machine],
            primary: [.quadriceps: 1.0], secondary: [:],
            "Extend the knees to straighten the legs, pause, and lower under control."),
        def("hip_adduction", "Hip Adduction", .isolation, [.machine],
            primary: [.adductors: 1.0], secondary: [:],
            "Squeeze the pads together using the inner thighs and return slowly."),

        // MARK: Lower legs
        def("standing_calf_raise", "Standing Calf Raise", .isolation, [.machine, .bodyweight],
            primary: [.calves: 1.0], secondary: [:],
            "Rise onto the balls of the feet as high as possible, pause, then lower to a full stretch."),
        def("seated_calf_raise", "Seated Calf Raise", .isolation, [.machine],
            primary: [.calves: 1.0], secondary: [:],
            "With knees bent under the pad, raise the heels as high as possible and lower slowly."),
        def("tibialis_raise", "Tibialis Raise", .isolation, [.bodyweight],
            primary: [.tibialis: 1.0], secondary: [:],
            "Lean your back against a wall and lift the toes toward the shins, then lower slowly.")
    ]

    // MARK: Lookup

    private static let byID: [String: ExerciseDefinition] =
        Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    /// Exact canonical names and aliases — the fast path for stored logs.
    private static let byExactName: [String: ExerciseDefinition] = {
        var table: [String: ExerciseDefinition] = [:]
        for exercise in all {
            for name in [exercise.name] + exercise.aliases { table[name] = exercise }
        }
        return table
    }()

    private static let byName: [String: ExerciseDefinition] = {
        var table: [String: ExerciseDefinition] = [:]
        for exercise in all {
            for name in [exercise.name] + exercise.aliases {
                table[normalize(name)] = exercise
            }
        }
        return table
    }()

    static func definition(id: String) -> ExerciseDefinition? { byID[id] }

    /// Matches the English names stored on ExerciseLog (case, spacing and
    /// hyphen insensitive). Returns nil for custom exercises.
    static func definition(named name: String) -> ExerciseDefinition? {
        byExactName[name] ?? byName[normalize(name)]
    }

    static func exercises(primarilyTraining region: MuscleRegion) -> [ExerciseDefinition] {
        all.filter { ($0.primary[region] ?? 0) >= 0.8 }
    }

    private static func normalize(_ name: String) -> String {
        name.lowercased()
            .replacingOccurrences(of: "-", with: " ")
            .split(whereSeparator: { $0 == " " })
            .joined(separator: " ")
    }

    private static func def(
        _ id: String,
        _ name: String,
        _ category: ExerciseCategory,
        _ equipment: [Equipment],
        primary: [MuscleRegion: Double],
        secondary: [MuscleRegion: Double],
        _ instructions: String,
        aliases: [String] = [],
        unilateral: Bool = false,
        metrics: [ExerciseMetric] = [.sets, .reps, .weight, .rpe, .rir]
    ) -> ExerciseDefinition {
        ExerciseDefinition(
            id: id, name: name, aliases: aliases, category: category, equipment: equipment,
            primary: primary, secondary: secondary, isUnilateral: unilateral,
            metrics: metrics, instructions: instructions
        )
    }
}
