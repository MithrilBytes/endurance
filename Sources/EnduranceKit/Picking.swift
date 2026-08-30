import Foundation
import Oracle
import simd

/// Picking: a deterministic CPU walk along the view ray. The nearest
/// rendered star within PICK_CONE_DEG wins, else the brightest cascade cell
/// the ray enters, else a point on the ray at the view scale; a click into a
/// void grabs air on purpose.
@MainActor
public enum Picking {
    public static func pick(origin: SIMD3<Double>, direction: SIMD3<Double>,
                            streamer: Streamer, cascadeCells: [CascadeCell],
                            viewScale: Double) -> SIMD3<Double> {
        let cone = StarConstants.pickConeDegrees.value * .pi / 180
        let cosCone = cos(cone)
        let cell = StarConstants.cellPc.value
        var bestDistance = Double.infinity
        var bestStar: SIMD3<Double>?
        let vertices = streamer.arena.buffer.contents()
        for sector in streamer.live.values where sector.count > 0 {
            let sectorOrigin = SIMD3(Double(sector.coordinate.x), Double(sector.coordinate.y),
                                     Double(sector.coordinate.z)) * cell
            // Prune: a sector whose center cone distance exceeds its radius
            // cannot hold a winner.
            let center = sectorOrigin + SIMD3(repeating: cell / 2) - origin
            let centerDistance = simd_length(center)
            let radius = cell * 0.87
            if centerDistance > radius {
                let along = simd_dot(center, direction)
                let lateral = (max(centerDistance * centerDistance - along * along, 0)).squareRoot()
                if along < -radius { continue }
                if lateral - radius > centerDistance * sin(cone) + radius { continue }
            }
            let base = vertices.advanced(by: sector.range.offset).assumingMemoryBound(to: StarVertex.self)
            for i in 0..<sector.count {
                let star = base[i]
                let world = sectorOrigin + SIMD3(Double(star.px), Double(star.py), Double(star.pz)) - origin
                let distance = simd_length(world)
                guard distance > 1e-9, distance < bestDistance else { continue }
                if simd_dot(world / distance, direction) >= cosCone {
                    bestDistance = distance
                    bestStar = world + origin
                }
            }
        }
        if let bestStar { return bestStar }

        // No star: the brightest cascade cell the ray enters.
        var bestBrightness = 0.0
        var bestCell: SIMD3<Double>?
        for splat in cascadeCells {
            let weight = splat.weight
            guard weight > 0 else { continue }
            let half = splat.sizePc / 2
            let low = splat.center - SIMD3(repeating: half) - origin
            let high = splat.center + SIMD3(repeating: half) - origin
            var tMin = 0.0
            var tMax = Double.infinity
            var hit = true
            for axis in 0..<3 {
                let d = direction[axis]
                if abs(d) < 1e-12 {
                    if low[axis] > 0 || high[axis] < 0 { hit = false; break }
                    continue
                }
                let t0 = low[axis] / d
                let t1 = high[axis] / d
                tMin = max(tMin, min(t0, t1))
                tMax = min(tMax, max(t0, t1))
            }
            guard hit, tMax >= tMin, tMax > 0 else { continue }
            let distance = max(simd_length(splat.center - origin), splat.sizePc * 0.5)
            let brightness = splat.power * weight / (distance * distance)
            if brightness > bestBrightness {
                bestBrightness = brightness
                bestCell = splat.center
            }
        }
        if let bestCell { return bestCell }
        return origin + direction * viewScale
    }
}
