import Foundation
import Metal
import Oracle
import simd

/// The CPU oracle for the render path: rasterizes the same arena vertices
/// and cascade splats the GPU draws, with the same projection, point
/// coverage rule and Gaussian weights, accumulating in double. The parity
/// and cascade goldens hold the GPU to this.
@MainActor
public enum OracleBake {
    /// Luminance channels of one face, row major, three doubles per pixel,
    /// and per pixel the largest radiance a rasterization knife edge could
    /// move: a splat square boundary within a sixteenth of a pixel of the
    /// pixel center, weighted by that fragment's actual contribution, where
    /// the GPU's subpixel tie rule may legitimately differ by one fragment.
    public static func face(_ face: Int, universe: Universe, position: SIMD3<Double>, size: Int,
                            includeStars: Bool = true, includeCascade: Bool = true) -> (image: [Double], edgeRisk: [Double]) {
        var image = [Double](repeating: 0, count: size * size * 3)
        var edgeRisk = [Double](repeating: 0, count: size * size)
        let tie = 0.0625
        let viewProjection = Universe.faceViewProjection(face)
        let starSigma = StarConstants.psfSigmaPx.value
        let cell = StarConstants.cellPc.value
        let exclusionRadius = Double(universe.configuration.viewRadius) * cell
        let pixelsPerRadian = FrameUniforms.pixelsPerRadian(viewportHeight: size, fovYDegrees: 90)

        func splat(world: SIMD3<Float>, radiance: SIMD3<Double>, sigma: Double, pointSize: Double) {
            let norm = 1.0 / (StarConstants.psfTruncation.value * 2.0 * .pi * sigma * sigma)
            // The vertex function culls a point whose center leaves
            // POINT_GUARD_NDC times the clip volume; a center within float
            // epsilon of that boundary can land on either side, so its whole
            // footprint is knife edge.
            let clip = viewProjection * SIMD4(world, 1)
            guard clip.w > 0 else { return }
            let ndc = SIMD3(clip.x, clip.y, clip.z) / clip.w
            guard ndc.z >= 0, ndc.z <= 1 else { return }
            let guardBand = StarConstants.pointGuardNdc.value
            let boundary = max(abs(Double(ndc.x)), abs(Double(ndc.y))) - guardBand
            let borderline = abs(boundary) < 1e-4
            if boundary > 0 && !borderline { return }
            let cx = (Double(ndc.x) * 0.5 + 0.5) * Double(size)
            let cy = (1.0 - (Double(ndc.y) * 0.5 + 0.5)) * Double(size)
            // Fragments whose centers fall inside the point square.
            let half = pointSize / 2
            let minX = max(Int((cx - half - 0.5).rounded(.up)), 0)
            let maxX = min(Int((cx + half - 0.5).rounded(.down)), size - 1)
            let minY = max(Int((cy - half - 0.5).rounded(.up)), 0)
            let maxY = min(Int((cy + half - 0.5).rounded(.down)), size - 1)
            guard minX <= maxX, minY <= maxY else { return }
            let lowTieX = max(Int((cx - half - 0.5 - tie).rounded(.up)), 0)
            let highTieX = min(Int((cx + half - 0.5 + tie).rounded(.down)), size - 1)
            let lowTieY = max(Int((cy - half - 0.5 - tie).rounded(.up)), 0)
            let highTieY = min(Int((cy + half - 0.5 + tie).rounded(.down)), size - 1)
            for py in lowTieY...highTieY {
                for px in lowTieX...highTieX {
                    let dx = Double(px) + 0.5 - cx
                    let dy = Double(py) + 0.5 - cy
                    let weight = norm * exp(-(dx * dx + dy * dy) / (2 * sigma * sigma))
                    let onEdge = borderline || abs(abs(dx) - half) < tie || abs(abs(dy) - half) < tie
                    if onEdge {
                        let stake = weight * max(radiance.x, max(radiance.y, radiance.z))
                        edgeRisk[py * size + px] = max(edgeRisk[py * size + px], stake)
                    }
                    guard px >= minX, px <= maxX, py >= minY, py <= maxY, boundary <= 0 else { continue }
                    let index = (py * size + px) * 3
                    image[index] += radiance.x * weight
                    image[index + 1] += radiance.y * weight
                    image[index + 2] += radiance.z * weight
                }
            }
        }

        let vertices = universe.streamer.arena.buffer.contents()
        let sortedSectors = universe.streamer.live.values.sorted {
            ($0.coordinate.x, $0.coordinate.y, $0.coordinate.z)
                < ($1.coordinate.x, $1.coordinate.y, $1.coordinate.z)
        }
        for sector in sortedSectors where sector.count > 0 && includeStars {
            let origin = SIMD3(Double(sector.coordinate.x), Double(sector.coordinate.y),
                               Double(sector.coordinate.z)) * cell - position
            let sectorFade = Float(universe.streamer.fade(of: sector, camera: position))
            let base = vertices.advanced(by: sector.range.offset).assumingMemoryBound(to: StarVertex.self)
            for i in 0..<sector.count {
                let star = base[i]
                let world = SIMD3<Float>(SIMD3(Double(star.px), Double(star.py), Double(star.pz)) + origin)
                let d = max(Double(simd_length(world)), StarConstants.dMinPc.value)
                var flux = StarConstants.kExposure.value * exp2(Double(star.log2Luminosity)) / (d * d)
                flux = min(flux, StarConstants.fluxClamp.value)
                let t = Double(sectorFade)
                if t < 1 {
                    flux = min(flux * t, t / max(1 - t, 1e-4))
                }
                let radiance = SIMD3(Double(star.cr), Double(star.cg), Double(star.cb)) * flux
                splat(world: world, radiance: radiance, sigma: starSigma,
                      pointSize: StarConstants.psfSupportSigmas.value * starSigma)
            }
        }

        let chroma = SIMD3(StarConstants.cascadeChromaR.value, StarConstants.cascadeChromaG.value,
                           StarConstants.cascadeChromaB.value)
        let gains = FrameUniforms.cascadeGains(mode: universe.configuration.mode)
        for splatCell in universe.cascadeStream.cells where includeCascade {
            let world = SIMD3<Float>(splatCell.center - position)
            let distance = Double(simd_length(world))
            let weight = splatCell.weight * Cascade.exclusion(distance: distance, radius: exclusionRadius)
            guard weight > 0 else { continue }
            let d = max(distance, splatCell.sizePc * 0.5)
            // Bakes run with stars on, so the near gain applies.
            let flux = min(StarConstants.kExposure.value * gains.near
                           * splatCell.power / (d * d) * weight,
                           StarConstants.fluxClamp.value)
            let apparentRadius = splatCell.sizePc * 0.5 / d
            var sigma = max(starSigma, StarConstants.cascadeSplatSigma.value * apparentRadius * pixelsPerRadian)
            sigma = min(sigma, StarConstants.splatSizeCapPx.value / StarConstants.psfSupportSigmas.value)
            let pointSize = StarConstants.psfSupportSigmas.value * sigma
            let peak = flux / (StarConstants.psfTruncation.value * 2.0 * .pi * sigma * sigma)
            guard peak >= StarConstants.splatCullLuma.value else { continue }
            splat(world: world, radiance: chroma * flux, sigma: sigma, pointSize: pointSize)
        }
        return (image, edgeRisk)
    }
}
