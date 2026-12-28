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

/// Uniforms for interactive water brush / mist spray in Phase 1 (48 bytes, 16-byte aligned).
public struct WaterBrushUniforms: Sendable {
    public var gridSize: SIMD2<UInt32>
    public var centerUV: SIMD2<Float>

    public var radiusUV: Float
    public var surfaceAmount: Float
    public var internalAmount: Float
    public var porosity: Float

    public var isMist: UInt32
    public var seed: UInt32
    public var pad0: Float = 0
    public var pad1: Float = 0

    public init(
        gridWidth: Int,
        gridHeight: Int,
        centerUV: SIMD2<Float>,
        radiusUV: Float,
        surfaceAmount: Float,
        internalAmount: Float,
        porosity: Float,
        isMist: Bool,
        seed: UInt32
    ) {
        self.gridSize = SIMD2<UInt32>(UInt32(gridWidth), UInt32(gridHeight))
        self.centerUV = centerUV
        self.radiusUV = radiusUV
        self.surfaceAmount = surfaceAmount
        self.internalAmount = internalAmount
        self.porosity = porosity
        self.isMist = isMist ? 1 : 0
        self.seed = seed
    }
}

/// Uniforms for StudioRenderer.metal (80 bytes, 16-byte aligned).
public struct StudioRenderUniforms: Sendable {
    public var viewportSize: SIMD2<Float>
    public var sheetAspect: Float
    public var time: Float

    public var paperColor: SIMD4<Float> // rgb = paper albedo, w = wetDarkening
    public var tiltDegrees: SIMD2<Float>
    public var gravity2D: SIMD2<Float>

    public var grainAmplitude: Float
    public var mmPerTexel: Float
    public var buckleFactor: Float
    public var isFrozen: Float

    public var sheetRect: SIMD4<Float> // x = minX, y = minY, z = width, w = height (normalized 0...1 viewport)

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
        isFrozen: Bool,
        sheetRect: SIMD4<Float>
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
        self.isFrozen = isFrozen ? 1.0 : 0.0
        self.sheetRect = sheetRect
    }
}
