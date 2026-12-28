import Foundation
import simd

/// Tunable physical parameters exposed in the optional "Pro-Physics" studio drawer.
public struct PhysicsParameters: Equatable, Sendable {
    /// Strength of Marangoni surface-tension spreading (solvent/oil over water).
    public var marangoniStrength: Float
    /// Cohesive force pulling thicker oil into crisp lenses and cells.
    public var cohesionStrength: Float
    /// Base viscosity of oil medium (0 = watery solvent, 0.45 = cream, 0.85 = honey).
    public var oilViscosity: Float
    /// Relative evaporation speed of volatile solvent (white spirit / turpentine).
    public var solventEvaporationRate: Float
    /// Relative evaporation speed of water.
    public var waterEvaporationRate: Float
    /// Overall gravitational tilt responsiveness.
    public var gravityScale: Float
    /// Water temperature in Celsius (colder water has slightly higher surface tension).
    public var waterTemperatureC: Float

    public init(
        marangoniStrength: Float = 1.0,
        cohesionStrength: Float = 1.0,
        oilViscosity: Float = 0.45,
        solventEvaporationRate: Float = 1.0,
        waterEvaporationRate: Float = 1.0,
        gravityScale: Float = 1.0,
        waterTemperatureC: Float = 20.0
    ) {
        self.marangoniStrength = marangoniStrength
        self.cohesionStrength = cohesionStrength
        self.oilViscosity = oilViscosity
        self.solventEvaporationRate = solventEvaporationRate
        self.waterEvaporationRate = waterEvaporationRate
        self.gravityScale = gravityScale
        self.waterTemperatureC = waterTemperatureC
    }

    /// Physical surface tension of water in mN/m (approx. 75.6 at 0°C down to 70.6 at 35°C).
    public var waterSurfaceTensionMNm: Float {
        let clampedT = max(0.0, min(40.0, waterTemperatureC))
        return 75.64 - 0.144 * clampedT
    }

    public static let studioDefault = PhysicsParameters()
}

/// Real-time tilt & impulse state delivered from TiltController to Metal simulation and renderer.
public struct TiltVector: Equatable, Sendable {
    /// Planar effective gravity vector in g-units: +x = tilt right, +y = tilt down (screen-space).
    public var gravity2D: SIMD2<Float>
    /// Calibrated tilt angles in degrees (x = roll left/right, y = pitch up/down) for UI & specular lighting.
    public var tiltDegrees: SIMD2<Float>
    /// High-pass deliberate flick/shake impulse in g-units.
    public var shakeImpulse: SIMD2<Float>
    /// True when gravity is frozen (Clutch active or manual Pause Tilt).
    public var isFrozen: Bool

    public init(
        gravity2D: SIMD2<Float> = .zero,
        tiltDegrees: SIMD2<Float> = .zero,
        shakeImpulse: SIMD2<Float> = .zero,
        isFrozen: Bool = false
    ) {
        self.gravity2D = gravity2D
        self.tiltDegrees = tiltDegrees
        self.shakeImpulse = shakeImpulse
        self.isFrozen = isFrozen
    }

    public static let flat = TiltVector()
}
