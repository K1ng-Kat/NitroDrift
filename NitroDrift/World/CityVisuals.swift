import UIKit
import SceneKit

enum CityVisuals {
    private static func packagedMap(_ role: String) -> UIImage? {
        for ext in ["jpg", "png"] {
            if let url = Bundle.main.url(forResource: "asphalt_" + role,
                                         withExtension: ext,
                                         subdirectory: "Assets.scnassets/Surfaces"),
               let image = UIImage(contentsOfFile: url.path) {
                return image
            }
        }
        return nil
    }

    static func roadRoughness() -> Any {
        if let texture = packagedMap("roughness") { return texture }
        return 0.77
    }

    static func urbanLightingProbe() -> UIImage? {
        guard let url = Bundle.main.url(forResource: "night_city",
                                        withExtension: "jpg",
                                        subdirectory: "Assets.scnassets/Environment") else { return nil }
        return UIImage(contentsOfFile: url.path)
    }

    static func roadMaterial(horizontal: Bool = false) -> SCNMaterial {
        let image = packagedMap("diffuse") ?? texture(size: 256) { context, size in
            UIColor(red: 0.10, green: 0.105, blue: 0.125, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            var seed: UInt32 = 0x9AE310
            func random() -> CGFloat {
                seed = 1664525 &* seed &+ 1013904223
                return CGFloat(seed % 10_000) / 10_000
            }
            for _ in 0..<13_000 {
                let brightness = 0.07 + random() * 0.20
                UIColor(white: brightness, alpha: 0.18 + random() * 0.22).setFill()
                let x = random() * size.width
                let y = random() * size.height
                context.fill(CGRect(x: x, y: y, width: 0.5 + random() * 1.7,
                                    height: 0.5 + random() * 1.4))
            }
            UIColor(white: 0.20, alpha: 0.10).setStroke()
            for _ in 0..<30 {
                context.move(to: CGPoint(x: random() * size.width, y: random() * size.height))
                context.addLine(to: CGPoint(x: random() * size.width, y: random() * size.height))
            }
            context.strokePath()
        }
        let mat = SCNMaterial()
        mat.diffuse.contents = image
        mat.diffuse.wrapS = .repeat
        mat.diffuse.wrapT = .repeat
        // Physical texel scale should not change drastically with road
        // orientation. Long 1040 m strips repeat ~130 times down their length.
        let tiled = horizontal ? SCNMatrix4MakeScale(130, 3.0, 1)
                               : SCNMatrix4MakeScale(3.0, 130, 1)
        mat.diffuse.contentsTransform = tiled
        mat.normal.contentsTransform = tiled
        mat.roughness.contentsTransform = tiled
        mat.diffuse.wrapS = .repeat
        mat.diffuse.wrapT = .repeat
        mat.normal.wrapS = .repeat
        mat.normal.wrapT = .repeat
        mat.roughness.wrapS = .repeat
        mat.roughness.wrapT = .repeat
        mat.roughness.contents = packagedMap("roughness") ?? 0.77 as Any
        mat.normal.contents = packagedMap("normal") ?? cachedRoadNormals
        mat.normal.intensity = 0.45
        mat.metalness.contents = 0.03
        mat.lightingModel = .physicallyBased
        return mat
    }

    static let droplet: UIImage = {
        let size = CGSize(width: 96, height: 96)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { render in
            let colors = [UIColor.white.cgColor, UIColor.white.withAlphaComponent(0.78).cgColor,
                          UIColor.white.withAlphaComponent(0).cgColor] as CFArray
            guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                            colors: colors, locations: [0, 0.56, 1]) else { return }
            let center = CGPoint(x: 48, y: 48)
            render.cgContext.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                                                endCenter: center, endRadius: 47, options: [])
        }
    }()

    private static let shadowImage: UIImage = {
        let size = CGSize(width: 256, height: 512)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { render in
            let cg = render.cgContext
            cg.clear(CGRect(origin: .zero, size: size))
            let colors = [
                UIColor.black.withAlphaComponent(0.91).cgColor,
                UIColor.black.withAlphaComponent(0.55).cgColor,
                UIColor.black.withAlphaComponent(0).cgColor
            ] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                         colors: colors, locations: [0, 0.60, 1]) {
                cg.saveGState()
                cg.translateBy(x: size.width * 0.5, y: size.height * 0.5)
                cg.scaleBy(x: size.width * 0.44, y: size.height * 0.46)
                cg.drawRadialGradient(gradient,
                                      startCenter: .zero, startRadius: 0,
                                      endCenter: .zero, endRadius: 1,
                                      options: [])
                cg.restoreGState()
            }
        }
    }()

    private static let shadowPlane: SCNPlane = {
        let material = SCNMaterial()
        material.diffuse.contents = shadowImage
        material.lightingModel = .constant
        material.writesToDepthBuffer = false
        material.blendMode = .alpha
        let plane = SCNPlane(width: 3.5, height: 6.0)
        plane.firstMaterial = material
        return plane
    }()

    static func vehicleShadow() -> SCNNode {
        let node = SCNNode(geometry: shadowPlane)
        node.name = "ground-contact"
        // The top of the streamed road is at 0.092 m.
        node.position.y = 0.115
        node.eulerAngles.x = -.pi / 2
        node.castsShadow = false
        node.renderingOrder = 3
        node.categoryBitMask = 2
        return node
    }

    /// A restrained camera-mounted sun bloom makes the daylight chase view
    /// read like a bright, high-speed racing shot without another render pass.
    static func sunFlare() -> SCNNode {
        let size = CGSize(width: 256, height: 256)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: size, format: format).image { render in
            let colors = [UIColor(white: 1, alpha: 0.92).cgColor,
                          UIColor(red: 1, green: 0.74, blue: 0.38, alpha: 0.24).cgColor,
                          UIColor.white.withAlphaComponent(0).cgColor] as CFArray
            guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                            colors: colors, locations: [0, 0.24, 1]) else { return }
            let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
            render.cgContext.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                                                endCenter: center, endRadius: size.width * 0.5,
                                                options: [])
        }
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = image
        material.blendMode = .add
        material.isDoubleSided = true
        material.writesToDepthBuffer = false
        material.readsFromDepthBuffer = false
        let plane = SCNPlane(width: 7.4, height: 7.4)
        plane.firstMaterial = material
        let node = SCNNode(geometry: plane)
        node.name = "daylight-sun-flare"
        node.position = SCNVector3(8.2, 4.9, -22.0)
        node.opacity = 0.72
        node.renderingOrder = 100
        node.castsShadow = false
        return node
    }

    // Cached PBR normal maps. Small periodic sine derivatives produce seamless
    // tiled road microdetail without shipping copyrighted texture files.
    private static let cachedRoadNormals = makeNormalTexture(wet: false)
    private static let cachedWetNormals = makeNormalTexture(wet: true)

    static func roadNormalMap() -> UIImage { packagedMap("normal") ?? cachedRoadNormals }
    static func rainNormalMap() -> UIImage { packagedMap("normal") ?? cachedWetNormals }

    private static func makeNormalTexture(wet: Bool) -> UIImage {
        let side = 128
        let tau = Double.pi * 2
        func height(_ u: Double, _ v: Double) -> Double {
            let fine = sin(u * tau * 19) * cos(v * tau * 23)
            let grain = sin((u + v) * tau * 31) * cos((u - v) * tau * 17)
            if wet {
                return 0.45 * sin(u * tau * 7 + v * tau * 4) +
                       0.36 * sin(v * tau * 9 - u * tau * 3) + 0.18 * fine
            }
            return 0.32 * fine + 0.22 * grain
        }
        let delta = 1.0 / Double(side)
        var bytes = [UInt8](repeating: 255, count: side * side * 4)
        for y in 0..<side {
            for x in 0..<side {
                let u = Double(x) / Double(side)
                let v = Double(y) / Double(side)
                let du = (height(u + delta, v) - height(u - delta, v)) * (wet ? 0.27 : 0.16)
                let dv = (height(u, v + delta) - height(u, v - delta)) * (wet ? 0.27 : 0.16)
                let length = sqrt(du * du + dv * dv + 1)
                let nx = -du / length, ny = -dv / length, nz = 1 / length
                let offset = (y * side + x) * 4
                bytes[offset] = UInt8(max(0, min(255, Int((nx * 0.5 + 0.5) * 255))))
                bytes[offset + 1] = UInt8(max(0, min(255, Int((ny * 0.5 + 0.5) * 255))))
                bytes[offset + 2] = UInt8(max(0, min(255, Int((nz * 0.5 + 0.5) * 255))))
                bytes[offset + 3] = 255
            }
        }
        let data = Data(bytes)
        let provider = CGDataProvider(data: data as CFData)!
        let image = CGImage(width: side, height: side,
                            bitsPerComponent: 8, bitsPerPixel: 32,
                            bytesPerRow: side * 4,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                            provider: provider,
                            decode: nil, shouldInterpolate: true,
                            intent: .defaultIntent)!
        return UIImage(cgImage: image)
    }

    // Richer daylight/golden-hour gradients make model paint and city details
    // readable. The previous night-only image left everything nearly black.
    private static let goldenSky = makeSky(.sunset)
    private static let daylightSky = makeSky(.day)
    private static let midnightSky = makeSky(.night)

    private static let dayCube: [UIImage]? = {
        let images = ["px","nx","py","ny","pz","nz"].compactMap { face -> UIImage? in
            guard let url = Bundle.main.url(forResource: "day-sky-" + face, withExtension: "jpg",
                                            subdirectory: "Assets.scnassets/Environment") else { return nil }
            return UIImage(contentsOfFile: url.path)
        }
        return images.count == 6 ? images : nil
    }()

    static func background(_ mode: StreetTimeOfDay) -> Any {
        // The authored daylight grade gives the chase view a clean horizon,
        // visible sun disc and soft cloud layers. The cube remains available
        // for callers that need a six-face environment map for lighting.
        if mode == .day { return daylightSky }
        return sky(mode)
    }

    static func sky(_ mode: StreetTimeOfDay = .sunset) -> UIImage {
        switch mode {
        case .sunset: return goldenSky
        case .day: return daylightSky
        case .night: return midnightSky
        }
    }

    private static func makeSky(_ mode: StreetTimeOfDay) -> UIImage {
        texture(size: 1024) { context, size in
            let skyStops: [UIColor]
            switch mode {
            case .day:
                skyStops = [
                    UIColor(red: 0.28, green: 0.54, blue: 0.79, alpha: 1),
                    UIColor(red: 0.49, green: 0.74, blue: 0.89, alpha: 1),
                    UIColor(red: 0.75, green: 0.85, blue: 0.94, alpha: 1)
                ]
            case .sunset:
                skyStops = [
                    UIColor(red: 0.048, green: 0.11, blue: 0.29, alpha: 1),
                    UIColor(red: 0.43, green: 0.29, blue: 0.45, alpha: 1),
                    UIColor(red: 0.98, green: 0.63, blue: 0.37, alpha: 1)
                ]
            case .night:
                skyStops = [
                    UIColor(red: 0.006, green: 0.014, blue: 0.04, alpha: 1),
                    UIColor(red: 0.035, green: 0.052, blue: 0.12, alpha: 1),
                    UIColor(red: 0.12, green: 0.12, blue: 0.20, alpha: 1)
                ]
            }
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                         colors: skyStops.map(\.cgColor) as CFArray,
                                         locations: [0, 0.56, 1]) {
                context.drawLinearGradient(gradient, start: .zero,
                                           end: CGPoint(x: 0, y: size.height), options: [])
            }
            var seed: UInt32 = 0xA528CB31
            func rnd() -> CGFloat {
                seed = 1664525 &* seed &+ 1013904223
                return CGFloat(seed % 10000) / 10000
            }
            if mode == .night {
                for _ in 0..<170 {
                    let x = rnd() * size.width
                    let y = rnd() * size.height * 0.60
                    UIColor(white: 1, alpha: 0.12 + rnd() * 0.55).setFill()
                    context.fill(CGRect(x: x, y: y, width: 1, height: 1))
                }
            } else {
                // Blended multi-layer clouds: low-contrast broad clusters
                // rather than isolated bright white cartoon clouds.
                for i in 0..<80 {
                    let x = rnd() * size.width
                    let y = 110 + rnd() * 500
                    let w: CGFloat = 65 + rnd() * 150
                    let h: CGFloat = 5 + rnd() * 22
                    let tint = mode == .day ? UIColor.white :
                        UIColor(red: 1, green: 0.72, blue: 0.58, alpha: 1)
                    tint.withAlphaComponent(0.018 + rnd() * 0.052).setFill()
                    let rect = CGRect(x: x, y: y, width: w, height: h)
                    context.fillEllipse(in: rect)
                    if i.isMultiple(of: 3) {
                        context.fillEllipse(in: rect.offsetBy(dx: 28, dy: -7))
                    }
                }
                let sunY: CGFloat = mode == .sunset ? size.height * 0.68 : size.height * 0.31
                let sunColor = UIColor(red: 1, green: 0.90, blue: 0.70, alpha: 1)
                let sun = CGPoint(x: size.width * 0.76, y: sunY)
                for radius in stride(from: CGFloat(190), through: CGFloat(20), by: CGFloat(-10)) {
                    sunColor.withAlphaComponent(0.010 + (190 - radius) / 1900).setFill()
                    context.fillEllipse(in: CGRect(x: sun.x - radius, y: sun.y - radius,
                                                    width: radius * 2, height: radius * 2))
                }
                sunColor.withAlphaComponent(mode == .sunset ? 0.78 : 0.56).setFill()
                context.fillEllipse(in: CGRect(x: sun.x - 15, y: sun.y - 15,
                                                width: 30, height: 30))
                if mode == .day {
                    // Very soft radial rays keep the sky photographic at a
                    // distance without turning the horizon into a flat wash.
                    context.saveGState()
                    context.translateBy(x: sun.x, y: sun.y)
                    context.rotate(by: -0.18)
                    for index in 0..<7 {
                        let width: CGFloat = 8 + CGFloat(index % 2) * 7
                        let length: CGFloat = 230 + CGFloat(index) * 28
                        sunColor.withAlphaComponent(0.014).setFill()
                        context.fill(CGRect(x: -width / 2,
                                            y: -length - CGFloat(index) * 8,
                                            width: width, height: length))
                        context.rotate(by: 0.32)
                    }
                    context.restoreGState()
                }
            }
        }
    }

    private static func texture(size: Int, render: (CGContext, CGSize) -> Void) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: size, height: size), format: format)
            .image { renderer in render(renderer.cgContext, CGSize(width: size, height: size)) }
    }
}
