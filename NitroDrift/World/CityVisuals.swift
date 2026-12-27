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

    static func urbanLightingProbe() -> UIImage? {
        guard let url = Bundle.main.url(forResource: "night_city",
                                        withExtension: "jpg",
                                        subdirectory: "Assets.scnassets/Environment") else { return nil }
        return UIImage(contentsOfFile: url.path)
    }

    // Both road directions share these images. Rain changes one shader value,
    // preserving the dry relief and variation without reloading any maps.
    private static let asphaltColor = packagedMap("diffuse") ?? texture(size: 256) { context, size in
        UIColor(white: 0.38, alpha: 1).setFill()
        context.fill(CGRect(origin: .zero, size: size))
        var seed: UInt32 = 0x9AE310
        for _ in 0..<18_000 {
            seed = 1664525 &* seed &+ 1013904223
            UIColor(white: CGFloat(seed >> 24) / 255, alpha: 0.24).setFill()
            context.fill(CGRect(x: Int(seed & 255), y: Int((seed >> 8) & 255), width: 1, height: 1))
        }
    }
    private static let asphaltRoughness = packagedMap("roughness")
    private static let asphaltNormal = packagedMap("normal")

    static func roadMaterial(horizontal: Bool = false) -> SCNMaterial {
        let mat = SCNMaterial()
        mat.lightingModel = .physicallyBased
        mat.diffuse.contents = asphaltColor
        mat.roughness.contents = asphaltRoughness ?? 0.82 as Any
        mat.normal.contents = asphaltNormal
        mat.normal.intensity = 0.87
        mat.metalness.contents = 0.01
        // Same aggregate scale on 24 x 1040 m strips in either direction.
        let scale = horizontal ? SCNMatrix4MakeScale(173.333, 4, 1)
                               : SCNMatrix4MakeScale(4, 173.333, 1)
        for map in [mat.diffuse, mat.normal, mat.roughness] {
            map.contentsTransform = scale
            map.wrapS = .repeat
            map.wrapT = .repeat
            map.mipFilter = .linear
            map.maxAnisotropy = 4
        }
        mat.shaderModifiers = [.surface: roadFunctions + asphaltSurface + roadBump]
        mat.setValue(NSNumber(value: horizontal ? Float(1) : 0), forKey: "ndRoadLayout")
        setWet(false, on: mat)
        return mat
    }

    enum RoadPaint { case lane, crosswalk, reflector }

    static func roadPaint(_ kind: RoadPaint) -> SCNMaterial {
        let mat = SCNMaterial()
        mat.lightingModel = .physicallyBased
        let halfWidth: Float
        switch kind {
        case .lane:
            mat.diffuse.contents = UIColor(red: 0.72, green: 0.62, blue: 0.34, alpha: 1)
            mat.roughness.contents = 0.67
            halfWidth = 0.1
        case .crosswalk:
            mat.diffuse.contents = UIColor(red: 0.67, green: 0.70, blue: 0.73, alpha: 1)
            mat.roughness.contents = 0.75
            halfWidth = 0.65
        case .reflector:
            mat.diffuse.contents = UIColor(red: 0.88, green: 0.84, blue: 0.67, alpha: 1)
            mat.roughness.contents = 0.58
            halfWidth = 0.06
        }
        mat.shaderModifiers = [.surface: roadFunctions + paintSurface + roadBump]
        mat.setValue(NSNumber(value: halfWidth), forKey: "ndRoadLayout")
        setWet(false, on: mat)
        return mat
    }

    static func setWet(_ wet: Bool, on surface: SCNMaterial) {
        surface.setValue(NSNumber(value: wet ? Float(1) : 0), forKey: "ndRoadWet")
    }

    // The two shaders share world-space coordinates in metres. No screen-space
    // noise or per-frame offsets: damage stays attached as the camera moves.
    private static let roadFunctions = """
    #pragma arguments
    float ndRoadWet;
    float ndRoadLayout;
    #pragma declaration
    float ndRoadHash(float2 p) {
        float3 v = fract(p.xyx * float3(0.1031, 0.1030, 0.0973));
        v += dot(v, v.yzx + 33.33);
        return fract((v.x + v.y) * v.z);
    }
    float ndRoadNoise(float2 p) {
        float2 i = floor(p), f = fract(p);
        f = f * f * (3.0 - 2.0 * f);
        return mix(mix(ndRoadHash(i), ndRoadHash(i + float2(1,0)), f.x),
                   mix(ndRoadHash(i + float2(0,1)), ndRoadHash(i + 1.0), f.x), f.y);
    }
    #pragma body
    float2 ndWorld = (scn_frame.inverseViewTransform * float4(_surface.position.xyz, 1.0)).xz;
    float ndNear = 1.0 - smoothstep(18.0, 62.0, length(_surface.position.xyz));
    float ndGrain = 1.0 - smoothstep(0.012, 0.14, length(fwidth(ndWorld)));
    float ndFleck = (ndRoadHash(floor(ndWorld * 82.0)) - 0.5) * ndGrain;
    float ndRelief = 0.0;

    """

    private static let asphaltSurface = """
    float2 ndRoad = ndRoadLayout > 0.5 ? ndWorld.yx : ndWorld;
    float2 ndCell = round((ndRoad - float2(0,31)) / float2(150,46));
    float2 ndP = ndRoad - ndCell * float2(150,46) - float2(0,31);
    float ndSeed = ndRoadHash(ndCell);
    ndP.x *= ndSeed > 0.5 ? -1.0 : 1.0;
    ndP.y -= ndSeed * 7.0;
    // Fresh aggregate inside irregular saw cuts, with darker bitumen seams.
    float2 ndOffset = ndP + float2(3.7 + ndSeed * 3.1, -3.4 + ndSeed * 13.0);
    if (ndSeed > 0.57) ndOffset = ndOffset.yx;
    float2 ndEdge = abs(ndOffset) - float2(1.12 + ndSeed, 1.67 - ndSeed * 0.8);
    float ndCut = max(ndEdge.x, ndEdge.y) + 0.12 * (ndRoadNoise(ndRoad * 2.7) - 0.5) + ndFleck * 0.05;
    float ndRepair = (1.0 - smoothstep(-0.024, 0.024, ndCut)) * ndNear;
    float ndTar = (1.0 - smoothstep(0.012, 0.06, abs(ndCut))) * ndNear;
    // Meandering fissure with a thinner branch. Fade fine detail at distance.
    float ndWiggle = (ndRoadNoise(ndRoad * 1.75) - 0.5) * 0.39 + 0.056 * ndFleck;
    float ndLine = ndP.y + (0.38 - 0.83 * ndSeed) * ndP.x - 5.9 + ndWiggle;
    float ndFork = abs(ndLine - ndP.x * 0.89) + 0.012 + 0.08 * max(0.0, abs(ndP.x - 0.84) - 0.84);
    float ndCrack = (1.0 - smoothstep(0.008, 0.034, min(abs(ndLine), ndFork)))
                  * (1.0 - smoothstep(1.95, 4.1, abs(ndP.x))) * ndNear;
    float ndVoid = max(ndTar, ndCrack);
    _surface.diffuse.rgb *= float3(0.19, 0.23, 0.27) * (1.0 + ndFleck * 0.35)
                          * (1.0 - ndRepair * 0.43) * (1.0 - ndVoid * 0.74);
    _surface.roughness = clamp(0.46 + 0.45 * _surface.roughness + 0.16 * ndFleck
                             - 0.14 * ndRepair - 0.29 * ndTar + 0.09 * ndCrack, 0.34, 0.96);
    ndRelief = ndFleck * 0.003 + ndRepair * 0.007 - ndTar * 0.009 - ndCrack * 0.016;

    // Recessed cast-iron frame, two lift holes and a raised diamond tread.
    float2 ndLid = ndP - float2(3.35 + 3.5 * ndSeed, 0);
    float ndRadius = length(ndLid);
    if (ndRadius < 0.58 && ndNear > 0.0) {
        float ndIron = ndNear * (1.0 - smoothstep(0.49, 0.52, ndRadius));
        float ndRing = 1.0 - smoothstep(0.009, 0.021, abs(ndRadius - 0.42));
        float ndHole = 1.0 - smoothstep(0.026, 0.038, length(abs(ndLid) - float2(0.31,0)));
        float2 ndGrid = abs(fract(float2(ndLid.x + ndLid.y, ndLid.x - ndLid.y) * 13.0) - 0.5);
        float ndRib = smoothstep(0.28, 0.39, max(ndGrid.x, ndGrid.y)) * (1.0 - step(0.38, ndRadius));
        float ndGap = max(ndRing, ndHole);
        float ndSteel = (0.055 + ndFleck * 0.019 + ndRib * 0.056) * (1.0 - 0.96 * ndGap);
        _surface.diffuse.rgb = mix(_surface.diffuse.rgb, float3(ndSteel), ndIron);
        _surface.metalness = mix(_surface.metalness, 0.83 - ndGap * 0.71, ndIron);
        _surface.roughness = mix(_surface.roughness, 0.51 - 0.14 * ndRib + 0.24 * ndGap, ndIron);
        ndRelief = mix(ndRelief, 0.004 * ndRib - 0.017 * ndGap + 0.003, ndIron);
    }

    """

    private static let paintSurface = """
    // Distance from the centre of the existing stripe, in either direction.
    float2 ndAxis = abs(ndWorld - 150.0 * round(ndWorld / 150.0));
    float ndLateral = min(ndAxis.x, ndAxis.y);
    if (ndRoadLayout > 0.5) ndLateral = abs(ndLateral - 2.0 * round(ndLateral / 2.0));
    if (ndRoadLayout < 0.08) ndLateral = abs(ndAxis.x - 10.6);
    float ndFray = smoothstep(0.68, 1.0, ndLateral / ndRoadLayout);
    float ndChips = 0.62 * ndRoadNoise(ndWorld * 4.3) + 0.38 * ndRoadNoise(ndWorld * 25.0);
    float ndWear = smoothstep(0.64, 0.78, ndChips + ndFleck * 0.24 + ndFray * 0.21) * ndNear;
    _surface.diffuse.rgb = mix(_surface.diffuse.rgb * (0.68 + 0.32 * ndFleck), float3(0.026,0.032,0.037), ndWear);
    _surface.roughness = mix(_surface.roughness + ndFleck * 0.13, 0.86, ndWear);
    ndRelief = 0.0025 * ndFleck - 0.004 * ndWear;

    """

    // A perspective-correct height gradient augments the sampled normal.
    // Wet asphalt keeps the same damage but a smoother, darker finish.
    private static let roadBump = """
    float3 ndDx = dfdx(_surface.position.xyz), ndDy = dfdy(_surface.position.xyz);
    float3 ndU = cross(ndDy, _surface.geometryNormal);
    float3 ndV = cross(_surface.geometryNormal, ndDx);
    float ndDet = dot(ndDx, ndU);
    float3 ndSlope = (dfdx(ndRelief) * ndU + dfdy(ndRelief) * ndV) * sign(ndDet) / max(abs(ndDet), 0.000001);
    _surface.normal = normalize(_surface.normal - ndSlope * (1.0 - ndRoadWet * 0.48));
    _surface.diffuse.rgb *= 1.0 - ndRoadWet * 0.27;
    _surface.roughness = mix(_surface.roughness, 0.09 + 0.15 * _surface.roughness, ndRoadWet);
    """

    private static let shadowImage: UIImage = {
        let size = CGSize(width: 256, height: 512)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { render in
            let cg = render.cgContext
            cg.clear(CGRect(origin: .zero, size: size))
            let colors = [
                UIColor.black.withAlphaComponent(0.54).cgColor,
                UIColor.black.withAlphaComponent(0.21).cgColor,
                UIColor.black.withAlphaComponent(0).cgColor
            ] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                         colors: colors, locations: [0, 0.53, 1]) {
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

    static func contactShadow() -> UIImage { shadowImage }

    // Richer daylight/golden-hour gradients make model paint and city details
    // readable. The previous night-only image left everything nearly black.
    private static let goldenSky = makeSky(.sunset)
    private static let daylightSky = makeSky(.day)
    private static let midnightSky = makeSky(.night)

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
                    UIColor(red: 0.075, green: 0.28, blue: 0.60, alpha: 1),
                    UIColor(red: 0.27, green: 0.58, blue: 0.85, alpha: 1),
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
                let sunY: CGFloat = mode == .sunset ? size.height * 0.68 : size.height * 0.34
                let sunColor = UIColor(red: 1, green: 0.88, blue: 0.65, alpha: 1)
                let sun = CGPoint(x: size.width * 0.73, y: sunY)
                for radius in stride(from: 85.0, through: 17.0, by: -9) {
                    sunColor.withAlphaComponent(0.012).setFill()
                    context.fillEllipse(in: CGRect(x: sun.x - radius, y: sun.y - radius,
                                                    width: radius * 2, height: radius * 2))
                }
                sunColor.withAlphaComponent(mode == .sunset ? 0.62 : 0.36).setFill()
                context.fillEllipse(in: CGRect(x: sun.x - 9, y: sun.y - 9,
                                                width: 18, height: 18))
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
