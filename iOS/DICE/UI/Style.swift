import SwiftUI
import SceneKit

extension Color {
    static let brass = Color(red: 0.88, green: 0.74, blue: 0.48)
    static let cream = Color(red: 0.98, green: 0.95, blue: 0.86)
    static let muted = Color(red: 0.68, green: 0.77, blue: 0.71)
    static let ink = Color(red: 0.035, green: 0.12, blue: 0.098)
    static let field = Color(red: 0.04, green: 0.18, blue: 0.148)
}

struct Felt: View {
    private static let texture: UIImage = {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 200, height: 200), format: format).image { ctx in
            for y in 0..<200 {
                for x in 0..<200 {
                    let gray = CGFloat.random(in: 0...1)
                    ctx.cgContext.setFillColor(gray: gray, alpha: 1)
                    ctx.fill(CGRect(x: x, y: y, width: 1, height: 1))
                }
            }
        }
    }()

    var body: some View {
        GeometryReader { proxy in
            RadialGradient(colors: [Color(red: 0.075, green: 0.305, blue: 0.24), .field, Color(red: 0.012, green: 0.078, blue: 0.07)],
                           center: UnitPoint(x: 0.48, y: 0.35), startRadius: 0,
                           endRadius: max(proxy.size.height, proxy.size.width) * 0.67)
            Image(uiImage: Self.texture).resizable(resizingMode: .tile).blendMode(.overlay).opacity(0.19)
        }.ignoresSafeArea().allowsHitTesting(false)
    }
}

struct ActionStyle: ButtonStyle {
    var primary = true
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline).lineLimit(1).minimumScaleFactor(0.72)
            .frame(maxWidth: .infinity).frame(minHeight: 56)
            .foregroundStyle(primary ? Color.ink : Color.cream)
            .background {
                if primary {
                    Capsule().fill(LinearGradient(colors: [Color(red: 0.98,green: 0.88,blue: 0.65), .brass,
                        Color(red: 0.8, green: 0.64, blue: 0.39)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .overlay(Capsule().strokeBorder(.white.opacity(0.42)))
                        .shadow(color: .black.opacity(0.22), radius: 8, y: 5)
                } else {
                    Capsule().fill(.white.opacity(0.06)).overlay(Capsule().strokeBorder(.white.opacity(0.23)))
                }
            }.contentShape(Capsule()).scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(enabled ? 1 : 0.42).animation(.easeOut(duration: 0.16), value: configuration.isPressed)
    }
}

extension View {
    func panel() -> some View {
        padding(16).background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 21))
            .overlay(RoundedRectangle(cornerRadius: 21).strokeBorder(.white.opacity(0.11)))
    }

    @ViewBuilder func glassCircle() -> some View {
        if #available(iOS 26, *) {
            self.glassEffect(.regular.interactive(), in: Circle())
        } else {
            background(.ultraThinMaterial, in: Circle())
        }
    }

    func heading(_ size: CGFloat = 36) -> some View {
        font(.system(size: size, weight: .medium, design: .serif)).foregroundStyle(Color.cream)
    }

    func caption() -> some View {
        font(.system(size: 11, weight: .semibold)).tracking(2.4).foregroundStyle(Color.brass)
    }
}

struct Emblem: View {
    var body: some View {
        HStack(spacing: 12) {
            line
            Rectangle().fill(Color.brass).frame(width: 6, height: 6).rotationEffect(.degrees(45))
            line.rotationEffect(.degrees(180))
        }.frame(width: 132).accessibilityHidden(true)
    }

    var line: some View {
        LinearGradient(colors: [.clear, .brass], startPoint: .leading, endPoint: .trailing).frame(height: 1)
    }
}

struct Medallion: View {
    var body: some View {
        ZStack {
            Canvas { context, size in
                let radius = min(size.width, size.height) * 0.474
                context.translateBy(x: size.width / 2, y: size.height / 2)
                func circle(_ r: Double) -> Path {
                    Path(ellipseIn: CGRect(x: -r, y: -r, width: r*2, height: r*2))
                }
                for r in [radius, radius - 4, radius * 0.82] {
                    context.stroke(circle(r), with: .color(.brass.opacity(r == radius ? 0.7 : 0.32)), lineWidth: 0.8)
                }
                for i in 0..<120 {
                    context.rotate(by: .degrees(3))
                    var path = Path()
                    path.move(to: CGPoint(x: 0, y: radius - 9))
                    path.addLine(to: CGPoint(x: 0, y: radius - (i % 5 == 0 ? 17 : 11)))
                    context.stroke(path, with: .color(.brass.opacity(0.65)), lineWidth: 1)
                    if i % 30 == 29 {
                        var star = Path()
                        for j in 0..<8 {
                            let angle = Double(j) * .pi / 4
                            let length = j % 2 == 0 ? 9.0 : 3.0
                            let point = CGPoint(x: cos(angle)*length, y: radius*0.82 + sin(angle)*length)
                            if j == 0 { star.move(to: point) } else { star.addLine(to: point) }
                        }
                        context.fill(star, with: .color(.brass))
                    }
                }
            }
            HeroDice().shadow(color: .black.opacity(0.42), radius: 12, x: 3, y: 16)
        }.aspectRatio(1, contentMode: .fit).accessibilityHidden(true)
    }
}

struct HeroDice: UIViewRepresentable {
    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        let scene = SCNScene()
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.usesOrthographicProjection = true
        camera.camera?.orthographicScale = 2.15
        camera.position = SCNVector3(0, 6, 8)
        camera.look(at: SCNVector3Zero)
        scene.rootNode.addChildNode(camera)
        let mesh = Ivory.geometry()
        for i in 0..<2 {
            let die = SCNNode(geometry: mesh)
            die.simdOrientation = Ivory.orientation(for: i == 0 ? 5 : 1, heading: i == 0 ? 0.55 : -0.39)
            die.simdOrientation = simd_quatf(angle: i == 0 ? -0.22 : 0.23, axis: SIMD3(0,0,1)) * die.simdOrientation
            die.simdPosition = i == 0 ? SIMD3(-0.60, 0.18, -0.26) : SIMD3(0.62, -0.15, 0.25)
            scene.rootNode.addChildNode(die)
        }
        func light(_ kind: SCNLight.LightType, _ intensity: CGFloat, _ position: SCNVector3) {
            let node = SCNNode()
            node.light = SCNLight()
            node.light?.type = kind
            node.light?.intensity = intensity
            node.position = position
            node.look(at: SCNVector3Zero)
            scene.rootNode.addChildNode(node)
        }
        light(.ambient, 350, SCNVector3(0, 2, 1))
        light(.directional, 780, SCNVector3(-4, 8, 4))
        light(.directional, 440, SCNVector3(4, 5, -6))
        view.backgroundColor = .clear
        view.antialiasingMode = .multisampling4X
        view.scene = scene
        view.pointOfView = camera
        return view
    }
    func updateUIView(_ uiView: SCNView, context: Context) {}
}
