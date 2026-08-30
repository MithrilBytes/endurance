import Foundation
import Oracle
import simd

/// The view scale s, in parsecs: the one scalar that governs navigation.
/// The scroll wheel edits it exponentially and every interpolation is an
/// exponential approach in log s, so the rate is constant per octave of
/// scale and the pull never slams near the target or crawls far from it.
public struct ViewScale: Sendable {
    public private(set) var current: Double
    public private(set) var target: Double

    public init(_ s: Double) {
        let clamped = ViewScale.clamp(s)
        current = clamped
        target = clamped
    }

    static func clamp(_ s: Double) -> Double {
        min(max(s, StarConstants.zoomClampMin.value), StarConstants.zoomClampMax.value)
    }

    /// One scroll detent multiplies the target by ZOOM_DETENT inward or its
    /// inverse outward; fractional detents scale in the exponent.
    public mutating func detents(_ notches: Double) {
        target = ViewScale.clamp(target * pow(StarConstants.zoomDetent.value, notches))
    }

    public mutating func jump(to s: Double) {
        target = ViewScale.clamp(s)
        current = target
    }

    /// Move only the target; the damped approach glides to it.
    public mutating func retarget(_ s: Double) {
        target = ViewScale.clamp(s)
    }

    /// Advance the damped approach and return the zoom progress this step:
    /// positive when zooming in, as the fraction of the remaining log
    /// distance covered, which is what the map pivot glide consumes.
    @discardableResult
    public mutating func step(dt: Double) -> Double {
        let halfLife = StarConstants.zoomDampMs.value / 1000
        let remain = exp2(-dt / halfLife)
        let logCurrent = log(current)
        let logTarget = log(target)
        let next = exp(logTarget + (logCurrent - logTarget) * remain)
        let progress = current > target ? (1 - remain) : 0
        current = next
        return progress
    }
}

/// Two camera modes sharing the scale. Flight pins the camera to the float
/// origin and flies; map orbits a pivot at distance s, gargantua's camera
/// verbatim. The world position is double precision and the renderer works
/// camera relative, the floating origin discipline.
public struct CameraRig: Sendable {
    public var mode: CameraMode
    public var scale: ViewScale

    /// Flight pose.
    public var position: SIMD3<Double>
    public var yaw: Double
    public var pitch: Double

    /// Map pose.
    public var pivot: SIMD3<Double>
    public var azimuth: Double
    public var elevation: Double

    public init(mode: CameraMode, position: SIMD3<Double>, scale: Double) {
        self.mode = mode
        self.scale = ViewScale(scale)
        self.position = position
        yaw = 0.6
        pitch = 0.1
        pivot = position + CameraRig.direction(yaw: 0.6, pitch: 0.1) * scale
        azimuth = 0.6 + .pi
        elevation = -0.1
        if mode == .map {
            self.position = pivot + CameraRig.orbitOffset(azimuth: azimuth, elevation: elevation) * scale
        }
    }

    static func direction(yaw: Double, pitch: Double) -> SIMD3<Double> {
        let c = cos(pitch)
        return SIMD3(c * cos(yaw), c * sin(yaw), sin(pitch))
    }

    static func orbitOffset(azimuth: Double, elevation: Double) -> SIMD3<Double> {
        let c = cos(elevation)
        return SIMD3(c * cos(azimuth), c * sin(azimuth), sin(elevation))
    }

    public var forward: SIMD3<Double> {
        switch mode {
        case .flight:
            return CameraRig.direction(yaw: yaw, pitch: pitch)
        case .map:
            return simd_normalize(pivot - position)
        }
    }

    public var right: SIMD3<Double> {
        let f = forward
        let r = simd_cross(f, SIMD3(0, 0, 1))
        let length = simd_length(r)
        // Looking straight up or down: keep a stable right from the yaw.
        guard length > 1e-9 else { return SIMD3(cos(yaw + .pi / 2), sin(yaw + .pi / 2), 0) }
        return r / length
    }

    public var up: SIMD3<Double> { simd_cross(right, forward) }

    /// Drag: look in flight, orbit in map.
    public mutating func drag(deltaX: Double, deltaY: Double) {
        switch mode {
        case .flight:
            yaw -= deltaX * 0.005
            pitch = min(max(pitch - deltaY * 0.005, -1.5), 1.5)
        case .map:
            azimuth -= deltaX * 0.005
            elevation = min(max(elevation + deltaY * 0.005, -1.5), 1.5)
            position = pivot + CameraRig.orbitOffset(azimuth: azimuth, elevation: elevation) * scale.current
        }
    }

    /// Translate along the camera axes; speed is altitude, proportional to
    /// the view scale. In map mode this pans the pivot.
    public mutating func translate(axis: SIMD3<Double>, dt: Double, boost: Bool) {
        var speed = StarConstants.speedPerScale.value * scale.current * dt
        if boost { speed *= StarConstants.boostFactor.value }
        let step = (right * axis.x + up * axis.y + forward * axis.z) * speed
        switch mode {
        case .flight:
            position += step
        case .map:
            pivot += step
            position += step
        }
    }

    /// Advance the zoom damping; in map mode distance equals the damped
    /// scale, and while zooming in the pivot glides toward the pick, the
    /// re-aiming scroll.
    public mutating func step(dt: Double, pick: SIMD3<Double>?) {
        let progress = scale.step(dt: dt)
        if mode == .map {
            if progress > 0, let pick {
                pivot += (pick - pivot) * progress
            }
            position = pivot + CameraRig.orbitOffset(azimuth: azimuth, elevation: elevation) * scale.current
        }
    }

    /// F: focus the pick explicitly. In map the pivot jumps to it; in
    /// flight the camera turns toward it.
    public mutating func focus(on pick: SIMD3<Double>) {
        switch mode {
        case .flight:
            let offset = pick - position
            let distance = simd_length(offset)
            guard distance > 1e-9 else { return }
            yaw = atan2(offset.y, offset.x)
            pitch = asin(min(max(offset.z / distance, -1), 1))
        case .map:
            pivot = pick
            position = pivot + CameraRig.orbitOffset(azimuth: azimuth, elevation: elevation) * scale.current
        }
    }

    /// Mode toggle with no cut: flight to map plants the pivot at the pick,
    /// map to flight releases it with the pose unchanged.
    public mutating func toggleMode(pick: SIMD3<Double>?) {
        switch mode {
        case .flight:
            let target = pick ?? position + forward * scale.current
            pivot = target
            let offset = position - pivot
            let distance = max(simd_length(offset), StarConstants.zoomClampMin.value)
            azimuth = atan2(offset.y, offset.x)
            elevation = asin(min(max(offset.z / distance, -1), 1))
            scale.jump(to: distance)
            mode = .map
        case .map:
            let f = forward
            yaw = atan2(f.y, f.x)
            pitch = asin(min(max(f.z, -1), 1))
            mode = .flight
        }
    }

    /// Rotation only view matrix for camera relative positions, single
    /// precision at the very end.
    public func viewMatrix() -> float4x4 {
        let f = SIMD3<Float>(forward)
        let r = SIMD3<Float>(right)
        let u = SIMD3<Float>(up)
        return float4x4(columns: (
            SIMD4(r.x, u.x, -f.x, 0),
            SIMD4(r.y, u.y, -f.y, 0),
            SIMD4(r.z, u.z, -f.z, 0),
            SIMD4(0, 0, 0, 1)))
    }

    public func projectionMatrix(aspect: Float) -> float4x4 {
        let fovY = Float(StarConstants.fovYDegrees.value * .pi / 180)
        let y = 1 / tan(fovY * 0.5)
        let x = y / aspect
        // Depth is ignored by the star pass; the far plane exists only to
        // keep clip w positive in front of the camera.
        let far: Float = 2e9
        let near: Float = 0.01
        let range = far - near
        return float4x4(columns: (
            SIMD4(x, 0, 0, 0),
            SIMD4(0, y, 0, 0),
            SIMD4(0, 0, -far / range, -1),
            SIMD4(0, 0, -far * near / range, 0)))
    }
}
