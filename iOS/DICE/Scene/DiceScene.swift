import SwiftUI
import SceneKit

struct ThrowRequest: Equatable {
    let id: UUID
    let indices: Set<Int>
    /// Online results are settled by the server. Offline the physics chooses.
    let target: [Int]?
}

struct DiceScene: UIViewRepresentable {
    let values: [Int]
    let selected: Set<Int>
    let request: ThrowRequest?
    let sound: Bool
    let haptics: Bool
    let highQuality: Bool
    let onTap: (Int) -> Void
    let onFinish: (UUID, [Int]) -> Void

    func makeUIView(context: Context) -> DiceTray {
        DiceTray(frame: .zero)
    }

    func updateUIView(_ view: DiceTray, context: Context) {
        view.update(self)
    }

    static func dismantleUIView(_ view: DiceTray, coordinator: ()) {
        view.stop()
    }
}

final class DiceTray: SCNView, SCNPhysicsContactDelegate {
    private typealias V = SIMD3<Float>
    private let table = SCNScene()
    private let eye = SCNNode()
    private let effects = Impacts()
    private let slots: [V] = [
        V(-1.34, 0.5, -0.76), V(0, 0.5, -0.79), V(1.34, 0.5, -0.74),
        V(-0.71, 0.5, 0.78), V(0.71, 0.5, 0.77)
    ]
    private let headings: [Float] = [0.17, -0.09, -0.20, -0.14, 0.23]
    private let idle = [4, 1, 6, 2, 5]
    private var cubes = [SCNNode]()
    private var shadows = [SCNNode]()
    private var halos = [SCNNode]()
    private let hull = SCNPhysicsShape(geometry: SCNBox(width: 1, height: 1, length: 1, chamferRadius: 0.10),
                                       options: [.type: SCNPhysicsShape.ShapeType.convexHull])
    private var link: CADisplayLink?
    private var values = [Int]()
    private var selected = Set<Int>()
    private var flight: ThrowRequest?
    private var lastID: UUID?
    private var launched: TimeInterval = 0
    private var aligned: TimeInterval?
    private var onTap: ((Int) -> Void)?
    private var onFinish: ((UUID, [Int]) -> Void)?

    override init(frame: CGRect, options: [String: Any]? = nil) {
        super.init(frame: frame, options: options)
        backgroundColor = .clear
        isOpaque = false
        table.background.contents = UIColor.clear
        scene = table
        eye.camera = SCNCamera()
        eye.simdPosition = V(0, 10, 2.95)
        eye.look(at: SCNVector3(0, 0.5, 0))
        table.rootNode.addChildNode(eye)
        pointOfView = eye

        light(.ambient, 300, color: UIColor(white: 1, alpha: 1), from: V(0, 2, 0))
        light(.omni, 860, color: UIColor(red: 1, green: 0.97, blue: 0.9, alpha: 1), from: V(-2, 4, 1.9))
        light(.directional, 450, color: UIColor(red: 0.92, green: 0.96, blue: 1, alpha: 1), from: V(3, 1, -5))
        table.physicsWorld.gravity = SCNVector3(0, -38, 0)
        table.physicsWorld.timeStep = 1 / 120
        table.physicsWorld.contactDelegate = self
        barrier(at: V(0, -0.25, 0), size: V(7, 0.5, 6))
        for sign: Float in [-1, 1] {
            barrier(at: V(sign * 2.39, 2, 0), size: V(0.5, 5, 4))
            barrier(at: V(0, 2, sign * 1.75), size: V(5, 5, 0.5))
        }
        let shape = Ivory.geometry()
        let shade = footprint(highlight: false)
        let gold = footprint(highlight: true)
        for i in slots.indices {
            let die = SCNNode(geometry: shape)
            die.name = String(i)
            cubes.append(die)
            table.rootNode.addChildNode(die)
            let shadow = SCNNode(geometry: shade)
            shadow.eulerAngles.x = -.pi / 2
            shadow.renderingOrder = -2
            shadows.append(shadow)
            table.rootNode.addChildNode(shadow)
            let ring = SCNNode(geometry: gold)
            ring.renderingOrder = -1
            ring.isHidden = true
            halos.append(ring)
            table.rootNode.addChildNode(ring)
        }
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
    }

    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        frameTable(wide: flight != nil && aligned == nil)
    }

    private func frameTable(wide: Bool) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let height = max(3.35, 4.42 * bounds.height / bounds.width)
        eye.camera?.fieldOfView = 360 / .pi * atan(height * (wide ? 1.21 : 1) / 19.88)
    }

    private func light(_ kind: SCNLight.LightType, _ intensity: CGFloat, color: UIColor, from point: V) {
        let node = SCNNode()
        node.light = SCNLight()
        node.light?.type = kind
        node.light?.color = color
        node.light?.intensity = intensity
        node.simdPosition = point
        if kind == .omni {
            node.light?.attenuationStartDistance = 7
            node.light?.attenuationEndDistance = 14
        }
        if kind != .ambient { node.look(at: SCNVector3Zero) }
        table.rootNode.addChildNode(node)
    }

    private func barrier(at position: V, size: V) {
        let node = SCNNode()
        node.simdPosition = position
        let box = SCNBox(width: CGFloat(size.x), height: CGFloat(size.y), length: CGFloat(size.z), chamferRadius: 0)
        let body = SCNPhysicsBody(type: .static, shape: SCNPhysicsShape(geometry: box))
        body.categoryBitMask = 2
        body.friction = 0.67
        body.restitution = 0.63
        node.physicsBody = body
        table.rootNode.addChildNode(node)
    }

    /// Soft contact patches follow the physical nodes instead of requiring
    /// an opaque shadow receiver that would conceal the SwiftUI felt.
    private func footprint(highlight: Bool) -> SCNPlane {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 256, height: 256), format: format).image { context in
            let rect = CGRect(x: 56, y: 56, width: 144, height: 144)
            let path = UIBezierPath(roundedRect: rect, cornerRadius: 27)
            if highlight {
                let gold = UIColor(red: 1, green: 0.82, blue: 0.43, alpha: 1)
                context.cgContext.setShadow(offset: .zero, blur: 6, color: gold.withAlphaComponent(0.75).cgColor)
                gold.setStroke()
                path.lineWidth = 4
                path.stroke()
            } else {
                UIColor.black.setFill()
                context.cgContext.setShadow(offset: CGSize(width: 7, height: 11), blur: 25,
                                            color: UIColor.black.withAlphaComponent(0.84).cgColor)
                path.fill()
            }
        }
        let side: CGFloat = highlight ? 2.13 : 1.68
        let plane = SCNPlane(width: side, height: side)
        let finish = SCNMaterial()
        finish.lightingModel = .constant
        finish.diffuse.contents = image
        finish.writesToDepthBuffer = false
        plane.materials = [finish]
        return plane
    }

    @objc private func tapped(_ tap: UITapGestureRecognizer) {
        guard flight == nil else { return }
        let point = tap.location(in: self)
        for result in hitTest(point, options: [.searchMode: SCNHitTestSearchMode.all.rawValue]) {
            if let name = result.node.name, let index = Int(name) {
                onTap?(index)
                return
            }
        }
    }

    func update(_ state: DiceScene) {
        onTap = state.onTap
        onFinish = state.onFinish
        let mode: SCNAntialiasingMode = state.highQuality ? .multisampling4X : .none
        if antialiasingMode != mode { antialiasingMode = mode }
        preferredFramesPerSecond = state.highQuality ? 60 : 30
        if flight != nil, state.request?.id != flight?.id { stop() }
        guard flight == nil else { return }
        let newValues = state.values.count == 5 && state.values.allSatisfy({ (1...6).contains($0) }) ? state.values : idle
        if values != newValues || selected != state.selected || state.request != nil {
            let animate = !values.isEmpty && state.request == nil
            values = newValues
            selected = state.selected
            arrange(animated: animate)
        }
        if let request = state.request, request.id != lastID {
            lastID = request.id
            effects.prepare(sound: state.sound, haptics: state.haptics)
            launch(request)
        }
    }

    private func arrange(animated: Bool) {
        SCNTransaction.begin()
        SCNTransaction.animationDuration = animated ? 0.20 : 0
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeOut)
        frameTable(wide: false)
        for i in cubes.indices {
            let raised = selected.contains(i)
            let position = slots[i] + V(0, raised ? 0.22 : 0, 0)
            cubes[i].simdPosition = position
            cubes[i].simdOrientation = Ivory.orientation(for: values[i], heading: headings[i])
            halos[i].isHidden = !raised
            halos[i].simdPosition = slots[i] - V(0, 0.48, 0)
            halos[i].simdOrientation = simd_quatf(angle: headings[i], axis: Ivory.up)
                * simd_quatf(angle: -.pi / 2, axis: V(1, 0, 0))
            shadow(i, position)
        }
        SCNTransaction.commit()
    }

    private func shadow(_ i: Int, _ position: V) {
        let h = max(0, position.y - 0.5)
        shadows[i].simdPosition = V(position.x + 0.065 * h, 0.01, position.z + 0.037 * h)
        shadows[i].opacity = 0.82 / CGFloat(1 + 1.8 * h)
        shadows[i].simdScale = V(repeating: 1 + 0.2 * h)
        shadows[i].simdOrientation = simd_quatf(angle: headings[i], axis: Ivory.up)
            * simd_quatf(angle: -.pi / 2, axis: V(1, 0, 0))
    }

    private func launch(_ request: ThrowRequest) {
        flight = request
        aligned = nil
        selected = []
        isPlaying = true

        // A quick lift in the hand. Sample all 24 cube symmetries before
        // release so repeated rolls cannot favor the previous upper face.
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.12
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeIn)
        frameTable(wide: true)
        for i in request.indices {
            halos[i].isHidden = true
            let heading = Float(Int.random(in: 0...3)) * .pi / 2 + headings[i]
            cubes[i].simdOrientation = Ivory.orientation(for: Int.random(in: 1...6), heading: heading)
            cubes[i].simdPosition = slots[i] + V(0, 0.32, 0)
            shadow(i, cubes[i].simdPosition)
        }
        SCNTransaction.commit()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard self?.flight?.id == request.id else { return }
            self?.releaseDice(request)
        }
    }

    private func releaseDice(_ request: ThrowRequest) {
        for i in cubes.indices {
            halos[i].isHidden = true
            let moving = request.indices.contains(i)
            let body = SCNPhysicsBody(type: moving ? .dynamic : .kinematic, shape: hull)
            body.categoryBitMask = 1
            body.contactTestBitMask = 3
            if moving { body.mass = 1 }
            body.restitution = 0.62
            body.friction = 0.63
            body.rollingFriction = 0.32
            body.damping = 0.40
            body.angularDamping = 0.55
            cubes[i].physicsBody = body
            if moving {
                let x = Float.random(in: -4...4) - slots[i].x * 1.3
                let z = Float.random(in: -3...3) - slots[i].z * 1.6
                body.velocity = SCNVector3(x, Float.random(in: 4.4...6.4), z)
                let spin = simd_normalize(V(Float.random(in: -1...1), Float.random(in: -0.7...0.7),
                                            Float.random(in: -1...1)))
                body.angularVelocity = SCNVector4(spin.x, spin.y, spin.z, Float.random(in: 13...23))
            }
        }
        launched = CACurrentMediaTime()
        let timer = CADisplayLink(target: self, selector: #selector(frameTick))
        timer.add(to: .main, forMode: .common)
        link = timer
    }

    nonisolated func physicsWorld(_ world: SCNPhysicsWorld, didBegin contact: SCNPhysicsContact) {
        // SceneKit can deliver didBegin before the solver has populated
        // collisionImpulse. In that case use closing speed along the normal.
        let a = V(contact.nodeA.physicsBody?.velocity ?? SCNVector3Zero)
        let b = V(contact.nodeB.physicsBody?.velocity ?? SCNVector3Zero)
        let closing = abs(simd_dot(a - b, V(contact.contactNormal)))
        let impulse = max(Float(contact.collisionImpulse), closing)
        guard impulse > 0.85 else { return }
        let hard = contact.nodeA.name != nil && contact.nodeB.name != nil
        DispatchQueue.main.async { [weak self] in
            guard let self, self.flight != nil, self.aligned == nil else { return }
            self.effects.strike(energy: impulse / 6, hard: hard)
        }
    }

    @objc private func frameTick() {
        guard let request = flight else { return }
        let now = CACurrentMediaTime()
        if let aligned {
            if now - aligned >= 0.25 {
                stop()
                onFinish?(request.id, values)
            }
            return
        }
        var still = true
        for i in request.indices {
            let node = cubes[i]
            shadow(i, node.presentation.simdPosition)
            if let body = node.physicsBody, !body.isResting {
                let speed = simd_length(V(body.velocity))
                if speed > 0.20 || abs(body.angularVelocity.w) > 0.3 { still = false }
            }
        }
        // A tilted stack against a rail must never hold a turn indefinitely.
        let elapsed = now - launched
        guard (elapsed > 0.76 && still) || elapsed > 2.1 else { return }
        aligned = now
        for i in cubes.indices {
            let pose = cubes[i].presentation.simdTransform
            cubes[i].physicsBody = nil
            if request.indices.contains(i) {
                cubes[i].simdTransform = pose
                let actual = Ivory.reading(cubes[i].simdOrientation)
                values[i] = request.target?[i] ?? actual
            }
        }
        arrange(animated: true)
    }

    func stop() {
        link?.invalidate()
        link = nil
        isPlaying = false
        flight = nil
        aligned = nil
        cubes.forEach { $0.physicsBody = nil }
        effects.stop()
    }
}
