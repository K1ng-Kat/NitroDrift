import SceneKit
import UIKit

/// Material-only additions to both authored and procedural vehicles. Detail
/// lives in object space, so the finish follows the car, not the camera.
enum VehicleFinish {
    enum Surface {
        case glass, tire, importedTire, steel, carbon, trim, lens
    }

    static func material(_ surface: Surface, tint: UIColor? = nil) -> SCNMaterial {
        let color: UIColor
        let metal: Float, rough: Float, scale: Float, relief: Float
        switch surface {
        case .glass:
            color = UIColor(red: 0.009, green: 0.014, blue: 0.024, alpha: 1)
            (metal, rough, scale, relief) = (0, 0.086, 12, 0.0016)
        case .tire, .importedTire:
            color = UIColor(white: 0.054, alpha: 1)
            (metal, rough, scale, relief) = (0, 0.84, 170, 0.068)
        case .steel:
            color = UIColor(red: 0.43, green: 0.49, blue: 0.57, alpha: 1)
            (metal, rough, scale, relief) = (0.92, 0.24, 125, 0.012)
        case .carbon:
            color = UIColor(red: 0.055, green: 0.065, blue: 0.085, alpha: 1)
            (metal, rough, scale, relief) = (0.24, 0.31, 210, 0.026)
        case .trim:
            color = UIColor(red: 0.018, green: 0.021, blue: 0.030, alpha: 1)
            (metal, rough, scale, relief) = (0, 0.65, 95, 0.035)
        case .lens:
            color = .white
            (metal, rough, scale, relief) = (0, 0.15, 60, 0.008)
        }
        let result = SCNMaterial()
        result.isDoubleSided = true
        result.diffuse.contents = tint ?? color
        result.metalness.contents = metal
        // Imported wheels roll about local X, SCNCylinder wheels about Y.
        let axle: Float = surface == .importedTire ? 1 : surface == .tire ? 2 : 0
        SurfaceDetail.apply(to: result, scale: scale, relief: relief, roughness: rough, axle: axle)
        if surface == .glass {
            result.shaderModifiers?[.surface]?.append("\n" + glazing)
        }
        return result
    }

    // Analytic reflection of the street canyon. Trace the smooth coat ray
    // to a facade in world space so the bands sweep over curved panels
    // as the car turns. No extra scene render or per-vehicle cubemap.
    private static let reflectedStreet = """
    float3 ndCoatView = normalize(-_surface.position.xyz);
    float3 ndCoatN = normalize(_surface.normal);
    float3 ndR = (scn_frame.inverseViewTransform * float4(reflect(-ndCoatView, ndCoatN), 0.0)).xyz;
    float3 ndPos = (scn_frame.inverseViewTransform * float4(_surface.position.xyz, 1.0)).xyz;
    float ndEdge = 1.0 - saturate(abs(dot(ndCoatView, ndCoatN)));
    float2 ndLane = ndPos.xz - round(ndPos.xz / 150.0) * 150.0;
    bool ndEW = abs(ndLane.y) < abs(ndLane.x);
    float ndAcross = ndEW ? ndR.z : ndR.x;
    float ndSide = ndEW ? ndLane.y : ndLane.x;
    float ndDistance = min(58.0, (17.5 - clamp(ndSide, -14.0, 14.0) * sign(ndAcross)) / max(0.1, abs(ndAcross)));
    float3 ndHit = ndPos + ndDistance * ndR;
    float2 ndFacade = float2(ndEW ? ndHit.x : ndHit.z, ndHit.y);
    float2 ndCell = ndFacade / float2(3.8, 3.35);
    float2 ndWindow = abs(fract(ndCell) - 0.5);
    float ndLit = ndParticle(float3(floor(ndCell), sign(ndAcross))).x;
    float ndSkyline = smoothstep(20.0, 32.0, ndHit.y);
    float ndGlow = exp(-abs(ndHit.y - 4.1) * 0.69);
    float ndStrip = exp(-abs(ndHit.y - 5.0) * 3.6);
    float ndPane = (1.0 - smoothstep(0.15, 0.42, ndWindow.x))
                 * (1.0 - smoothstep(0.11, 0.34, ndWindow.y)) * smoothstep(0.5, 0.82, ndLit);
    float3 ndNeon = mix(float3(0.24, 0.66, 1.0), float3(1.0, 0.48, 0.19),
                        smoothstep(-0.24, 0.26, sin(ndFacade.x * 0.22 + sign(ndAcross))));
    float3 ndWindows = mix(float3(1.0, 0.67, 0.38), float3(0.44, 0.7, 1.0), step(0.83, ndLit));
    float3 ndProbe = float3(0.012, 0.025, 0.056) + ndNeon * (ndGlow * 0.8 + ndStrip * 2.3)
                   + ndWindows * ndPane * 0.9 * smoothstep(4.0, 8.0, ndHit.y);
    ndProbe = mix(ndProbe, float3(0.12, 0.24, 0.44) * (1.18 - ndR.y), ndSkyline);
    ndProbe *= smoothstep(-0.04, 0.09, ndR.y) * (1.0 - smoothstep(32.0, 58.0, ndDistance) * 0.67);
    ndProbe += float3(0.32, 0.50, 0.85) * exp(-abs(ndR.y - 0.48) * 15.0);
    """

    private static let glazing = """
    \(reflectedStreet)
    float ndF = 0.12 + 0.78 * pow(ndEdge, 4.0);
    _surface.emission.rgb += ndProbe * ndF;
    _surface.metalness = 0.24;
    float ndGlassSky = smoothstep(0.78, 1.26, ndPos.y);
    _surface.emission.rgb += float3(0.014, 0.028, 0.052) * ndGlassSky * ndGlassSky;
    """

    // The picker and the in-world mesh use the very same texture. Bound
    // memory to two sets of six designs even after many label changes.
    private static let plates: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 12
        return cache
    }()

    static func plateImage(_ plate: GarageLook.Plate) -> UIImage {
        let key = (plate.theme.rawValue + "/" + plate.text) as NSString
        if let image = plates.object(forKey: key) { return image }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let size = CGSize(width: 448, height: 100)
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            let ink = UIColor(red: 0.035, green: 0.05, blue: 0.085, alpha: 1)
            let white = UIColor(white: 0.96, alpha: 1)
            let cyan = GarageLook.Accent.cyan.color
            let pink = GarageLook.Accent.pink.color
            let colors: (base: UIColor, type: UIColor, badge: UIColor)
            switch plate.theme {
            case .stock:   colors = (ink, white, .orange)
            case .pulse:   colors = (ink, cyan, pink)
            case .alpine:  colors = (white, ink, .systemBlue)
            case .solar:   colors = (GarageLook.Accent.amber.color, ink, .systemRed)
            case .circuit: colors = (ink, GarageLook.Accent.lime.color, white)
            case .vice:    colors = (UIColor(red: 0.25, green: 0.035, blue: 0.32, alpha: 1), white, cyan)
            }
            UIColor(white: 0.6, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            colors.base.setFill()
            UIBezierPath(roundedRect: CGRect(x: 5, y: 5, width: 438, height: 90), cornerRadius: 7).fill()
            let spacing: CGFloat = plate.text.count == 6 ? 5 : 13
            let text = NSAttributedString(string: plate.text, attributes: [
                .foregroundColor: colors.type,
                .font: UIFont.monospacedSystemFont(ofSize: 86, weight: .heavy), .kern: spacing
            ])
            let extent = text.size()
            text.draw(at: CGPoint(x: (size.width - extent.width + spacing) * 0.5,
                                  y: (size.height - extent.height) * 0.5))
            for side in 0...1 {
                cg.saveGState()
                if side == 1 {
                    cg.translateBy(x: size.width, y: 0)
                    cg.scaleBy(x: -1, y: 1)
                }
                colors.badge.setFill()
                switch plate.theme {
                case .circuit:
                    for row in 0..<6 {
                        context.fill(CGRect(x: row.isMultiple(of: 2) ? 19 : 30,
                                            y: CGFloat(17 + row * 11), width: 11, height: 11))
                    }
                case .pulse, .vice:
                    for stripe in 0..<4 {
                        if stripe == 2 { (plate.theme == .vice ? pink : cyan).setFill() }
                        context.fill(CGRect(x: 18, y: CGFloat(20 + stripe * 16), width: 23, height: 11))
                    }
                default:
                    context.fill(CGRect(x: 25, y: 24, width: 15, height: 52))
                }
                cg.restoreGState()
            }
        }
        plates.setObject(image, forKey: key)
        return image
    }

    static func rearPlate() -> SCNMaterial {
        let plate = SCNMaterial()
        plate.diffuse.mipFilter = .linear
        plate.emission.intensity = 0.24
        plate.emission.mipFilter = .linear
        plate.metalness.contents = 0.23
        SurfaceDetail.apply(to: plate, scale: 190, relief: 0.014, roughness: 0.42)
        return plate
    }

    static func paint(_ color: UIColor) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.isDoubleSided = true
        m.diffuse.contents = UIColor.white
        m.metalness.contents = 0.66
        m.roughness.contents = 0.29
        m.clearCoat.contents = 0.88
        m.clearCoatRoughness.contents = 0.13
        m.shaderModifiers = [.surface: lacquer]
        m.setValue(NSValue(scnMatrix4: SCNMatrix4Identity), forKey: "ndChassis")
        m.setValue(0.0, forKey: "ndAtlas")
        m.setValue(Float(0), forKey: "ndNightBrake")
        m.setValue(Float(0), forKey: "ndSoftness")
        m.setValue(NSValue(scnVector4: SCNVector4(Float(0), 0, 0, 0)), forKey: "ndLivery")
        recolor(m, color)
        return m
    }

    static func recolor(_ material: SCNMaterial, _ color: UIColor) {
        material.setValue(NSValue(scnVector3: pigment(color)), forKey: "ndPigment")
    }

    static func applyWrap(_ material: SCNMaterial, look: GarageLook) {
        let color = pigment(look.accent.color)
        let livery = SCNVector4(color.x, color.y, color.z, Float(look.wrap.rawValue))
        material.setValue(NSValue(scnVector4: livery), forKey: "ndLivery")
    }

    private static func pigment(_ color: UIColor) -> SCNVector3 {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, alpha: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &alpha)
        return SCNVector3(pow(Float(r), 2.2), pow(Float(g), 2.2), pow(Float(b), 2.2))
    }

    /// Each bundled car combines the colored body panels, stripes, trim and
    /// lights into one atlas. Keep the atlas and its relief across paint changes.
    static func prepareBody(_ paint: SCNMaterial, original: SCNMaterial,
                            transform: SCNMatrix4, style: CarStyle) {
        paint.setValue(NSValue(scnMatrix4: transform), forKey: "ndChassis")
        guard let atlas = original.diffuse.contents, !(atlas is UIColor) else { return }
        paint.diffuse.contents = atlas
        paint.diffuse.contentsTransform = original.diffuse.contentsTransform
        paint.normal.contents = original.normal.contents
        paint.normal.contentsTransform = original.normal.contentsTransform
        paint.normal.intensity = original.normal.intensity
        paint.roughness.contents = original.roughness.contents ?? 0.29
        paint.metalness.contents = original.metalness.contents ?? 0.66
        paint.setValue(Float(style.rawValue + 1), forKey: "ndAtlas")
    }

    private static let lacquer = """
    #pragma arguments
    float3 ndPigment;
    float4 ndLivery;
    float4x4 ndChassis;
    float ndAtlas;
    float ndNightBrake;
    float ndSoftness;
    \(SurfaceDetail.grain)
    float3 ndBody = (ndChassis * float4(ndPoint, 1.0)).xyz;
    float3 ndSource = _surface.diffuse.rgb;
    // Mask the actual paint hues. Amber lenses also have a red bias,
    // while the Apex has nearly white lights with a slight cyan tint.
    float ndChroma = ndSource.r - max(ndSource.g, ndSource.b)
                   - 2.4 * max(0.0, ndSource.g - ndSource.b);
    if (ndAtlas == 2.0) {
        ndChroma = min(ndSource.g, ndSource.b) - ndSource.r;
        ndChroma *= 1.0 - smoothstep(0.23, 0.47, ndSource.r);
    }
    float ndPanel = ndAtlas < 0.5 ? 1.0 : smoothstep(0.048, 0.135, ndChroma);
    // The GT's factory stripes have their own white faces over the red body.
    // Include these in the wrap without changing the original stock finish.
    if (ndLivery.w > 0.5 && ndAtlas == 1.0 && abs(ndBody.x) < 0.205 && ndBody.y > 0.70) {
        ndPanel = max(ndPanel, smoothstep(0.20, 0.45, min(ndSource.g, ndSource.b)));
    }
    // Red lenses on these two atlases share the exact pigment of the body.
    // Bound their housings in the normalized chassis frame (metres).
    float2 ndLens = float2(abs(ndBody.x), ndBody.y);
    if (ndAtlas == 1.0 && ndBody.z > 2.13) {
        float ndRing = min(distance(ndLens, float2(0.464, 0.685)),
                           distance(ndLens, float2(0.685, 0.685)));
        ndPanel *= smoothstep(0.078, 0.091, ndRing);
    }
    if (ndAtlas == 3.0 && ndBody.z > 2.16 && ndLens.x < 0.64 &&
        ndLens.y > 0.64 && ndLens.y < 0.78) ndPanel = 0.0;
    float3 ndSpeck = ndParticle(floor(ndBody * 240.0));
    float ndClose = 1.0 - smoothstep(0.003, 0.019, ndFootprint);
    float ndFlake = smoothstep(0.76, 0.99, ndSpeck.x) * ndClose;
    // Mud flecks collect along the rockers, fade upwards and stop at the arches.
    float ndSides = smoothstep(0.59, 0.84, abs(ndBody.x)) * (1.0 - smoothstep(0.95, 1.35, abs(ndBody.z)));
    float ndSpray = ndParticle(floor(ndBody * float3(39.0, 138.0, 109.0))).y;
    float ndDust = ndSides * (1.0 - smoothstep(0.26, 0.66, ndBody.y - ndSpray * 0.088));
    ndDust *= 0.26 + ndSpray * 0.22 + ndSpeck.z * 0.18 * ndClose;
    // Project the graphics through the chassis in metres, so stripes stay
    // continuous across UV seams. All modes share this one material program.
    float ndInk = 0.0;
    if (ndLivery.w > 0.5) {
        if (ndLivery.w < 3.5) {
            float ndBand = abs(abs(ndBody.x) - 0.18) - 0.12;
            float ndAA = 0.5 * fwidth(ndBody.x);
            if (ndLivery.w > 2.5) {
                float ndAxis = dot(ndBody, float3(0.92, 1.10, 0.51)) + 0.475;
                float ndSlant = (fract(ndAxis / 1.54) - 0.5) * 1.54;
                ndBand = min(abs(ndSlant) - 0.218, abs(ndSlant + 0.36) - 0.052);
                ndAA = 0.5 * fwidth(ndAxis);
            } else if (ndLivery.w > 1.5) {
                ndBand = min(abs(ndBody.x + 0.32) - 0.16, abs(ndBody.x + 0.05) - 0.042);
            }
            ndAA = clamp(ndAA, 0.001, 0.11);
            ndInk = 1.0 - smoothstep(-ndAA, ndAA, ndBand);
        } else if (ndLivery.w < 4.5) {
            ndInk = smoothstep(-0.74, 1.35, dot(ndBody, float3(1.3, -1.0, 0.42)) + 0.52);
        } else if (ndLivery.w < 5.5) {
            float2 ndTile = float2(ndBody.x + 0.35 * ndBody.y, ndBody.z - ndBody.y) / 0.245;
            float2 ndFeather = clamp(0.25 * fwidth(ndTile), float2(0.003), float2(0.24));
            float2 ndCheck = smoothstep(-ndFeather, ndFeather, abs(fract(ndTile * 0.5) - 0.5) - 0.25);
            ndInk = (ndCheck.x + ndCheck.y - 2.0 * ndCheck.x * ndCheck.y)
                  * smoothstep(-1.12, 0.45, ndBody.z);
        } else if (ndLivery.w < 6.5) {
            // Strobe: five progressively wider rakes in each group.
            float ndPulse = dot(ndBody, float3(1.0, -0.68, 0.63)) / 0.25;
            float ndWidth = 0.08 * (1.0 + floor(fract(ndPulse * 0.2) * 5.0));
            float ndAA = clamp(0.5 * fwidth(ndPulse), 0.002, 0.22);
            ndInk = 1.0 - smoothstep(-ndAA, ndAA, abs(fract(ndPulse) - 0.5) - ndWidth);
        } else if (ndLivery.w < 7.5) {
            // Arrow: fold the bands along the spine, pointing towards -Z.
            float ndTip = (ndBody.z - 0.78 * abs(ndBody.x) + 0.56 * ndBody.y) / 0.82;
            float ndAA = clamp(0.5 * fwidth(ndTip), 0.002, 0.22);
            ndInk = 1.0 - smoothstep(-ndAA, ndAA, abs(fract(ndTip) - 0.5) - 0.195);
        } else {
            // Eclipse: offset moon and thin halo on hood, roof and deck.
            float2 ndOrbit = ndBody.xz;
            float ndAA = clamp(0.5 * length(fwidth(ndOrbit)), 0.002, 0.09);
            ndOrbit.y -= round(ndOrbit.y / 1.64) * 1.64;
            float ndRadius = length(ndOrbit);
            float ndMoon = max(ndRadius - 0.52, 0.45 - distance(ndOrbit, float2(-0.15, -0.04)));
            float ndHalo = abs(ndRadius - 0.665) - 0.04;
            float ndRail = abs(abs(ndBody.x) - 0.81) - 0.045;
            ndInk = 1.0 - smoothstep(-ndAA, ndAA, min(ndRail, min(ndMoon, ndHalo)));
        }
    }
    float3 ndBase = mix(ndPigment, ndLivery.rgb, ndInk)
                  * (0.29 + 0.16 * max(ndSource.r, ndSource.g) + 0.23 * ndInk) + ndFlake * 0.045;
    float3 ndDirt = float3(0.105, 0.073, 0.044) * (0.70 + ndSpray * 0.60);
    _surface.diffuse.rgb = mix(ndSource, mix(ndBase, ndDirt, ndDust), ndPanel);
    _surface.roughness = mix(_surface.roughness, mix(0.235 - 0.10 * ndFlake, 0.86, ndDust), ndPanel);
    _surface.metalness = mix(_surface.metalness, (0.69 + ndFlake * 0.30 - 0.32 * ndInk) * (1.0 - ndDust), ndPanel);
    float3 ndRelief = (scn_node.modelViewTransform * float4(ndSpeck * 2.0 - 1.0, 0.0)).xyz;
    // The flakes perturb the metallic substrate, not the smooth varnish above it.
    _surface.clearCoatNormal = normalize(_surface.normal + ndRelief * ndClose * 0.003);
    _surface.clearCoat = ndPanel * 0.88 * (1.0 - ndDust);
    _surface.clearCoatRoughness = 0.12 + 0.58 * ndDust;
    _surface.normal = normalize(_surface.normal + ndRelief * ndPanel * (0.15 * ndFlake + 0.08 * ndDust * ndClose));

    \(reflectedStreet)
    // A satin or matte wrap only affects painted panels, leaving glass,
    // the lamp atlas, accumulated dirt and unpainted trim untouched.
    float ndWrap = ndSoftness * ndPanel * (1.0 - ndDust);
    _surface.roughness = mix(_surface.roughness, 0.76, ndWrap);
    _surface.metalness *= 1.0 - ndWrap * 0.58;
    _surface.clearCoat *= 1.0 - ndWrap * 0.96;
    _surface.clearCoatRoughness += 0.44 * ndWrap;
    float ndVarnish = (0.078 + 0.64 * pow(ndEdge, 3.5)) * (1.0 - ndDust) * (1.0 - ndWrap * 0.9);
    float ndHeight = smoothstep(0.16, 0.82, ndBody.y);
    _surface.diffuse.rgb *= 1.0 - ndPanel * (1.0 - ndHeight) * 0.52;
    _surface.emission.rgb += ndProbe * ndVarnish * ndPanel * (0.25 + 0.75 * ndHeight)
                           * (ndNightBrake > 0.5 ? 1.0 : 0.26);
    // Brushed graphite chin trim and a recessed rear lamp surround.
    if (ndAtlas == 1.0 && ndBody.z < -2.13 && ndBody.y < 0.335) {
        _surface.diffuse.rgb = float3(0.024, 0.030, 0.040);
        _surface.metalness = 0.68;
        _surface.roughness = 0.32;
    }
    if (ndAtlas == 1.0 && ndBody.z > 1.75 && ndBody.y > 0.949) {
        // Satin carbon wing. Keep the narrow polished trailing lip.
        float ndLip = smoothstep(2.01, 2.034, ndBody.z);
        _surface.diffuse.rgb = float3(0.018, 0.024, 0.036) + ndLip * 0.07;
        _surface.emission.rgb = ndProbe * 0.13;
        _surface.roughness = 0.32 - 0.11 * ndLip;
        _surface.metalness = 0.58;
        _surface.clearCoat = 0.54;
    }
    if (ndAtlas == 1.0 && ndBody.z > 2.12) {
        if (ndBody.y < 0.35) {
            float pipe = smoothstep(2.21, 2.235, ndBody.z);
            _surface.diffuse.rgb *= 0.18 + 0.16 * pipe;
            _surface.metalness = 0.38 + 0.53 * pipe;
            _surface.roughness = 0.4 - 0.18 * pipe;
        }
        float ndLipShadow = 1.0 - smoothstep(0.73, 0.83, ndBody.y);
        _surface.diffuse.rgb *= 0.67 + 0.33 * ndLipShadow;
        float2 ndTrim = abs(ndLens - float2(0.575, 0.685)) - float2(0.11, 0.0);
        float ndSurround = 1.0 - smoothstep(0.098, 0.114, length(max(ndTrim, 0.0)));
        _surface.diffuse.rgb = mix(_surface.diffuse.rgb, float3(0.026,0.008,0.012), ndSurround);
        _surface.metalness = mix(_surface.metalness, 0.35, ndSurround);
        _surface.roughness = mix(_surface.roughness, 0.23, ndSurround);
        _surface.emission.rgb *= 1.0 - ndSurround * 0.93;
    }

    // The imported bodies share a single atlas with their lenses. Illuminate
    // the existing housings in driving coordinates: -Z leads and +Z trails.
    // ndNightBrake = 0 in daylight, 1 at night, 2 while braking at night.
    if (ndNightBrake > 0.5 && ndAtlas > 0.5 && abs(ndBody.z) > 2.0) {
        bool rear = ndBody.z > 0.0;
        float lens = 0.0;
        float core = 0.0;
        if (ndAtlas == 1.0) {
            // Street GT: quad taillights and two projector lamps.
            float r = !rear ? length((ndLens - float2(0.625, 0.623)) / float2(0.094, 0.061))
                           : min(distance(ndLens, float2(0.464, 0.685)),
                                 distance(ndLens, float2(0.685, 0.685))) / 0.078;
            if (rear ? ndBody.z > 2.13 : ndBody.z < -2.045) {
                lens = 1.0 - smoothstep(0.86, 1.0, r);
                core = rear ? 1.0 - smoothstep(0.075, 0.31, abs(r - 0.66))
                            : 1.0 - smoothstep(0.25, 0.93, r);
            }
        } else {
            // The strip lenses use their source pigment to retain the trim
            // between diodes. The chassis bounds exclude other bright paint.
            bool apex = ndAtlas == 2.0;
            float2 center = apex ? (!rear ? float2(0.505, 0.534) : float2(0.467, 0.680))
                                 : (!rear ? float2(0.618, 0.402) : float2(0.455, 0.710));
            float2 span = apex ? (!rear ? float2(0.207, 0.055) : float2(0.222, 0.050))
                               : (!rear ? float2(0.109, 0.029) : float2(0.180, 0.069));
            float2 d = abs(ndLens - center) / span;
            if (rear ? ndBody.z > (apex ? 2.08 : 2.16) : ndBody.z < (apex ? -2.0 : -2.244)) {
                float glass = !rear ? smoothstep(0.20, 0.42, ndSource.r)
                                   : smoothstep(0.06, 0.21, ndSource.r - ndSource.g);
                lens = (1.0 - smoothstep(0.88, 1.0, max(d.x, d.y))) * glass;
                core = 1.0 - smoothstep(0.18, 0.80, d.y);
            }
        }
        if (lens > 0.0) {
            float3 tint = rear ? float3(1.0, 0.009, 0.014) : float3(0.78, 0.91, 1.0);
            float power = rear ? mix(6.6, 11.0, saturate(ndNightBrake - 1.0)) : 11.5;
            float pattern = (rear && ndAtlas == 1.0) ? 0.009 + 0.98 * core : 0.58 + 0.42 * core;
            _surface.emission.rgb += tint * (lens * power * pattern);
            _surface.diffuse.rgb = mix(_surface.diffuse.rgb, tint * 0.13, lens);
            _surface.roughness = mix(_surface.roughness, 0.145, lens);
            _surface.metalness *= 1.0 - lens;
        }
    }
    """
}
