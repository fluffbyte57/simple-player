import SceneKit

// A head wearing orange AirPods Max, built from simple shapes. The same model as in the Windows version.
enum HeadModel {
    // x is right, y is up, z is towards the back of the head
    static func build() -> SCNNode {
        let g = SCNNode()
        let skin = paint(0x8D95A3, 0.15), shell = paint(0xF47B45, 0.55), cushion = paint(0xC95A2E, 0.05), steel = paint(0xFFA273, 0.9), mesh = paint(0xE87443, 0.1), crown = paint(0xFFC2A0, 1)
        func add(_ s: SCNGeometry, _ m: SCNMaterial) { s.materials = [m]; g.addChildNode(SCNNode(geometry: s)) }

        add(blob(0, 0, 0, 0.118, 0.158, 0.138, 1, 1), skin)
        add(blob(0, -0.02, -0.142, 0.018, 0.03, 0.026, 1, 1), skin)                     // nose
        add(tube([p(0, -0.10, 0.02), p(0, -0.20, 0.025), p(0, -0.235, 0.03)], 0.056, 0.056, 20), skin)
        for side in [-1.0, 1.0] {
            add(blob(side * 0.122, -0.005, 0, 0.022, 0.082, 0.066, 0.55, 0.75), cushion)
            add(blob(side * 0.152, -0.005, 0, 0.026, 0.088, 0.071, 0.5, 0.72), shell)
            add(tube([p(side * 0.156, 0.06, 0), p(side * 0.158, 0.105, 0), p(side * 0.152, 0.14, 0)], 0.0065, 0.0065, 10), steel)
        }
        add(tube([p(0.156, 0.07, 0.036), p(0.157, 0.091, 0.041)], 0.0095, 0.0095, 14), crown)       // Digital Crown
        add(blob(0.157, 0.078, -0.034, 0.006, 0.006, 0.017, 0.6, 0.8), crown)                       // the button beside it

        var front: [SIMD3<Double>] = [], back: [SIMD3<Double>] = [], middle: [SIMD3<Double>] = []
        for i in 0...36 {
            let a = Double.pi * Double(i) / 36, open = pow(max(0, sin(a)), 0.6), x = cos(a) * 0.152, y = 0.14 + sin(a) * 0.082
            front.append(p(x, y, -0.036 * open)); back.append(p(x, y, 0.036 * open))
            if i > 3 && i < 33 { middle.append(p(x * 0.985, y - 0.006 * open, 0)) }
        }
        add(tube(front, 0.0075, 0.0075, 10), steel)
        add(tube(back, 0.0075, 0.0075, 10), steel)
        add(tube(middle, 0.004, 0.031, 12), mesh)
        return g
    }

    private static func p(_ x: Double, _ y: Double, _ z: Double) -> SIMD3<Double> { [x, y, z] }

    static func color(_ c: Int) -> PlatformColor { PlatformColor(red: CGFloat(c >> 16 & 255) / 255, green: CGFloat(c >> 8 & 255) / 255, blue: CGFloat(c & 255) / 255, alpha: 1) }

    private static func paint(_ c: Int, _ gloss: Double) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .blinn
        m.diffuse.contents = color(c)
        m.specular.contents = PlatformColor(white: gloss * 0.67, alpha: 1)
        m.shininess = 0.1 + gloss * 0.6
        m.isDoubleSided = true
        return m
    }

    // A sphere, or with smaller numbers for "round" and "face" a softened box, like the ear cups.
    private static func blob(_ cx: Double, _ cy: Double, _ cz: Double, _ rx: Double, _ ry: Double, _ rz: Double, _ round: Double, _ face: Double) -> SCNGeometry {
        let rows = 22, cols = 36
        var points: [SCNVector3] = [], normals: [SCNVector3] = []
        func pw(_ v: Double, _ e: Double) -> Double { v < 0 ? -pow(-v, e) : pow(v, e) }
        for i in 0...rows {
            for j in 0...cols {
                let u = Double.pi * Double(i) / Double(rows) - Double.pi / 2, v = 2 * Double.pi * Double(j) / Double(cols), c = pw(cos(u), round)
                points.append(SCNVector3(cx + rx * pw(sin(u), round), cy + ry * c * pw(sin(v), face), cz + rz * c * pw(cos(v), face)))
                let n = SIMD3(pw(sin(u), 2 - round) / rx, pw(cos(u), 2 - round) * pw(sin(v), 2 - face) / ry, pw(cos(u), 2 - round) * pw(cos(v), 2 - face) / rz)
                normals.append(unit(n))
            }
        }
        return stitch(points, normals, rows, cols)
    }

    // A pipe along a path; "thick" is its size across the bend, "wide" its size front to back.
    private static func tube(_ path: [SIMD3<Double>], _ thick: Double, _ wide: Double, _ around: Int) -> SCNGeometry {
        var points: [SCNVector3] = [], normals: [SCNVector3] = []
        for i in path.indices {
            let along = norm(path[min(i + 1, path.count - 1)] - path[max(i - 1, 0)]), across = norm(cross(along, [0, 0, 1])), deep = norm(cross(across, along))
            for j in 0...around {
                let a = 2 * Double.pi * Double(j) / Double(around)
                let q = path[i] + across * (cos(a) * thick) + deep * (sin(a) * wide)
                points.append(SCNVector3(q.x, q.y, q.z))
                normals.append(unit(across * (cos(a) / thick) + deep * (sin(a) / wide)))
            }
        }
        return stitch(points, normals, path.count - 1, around)
    }

    private static func cross(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> SIMD3<Double> { [a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x] }
    private static func norm(_ v: SIMD3<Double>) -> SIMD3<Double> { v / max(1e-12, (v * v).sum().squareRoot()) }
    private static func unit(_ v: SIMD3<Double>) -> SCNVector3 { let n = norm(v); return SCNVector3(n.x, n.y, n.z) }

    private static func stitch(_ points: [SCNVector3], _ normals: [SCNVector3], _ rows: Int, _ cols: Int) -> SCNGeometry {
        var t: [Int32] = []
        for i in 0..<rows { for j in 0..<cols { let a = Int32(i * (cols + 1) + j), b = a + Int32(cols) + 1; t += [a, b, a + 1, a + 1, b, b + 1] } }
        return SCNGeometry(sources: [SCNGeometrySource(vertices: points), SCNGeometrySource(normals: normals)], elements: [SCNGeometryElement(indices: t, primitiveType: .triangles)])
    }
}
