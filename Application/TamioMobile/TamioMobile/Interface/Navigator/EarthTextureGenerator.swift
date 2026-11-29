//
//  EarthTextureGenerator.swift
//  TamioMobile
//
//  Loads and caches bundled public-domain NASA Blue Marble (day), NASA VIIRS
//  Black Marble (night city lights), topographic normal map, and ocean specular
//  mask for Tamio's RealityKit PBR (iOS 18+) and SceneKit (iOS 17 / SSH flight)
//  3D Earth and 360° interactive flat map views.
//

import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import RealityKit
import SceneKit
import UIKit
import simd

struct EarthTexturePack: @unchecked Sendable {
    let diffuse: CGImage
    let normal: CGImage?
    let specular: CGImage
    let roughness: CGImage
    let emission: CGImage?
    /// Pre-composited 2D flat-map texture (in Dark Mode, blends twilight Blue Marble + NASA golden city lights).
    let flatMap: CGImage
}

enum EarthGeoMath {
    /// Converts `(lat, lon)` in degrees to right-handed unit-sphere coordinates where:
    ///   lon =   0° -> ( 0, 0, +R)
    ///   lon = +90° -> (+R, 0,  0)
    ///   lon = -90° -> (-R, 0,  0)
    ///   lat = +90° -> ( 0, +R, 0)
    static func positionSIMD(lat: Double, lon: Double, radius: Float = 1.0) -> SIMD3<Float> {
        let phi = lat * .pi / 180.0
        let lam = lon * .pi / 180.0
        let r = Double(radius)
        return SIMD3<Float>(
            Float(r * cos(phi) * sin(lam)),
            Float(r * sin(phi)),
            Float(r * cos(phi) * cos(lam))
        )
    }

    static func position(lat: Double, lon: Double, radius: Float = 1.0) -> SCNVector3 {
        let v = positionSIMD(lat: lat, lon: lon, radius: radius)
        return SCNVector3(v.x, v.y, v.z)
    }

    /// Spherical linear interpolation along the true great-circle arc on a sphere,
    /// with a parabolic altitude lift above the surface.
    static func geodesicPointsSIMD(
        fromLat: Double, fromLon: Double,
        toLat: Double, toLon: Double,
        radius: Float = 1.0,
        liftHeight: Float = 0.12,
        steps: Int = 44
    ) -> [SIMD3<Float>] {
        let a = simd_normalize(positionSIMD(lat: fromLat, lon: fromLon, radius: 1.0))
        let b = simd_normalize(positionSIMD(lat: toLat, lon: toLon, radius: 1.0))
        let dotVal = max(-1.0, min(1.0, Double(simd_dot(a, b))))
        let omega = acos(dotVal)

        var out: [SIMD3<Float>] = []
        out.reserveCapacity(steps + 1)

        for i in 0 ... steps {
            let t = Double(i) / Double(steps)
            let dir: SIMD3<Float>
            if omega < 0.0005 {
                dir = simd_normalize(a * Float(1 - t) + b * Float(t))
            } else {
                let sinO = sin(omega)
                let w1 = Float(sin((1 - t) * omega) / sinO)
                let w2 = Float(sin(t * omega) / sinO)
                dir = simd_normalize(a * w1 + b * w2)
            }
            let r = radius + liftHeight * Float(sin(t * .pi))
            out.append(dir * r)
        }
        return out
    }

    static func geodesicPoints(
        fromLat: Double, fromLon: Double,
        toLat: Double, toLon: Double,
        radius: Float = 1.0,
        liftHeight: Float = 0.14,
        steps: Int = 48
    ) -> [SCNVector3] {
        geodesicPointsSIMD(
            fromLat: fromLat, fromLon: fromLon,
            toLat: toLat, toLon: toLon,
            radius: radius,
            liftHeight: liftHeight,
            steps: steps
        ).map { SCNVector3($0.x, $0.y, $0.z) }
    }

    /// Builds a smooth 3D tubular mesh (`MeshResource`) for RealityKit geodesic arcs.
    @available(iOS 18.0, *)
    @MainActor
    static func makeRealityTubeMesh(points: [SIMD3<Float>], radius: Float, radialSegments: Int = 8) throws -> MeshResource {
        guard points.count >= 2 else { return MeshResource.generateSphere(radius: 0.001) }

        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        positions.reserveCapacity(points.count * radialSegments)
        normals.reserveCapacity(points.count * radialSegments)

        for i in 0 ..< points.count {
            let p = points[i]
            let tangent: SIMD3<Float> = {
                if i == 0 { return simd_normalize(points[1] - points[0]) }
                if i == points.count - 1 { return simd_normalize(points[i] - points[i - 1]) }
                return simd_normalize(points[i + 1] - points[i - 1])
            }()
            let radial = simd_normalize(p)
            let rawSide = simd_cross(tangent, radial)
            let side = simd_length(rawSide) > 0.0001 ? simd_normalize(rawSide) : SIMD3<Float>(1, 0, 0)
            let up = simd_normalize(simd_cross(side, tangent))

            for seg in 0 ..< radialSegments {
                let angle = (Float(seg) / Float(radialSegments)) * 2.0 * .pi
                let n = side * cos(angle) + up * sin(angle)
                normals.append(n)
                positions.append(p + n * radius)
            }
        }

        for i in 0 ..< (points.count - 1) {
            let baseA = UInt32(i * radialSegments)
            let baseB = UInt32((i + 1) * radialSegments)
            for seg in 0 ..< radialSegments {
                let nextSeg = UInt32((seg + 1) % radialSegments)
                let s = UInt32(seg)
                indices.append(baseA + s)
                indices.append(baseB + s)
                indices.append(baseB + nextSeg)

                indices.append(baseA + s)
                indices.append(baseB + nextSeg)
                indices.append(baseA + nextSeg)
            }
        }

        var descriptor = MeshDescriptor(name: "geodesic-arc")
        descriptor.positions = MeshBuffer(positions)
        descriptor.normals = MeshBuffer(normals)
        descriptor.primitives = .triangles(indices)
        return try MeshResource.generate(from: [descriptor])
    }

    /// Builds a smooth 3D tubular geometry for SceneKit geodesic arcs.
    static func makeTubeGeometry(points: [SCNVector3], radius: Float, radialSegments: Int = 8) -> SCNGeometry {
        guard points.count >= 2 else { return SCNGeometry() }
        var vertices: [SCNVector3] = []
        var normals: [SCNVector3] = []
        var indices: [UInt32] = []

        vertices.reserveCapacity(points.count * radialSegments)
        normals.reserveCapacity(points.count * radialSegments)

        for i in 0 ..< points.count {
            let p = points[i]
            let tangent: SCNVector3 = {
                if i == 0 { return normalize(sub(points[1], points[0])) }
                if i == points.count - 1 { return normalize(sub(points[i], points[i - 1])) }
                return normalize(sub(points[i + 1], points[i - 1]))
            }()
            let radial = normalize(p)
            let rawSide = cross(tangent, radial)
            let sideLen = sqrt(Double(rawSide.x * rawSide.x + rawSide.y * rawSide.y + rawSide.z * rawSide.z))
            let side = sideLen > 0.0001 ? normalize(rawSide) : SCNVector3(1, 0, 0)
            let up = normalize(cross(side, tangent))

            for seg in 0 ..< radialSegments {
                let angle = (Float(seg) / Float(radialSegments)) * 2.0 * .pi
                let ca = cos(angle)
                let sa = sin(angle)
                let n = SCNVector3(
                    side.x * ca + up.x * sa,
                    side.y * ca + up.y * sa,
                    side.z * ca + up.z * sa
                )
                normals.append(n)
                vertices.append(SCNVector3(
                    p.x + n.x * radius,
                    p.y + n.y * radius,
                    p.z + n.z * radius
                ))
            }
        }

        for i in 0 ..< (points.count - 1) {
            let baseA = UInt32(i * radialSegments)
            let baseB = UInt32((i + 1) * radialSegments)
            for seg in 0 ..< radialSegments {
                let nextSeg = UInt32((seg + 1) % radialSegments)
                let s = UInt32(seg)
                indices.append(baseA + s)
                indices.append(baseB + s)
                indices.append(baseB + nextSeg)

                indices.append(baseA + s)
                indices.append(baseB + nextSeg)
                indices.append(baseA + nextSeg)
            }
        }

        let vSource = SCNGeometrySource(vertices: vertices)
        let nSource = SCNGeometrySource(normals: normals)
        let element = SCNGeometryElement(indices: indices, primitiveType: .triangles)
        return SCNGeometry(sources: [vSource, nSource], elements: [element])
    }

    /// Builds a smooth 3D tubular geometry with `u` texture coordinate (`0.0 -> 1.0`) along the arc,
    /// enabling zero-allocation GPU shader progressive flight trails on a curved 3D globe.
    static func makeTexturedTubeGeometry(points: [SCNVector3], radius: Float, radialSegments: Int = 8) -> SCNGeometry {
        guard points.count >= 2 else { return SCNGeometry() }
        var vertices: [SCNVector3] = []
        var normals: [SCNVector3] = []
        var texcoords: [CGPoint] = []
        var indices: [UInt32] = []

        vertices.reserveCapacity(points.count * radialSegments)
        normals.reserveCapacity(points.count * radialSegments)
        texcoords.reserveCapacity(points.count * radialSegments)

        let denom = CGFloat(max(1, points.count - 1))
        for i in 0 ..< points.count {
            let p = points[i]
            let u = CGFloat(i) / denom
            let tangent: SCNVector3 = {
                if i == 0 { return normalize(sub(points[1], points[0])) }
                if i == points.count - 1 { return normalize(sub(points[i], points[i - 1])) }
                return normalize(sub(points[i + 1], points[i - 1]))
            }()
            let radial = normalize(p)
            let rawSide = cross(tangent, radial)
            let sideLen = sqrt(Double(rawSide.x * rawSide.x + rawSide.y * rawSide.y + rawSide.z * rawSide.z))
            let side = sideLen > 0.0001 ? normalize(rawSide) : SCNVector3(1, 0, 0)
            let up = normalize(cross(side, tangent))

            for seg in 0 ..< radialSegments {
                let angle = (Float(seg) / Float(radialSegments)) * 2.0 * .pi
                let ca = cos(angle)
                let sa = sin(angle)
                let n = SCNVector3(
                    side.x * ca + up.x * sa,
                    side.y * ca + up.y * sa,
                    side.z * ca + up.z * sa
                )
                normals.append(n)
                texcoords.append(CGPoint(x: u, y: CGFloat(seg) / CGFloat(radialSegments)))
                vertices.append(SCNVector3(
                    p.x + n.x * radius,
                    p.y + n.y * radius,
                    p.z + n.z * radius
                ))
            }
        }

        for i in 0 ..< (points.count - 1) {
            let baseA = UInt32(i * radialSegments)
            let baseB = UInt32((i + 1) * radialSegments)
            for seg in 0 ..< radialSegments {
                let nextSeg = UInt32((seg + 1) % radialSegments)
                let s = UInt32(seg)
                indices.append(baseA + s)
                indices.append(baseB + s)
                indices.append(baseB + nextSeg)

                indices.append(baseA + s)
                indices.append(baseB + nextSeg)
                indices.append(baseA + nextSeg)
            }
        }

        let vSource = SCNGeometrySource(vertices: vertices)
        let nSource = SCNGeometrySource(normals: normals)
        let tSource = SCNGeometrySource(textureCoordinates: texcoords)
        let element = SCNGeometryElement(indices: indices, primitiveType: .triangles)
        return SCNGeometry(sources: [vSource, nSource, tSource], elements: [element])
    }

    /// Exact closed-form 3D-to-2D projection for any local point on `yawNode` under vertical FOV.
    static func projectLocalPoint(
        _ local: SIMD3<Float>,
        pitch: Double,
        yaw: Double,
        cameraZ: Double,
        fovDegrees: Double,
        viewSize: CGSize
    ) -> (point: CGPoint, visibility: Double) {
        let x0 = Double(local.x)
        let y0 = Double(local.y)
        let z0 = Double(local.z)
        let r = max(0.001, sqrt(x0 * x0 + y0 * y0 + z0 * z0))

        let cy = cos(yaw), sy = sin(yaw)
        let x1 = x0 * cy + z0 * sy
        let y1 = y0
        let z1 = -x0 * sy + z0 * cy

        let cp = cos(pitch), sp = sin(pitch)
        let x2 = x1
        let y2 = y1 * cp - z1 * sp
        let z2 = y1 * sp + z1 * cp

        let horizonZ = 1.0 / max(1.05, cameraZ)
        let normalizedZ = z2 / r
        let vis = max(0.0, min(1.0, (normalizedZ - (horizonZ - 0.04)) / 0.22))

        let dz = max(0.15, cameraZ - z2)
        let halfFovRad = (fovDegrees * 0.5) * .pi / 180.0
        let halfH = dz * tan(halfFovRad)
        let pxPerUnit = (Double(viewSize.height) * 0.5) / halfH
        let sx = Double(viewSize.width) * 0.5 + x2 * pxPerUnit
        let syScreen = Double(viewSize.height) * 0.5 - y2 * pxPerUnit

        return (CGPoint(x: sx, y: syScreen), vis)
    }

    /// Cached 2x2 white image so SceneKit binds UV channel 0 (`_surface.diffuseTexcoord`) in custom shaders.
    static let whiteTexelImage: CGImage = {
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        return ctx.makeImage()!
    }()

    /// Enables crisp trilinear + 16x anisotropic filtering on a SceneKit material property.
    static func configureCrispSampling(_ property: SCNMaterialProperty) {
        property.minificationFilter = .linear
        property.magnificationFilter = .linear
        property.mipFilter = .linear
        property.maxAnisotropy = 16
    }

    static func normalize(_ v: SCNVector3) -> SCNVector3 {
        let len = Float(max(0.000001, sqrt(Double(v.x * v.x + v.y * v.y + v.z * v.z))))
        return SCNVector3(v.x / len, v.y / len, v.z / len)
    }

    static func sub(_ a: SCNVector3, _ b: SCNVector3) -> SCNVector3 {
        SCNVector3(a.x - b.x, a.y - b.y, a.z - b.z)
    }

    static func cross(_ a: SCNVector3, _ b: SCNVector3) -> SCNVector3 {
        SCNVector3(
            a.y * b.z - a.z * b.y,
            a.z * b.x - a.x * b.z,
            a.x * b.y - a.y * b.x
        )
    }

    /// Spherical centroid `(lat, lon)` of a set of coordinates on the unit sphere,
    /// avoiding antimeridian wrap-around artifacts.
    static func centroid(of coords: [(lat: Double, lon: Double)]) -> (lat: Double, lon: Double)? {
        guard !coords.isEmpty else { return nil }
        var sum = SIMD3<Double>.zero
        for c in coords {
            let v = positionSIMD(lat: c.lat, lon: c.lon, radius: 1.0)
            sum += SIMD3<Double>(Double(v.x), Double(v.y), Double(v.z))
        }
        let len = simd_length(sum)
        guard len > 0.0001 else { return coords.first }
        let n = sum / len
        let lat = asin(max(-1.0, min(1.0, n.y))) * 180.0 / .pi
        let lon = atan2(n.x, n.z) * 180.0 / .pi
        return (lat, lon)
    }

    /// Pitch (parent X-rotation) and yaw (child Y-rotation) that bring `(lat, lon)`
    /// to `(0, 0, +1)` facing the camera with North strictly upright.
    static func earthRigAngles(focusingLat lat: Double, lon: Double) -> (pitch: CGFloat, yaw: CGFloat) {
        let clampedLat = max(-68.0, min(68.0, lat))
        let yaw = CGFloat(-lon * .pi / 180.0)
        let pitch = CGFloat(clampedLat * .pi / 180.0)
        return (pitch, yaw)
    }

    /// Exact projected screen radius of a unit sphere at `cameraZ` under vertical FOV.
    static func projectedEarthRadius(cameraZ: Double, fovDegrees: Double, viewHeight: CGFloat) -> CGFloat {
        guard cameraZ > 1.02, viewHeight > 1 else { return 0 }
        let halfFovRad = (fovDegrees * 0.5) * .pi / 180.0
        let tanAlpha = 1.0 / sqrt(cameraZ * cameraZ - 1.0)
        return CGFloat((Double(viewHeight) * 0.5) * tanAlpha / tan(halfFovRad))
    }
}

// MARK: - Cached NASA High-Resolution Earth Textures

@MainActor
final class EarthTextureCache {
    static let shared = EarthTextureCache()

    private var darkPack: EarthTexturePack?
    private var lightPack: EarthTexturePack?
    private var darkTask: Task<EarthTexturePack, Never>?
    private var lightTask: Task<EarthTexturePack, Never>?

    func cachedTextures(isDark: Bool) -> EarthTexturePack? {
        isDark ? darkPack : lightPack
    }

    /// Loads and grades the Earth textures off `@MainActor`, deduplicating concurrent requests.
    func loadTexturesAsync(isDark: Bool) async -> EarthTexturePack {
        if let existing = cachedTextures(isDark: isDark) {
            return existing
        }
        if isDark {
            if let task = darkTask { return await task.value }
            let task = Task.detached(priority: .userInitiated) {
                EarthTextureLoader.build(isDark: true)
            }
            darkTask = task
            let built = await task.value
            darkPack = built
            darkTask = nil
            return built
        } else {
            if let task = lightTask { return await task.value }
            let task = Task.detached(priority: .userInitiated) {
                EarthTextureLoader.build(isDark: false)
            }
            lightTask = task
            let built = await task.value
            lightPack = built
            lightTask = nil
            return built
        }
    }

    func textures(isDark: Bool) -> EarthTexturePack {
        if isDark {
            if let existing = darkPack { return existing }
            let built = EarthTextureLoader.build(isDark: true)
            darkPack = built
            return built
        } else {
            if let existing = lightPack { return existing }
            let built = EarthTextureLoader.build(isDark: false)
            lightPack = built
            return built
        }
    }
}

private enum EarthTextureLoader {
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    /// 2048x1024 stays >3x oversampled on iPhone/iPad globe cards while using 75% less
    /// RAM, GPU texture bandwidth, and CoreImage synthesis time than raw 4K.
    private static let maxTexturePixelSize = 2048

    static func build(isDark: Bool) -> EarthTexturePack {
        guard let dayRaw = loadBundledCGImage("earth_day"),
              let nightRaw = loadBundledCGImage("earth_night"),
              let specRaw = loadBundledCGImage("earth_specular")
        else {
            return fallbackProceduralPack(isDark: isDark)
        }

        let normalRaw = loadBundledCGImage("earth_normal")
        let roughness = buildRoughnessFromSpecular(specRaw)

        if isDark {
            let twilight = buildTwilightDiffuse(from: dayRaw, specular: specRaw)
            let cityLights = buildNightEmission(from: nightRaw)
            let flatNight = buildFlatNightMap(twilight: twilight, cityLights: cityLights)
            return EarthTexturePack(
                diffuse: twilight,
                normal: normalRaw,
                specular: specRaw,
                roughness: roughness,
                emission: cityLights,
                flatMap: flatNight
            )
        } else {
            let vividDay = buildVividDayDiffuse(from: dayRaw)
            return EarthTexturePack(
                diffuse: vividDay,
                normal: normalRaw,
                specular: specRaw,
                roughness: roughness,
                emission: nil,
                flatMap: vividDay
            )
        }
    }

    private static func loadBundledCGImage(_ name: String) -> CGImage? {
        let url = Bundle.main.url(forResource: name, withExtension: "jpg", subdirectory: "Earth")
            ?? Bundle.main.url(forResource: name, withExtension: "jpg")
        guard let url,
              let src = CGImageSourceCreateWithURL(url as CFURL, nil)
        else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: false,
            kCGImageSourceThumbnailMaxPixelSize: maxTexturePixelSize,
        ]
        if let thumb = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) {
            return thumb
        }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    private static func buildVividDayDiffuse(from day: CGImage) -> CGImage {
        let ci = CIImage(cgImage: day)
        guard let filter = CIFilter(name: "CIColorControls") else { return day }
        filter.setValue(ci, forKey: kCIInputImageKey)
        filter.setValue(1.12, forKey: kCIInputSaturationKey)
        filter.setValue(0.03, forKey: kCIInputBrightnessKey)
        filter.setValue(1.06, forKey: kCIInputContrastKey)
        guard let out = filter.outputImage,
              let rendered = ciContext.createCGImage(out, from: ci.extent)
        else { return day }
        return rendered
    }

    private static func buildTwilightDiffuse(from day: CGImage, specular: CGImage) -> CGImage {
        let dayCI = CIImage(cgImage: day)
        var specCI = CIImage(cgImage: specular)
        if specCI.extent.width != dayCI.extent.width || specCI.extent.height != dayCI.extent.height {
            let sx = dayCI.extent.width / max(1, specCI.extent.width)
            let sy = dayCI.extent.height / max(1, specCI.extent.height)
            specCI = specCI.transformed(by: CGAffineTransform(scaleX: sx, y: sy))
        }

        var graded = dayCI
        if let matrix = CIFilter(name: "CIColorMatrix") {
            matrix.setValue(dayCI, forKey: kCIInputImageKey)
            matrix.setValue(CIVector(x: 0.36, y: 0.0, z: 0.0, w: 0), forKey: "inputRVector")
            matrix.setValue(CIVector(x: 0.0, y: 0.48, z: 0.0, w: 0), forKey: "inputGVector")
            matrix.setValue(CIVector(x: 0.0, y: 0.0, z: 0.72, w: 0), forKey: "inputBVector")
            matrix.setValue(CIVector(x: 0.015, y: 0.032, z: 0.075, w: 0), forKey: "inputBiasVector")
            if let out = matrix.outputImage { graded = out }
        }

        if let oceanTint = CIFilter(name: "CIColorMatrix") {
            oceanTint.setValue(dayCI, forKey: kCIInputImageKey)
            oceanTint.setValue(CIVector(x: 0.12, y: 0.0, z: 0.0, w: 0), forKey: "inputRVector")
            oceanTint.setValue(CIVector(x: 0.0, y: 0.28, z: 0.0, w: 0), forKey: "inputGVector")
            oceanTint.setValue(CIVector(x: 0.0, y: 0.0, z: 0.58, w: 0), forKey: "inputBVector")
            oceanTint.setValue(CIVector(x: 0.010, y: 0.025, z: 0.062, w: 0), forKey: "inputBiasVector")
            if let oceanImg = oceanTint.outputImage,
               let blend = CIFilter(name: "CIBlendWithMask")
            {
                blend.setValue(oceanImg, forKey: kCIInputImageKey)
                blend.setValue(graded, forKey: kCIInputBackgroundImageKey)
                blend.setValue(specCI, forKey: kCIInputMaskImageKey)
                if let combined = blend.outputImage { graded = combined }
            }
        }

        return ciContext.createCGImage(graded, from: dayCI.extent) ?? day
    }

    private static func buildNightEmission(from night: CGImage) -> CGImage {
        let ci = CIImage(cgImage: night)
        var out = ci
        if let controls = CIFilter(name: "CIColorControls") {
            controls.setValue(ci, forKey: kCIInputImageKey)
            controls.setValue(1.42, forKey: kCIInputSaturationKey)
            controls.setValue(-0.03, forKey: kCIInputBrightnessKey)
            controls.setValue(1.48, forKey: kCIInputContrastKey)
            if let res = controls.outputImage { out = res }
        }
        return ciContext.createCGImage(out, from: ci.extent) ?? night
    }

    private static func buildRoughnessFromSpecular(_ spec: CGImage) -> CGImage {
        let ci = CIImage(cgImage: spec)
        guard let matrix = CIFilter(name: "CIColorMatrix") else { return spec }
        matrix.setValue(ci, forKey: kCIInputImageKey)
        matrix.setValue(CIVector(x: -0.58, y: 0, z: 0, w: 0), forKey: "inputRVector")
        matrix.setValue(CIVector(x: 0, y: -0.58, z: 0, w: 0), forKey: "inputGVector")
        matrix.setValue(CIVector(x: 0, y: 0, z: -0.58, w: 0), forKey: "inputBVector")
        matrix.setValue(CIVector(x: 0.88, y: 0.88, z: 0.88, w: 0), forKey: "inputBiasVector")
        guard let out = matrix.outputImage,
              let rendered = ciContext.createCGImage(out, from: ci.extent)
        else { return spec }
        return rendered
    }

    private static func buildFlatNightMap(twilight: CGImage, cityLights: CGImage) -> CGImage {
        let baseCI = CIImage(cgImage: twilight)
        var emitCI = CIImage(cgImage: cityLights)
        if emitCI.extent.width != baseCI.extent.width || emitCI.extent.height != baseCI.extent.height {
            let sx = baseCI.extent.width / max(1, emitCI.extent.width)
            let sy = baseCI.extent.height / max(1, emitCI.extent.height)
            emitCI = emitCI.transformed(by: CGAffineTransform(scaleX: sx, y: sy))
        }
        if let boost = CIFilter(name: "CIColorMatrix") {
            boost.setValue(emitCI, forKey: kCIInputImageKey)
            boost.setValue(CIVector(x: 1.55, y: 0, z: 0, w: 0), forKey: "inputRVector")
            boost.setValue(CIVector(x: 0, y: 1.45, z: 0, w: 0), forKey: "inputGVector")
            boost.setValue(CIVector(x: 0, y: 0, z: 1.25, w: 0), forKey: "inputBVector")
            if let boosted = boost.outputImage { emitCI = boosted }
        }
        guard let add = CIFilter(name: "CIAdditionCompositing") else { return twilight }
        add.setValue(emitCI, forKey: kCIInputImageKey)
        add.setValue(baseCI, forKey: kCIInputBackgroundImageKey)
        guard let out = add.outputImage,
              let rendered = ciContext.createCGImage(out, from: baseCI.extent)
        else { return twilight }
        return rendered
    }

    private static func fallbackProceduralPack(isDark: Bool) -> EarthTexturePack {
        let w = 512, h = 256
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(isDark
            ? CGColor(srgbRed: 0.08, green: 0.16, blue: 0.30, alpha: 1)
            : CGColor(srgbRed: 0.25, green: 0.52, blue: 0.82, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let img = ctx.makeImage()!
        return EarthTexturePack(diffuse: img, normal: nil, specular: img, roughness: img, emission: nil, flatMap: img)
    }
}
