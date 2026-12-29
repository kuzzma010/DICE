import SceneKit
import simd

/// Right-handed local axes. Opposite faces add to seven.
enum Ivory {
    typealias V = SIMD3<Float>
    static let up = V(0, 1, 0)
    static let faces: [V] = [up, V(0, 0, 1), V(1, 0, 0), V(-1, 0, 0), V(0, 0, -1), -up]

    static func orientation(for face: Int, heading: Float) -> simd_quatf {
        let axis = faces[face - 1]
        let tilt = axis == -up ? simd_quatf(angle: .pi, axis: V(1, 0, 0)) : simd_quatf(from: axis, to: up)
        return simd_quatf(angle: heading, axis: up) * tilt
    }

    /// Returns the face with the most vertical outward normal in world space.
    static func reading(_ rotation: simd_quatf) -> Int {
        let heights = faces.map { rotation.act($0).y }
        return (heights.indices.max { heights[$0] < heights[$1] } ?? 0) + 1
    }

    private static let spots = [
        [4], [0, 8], [0, 4, 8], [0, 2, 6, 8], [0, 2, 4, 6, 8], [0, 2, 3, 5, 6, 8]
    ]

    /// Each face consists of nine square cells, joined to a fillet around
    /// the outside. A marked cell has an open mouth and a concave bowl.
    static func geometry() -> SCNGeometry {
        var vertices = [SCNVector3]()
        var normals = [SCNVector3]()
        var triangles = [[Int32](), [Int32]()]
        func vertex(_ point: V, _ normal: V) -> Int32 {
            vertices.append(SCNVector3(point))
            normals.append(SCNVector3(normal))
            return Int32(vertices.count - 1)
        }
        func quad(_ a: Int32, _ b: Int32, _ c: Int32, _ d: Int32, ink: Bool = false) {
            triangles[ink ? 1 : 0] += [a, b, c, a, c, d]
        }

        let half: Float = 0.375
        let margin = (0...7).map { half + Float($0) * 0.125 / 7 }
        let grid = margin.reversed().map { -$0 } + [-0.125, 0.125] + margin
        for (side, n) in faces.enumerated() {
            let u = n.x == 0 ? V(1, 0, 0) : V(0, 0, 1)
            let v = simd_cross(n, u)
            var outer = [[Int32]]()
            for y in grid {
                outer.append(grid.map { x in
                    let p = n * 0.5 + u * x + v * y
                    let core = simd_clamp(p, V(repeating: -half), V(repeating: half))
                    let normal = simd_normalize(p - core)
                    return vertex(core + 0.125 * normal, normal)
                })
            }
            for y in 0..<(grid.count - 1) {
                for x in 0..<(grid.count - 1) {
                    let cell = (y - 7) * 3 + x - 7
                    guard (7...9).contains(x), (7...9).contains(y), spots[side].contains(cell) else {
                        quad(outer[y][x], outer[y][x+1], outer[y+1][x+1], outer[y+1][x])
                        continue
                    }
                    let center = n * 0.5 + u * (grid[x] + 0.125) + v * (grid[y] + 0.125)
                    // Radius, depth into the solid and slope of the recess.
                    let profile: [(Float, Float, Float)] = [
                        (0.095, 0, 0), (0.088, 0.002, 0.5), (0.084, 0.007, 1.2),
                        (0.074, 0.017, 0.8), (0.051, 0.030, 0.38), (0.025, 0.037, 0.18)
                    ]
                    let bottom = vertex(center - 0.039 * n, n)
                    var previous = [Int32]()
                    let segments = 32
                    for ring in -1..<profile.count {
                        var current = [Int32]()
                        for step in 0..<segments {
                            let angle = Float(step) * (2 * Float.pi / Float(segments))
                            let radial = u * cos(angle) + v * sin(angle)
                            if ring < 0 {
                                let radius: Float = 0.125 / max(abs(cos(angle)), abs(sin(angle)))
                                current.append(vertex(center + radial * radius, n))
                            } else {
                                let (radius, depth, slope) = profile[ring]
                                let point = center + radial * radius - n * depth
                                current.append(vertex(point, simd_normalize(n - radial * slope)))
                            }
                        }
                        for a in 0..<segments where !previous.isEmpty {
                            let b = (a + 1) % segments
                            quad(previous[a], previous[b], current[b], current[a], ink: ring >= 2)
                        }
                        previous = current
                    }
                    for a in 0..<segments {
                        triangles[1] += [previous[a], previous[(a+1) % segments], bottom]
                    }
                }
            }
        }
        let elements = triangles.map { SCNGeometryElement(indices: $0, primitiveType: .triangles) }
        let die = SCNGeometry(sources: [.init(vertices: vertices), .init(normals: normals)], elements: elements)
        func surface(_ color: UIColor, sheen: CGFloat, shine: CGFloat) -> SCNMaterial {
            let material = SCNMaterial()
            material.lightingModel = .blinn
            material.diffuse.contents = color
            material.locksAmbientWithDiffuse = true
            material.specular.contents = UIColor(white: sheen, alpha: 1)
            material.shininess = shine
            return material
        }
        die.materials = [
            surface(UIColor(red: 0.99, green: 0.945, blue: 0.855, alpha: 1), sheen: 0.55, shine: 0.37),
            surface(UIColor(red: 0.072, green: 0.065, blue: 0.053, alpha: 1), sheen: 0.15, shine: 0.39)
        ]
        return die
    }
}
