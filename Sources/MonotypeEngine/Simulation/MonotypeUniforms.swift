import Foundation
import simd

/// Uniforms for PaperGenerator.metal (64 bytes, 16-byte aligned).
public struct PaperGenUniforms: Sendable {
    public var gridSize: SIMD2<UInt32>
    public var mmPerTexel: Float
    public var seed: UInt32

    public var grainAmplitude: Float
    public var featureSizeMM: Float
    public var porosity: Float
    public var oilBarrier: Float

    public var surfaceFriction: Float
    public var dragMultiplier: Float
    public var initialSurfaceWater: Float
    public var initialInternalWetness: Float

    public var buckleFactor: Float
    public var pad0: Float = 0
    public var pad1: Float = 0
    public var pad2: Float = 0

    public init(config: PaperConfiguration, gridWidth: Int, gridHeight: Int) {
        self.gridSize = SIMD2<UInt32>(UInt32(gridWidth), UInt32(gridHeight))
        self.mmPerTexel = config.millimetersPerTexel(gridWidth: gridWidth)
        self.seed = config.seed
        self.grainAmplitude = config.effectiveGrainAmplitude
        self.featureSizeMM = config.grain.featureSizeMM
        self.porosity = config.base.porosity
        self.oilBarrier = config.base.oilBarrier
        self.surfaceFriction = config.base.surfaceFriction
        self.dragMultiplier = config.grain.dragMultiplier
        self.initialSurfaceWater = config.initialWetness.surfaceWater
        self.initialInternalWetness = config.initialWetness.internalWetness * config.base.porosity
        self.buckleFactor = config.effectiveBuckleFactor
    }
}

/// Pouring / direct studio tool mode encoded into PourUniforms.mode.
public enum PourKernelMode: UInt32, Sendable {
    case oilWaterMix = 0   // Primary: cold water + thinned oil emulsion poured together!
    case pureWater = 1     // Additional pure water puddle / channel
    case tissueBlot = 2    // Soft tissue paper: absorbs excess standing water & locks/lifts oil print!
    case solventDrop = 3   // Pure odorless White Spirit drop (Marangoni crater / lace bloom)
}

/// Uniforms for continuous press-and-hold pouring & blotting kernel (96 bytes, 16-byte aligned).
public struct PourUniforms: Sendable {
    public var gridSize: SIMD2<UInt32>
    public var centerUV: SIMD2<Float>

    public var pigmentK: SIMD4<Float>     // rgb = K coeffs, w = heavy mineral sedimentation weight
    public var pigmentS: SIMD4<Float>     // rgb = S coeffs, w = initial solvent fraction

    public var radiusUV: Float
    public var waterFlux: Float           // volume of water added during this frame dt
    public var oilFlux: Float             // volume of oil+solvent added during this frame dt
    public var radialPush: Float          // outward impingement velocity magnitude

    public var porosity: Float
    public var holdDuration: Float        // seconds pointer has been held (enriches organic ring growth)
    public var mode: UInt32
    public var seed: UInt32

    public var pointerVelocity: SIMD2<Float> // directional drag momentum in texels/sec
    public var emulsionStyle: UInt32         // 0 = veil (oil into water), 1 = bubbles (water into oil)
    public var oilConcentration: Float       // 0..1 controls pigment richness (delicate veil vs bold dark)

    public init(
        gridWidth: Int,
        gridHeight: Int,
        centerUV: SIMD2<Float>,
        pigmentK: SIMD3<Float>,
        pigmentS: SIMD3<Float>,
        heavyWeight: Float,
        solventFraction: Float,
        radiusUV: Float,
        waterFlux: Float,
        oilFlux: Float,
        radialPush: Float,
        porosity: Float,
        holdDuration: Float,
        mode: PourKernelMode,
        emulsionStyle: EmulsionStyle,
        oilConcentration: Float,
        seed: UInt32,
        pointerVelocity: SIMD2<Float>
    ) {
        self.gridSize = SIMD2<UInt32>(UInt32(gridWidth), UInt32(gridHeight))
        self.centerUV = centerUV
        self.pigmentK = SIMD4<Float>(pigmentK.x, pigmentK.y, pigmentK.z, heavyWeight)
        self.pigmentS = SIMD4<Float>(pigmentS.x, pigmentS.y, pigmentS.z, solventFraction)
        self.radiusUV = radiusUV
        self.waterFlux = waterFlux
        self.oilFlux = oilFlux
        self.radialPush = radialPush
        self.porosity = porosity
        self.holdDuration = holdDuration
        self.mode = mode.rawValue
        self.emulsionStyle = emulsionStyle.rawValue
        self.oilConcentration = oilConcentration
        self.seed = seed
        self.pointerVelocity = pointerVelocity
    }
}

/// Uniforms for per-substep coupled water/oil dynamics & advection-deposition kernels (96 bytes).
public struct FluidStepUniforms: Sendable {
    public var gridSize: SIMD2<UInt32>
    public var dt: Float
    public var mmPerTexel: Float

    public var gravity2D: SIMD2<Float>
    public var shakeImpulse: SIMD2<Float>

    public var marangoniStrength: Float
    public var cohesionStrength: Float
    public var baseOilViscosity: Float
    public var surfaceTensionScale: Float  // normalized around 20°C water (~1.0)

    public var solventEvapRate: Float
    public var waterEvapRate: Float
    public var porosity: Float
    public var oilBarrier: Float

    public var grainAmplitude: Float
    public var buckleFactor: Float
    public var drainFactor: Float          // > 0 when user triggers "Слить воду"
    public var fastDryBoost: Float         // > 1 when user holds/triggers "Подсушить"

    public var time: Float
    public var seed: UInt32
    public var pad0: Float = 0
    public var pad1: Float = 0

    public init(
        gridWidth: Int,
        gridHeight: Int,
        dt: Float,
        config: PaperConfiguration,
        physics: PhysicsParameters,
        tilt: TiltVector,
        drainFactor: Float,
        fastDryBoost: Float,
        time: Float
    ) {
        self.gridSize = SIMD2<UInt32>(UInt32(gridWidth), UInt32(gridHeight))
        self.dt = dt
        self.mmPerTexel = config.millimetersPerTexel(gridWidth: gridWidth)
        self.gravity2D = tilt.gravity2D * physics.gravityScale
        self.shakeImpulse = tilt.shakeImpulse
        self.marangoniStrength = physics.marangoniStrength
        self.cohesionStrength = physics.cohesionStrength
        self.baseOilViscosity = physics.oilViscosity
        self.surfaceTensionScale = physics.waterSurfaceTensionMNm / 72.75
        self.solventEvapRate = physics.solventEvaporationRate
        self.waterEvapRate = physics.waterEvaporationRate
        self.porosity = config.base.porosity
        self.oilBarrier = config.base.oilBarrier
        self.grainAmplitude = config.effectiveGrainAmplitude
        self.buckleFactor = config.effectiveBuckleFactor
        self.drainFactor = drainFactor
        self.fastDryBoost = fastDryBoost
        self.time = time
        self.seed = config.seed
    }
}

/// Uniforms for StudioRenderer.metal (96 bytes, 16-byte aligned).
public struct StudioRenderUniforms: Sendable {
    public var viewportSize: SIMD2<Float>
    public var sheetAspect: Float
    public var time: Float

    public var paperColor: SIMD4<Float>     // rgb = dry paper albedo, a = wetDarkening
    public var tiltDegrees: SIMD2<Float>
    public var gravity2D: SIMD2<Float>

    public var grainAmplitude: Float
    public var mmPerTexel: Float
    public var buckleFactor: Float
    public var oilBarrier: Float

    public var sheetRect: SIMD4<Float>      // x = minX, y = minY, z = width, w = height (normalized viewport)
    public var pointerIndicator: SIMD4<Float> // xy = sheetUV, z = radiusUV, w = activeIntensity (0..1)

    public init(
        viewportSize: SIMD2<Float>,
        sheetAspect: Float,
        time: Float,
        paperColor: SIMD3<Float>,
        wetDarkening: Float,
        tiltDegrees: SIMD2<Float>,
        gravity2D: SIMD2<Float>,
        grainAmplitude: Float,
        mmPerTexel: Float,
        buckleFactor: Float,
        oilBarrier: Float,
        sheetRect: SIMD4<Float>,
        pointerIndicator: SIMD4<Float> = .zero
    ) {
        self.viewportSize = viewportSize
        self.sheetAspect = sheetAspect
        self.time = time
        self.paperColor = SIMD4<Float>(paperColor.x, paperColor.y, paperColor.z, wetDarkening)
        self.tiltDegrees = tiltDegrees
        self.gravity2D = gravity2D
        self.grainAmplitude = grainAmplitude
        self.mmPerTexel = mmPerTexel
        self.buckleFactor = buckleFactor
        self.oilBarrier = oilBarrier
        self.sheetRect = sheetRect
        self.pointerIndicator = pointerIndicator
    }
}
