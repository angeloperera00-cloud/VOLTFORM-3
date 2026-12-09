import Combine
import RealityKit
import SwiftUI
import UIKit

// MARK: - DigitalTwinView
//
// Interactive anatomical Twin. The bundled USDZ (TwinMale / TwinFemale) holds
// one mesh per MuscleID, named by its raw value ("quadriceps_left") plus
// "neutral" for head, hands, feet and other non-tracked anatomy. Every mesh
// keeps the body's black-and-white texture; a muscle's recovery colour is the
// material tint, so it multiplies the grey and keeps the muscle and skin
// detail. Neutral anatomy stays light grey. Nothing is baked into assets.
//
// * Drag rotates, pinch zooms, facing presets animate (Reduce Motion aware).
// * Taps are resolved with an exact ray–triangle test against the meshes,
//   so neighbouring muscles are never confused by convex collision shapes.
// * Only the selected body is loaded; loaded entities are cached and cloned.

struct DigitalTwinView: UIViewRepresentable {
    let model: TwinModel
    /// MuscleID raw value → colour. Muscles not listed use `defaultColor`.
    let colors: [String: UIColor]
    var defaultColor: UIColor = UIColor(white: 0.62, alpha: 1)
    /// Tint for "neutral" anatomy (head, hands, feet, clothing). White keeps the texture as it is.
    var neutralColor: UIColor = UIColor(white: 0.92, alpha: 1)
    /// How strongly a recovery colour tints a muscle (0 = plain grey texture, 1 = full colour).
    var tintStrength: Float = 1.0
    var facing: TwinFacing = .front
    var selected: MuscleID? = nil
    var background: UIColor = UIColor(red: 0x15 / 255, green: 0x15 / 255, blue: 0x13 / 255, alpha: 1)
    var onSelect: ((MuscleID?) -> Void)? = nil
    var onLoadFailed: (() -> Void)? = nil

    func makeCoordinator() -> TwinCoordinator { TwinCoordinator() }

    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
        view.environment.background = .color(background)
        view.renderOptions = [.disableMotionBlur, .disableDepthOfField, .disablePersonOcclusion,
                              .disableGroundingShadows, .disableCameraGrain, .disableHDR]
        context.coordinator.attach(to: view)
        context.coordinator.parent = self
        context.coordinator.load(model)
        return view
    }

    func updateUIView(_ view: ARView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        view.environment.background = .color(background)
        if coordinator.loadedModel != model {
            coordinator.load(model)
        } else {
            coordinator.applyColors(animated: true)
            coordinator.apply(facing: facing, animated: true)
        }
    }

    static func dismantleUIView(_ view: ARView, coordinator: TwinCoordinator) {
        coordinator.tearDown()
    }
}

// MARK: - Coordinator

final class TwinCoordinator: NSObject, UIGestureRecognizerDelegate {
    var parent: DigitalTwinView?
    private(set) var loadedModel: TwinModel?

    private weak var view: ARView?
    private let anchor = AnchorEntity(world: .zero)
    private let pivot = Entity()
    private let camera = PerspectiveCamera()
    private var body: Entity?
    private var parts: [String: ModelEntity] = [:]
    private var triangles: [(id: String, a: SIMD3<Float>, b: SIMD3<Float>, c: SIMD3<Float>)] = []
    private var loadSubscription: AnyCancellable?

    private var yaw: Float = 0
    private var appliedFacing: TwinFacing?
    private var distance: Float = 2.6
    private let target = SIMD3<Float>(0, 0.52, 0)

    private var currentTint: [String: SIMD4<Float>] = [:]
    private var startTint: [String: SIMD4<Float>] = [:]
    private var goalTint: [String: SIMD4<Float>] = [:]
    private var displayLink: CADisplayLink?
    private var transitionStart: CFTimeInterval = 0
    private let transitionDuration: CFTimeInterval = 0.35

    func attach(to view: ARView) {
        self.view = view
        camera.camera.fieldOfViewInDegrees = 28
        anchor.addChild(camera)
        anchor.addChild(pivot)

        let key = DirectionalLight()
        key.light.intensity = 2600
        key.look(at: .zero, from: [0.8, 1.6, 1.4], relativeTo: nil)
        anchor.addChild(key)
        let rim = DirectionalLight()
        rim.light.intensity = 1400
        rim.look(at: .zero, from: [-0.6, 1.2, -1.6], relativeTo: nil)
        anchor.addChild(rim)

        view.scene.addAnchor(anchor)
        updateCamera()

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        tap.require(toFail: doubleTap)
        [pan, pinch, tap, doubleTap].forEach {
            $0.delegate = self
            view.addGestureRecognizer($0)
        }
    }

    func tearDown() {
        displayLink?.invalidate()
        displayLink = nil
        loadSubscription?.cancel()
    }

    // MARK: Loading

    func load(_ model: TwinModel) {
        loadedModel = model
        body?.removeFromParent()
        body = nil
        parts = [:]
        triangles = []
        currentTint = [:]

        if let cached = TwinAssetCache.shared.entity(for: model) {
            install(cached.clone(recursive: true))
            return
        }
        loadSubscription = Entity.loadAsync(named: model.assetName)
            .receive(on: DispatchQueue.main)
            .sink(receiveCompletion: { [weak self] completion in
                if case .failure = completion { self?.parent?.onLoadFailed?() }
            }, receiveValue: { [weak self] entity in
                TwinAssetCache.shared.store(entity, for: model)
                self?.install(entity.clone(recursive: true))
            })
    }

    private func install(_ entity: Entity) {
        body = entity
        pivot.addChild(entity)
        collectParts(entity)
        buildHitTriangles()
        applyColors(animated: false)
        apply(facing: parent?.facing ?? .front, animated: false)
    }

    private func collectParts(_ entity: Entity) {
        if let model = entity as? ModelEntity, model.components[ModelComponent.self] != nil {
            let name = MuscleID(rawValue: model.name) != nil || model.name == "neutral"
                ? model.name : (model.parent?.name ?? model.name)
            parts[name] = model
        }
        for child in entity.children { collectParts(child) }
    }

    /// Triangles in pivot space (the body's rest frame), for tap hit-testing.
    private func buildHitTriangles() {
        var result: [(String, SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)] = []
        for (name, entity) in parts {
            guard let mesh = entity.components[ModelComponent.self]?.mesh else { continue }
            let toPivot = entity.transformMatrix(relativeTo: pivot)
            let contents = mesh.contents
            for instance in contents.instances {
                guard let model = contents.models[instance.model] else { continue }
                let matrix = toPivot * instance.transform
                for part in model.parts {
                    let positions = part.positions.elements
                    guard let indices = part.triangleIndices?.elements else { continue }
                    func world(_ i: UInt32) -> SIMD3<Float> {
                        let p = matrix * SIMD4<Float>(positions[Int(i)], 1)
                        return SIMD3<Float>(p.x, p.y, p.z)
                    }
                    var i = 0
                    while i + 2 < indices.count {
                        result.append((name, world(indices[i]), world(indices[i + 1]), world(indices[i + 2])))
                        i += 3
                    }
                }
            }
        }
        triangles = result.map { (id: $0.0, a: $0.1, b: $0.2, c: $0.3) }
    }

    // MARK: Colours

    /// Goal colour in rgb and the colour strength in w (0 for neutral anatomy).
    private func targetTint(for name: String) -> SIMD4<Float> {
        guard let parent else { return SIMD4<Float>(0.5, 0.5, 0.5, 0) }
        if name == "neutral" {
            let c = parent.neutralColor.rgba
            return SIMD4<Float>(c.x, c.y, c.z, 0)
        }
        var color = parent.colors[name] ?? parent.defaultColor
        var strength = parent.tintStrength
        if let selected = parent.selected, selected.rawValue == name {
            color = color.blended(with: .white, fraction: 0.28)
            strength = min(1, strength + 0.15)
        }
        let c = color.rgba
        return SIMD4<Float>(c.x, c.y, c.z, strength)
    }

    func applyColors(animated: Bool) {
        guard !parts.isEmpty else { return }
        goalTint = Dictionary(uniqueKeysWithValues: parts.keys.map { ($0, targetTint(for: $0)) })
        let reduceMotion = UIAccessibility.isReduceMotionEnabled
        if !animated || reduceMotion || currentTint.isEmpty {
            currentTint = goalTint
            writeMaterials(currentTint)
            return
        }
        guard goalTint != currentTint else { return }
        startTint = currentTint
        transitionStart = CACurrentMediaTime()
        if displayLink == nil {
            let link = CADisplayLink(target: self, selector: #selector(stepTransition))
            link.add(to: .main, forMode: .common)
            displayLink = link
        }
    }

    @objc private func stepTransition() {
        let t = Float(min(1, (CACurrentMediaTime() - transitionStart) / transitionDuration))
        let eased = t * t * (3 - 2 * t)
        for (name, goal) in goalTint {
            let start = startTint[name] ?? goal
            currentTint[name] = start + (goal - start) * eased
        }
        writeMaterials(currentTint)
        if t >= 1 {
            displayLink?.invalidate()
            displayLink = nil
        }
    }

    private func writeMaterials(_ tints: [String: SIMD4<Float>]) {
        for (name, entity) in parts {
            guard let value = tints[name], var model = entity.components[ModelComponent.self] else { continue }
            let color = UIColor(red: CGFloat(value.x), green: CGFloat(value.y), blue: CGFloat(value.z), alpha: 1)
            let strength = CGFloat(max(0, min(1, value.w)))
            // Neutral anatomy takes its colour directly; a muscle's status colour is
            // mixed with white by `tintStrength` and multiplies the grey texture.
            let base = name == "neutral" ? color : UIColor.white.blended(with: color, fraction: strength)
            model.materials = model.materials.map { material -> RealityKit.Material in
                if var pbr = material as? PhysicallyBasedMaterial {
                    pbr.baseColor.tint = base
                    return pbr
                }
                return SimpleMaterial(color: color, roughness: 0.6, isMetallic: false)
            }
            entity.components.set(model)
        }
    }

    // MARK: Camera & facing

    func apply(facing: TwinFacing, animated: Bool) {
        guard facing != appliedFacing else { return }
        appliedFacing = facing
        setYaw(facing.yaw, animated: animated)
    }

    private func setYaw(_ value: Float, animated: Bool) {
        yaw = value
        let transform = Transform(scale: .one, rotation: simd_quatf(angle: value, axis: [0, 1, 0]), translation: .zero)
        if animated && !UIAccessibility.isReduceMotionEnabled {
            pivot.move(to: transform, relativeTo: anchor, duration: 0.45, timingFunction: .easeInOut)
        } else {
            pivot.transform = transform
        }
    }

    private func updateCamera() {
        camera.look(at: target, from: target + SIMD3<Float>(0, 0.05, distance), relativeTo: nil)
    }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        guard let view else { return }
        let dx = Float(gesture.translation(in: view).x)
        gesture.setTranslation(.zero, in: view)
        yaw += dx * 0.012
        pivot.transform.rotation = simd_quatf(angle: yaw, axis: [0, 1, 0])
        appliedFacing = nil
    }

    @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
        distance = min(3.6, max(1.0, distance / Float(gesture.scale)))
        gesture.scale = 1
        updateCamera()
    }

    @objc private func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
        distance = 2.6
        updateCamera()
        appliedFacing = nil
        apply(facing: .front, animated: true)
    }

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        guard let view, let ray = view.ray(through: gesture.location(in: view)) else { return }
        // Bring the ray into the body's rest frame (undo the pivot rotation).
        let inverse = pivot.transformMatrix(relativeTo: nil).inverse
        let o4 = inverse * SIMD4<Float>(ray.origin, 1)
        let d4 = inverse * SIMD4<Float>(ray.direction, 0)
        let origin = SIMD3<Float>(o4.x, o4.y, o4.z)
        let direction = simd_normalize(SIMD3<Float>(d4.x, d4.y, d4.z))

        var best: (t: Float, id: String)?
        for tri in triangles {
            if let t = Self.intersect(origin, direction, tri.a, tri.b, tri.c), t < (best?.t ?? .infinity) {
                best = (t, tri.id)
            }
        }
        let hit = best.flatMap { MuscleID(rawValue: $0.id) }
        parent?.onSelect?(hit)
    }

    /// Möller–Trumbore ray/triangle intersection; returns distance along the ray.
    static func intersect(_ o: SIMD3<Float>, _ d: SIMD3<Float>, _ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>) -> Float? {
        let e1 = b - a, e2 = c - a
        let p = simd_cross(d, e2)
        let det = simd_dot(e1, p)
        if abs(det) < 1e-9 { return nil }
        let inv = 1 / det
        let s = o - a
        let u = simd_dot(s, p) * inv
        if u < 0 || u > 1 { return nil }
        let q = simd_cross(s, e1)
        let v = simd_dot(d, q) * inv
        if v < 0 || u + v > 1 { return nil }
        let t = simd_dot(e2, q) * inv
        return t > 1e-5 ? t : nil
    }

    /// Rotation only starts on horizontal drags, so vertical drags still
    /// scroll the surrounding page.
    func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard let pan = g as? UIPanGestureRecognizer, let view else { return true }
        let v = pan.velocity(in: view)
        return abs(v.x) > abs(v.y)
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        (g is UIPinchGestureRecognizer && other is UIPanGestureRecognizer) ||
            (g is UIPanGestureRecognizer && other is UIPinchGestureRecognizer)
    }
}

// MARK: - Asset cache

/// Keeps the most recently loaded body so returning to the Twin tab doesn't
/// reload the USDZ. Only one body is kept in memory.
final class TwinAssetCache {
    static let shared = TwinAssetCache()
    private var cached: (model: TwinModel, entity: Entity)?

    func entity(for model: TwinModel) -> Entity? {
        cached?.model == model ? cached?.entity : nil
    }

    func store(_ entity: Entity, for model: TwinModel) {
        cached = (model, entity)
    }
}

// MARK: - Helpers

private extension UIColor {
    var rgba: SIMD4<Float> {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return SIMD4<Float>(Float(r), Float(g), Float(b), Float(a))
    }

    func blended(with other: UIColor, fraction: CGFloat) -> UIColor {
        let a = rgba, b = other.rgba
        let f = Float(fraction)
        let m = a + (b - a) * f
        return UIColor(red: CGFloat(m.x), green: CGFloat(m.y), blue: CGFloat(m.z), alpha: 1)
    }
}

// MARK: - Colour mapping from the recovery report

extension TwinRecoveryReport {
    /// Per-muscle colours for the Twin, using the six-state palette.
    func twinColors(highlighting group: RecoveryGroup? = nil) -> [String: UIColor] {
        var result: [String: UIColor] = [:]
        for id in MuscleID.allCases {
            guard let state = muscles[id] else { continue }
            if let group, id.region.recoveryGroup != group {
                result[id.rawValue] = UIColor(white: 0.62, alpha: 1)
            } else {
                result[id.rawValue] = UIColor(Color(hex: state.status.hex))
            }
        }
        return result
    }
}
