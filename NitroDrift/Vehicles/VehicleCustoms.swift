import SceneKit
import UIKit

extension GarageLook.Rims {
    var color: UIColor? {
        switch self {
        case .stock: return nil
        case .black: return UIColor(white: 0.08, alpha: 1)
        case .pearl: return UIColor(white: 0.96, alpha: 1)
        case .gold: return UIColor(red: 1, green: 0.74, blue: 0.22, alpha: 1)
        case .copper: return UIColor(red: 0.9, green: 0.39, blue: 0.21, alpha: 1)
        case .blue: return UIColor(red: 0.15, green: 0.47, blue: 1, alpha: 1)
        }
    }
}

extension GarageLook.Neon {
    var color: UIColor? {
        switch self {
        case .off: return nil
        case .cyan: return UIColor(red: 0, green: 0.88, blue: 1, alpha: 1)
        case .violet: return UIColor(red: 0.58, green: 0.21, blue: 1, alpha: 1)
        case .pink: return UIColor(red: 1, green: 0.04, blue: 0.43, alpha: 1)
        case .amber: return UIColor(red: 1, green: 0.45, blue: 0.03, alpha: 1)
        case .lime: return UIColor(red: 0.5, green: 1, blue: 0.15, alpha: 1)
        }
    }
}

extension GarageLook.Accent {
    var color: UIColor {
        switch self {
        case .pearl: return UIColor(red: 0.94, green: 0.97, blue: 1, alpha: 1)
        case .carbon: return UIColor(white: 0.065, alpha: 1)
        case .cyan: return UIColor(red: 0, green: 0.89, blue: 1, alpha: 1)
        case .lime: return UIColor(red: 0.69, green: 1, blue: 0.06, alpha: 1)
        case .amber: return UIColor(red: 1, green: 0.57, blue: 0.05, alpha: 1)
        case .pink: return UIColor(red: 1, green: 0.04, blue: 0.45, alpha: 1)
        }
    }
}

/// A player-only attachment. Do not change shared traffic materials or reload
/// a USDZ when changing a colour. Only a revision check runs on ordinary frames.
final class VehicleCustoms {
    private var revision = -1
    private var current: GarageLook?
    private var wheels: [(material: SCNMaterial, original: Any?)] = []
    private var pool: SCNNode?
    private var wing: SCNNode?
    private var plate: SCNNode?

    func bind(to body: SCNNode) {
        revision = -1
        current = nil
        pool?.removeFromParentNode()
        pool = nil
        wing = nil
        plate?.removeFromParentNode()
        plate = nil
        wheels.removeAll(keepingCapacity: true)
        body.enumerateChildNodes { node, _ in
            guard let geometry = node.geometry else { return }
            for material in geometry.materials where material.name == "player-rim" {
                self.wheels.append((material, material.diffuse.contents))
            }
        }
    }

    func sync(_ style: CarStyle, chassis: SCNNode, body: SCNNode, paint: SCNMaterial, fallback: Bool) {
        let garage = GarageStyle.shared
        guard revision != garage.revision else { return }
        revision = garage.revision
        let look = garage.look(for: style)
        if current?.plate != look.plate {
            let panel = plate ?? Self.rearPlate(style: style, fallback: fallback)
            let image = VehicleFinish.plateImage(look.plate)
            panel.geometry?.firstMaterial?.diffuse.contents = image
            panel.geometry?.firstMaterial?.emission.contents = image
            if plate == nil { body.addChildNode(panel) }
            plate = panel
        }
        if current?.wrap != look.wrap || current?.accent != look.accent {
            VehicleFinish.applyWrap(paint, look: look)
        }
        if current?.finish != look.finish {
            let softness: Float = look.finish == .gloss ? 0 : look.finish == .satin ? 0.53 : 1
            paint.setValue(softness, forKey: "ndSoftness")
        }
        if current?.rims != look.rims {
            for wheel in wheels {
                if let color = look.rims.color {
                    wheel.material.diffuse.contents = color
                    wheel.material.emission.contents = color
                    wheel.material.emission.intensity = 0.17
                } else {
                    wheel.material.diffuse.contents = wheel.original
                    wheel.material.emission.contents = UIColor.black
                }
            }
        }
        if current?.neon != look.neon {
            if let color = look.neon.color {
                let light = pool ?? Self.glow()
                light.geometry?.firstMaterial?.multiply.contents = color
                if pool == nil { chassis.addChildNode(light) }
                pool = light
            } else {
                pool?.removeFromParentNode()
                pool = nil
            }
        }
        if current?.wing != look.wing || current?.rims != look.rims {
            wing?.removeFromParentNode()
            wing = nil
            if look.wing != .stock {
                let part = Self.spoiler(look, style: style, fallback: fallback)
                body.addChildNode(part)
                wing = part
            }
        }
        current = look
    }

    // Match the recessed tabs in each normalized USDZ, allowing 3–5 mm
    // for the reflective face. The procedural body has a taller bumper.
    private static func rearPlate(style: CarStyle, fallback: Bool) -> SCNNode {
        let mount: (width: CGFloat, height: CGFloat, y: Float, z: Float)
        if fallback {
            mount = (0.466, 0.104, 0.692, 2.366)
        } else {
            switch style {
            case .street: mount = (0.398, 0.088, 0.561, 2.155)
            case .sport:  mount = (0.435, 0.095, 0.536, 2.119)
            case .hyper:  mount = (0.354, 0.081, 0.711, 2.176)
            }
        }
        let panel = SCNPlane(width: mount.width, height: mount.height)
        panel.cornerRadius = 0.008
        panel.firstMaterial = VehicleFinish.rearPlate()
        let node = SCNNode(geometry: panel)
        node.name = "player-plate"
        node.position = SCNVector3(0, mount.y, mount.z)
        node.categoryBitMask = FilmShutter.playerMask
        node.castsShadow = false
        return node
    }

    /// A soft luminous skirt projected onto asphalt. A single additive quad
    /// follows yaw without body roll, and never appears in the planar mirror.
    private static let poolMask: UIImage = {
        let width = 160, height = 240
        var pixels = [UInt8]()
        // SceneKit may request sRGB when uploading a UIImage. Single-channel
        // sRGB textures aren't available on all Metal devices.
        pixels.reserveCapacity(width * height * 4)
        for row in 0..<height {
            for column in 0..<width {
                let dx = abs((Double(column) + 0.5) / 40 - 2) - 0.56
                let dz = abs((Double(row) + 0.5) / 40 - 3) - 1.71
                let edge = hypot(max(0, dx), max(0, dz)) + min(max(dx, dz), 0) - 0.31
                let glow = 0.68 * exp(-edge * edge * 17) + 0.32 * exp(-edge * edge * 4.5)
                let shade = UInt8(min(255, 255 * pow(glow, 0.55)))
                pixels.append(shade)
                pixels.append(shade)
                pixels.append(shade)
                pixels.append(255)
            }
        }
        let data = CGDataProvider(data: Data(pixels) as CFData)!
        let mask = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                           bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                           bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                           provider: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
        return UIImage(cgImage: mask)
    }()

    private static func glow() -> SCNNode {
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = poolMask
        material.diffuse.intensity = 1.36
        material.blendMode = .add
        material.writesToDepthBuffer = false
        let plane = SCNPlane(width: 4, height: 6)
        plane.firstMaterial = material
        let node = SCNNode(geometry: plane)
        node.name = "player-underglow"
        node.castsShadow = false
        node.categoryBitMask = PlanarRoadReflection.mainViewOnly
        node.renderingOrder = 20
        node.eulerAngles.x = -.pi / 2
        node.position.y = 0.104
        return node
    }

    /// Twin supports meet the existing factory foil on all three cars.
    /// Flatten the static components once, preserving the two material slots.
    private static func spoiler(_ look: GarageLook, style: CarStyle, fallback: Bool) -> SCNNode {
        let base: Float = fallback ? 1.55 : style == .street ? 1.00 : style == .sport ? 1.02 : 1.09
        let race = look.wing == .race
        let top = base + (race ? 0.30 : 0.17)
        let z: Float = fallback ? 1.86 : 1.93
        let half: Float = race ? 0.99 : 0.88
        let root = SCNNode()
        let foil = VehicleFinish.material(.carbon)
        let edge = VehicleFinish.material(.steel, tint: look.rims.color)
        if let color = look.rims.color {
            edge.emission.contents = color
            edge.emission.intensity = 0.15
        }
        func bar(_ width: Float, _ height: Float, _ depth: Float, _ x: Float, _ y: Float,
                 _ length: Float, _ material: SCNMaterial, _ angle: Float = 0) {
            let box = SCNBox(width: CGFloat(width), height: CGFloat(height), length: CGFloat(depth),
                             chamferRadius: 0.007)
            box.chamferSegmentCount = 1
            box.firstMaterial = material
            let node = SCNNode(geometry: box)
            node.position = SCNVector3(x, y, z + length)
            node.eulerAngles.x = angle
            root.addChildNode(node)
        }
        for side: Float in [-1, 1] {
            bar(0.045, top - base + 0.064, 0.11, side * 0.53, (top + base) / 2, 0.03, foil, 0.29)
            if race {
                bar(0.032, 0.18, 0.36, side * half, top, 0.09, foil, -0.14)
                bar(0.037, 0.027, 0.33, side * half, top + 0.055, 0.09, edge, -0.14)
            }
        }
        bar(half * 2, 0.052, 0.25, 0, top, 0.09, foil, -0.14)
        bar(half * 2, 0.027, 0.033, 0, top + 0.017, 0.219, edge, -0.14)
        let assembly = root.flattenedClone()
        assembly.name = "player-rear-wing"
        assembly.categoryBitMask = FilmShutter.playerMask
        assembly.enumerateChildNodes { node, _ in node.categoryBitMask = FilmShutter.playerMask }
        return assembly
    }
}
