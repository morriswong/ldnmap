import SceneKit
import SwiftUI

/// The driver's car, or a question mark until its number plate has found it: a photo, or a toy car when there isn't one.
struct CarPicture: View {
    let record: PlateRecord?
    var shape: String?
    var keepsTurning = true

    var body: some View {
        if let photo = record.flatMap({ CarPhoto.of($0, body: shape) })?.image {
            Image(uiImage: photo).resizable().scaledToFit().padding(keepsTurning ? 20 : 3).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let record {
            ToyCar(record: record, keepsTurning: keepsTurning)
        } else {
            GeometryReader { space in
                Image(systemName: "questionmark").font(.system(size: space.size.height * 0.45, weight: .semibold)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

/// The driver's car as a little die-cast toy on a turntable: its kind of body, its colour, its number plate.
private struct ToyCar: UIViewRepresentable {
    let record: PlateRecord
    /// Keeps turning; otherwise it turns round once and stops.
    let keepsTurning: Bool
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.backgroundColor = .clear
        view.antialiasingMode = .multisampling4X
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        view.scene = ToyCarScene.make(view: keepsTurning ? 19 : 25)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        guard let table = view.scene?.rootNode.childNode(withName: "table", recursively: false) else { return }
        let look = Look(body: CarBody(record), colour: record.colour, plate: Plate.spaced(record.registration))
        if context.coordinator.look != look {
            table.childNodes.forEach { $0.removeFromParentNode() }
            table.addChildNode(ToyCarScene.car(look.body, paint: CarPaint.colour(look.colour), plate: look.plate))
            context.coordinator.look = look
        }
        guard context.coordinator.moves != !reducesMotion else { return }
        context.coordinator.moves = !reducesMotion
        table.removeAllActions()
        guard !reducesMotion else { return }
        let turn = SCNAction.rotateBy(x: 0, y: 2 * .pi, z: 0, duration: keepsTurning ? 12 : 3)
        turn.timingMode = keepsTurning ? .linear : .easeInEaseOut
        table.runAction(keepsTurning ? .repeatForever(turn) : turn)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    struct Look: Equatable { let body: CarBody, colour: String?, plate: String }
    final class Coordinator { var look: Look?; var moves: Bool? }
}

/// The body shapes there are, worked out from the model's name. Side-on measurements are in metres, from the middle of
/// the car, with the front to the right.
enum CarBody: CaseIterable {
    case small, hatchback, saloon, estate, suv, sports, van

    init(_ record: PlateRecord) {
        let name = " " + [record.make, record.model].compactMap { $0 }.joined(separator: " ").uppercased().replacing("-", with: " ") + " "
        if let named = Self.names.first(where: { $0.1.contains { name.contains(" \($0) ") } })?.0 { self = named }
        else if name.contains(/BMW [3-7]\d\d|MERCEDES BENZ [CES] ?\d/) { self = .saloon }     // "320D", "C 220"
        else { self = .hatchback }
    }

    /// The first match wins, so an estate or a van is spotted before the family of cars it belongs to.
    private static let names: [(CarBody, [String])] = [
        (.estate, ["ESTATE", "TOURING", "AVANT", "TOURER", "SW", "ALLTRACK", "V40", "V50", "V60", "V70", "V90", "SPORTBRAKE", "OCTAVIA"]),
        (.van, ["VAN", "TRANSIT", "VIVARO", "TRAFIC", "SPRINTER", "VITO", "CADDY", "TRANSPORTER", "BERLINGO", "PARTNER", "KANGOO", "COMBO", "DISPATCH", "EXPERT", "MASTER", "DUCATO", "V CLASS", "CARAVELLE", "SHARAN", "GALAXY", "ALHAMBRA", "TX", "TX4", "PROACE"]),
        (.suv, ["QASHQAI", "JUKE", "X TRAIL", "SPORTAGE", "NIRO", "SORENTO", "STONIC", "EV9", "TUCSON", "SANTA", "KONA", "KUGA", "PUMA", "ECOSPORT", "TIGUAN", "TOUAREG", "T ROC", "T CROSS", "TAIGO", "ID.4", "Q2", "Q3", "Q4", "Q5", "Q7", "Q8", "X1", "X2", "X3", "X4", "X5", "X6", "X7", "IX", "IX1", "IX3", "GLA", "GLB", "GLC", "GLE", "GLS", "G CLASS", "EQA", "EQB", "EQC", "RAV4", "C HR", "HIGHLANDER", "LAND", "DEFENDER", "DISCOVERY", "FREELANDER", "EVOQUE", "VELAR", "F PACE", "E PACE", "I PACE", "XC40", "XC60", "XC90", "EX30", "CR V", "HR V", "CX 3", "CX 30", "CX 5", "CX 60", "MACAN", "CAYENNE", "MOKKA", "CROSSLAND", "GRANDLAND", "2008", "3008", "5008", "CAPTUR", "KADJAR", "DUSTER", "KAROQ", "KODIAQ", "KAMIQ", "ENYAQ", "ATECA", "ARONA", "TARRACO", "FORMENTOR", "COUNTRYMAN", "ZS", "HS", "OUTLANDER", "ASX", "VITARA", "MODEL Y", "MODEL X", "JEEP", "BENTAYGA", "URUS"]),
        (.sports, ["TT", "R8", "MX 5", "Z3", "Z4", "I8", "911", "BOXSTER", "CAYMAN", "718", "F TYPE", "MUSTANG", "SUPRA", "GT86", "GR86", "370Z", "350Z", "GT R", "SLK", "SLC", "SL", "AMG GT", "COUPE", "CONVERTIBLE", "ROADSTER", "FERRARI", "LAMBORGHINI", "MCLAREN", "ASTON", "LOTUS", "SCIROCCO"]),
        (.saloon, ["MODEL 3", "MODEL S", "SALOON", "3 SERIES", "4 SERIES", "5 SERIES", "7 SERIES", "I4", "I5", "C CLASS", "E CLASS", "S CLASS", "CLA", "CLS", "A4", "A5", "A6", "A7", "A8", "PASSAT", "ARTEON", "MONDEO", "INSIGNIA", "SUPERB", "XE", "XF", "XJ", "S60", "S90", "TAYCAN", "PANAMERA", "GHOST", "PHANTOM", "SEAL"]),
        (.small, ["500", "FIAT", "SMART", "AYGO", "C1", "107", "108", "UP", "I10", "PICANTO", "KA", "KA+", "TWINGO", "CITIGO", "MII", "ADAM", "VIVA", "IQ", "MINI", "ALTO", "PANDA", "HONDA E"])
    ]

    struct Side {
        let length, height, waist, bonnet, sill, wheel: Double
        let screen, roofFront, roofBack, back: Double      // where the glass starts, where the roof does, and the same behind
    }
    var side: Side {
        switch self {
        case .small: Side(length: 3.5, height: 1.52, waist: 0.95, bonnet: 0.87, sill: 0.24, wheel: 0.35, screen: 1.0, roofFront: 0.3, roofBack: -1.25, back: -1.62)
        case .hatchback: Side(length: 4.05, height: 1.48, waist: 0.93, bonnet: 0.85, sill: 0.23, wheel: 0.37, screen: 1.14, roofFront: 0.2, roofBack: -1.35, back: -1.85)
        case .saloon: Side(length: 4.65, height: 1.42, waist: 0.92, bonnet: 0.83, sill: 0.22, wheel: 0.36, screen: 1.2, roofFront: 0.22, roofBack: -0.95, back: -1.6)
        case .estate: Side(length: 4.65, height: 1.47, waist: 0.92, bonnet: 0.83, sill: 0.22, wheel: 0.36, screen: 1.2, roofFront: 0.22, roofBack: -1.8, back: -2.15)
        case .suv: Side(length: 4.35, height: 1.72, waist: 1.08, bonnet: 1.02, sill: 0.32, wheel: 0.43, screen: 1.12, roofFront: 0.3, roofBack: -1.55, back: -1.98)
        case .sports: Side(length: 4.25, height: 1.27, waist: 0.84, bonnet: 0.77, sill: 0.18, wheel: 0.33, screen: 0.98, roofFront: 0.02, roofBack: -0.6, back: -1.65)
        case .van: Side(length: 4.7, height: 1.95, waist: 1.12, bonnet: 1.04, sill: 0.27, wheel: 0.38, screen: 1.78, roofFront: 1.0, roofBack: -2.05, back: -2.22)
        }
    }
}

/// The colours DVSA and DVLA use. CanPark's yellow for any other.
enum CarPaint {
    static func colour(_ name: String?) -> UIColor {
        switch name?.lowercased() {
        case "black": UIColor(white: 0.05, alpha: 1)
        case "white": UIColor(white: 0.86, alpha: 1)
        case "silver": UIColor(white: 0.68, alpha: 1)
        case "grey": UIColor(white: 0.32, alpha: 1)
        case "blue": UIColor(red: 0.05, green: 0.25, blue: 0.75, alpha: 1)
        case "red": UIColor(red: 0.78, green: 0.05, blue: 0.06, alpha: 1)
        case "maroon": UIColor(red: 0.35, green: 0.03, blue: 0.09, alpha: 1)
        case "green": UIColor(red: 0.03, green: 0.36, blue: 0.17, alpha: 1)
        case "turquoise": UIColor(red: 0.04, green: 0.55, blue: 0.58, alpha: 1)
        case "orange": UIColor(red: 0.95, green: 0.36, blue: 0.03, alpha: 1)
        case "brown", "bronze": UIColor(red: 0.3, green: 0.16, blue: 0.08, alpha: 1)
        case "beige", "cream": UIColor(red: 0.85, green: 0.77, blue: 0.58, alpha: 1)
        case "gold": UIColor(red: 0.72, green: 0.53, blue: 0.18, alpha: 1)
        case "purple": UIColor(red: 0.3, green: 0.12, blue: 0.52, alpha: 1)
        case "pink": UIColor(red: 0.93, green: 0.38, blue: 0.56, alpha: 1)
        default: .brandYellow
        }
    }
}

/// Builds the toy out of a few simple shapes, so there are no model files to ship.
@MainActor private enum ToyCarScene {
    static let width = 1.8

    static func make(view: Double) -> SCNScene {
        let scene = SCNScene()
        scene.lightingEnvironment.contents = studio
        scene.lightingEnvironment.intensity = 1.0

        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera!.fieldOfView = view
        camera.camera!.projectionDirection = .vertical
        camera.position = SCNVector3(0, 3.4, 9.6)
        camera.look(at: SCNVector3(0, 0.62, 0))
        scene.rootNode.addChildNode(camera)

        let lamp = SCNNode()
        lamp.light = SCNLight()
        lamp.light!.type = .directional
        lamp.light!.intensity = 450
        lamp.eulerAngles = SCNVector3(-1.0, 0.5, 0)
        scene.rootNode.addChildNode(lamp)

        let table = SCNNode()
        table.name = "table"
        table.eulerAngles.y = -0.65      // rests three-quarters on, front first
        scene.rootNode.addChildNode(table)
        return scene
    }

    static func car(_ body: CarBody, paint: UIColor, plate: String) -> SCNNode {
        let s = body.side, half = s.length / 2, car = SCNNode()
        let painted = material(paint, roughness: 0.22, shines: true), glass = material(UIColor(red: 0.03, green: 0.05, blue: 0.08, alpha: 1), roughness: 0.08)
        let trim = material(UIColor(white: 0.03, alpha: 1), roughness: 0.6), chrome = material(UIColor(white: 0.8, alpha: 1), roughness: 0.2, metal: 1)
        let axles = [half - 0.78, -half + 0.74]

        func add(_ geometry: SCNGeometry, _ material: SCNMaterial, _ x: Double, _ y: Double, _ z: Double = 0, tilt: Double = 0) {
            geometry.materials = [material]
            let node = SCNNode(geometry: geometry)
            node.position = SCNVector3(x, y, z)
            node.eulerAngles.z = Float(tilt)
            car.addChildNode(node)
        }
        func box(_ l: Double, _ h: Double, _ w: Double, _ r: Double = 0.02) -> SCNBox { SCNBox(width: l, height: h, length: w, chamferRadius: r) }

        // Lower body, with the wheel arches cut out.
        var lower = rounded([(-half, s.sill + 0.12), (-half + 0.04, s.waist - 0.03), (s.screen - 0.1, s.waist), (half - 0.3, s.bonnet), (half - 0.04, s.bonnet - 0.13), (half, s.sill), (-half + 0.08, s.sill)], 0.16)
        for x in axles { lower = lower.subtracting(CGPath(ellipseIn: CGRect(x: x - s.wheel * 1.16, y: s.wheel - s.wheel * 1.16, width: s.wheel * 2.32, height: s.wheel * 2.32), transform: nil)) }
        add(slab(lower, width, 0.16), painted, 0, 0)

        // Cabin, narrower than the body, with glass set into it.
        let cabinWidth = width * 0.86, top = s.height, foot = s.waist - 0.1
        add(slab(rounded([(s.back, foot), (s.roofBack, top), (s.roofFront, top), (s.screen, foot)], 0.16), cabinWidth, 0.13), painted, 0, 0)
        let sill = s.waist + 0.04, head = top - 0.12
        func along(_ a: Double, _ b: Double, _ y: Double) -> Double { a + (b - a) * (y - foot) / (top - foot) }
        let window = rounded([(along(s.back, s.roofBack, sill) + 0.17, sill), (along(s.back, s.roofBack, head) + 0.13, head), (along(s.screen, s.roofFront, head) - 0.12, head), (along(s.screen, s.roofFront, sill) - 0.2, sill)], 0.06)
        add(slab(window, cabinWidth + 0.012, 0), glass, 0, 0)
        for (a, b, out) in [(s.screen, s.roofFront, 1.0), (s.back, s.roofBack, -1.0)] {
            let rise = top - foot, run = b - a, slope = (rise * rise + run * run).squareRoot()
            add(box(0.03, slope * 0.68, cabinWidth * 0.8, 0.015), glass, (a + b) / 2 + out * rise / slope * 0.004 + run * 0.03, foot + rise * 0.53, tilt: atan2(rise, run) - .pi / 2)
        }
        let pillar = (along(s.back, s.roofBack, sill) + along(s.screen, s.roofFront, sill)) / 2 - 0.05
        add(box(0.09, head - sill + 0.04, cabinWidth + 0.03, 0.01), painted, pillar, (head + sill) / 2)

        // Trim, doors and mirrors.
        add(box(axles[0] - axles[1] - s.wheel * 2.5, 0.09, width + 0.02, 0.03), trim, (axles[0] + axles[1]) / 2, s.sill + 0.05)
        add(box(0.018, s.waist - s.sill - 0.22, width + 0.006, 0), trim, pillar, (s.waist + s.sill) / 2)
        for z in [-1.0, 1] {
            add(box(0.14, 0.03, 0.03, 0.01), chrome, pillar - 0.16, s.waist - 0.17, z * width / 2)
            add(box(0.14, 0.13, 0.22, 0.05), painted, s.screen - 0.22, s.waist + 0.09, z * (width / 2 + 0.02))
        }

        // Nose and tail.
        let nose = half - 0.02, lamps = s.bonnet - 0.25
        add(box(0.06, 0.12, width * 0.44, 0.03), trim, nose, lamps)
        add(box(0.08, 0.14, width * 0.86, 0.04), trim, nose - 0.01, s.sill + 0.1)
        add(box(0.08, 0.14, width * 0.86, 0.04), trim, -half + 0.05, s.sill + 0.15)
        let white = material(UIColor(white: 0.95, alpha: 1), roughness: 0.1, glow: UIColor(white: 0.55, alpha: 1)), red = material(UIColor(red: 0.8, green: 0.02, blue: 0.02, alpha: 1), roughness: 0.15, glow: UIColor(red: 0.35, green: 0, blue: 0, alpha: 1))
        for z in [-1.0, 1] {
            add(box(0.16, 0.15, 0.36, 0.06), white, nose - 0.05, lamps + 0.01, z * width * 0.36)
            add(box(0.1, 0.17, 0.3, 0.04), red, -half + 0.05, s.waist - 0.2, z * width * 0.37)
        }
        for (x, colour, turn) in [(nose + 0.045, UIColor.white, Double.pi / 2), (-half - 0.012, UIColor(red: 1, green: 0.8, blue: 0, alpha: 1), -Double.pi / 2)] {
            let sign = SCNNode(geometry: SCNPlane(width: 0.66, height: 0.16))
            let face = SCNMaterial()
            face.lightingModel = .constant
            face.diffuse.contents = plateImage(plate, colour)
            sign.geometry!.materials = [face]
            sign.position = SCNVector3(x, s.sill + (x > 0 ? 0.13 : 0.32), 0)
            sign.eulerAngles.y = Float(turn)
            car.addChildNode(sign)
        }

        // Chunky toy wheels.
        for x in axles {
            for z in [-1.0, 1] {
                for (r, w, out, m) in [(s.wheel, 0.24, 0.0, trim), (s.wheel * 0.66, 0.25, 0.004, chrome), (s.wheel * 0.5, 0.26, 0.004, trim), (s.wheel * 0.2, 0.27, 0.006, chrome)] {
                    let node = SCNNode(geometry: SCNCylinder(radius: r, height: w))
                    node.geometry!.materials = [m]
                    node.position = SCNVector3(x, s.wheel, z * (width / 2 - 0.11 + out))
                    node.eulerAngles.x = .pi / 2
                    car.addChildNode(node)
                }
                for i in 0..<5 {
                    let spoke = SCNNode(geometry: SCNBox(width: s.wheel * 0.16, height: s.wheel * 1.2, length: 0.262, chamferRadius: 0.01))
                    spoke.geometry!.materials = [chrome]
                    spoke.position = SCNVector3(x, s.wheel, z * (width / 2 - 0.105))
                    spoke.eulerAngles.z = Float(Double(i) * .pi / 5)
                    car.addChildNode(spoke)
                }
            }
        }

        let ground = SCNPlane(width: s.length * 1.3, height: width * 1.7), shade = SCNMaterial()
        shade.lightingModel = .constant
        shade.diffuse.contents = shadow
        shade.writesToDepthBuffer = false
        ground.materials = [shade]
        let floor = SCNNode(geometry: ground)
        floor.eulerAngles.x = -.pi / 2
        floor.position.y = 0.005
        car.addChildNode(floor)
        return car
    }

    // MARK: Shapes

    private static func rounded(_ corners: [(Double, Double)], _ radius: Double) -> CGPath {
        let p = corners.map { CGPoint(x: $0.0, y: $0.1) }, path = CGMutablePath()
        path.move(to: CGPoint(x: (p[0].x + p[p.count - 1].x) / 2, y: (p[0].y + p[p.count - 1].y) / 2))
        for i in p.indices { path.addArc(tangent1End: p[i], tangent2End: p[(i + 1) % p.count], radius: radius) }
        path.closeSubpath()
        return path
    }

    /// The side view given its width, with soft edges.
    private static func slab(_ side: CGPath, _ width: Double, _ soft: Double) -> SCNShape {
        let outline = UIBezierPath(cgPath: side)
        outline.flatness = 0.004
        let shape = SCNShape(path: outline, extrusionDepth: width)
        shape.chamferRadius = soft
        let curve = UIBezierPath()
        curve.move(to: CGPoint(x: 0, y: 1))
        curve.addQuadCurve(to: CGPoint(x: 1, y: 0), controlPoint: CGPoint(x: 1, y: 1))
        curve.flatness = 0.02
        shape.chamferProfile = curve
        return shape
    }

    private static func material(_ colour: UIColor, roughness: Double, metal: Double = 0, glow: UIColor? = nil, shines: Bool = false) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = colour
        m.roughness.contents = roughness
        m.metalness.contents = metal
        if let glow { m.emission.contents = glow }
        if shines { m.clearCoat.contents = 1.0; m.clearCoatRoughness.contents = 0.05 }
        return m
    }

    // MARK: Pictures

    /// A photo studio to reflect: a bright ceiling light over a soft grey room.
    private static let studio = UIGraphicsImageRenderer(size: CGSize(width: 256, height: 128)).image { c in
        let colours = [UIColor(white: 0.95, alpha: 1), UIColor(white: 0.75, alpha: 1), UIColor(white: 0.35, alpha: 1), UIColor(white: 0.5, alpha: 1)].map(\.cgColor)
        let sky = CGGradient(colorsSpace: nil, colors: colours as CFArray, locations: [0, 0.45, 0.52, 1])!
        c.cgContext.drawLinearGradient(sky, start: .zero, end: CGPoint(x: 0, y: 128), options: [])
        UIColor.white.setFill()
        for x in [20.0, 150] { c.fill(CGRect(x: x, y: 18, width: 70, height: 22)) }
    }

    private static let shadow = UIGraphicsImageRenderer(size: CGSize(width: 128, height: 128)).image { c in
        let fade = CGGradient(colorsSpace: nil, colors: [UIColor(white: 0, alpha: 0.6).cgColor, UIColor(white: 0, alpha: 0.45).cgColor, UIColor(white: 0, alpha: 0).cgColor] as CFArray, locations: [0, 0.55, 1])!
        c.cgContext.drawRadialGradient(fade, startCenter: CGPoint(x: 64, y: 64), startRadius: 0, endCenter: CGPoint(x: 64, y: 64), endRadius: 64, options: [])
    }

    private static func plateImage(_ plate: String, _ colour: UIColor) -> UIImage {
        let size = CGSize(width: 330, height: 80)
        return UIGraphicsImageRenderer(size: size).image { c in
            colour.setFill()
            c.fill(CGRect(origin: .zero, size: size))
            let text = NSAttributedString(string: plate, attributes: [.font: UIFont.systemFont(ofSize: 58, weight: .heavy), .foregroundColor: UIColor.black])
            let t = text.size()
            text.draw(at: CGPoint(x: (size.width - t.width) / 2, y: (size.height - t.height) / 2))
        }
    }
}
