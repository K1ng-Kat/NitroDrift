import UIKit
import SceneKit
import Metal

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

    // Both directions and weather modes share these images.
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

    static func finishPaving(_ material: SCNMaterial) {
        // Match the 1.5 m slab grid on the instanced shop aprons. Project
        // short contact shadows at poles, traffic masts and litter bins.
        material.shaderModifiers?[.surface]?.append("\n" + """
        float3 ndPavingPos = (scn_frame.inverseViewTransform * float4(_surface.position.xyz, 1.0)).xyz;
        float2 ndTile = ndPavingPos.xz / 1.5;
        float2 ndSeam = abs(fract(ndTile + 0.5) - 0.5) * 1.5;
        float ndCut = 1.0 - smoothstep(0.003, 0.028, min(ndSeam.x, ndSeam.y));
        float ndVisible = 1.0 - smoothstep(16.0, 63.0, length(_surface.position.xyz));
        float ndSlab = ndParticle(float3(floor(ndTile + 0.5), 0.0)).y;
        float2 ndCross = ndPavingPos.xz - 150.0 * round(ndPavingPos.xz / 150.0);
        float2 ndLocal = abs(ndCross.x) < abs(ndCross.y) ? ndCross : ndCross.yx;
        float ndPerp = abs(ndLocal.x) - 13.2;
        float ndAlong = abs(ndLocal.y);
        float ndPole = min(min(abs(ndAlong - 75.0), abs(ndAlong - 39.0)), abs(ndAlong - 13.2));
        float ndShade = 1.0 - smoothstep(0.1, 0.83, length(float2(ndPole, ndPerp)));
        float ndSign = (abs(ndCross.x) < abs(ndCross.y) ? -1.0 : 1.0) * sign(ndLocal.x);
        float ndBin = abs(ndLocal.y - 3.0 * ndSign);
        ndShade = max(ndShade, 1.0 - smoothstep(0.33, 1.13, length(float2(ndBin - 39.0, ndPerp - 0.23))));
        _surface.diffuse.rgb *= (0.83 + 0.26 * ndSlab) * (1.0 - ndVisible * (0.48 * ndCut + 0.47 * ndShade));
        _surface.roughness = clamp(_surface.roughness - ndSlab * 0.17 + ndCut * 0.08, 0.29, 0.97);
        """)
    }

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
        mat.name = "asphalt"
        mat.setValue(NSNumber(value: horizontal ? Float(1) : 0), forKey: "ndRoadLayout")
        setReflection(nil, on: mat)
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
        mat.name = "roadPaint"
        mat.setValue(NSNumber(value: halfWidth), forKey: "ndRoadLayout")
        setReflection(nil, on: mat)
        return mat
    }

    // Only rebuild the shader when entering or leaving rain. Bind a new
    // texture on resize, never allocate a material or texture per frame.
    static func setReflection(_ image: MTLTexture?, on surface: SCNMaterial) {
        let base = surface.name == "asphalt" ? asphaltSurface : paintSurface
        if let image {
            let binding = SCNMaterialProperty(contents: image)
            surface.setValue(binding, forKey: "ndRoadMirror")
            surface.shaderModifiers = [.surface: "#pragma arguments\ntexture2d<float> ndRoadMirror;\n" +
                                        roadFunctions + base + roadBump + waterFilm]
        } else {
            surface.shaderModifiers = [.surface: "#pragma arguments\n" + roadFunctions + base + roadBump]
            surface.setValue(nil, forKey: "ndRoadMirror")
        }
    }

    // The two shaders share world-space coordinates in metres. No screen-space
    // noise or per-frame offsets: damage stays attached as the camera moves.
    private static let roadFunctions = """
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

    // Worn lane dividers and edge paint on both axes of the street grid.
    // Filter the edges using the footprint to avoid distant dashed-line crawl.
    float2 ndAxis = abs(ndRoad - round(ndRoad / 150.0) * 150.0);
    float ndAlong = abs(fract((ndRoad.y - 1.0) / 12.5) - 0.5) * 12.5;
    float2 ndAA = clamp(fwidth(ndRoad) * 0.66, float2(0.006), float2(0.35, 1.0));
    float ndDash = 1.0 - smoothstep(2.25 - ndAA.y, 2.25 + ndAA.y, ndAlong);
    float ndOutside = abs(ndAxis.x - 10.93);
    float ndDist = min(abs(ndAxis.x - 5.65), ndOutside);
    float ndBreakup = ndRoadNoise(ndRoad * 8.3) * 0.06 + 0.044 * ndFleck;
    float ndMark = 1.0 - smoothstep(0.115 - ndAA.x, 0.115 + ndAA.x, ndDist + ndBreakup);
    ndMark *= (ndOutside < 0.7 ? 0.65 : ndDash) * smoothstep(19.0, 19.3, ndAxis.y);
    ndMark *= (1.0 - smoothstep(42.0, 96.0, length(_surface.position.xyz)))
            * (1.0 - smoothstep(0.038, 0.07, ndBreakup) * ndNear);
    _surface.diffuse.rgb = mix(_surface.diffuse.rgb, float3(0.44, 0.455, 0.45) * (1.0 + ndFleck * 0.43), ndMark);
    _surface.roughness = mix(_surface.roughness, 0.56 + ndFleck * 0.16, ndMark);
    ndRelief += 0.0017 * ndMark;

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
    float3 ndPavementNormal = _surface.normal;
    _surface.normal = normalize(ndPavementNormal - ndSlope);
    """

    // Thin wet film with deeper pools. Projecting onto a common road plane
    // keeps the reflection continuous over the raised paint and intersections.
    private static let waterFilm = """

    float ndRange = length(_surface.position.xyz);
    float3 ndView = normalize(-_surface.position.xyz);
    float3 ndUp = (scn_frame.viewTransform * float4(0, 1, 0, 0)).xyz;
    float ndFacing = saturate(dot(ndUp, ndView));
    float ndFresnel = 0.0204 + 0.9796 * pow(1.0 - ndFacing, 5.0);

    // The pools are in world metres. Broad depressions have uneven shores,
    // broken up by the smaller aggregate. Flat water covers the road bumps.
    float ndBasin = 0.68 * ndRoadNoise(ndWorld * float2(0.54, 0.35) + 2.76)
                  + 0.24 * ndRoadNoise(ndWorld * float2(1.2, 1.7))
                  + 0.08 * ndRoadNoise(ndWorld * 6.2);
    float ndPool = smoothstep(0.565, 0.705, ndBasin + ndFleck * 0.05);
    float ndStone = 1.0 - ndPool;
    float ndRough = clamp(_surface.roughness, 0.3, 1.0);
    float3 ndBaseNormal = normalize(ndPavementNormal - ndSlope * 0.65);

    // One short-lived impact per active cell. Each new drop has its own
    // location and delay. Fade the rings out before they become subpixel.
    float ndFoot = max(length(dfdx(ndWorld)), length(dfdy(ndWorld)));
    float2 ndRipple = float2(0.0);
    float ndRim = 0.0;
    if (ndFoot < 0.14 && ndRange < 32.0) {
        float2 ndCellUV = ndWorld / 0.72;
        float2 ndTile = floor(ndCellUV);
        float ndPhase = scn_frame.time * 0.61 + ndRoadHash(ndTile) * 7.0;
        float2 ndDrop = ndTile + floor(ndPhase) * float2(1.3, 7.1);
        float2 ndHit = (fract(ndCellUV) - 0.5) * 0.72 -
                       (float2(ndRoadHash(ndDrop + 4.9), ndRoadHash(ndDrop + 9.6)) - 0.5) * 0.28;
        float ndAge = fract(ndPhase) * 2.5;
        float ndRad = length(ndHit);
        float ndWave = ndRad - 0.19 * ndAge;
        float ndWidth = 0.011 + min(0.018, ndFoot * 0.34);
        float ndLife = smoothstep(0.0, 0.12, ndAge) * (1.0 - smoothstep(0.34, 1.0, ndAge))
                     * (1.0 - smoothstep(0.024, 0.13, ndFoot)) * (0.26 + 0.74 * ndPool);
        ndRim = (1.0 - smoothstep(0.0, ndWidth, abs(ndWave))) * ndLife;
        float ndTrough = (1.0 - smoothstep(0.0, ndWidth, abs(ndWave + 0.032))) * ndLife;
        ndRipple = (ndRim - ndTrough * 0.68) * ndHit / max(0.001, ndRad);
    }

    float3 ndRainView = (scn_frame.viewTransform * float4(ndRipple.x, 0, ndRipple.y, 0)).xyz;
    _surface.normal = normalize(mix(ndUp, ndBaseNormal, 0.035 + 0.56 * ndStone) + ndRainView * 0.13);
    _surface.roughness = mix(0.038, 0.12 + ndRough * 0.19, ndStone);

    float4 ndPlane = float4(ndWorld.x, \(PlanarRoadReflection.height), ndWorld.y, 1.0);
    float4 ndClip = scn_frame.projectionTransform * (scn_frame.viewTransform * ndPlane);
    float2 ndNDC = ndClip.xy / max(ndClip.w, 0.001);
    // Metal's top-left origin cancels the mirrored camera's inverted local up.
    float2 ndUV = 0.5 + 0.5 * ndNDC;
    float4 ndDown = scn_frame.projectionTransform * float4(-ndUp, 0.0);
    float2 ndToward = ndDown.xy - ndNDC * ndDown.w;
    ndToward /= max(length(ndToward), 0.001);
    float3 ndSlopeView = ndBaseNormal - ndUp;
    float2 ndWarp = ndSlopeView.xy + ndToward * ndSlopeView.z;
    ndUV += (ndWarp * (0.037 * ndStone + 0.0014) + ndRainView.xy * 0.013
             + ndToward * ndRainView.z * 0.019) * (0.35 + 0.65 * ndNear);

    // The mip chain handles the short blur axis. A tapered kernel along
    // the projected view direction draws out highlights toward the driver.
    constexpr sampler ndFilmSampler(coord::normalized, address::clamp_to_edge,
                                     filter::linear, mip_filter::linear);
    float ndBlur = ndStone * (0.48 + 0.65 * ndRough);
    float ndLod = 0.44 * ndPool + ndBlur * clamp(log2(float(ndRoadMirror.get_height()) * 0.011), 1.0, 3.6);
    float3 ndImage = ndRoadMirror.sample(ndFilmSampler, ndUV, level(ndLod)).rgb;
    if (ndBlur > 0.05) {
        float2 ndStep = ndToward * ndBlur * (0.009 + 0.006 * (1.0 - ndFacing));
        ndImage *= 0.25;
        ndImage += 0.20 * ndRoadMirror.sample(ndFilmSampler, ndUV - ndStep, level(ndLod)).rgb;
        ndImage += 0.16 * ndRoadMirror.sample(ndFilmSampler, ndUV + ndStep, level(ndLod)).rgb;
        ndImage += 0.15 * ndRoadMirror.sample(ndFilmSampler, ndUV - 2.0 * ndStep, level(ndLod + 0.45)).rgb;
        ndImage += 0.10 * ndRoadMirror.sample(ndFilmSampler, ndUV + 2.0 * ndStep, level(ndLod + 0.45)).rgb;
        ndImage += 0.09 * ndRoadMirror.sample(ndFilmSampler, ndUV - 3.4 * ndStep, level(ndLod + 0.8)).rgb;
        ndImage += 0.05 * ndRoadMirror.sample(ndFilmSampler, ndUV - 5.2 * ndStep, level(ndLod + 1.1)).rgb;
    }

    float ndWeight = mix(0.074 + 0.42 * ndFresnel, 0.215 + 0.71 * ndFresnel, ndPool);
    ndWeight *= 1.0 - smoothstep(65.0, 195.0, ndRange);
    ndWeight *= 1.0 + ndStone * (0.72 * ndFleck + 0.39 * (ndBasin - 0.5));
    _surface.diffuse.rgb *= mix(0.52, 0.31, ndPool) * (1.0 - ndWeight);
    _surface.emission.rgb += min(ndImage, float3(4.0)) * ndWeight + ndRim * 0.08;
    """

    private static let shadowImage: UIImage = {
        let size = CGSize(width: 256, height: 512)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { render in
            let cg = render.cgContext
            cg.clear(CGRect(origin: .zero, size: size))
            let colors = [
                UIColor.black.withAlphaComponent(0.83).cgColor,
                UIColor.black.withAlphaComponent(0.52).cgColor,
                UIColor.black.withAlphaComponent(0).cgColor
            ] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                         colors: colors, locations: [0, 0.61, 1]) {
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
