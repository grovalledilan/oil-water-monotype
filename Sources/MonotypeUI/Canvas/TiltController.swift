import Foundation
import Observation
import simd
import MonotypeEngine

#if os(iOS)
import CoreMotion
#endif

/// Input strategy for controlling paper sheet gravity tilt.
public enum TiltInputMode: String, CaseIterable, Identifiable, Sendable {
    case deviceMotion
    case virtualTable

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .deviceMotion: return "Живой лист (датчики)"
        case .virtualTable: return "Виртуальный стол"
        }
    }
}

/// Predictability & ergonomics parameters for tilt control.
public struct TiltTuning: Equatable, Sendable {
    /// Radial deadzone around calibrated horizon (degrees) eliminating hand tremor.
    public var deadzoneDegrees: Float
    /// Soft maximum tilt angle (degrees) preventing accidental spill when rotating device.
    public var maxTiltDegrees: Float
    /// Blend between quadratic fine-control curve (0) and linear response (1).
    public var linearityBlend: Float
    /// Low-pass cutoff frequency (Hz) smoothing jitter while staying responsive.
    public var smoothingCutoffHz: Float
    /// Minimum linear acceleration (g) to register as a deliberate shake/flick impulse.
    public var shakeThresholdG: Float
    /// Automatically pause gravity while finger/Apple Pencil is touching the canvas.
    public var autoPauseWhileDrawing: Bool

    public init(
        deadzoneDegrees: Float = 2.0,
        maxTiltDegrees: Float = 78.0,
        linearityBlend: Float = 0.55,
        smoothingCutoffHz: Float = 22.0,
        shakeThresholdG: Float = 0.42,
        autoPauseWhileDrawing: Bool = true
    ) {
        self.deadzoneDegrees = deadzoneDegrees
        self.maxTiltDegrees = maxTiltDegrees
        self.linearityBlend = linearityBlend
        self.smoothingCutoffHz = smoothingCutoffHz
        self.shakeThresholdG = shakeThresholdG
        self.autoPauseWhileDrawing = autoPauseWhileDrawing
    }

    public static let studioDefault = TiltTuning()
}

/// Pure, deterministic tilt math shared across iOS/iPadOS/macOS and verified by unit tests.
public enum TiltMath: Sendable {
    /// Rotates `currentGravity` into the calibrated reference frame where `referenceGravity` maps to `(0, 0, -1)`.
    /// Returns calibrated tilt angles in degrees `(rollX, pitchY)`.
    public static func relativeTiltDegrees(
        currentGravity: SIMD3<Float>,
        referenceGravity: SIMD3<Float>
    ) -> SIMD2<Float> {
        let curLen = simd_length(currentGravity)
        let refLen = simd_length(referenceGravity)
        guard curLen > 1e-5, refLen > 1e-5 else { return .zero }

        let gCur = currentGravity / curLen
        let gRef = referenceGravity / refLen
        let flatDown = SIMD3<Float>(0, 0, -1)

        let alignment = simd_dot(gRef, flatDown)
        let qCal: simd_quatf
        if alignment < -0.9995 {
            // Holding upside down facing ceiling: rotate 180° around X axis cleanly.
            qCal = simd_quatf(angle: .pi, axis: SIMD3<Float>(1, 0, 0))
        } else {
            qCal = simd_quatf(from: gRef, to: flatDown)
        }

        let rotated = qCal.act(gCur)
        let radToDeg: Float = 180.0 / .pi

        // Screen coordinates: +x right, +y down.
        let rollX = atan2(rotated.x, max(-rotated.z, 0.05)) * radToDeg
        let pitchY = atan2(-rotated.y, max(-rotated.z, 0.05)) * radToDeg
        return SIMD2<Float>(rollX, pitchY)
    }

    /// Applies radial deadzone, soft max clamp, and precision S-curve mapping to raw tilt angles.
    public static func shapeTilt(
        rawDegrees: SIMD2<Float>,
        tuning: TiltTuning
    ) -> (degrees: SIMD2<Float>, gravity2D: SIMD2<Float>) {
        let radius = simd_length(rawDegrees)
        let deadzone = max(0, tuning.deadzoneDegrees)
        let maxTilt = max(deadzone + 5.0, tuning.maxTiltDegrees)

        guard radius > deadzone else {
            return (.zero, .zero)
        }

        let dir = rawDegrees / radius
        let normalized = min(max((radius - deadzone) / (maxTilt - deadzone), 0.0), 1.0)

        // Blend quadratic micro-control (3°..15°) with linear responsiveness.
        let linear = max(0.0, min(1.0, tuning.linearityBlend))
        let curved = (1.0 - linear) * (normalized * normalized) + linear * normalized

        let shapedMagDeg = curved * maxTilt
        let shapedRad = shapedMagDeg * (.pi / 180.0)
        let gravity2D = dir * sin(shapedRad)
        return (dir * shapedMagDeg, gravity2D)
    }

    /// Critically-damped exponential low-pass smoothing coefficient.
    public static func lowPassAlpha(dt: Float, cutoffHz: Float) -> Float {
        let safeDt = max(0.0001, min(dt, 0.1))
        let omega = 2.0 * Float.pi * max(0.5, cutoffHz)
        return 1.0 - exp(-omega * safeDt)
    }

    /// Gates accidental tap acceleration and passes only deliberate flick impulses.
    public static func gateShakeImpulse(
        rawUserAccel2D: SIMD2<Float>,
        thresholdG: Float
    ) -> SIMD2<Float> {
        let mag = simd_length(rawUserAccel2D)
        guard mag > thresholdG else { return .zero }
        let excess = min(mag - thresholdG, 1.5)
        return (rawUserAccel2D / mag) * excess
    }
}

/// Unified observable tilt controller for iOS/iPadOS (`CMDeviceMotion`) and macOS (virtual gimbal / keyboard).
@Observable
@MainActor
public final class TiltController {
    public var inputMode: TiltInputMode {
        didSet {
            handleInputModeChange()
        }
    }
    public var tuning: TiltTuning = .studioDefault
    public var isManuallyFrozen: Bool = false
    public private(set) var isTouchClutchActive: Bool = false
    public private(set) var currentTilt: TiltVector = .flat
    public var virtualTargetDegrees: SIMD2<Float> = .zero

    /// Latest raw 3D gravity vector from CoreMotion (used for horizon calibration).
    private var latestRawGravity: SIMD3<Float> = SIMD3<Float>(0, 0, -1)
    private var referenceGravity: SIMD3<Float> = SIMD3<Float>(0, 0, -1)
    private var hasCapturedInitialHorizon: Bool = false
    private var latestUserAccel2D: SIMD2<Float> = .zero

    private var filteredDegrees: SIMD2<Float> = .zero
    private var filteredShake: SIMD2<Float> = .zero

    #if os(iOS)
    private let motionManager = CMMotionManager()
    #endif

    public init() {
        #if os(iOS)
        self.inputMode = .deviceMotion
        #else
        self.inputMode = .virtualTable
        #endif
        handleInputModeChange()
    }

    public var isDeviceMotionSupported: Bool {
        #if os(iOS)
        return motionManager.isDeviceMotionAvailable
        #else
        return false
        #endif
    }

    public var isEffectivelyFrozen: Bool {
        let motionClutch = (inputMode == .deviceMotion) && tuning.autoPauseWhileDrawing && isTouchClutchActive
        return isManuallyFrozen || motionClutch
    }

    /// Captures the user's comfortable resting pose as 0° flat (or resets virtual table to flat).
    public func calibrateHorizon() {
        switch inputMode {
        case .deviceMotion:
            referenceGravity = latestRawGravity
            hasCapturedInitialHorizon = true
            filteredDegrees = .zero
        case .virtualTable:
            virtualTargetDegrees = .zero
        }
    }

    /// Immediately levels the virtual table to horizontal 0°.
    public func levelFlat() {
        virtualTargetDegrees = .zero
        filteredDegrees = .zero
        filteredShake = .zero
    }

    /// Sets virtual tilt directly in degrees (used by 2D Gimbal Puck).
    public func setVirtualTilt(degrees: SIMD2<Float>) {
        let limit = tuning.maxTiltDegrees
        let r = simd_length(degrees)
        if r > limit, r > 1e-5 {
            virtualTargetDegrees = (degrees / r) * limit
        } else {
            virtualTargetDegrees = degrees
        }
    }

    /// Incrementally nudges virtual tilt (used by macOS keyboard arrows / WASD).
    public func nudgeVirtualTilt(deltaDegrees: SIMD2<Float>) {
        setVirtualTilt(degrees: virtualTargetDegrees + deltaDegrees)
    }

    /// Injects a sharp manual flick/surge impulse along the current tilt direction (or random if flat).
    public func triggerManualShakeImpulse() {
        let dir: SIMD2<Float>
        if simd_length(virtualTargetDegrees) > 2.0 {
            dir = simd_normalize(virtualTargetDegrees)
        } else {
            let angle = Float.random(in: 0..<(2 * .pi))
            dir = SIMD2<Float>(cos(angle), sin(angle))
        }
        filteredShake = dir * 1.25
    }

    /// Engages or releases automatic gravity clutch during pen/finger canvas interaction.
    public func setTouchDrawing(_ active: Bool) {
        isTouchClutchActive = active
    }

    /// Injects synthetic motion samples (useful for tests and simulator previews).
    public func ingestMotionSample(gravity: SIMD3<Float>, userAcceleration2D: SIMD2<Float> = .zero) {
        latestRawGravity = gravity
        if !hasCapturedInitialHorizon {
            referenceGravity = gravity
            hasCapturedInitialHorizon = true
        }
        latestUserAccel2D = userAcceleration2D
    }

    /// Advances smoothing filter and outputs the frame's `TiltVector`.
    @discardableResult
    public func step(dt: Float) -> TiltVector {
        let rawDegrees: SIMD2<Float>
        let rawShake: SIMD2<Float>

        switch inputMode {
        case .deviceMotion:
            rawDegrees = TiltMath.relativeTiltDegrees(
                currentGravity: latestRawGravity,
                referenceGravity: referenceGravity
            )
            rawShake = TiltMath.gateShakeImpulse(
                rawUserAccel2D: latestUserAccel2D,
                thresholdG: tuning.shakeThresholdG
            )
        case .virtualTable:
            rawDegrees = virtualTargetDegrees
            rawShake = .zero
        }

        let alpha = TiltMath.lowPassAlpha(dt: dt, cutoffHz: tuning.smoothingCutoffHz)
        filteredDegrees = filteredDegrees + (rawDegrees - filteredDegrees) * alpha
        filteredShake = filteredShake + (rawShake - filteredShake) * min(1.0, alpha * 1.5)

        let frozen = isEffectivelyFrozen
        if frozen {
            currentTilt = TiltVector(
                gravity2D: .zero,
                tiltDegrees: filteredDegrees,
                shakeImpulse: .zero,
                isFrozen: true
            )
        } else {
            let shaped = TiltMath.shapeTilt(rawDegrees: filteredDegrees, tuning: tuning)
            currentTilt = TiltVector(
                gravity2D: shaped.gravity2D,
                tiltDegrees: shaped.degrees,
                shakeImpulse: filteredShake,
                isFrozen: false
            )
        }
        return currentTilt
    }

    private func handleInputModeChange() {
        #if os(iOS)
        if inputMode == .deviceMotion, motionManager.isDeviceMotionAvailable {
            motionManager.deviceMotionUpdateInterval = 1.0 / 100.0
            hasCapturedInitialHorizon = false
            motionManager.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: .main) { [weak self] motion, _ in
                guard let motion else { return }
                let g = SIMD3<Float>(
                    Float(motion.gravity.x),
                    Float(motion.gravity.y),
                    Float(motion.gravity.z)
                )
                let ua = SIMD2<Float>(
                    Float(motion.userAcceleration.x),
                    Float(-motion.userAcceleration.y)
                )
                Task { @MainActor [weak self] in
                    self?.ingestMotionSample(gravity: g, userAcceleration2D: ua)
                }
            }
        } else {
            motionManager.stopDeviceMotionUpdates()
        }
        #endif
    }
}
