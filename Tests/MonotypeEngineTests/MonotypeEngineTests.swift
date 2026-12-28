import Testing
import Metal
import simd
@testable import MonotypeEngine
@testable import MonotypeUI

@Suite("MonotypeEngine & TiltController")
struct MonotypeEngineTests {

    // MARK: - Struct Layout Parity (Swift <-> Metal)

    @Test("Uniform byte strides match Metal static_asserts")
    func uniformByteStridesMatchMetalStaticAsserts() {
        #expect(MemoryLayout<PaperGenUniforms>.stride == 64)
        #expect(MemoryLayout<WaterBrushUniforms>.stride == 48)
        #expect(MemoryLayout<StudioRenderUniforms>.stride == 80)
    }

    // MARK: - Paper Standards & Physical Scaling

    @Test("Fine-art paper standards, portrait/landscape orientation, and clamping")
    func fineArtPaperFormatsAndOrientation() {
        var config = PaperConfiguration(format: .fullImperial, orientation: .portrait)
        #expect(config.effectiveWidthMM == 560)
        #expect(config.effectiveHeightMM == 760)
        #expect(config.effectiveAspectRatio < 1.0)

        config.orientation = .landscape
        #expect(config.effectiveWidthMM == 760)
        #expect(config.effectiveHeightMM == 560)
        #expect(config.effectiveAspectRatio > 1.0)

        // Square format remains invariant across orientation toggle
        let sqPortrait = PaperConfiguration(format: .square30, orientation: .portrait)
        let sqLandscape = PaperConfiguration(format: .square30, orientation: .landscape)
        #expect(sqPortrait.effectiveWidthMM == 300)
        #expect(sqLandscape.effectiveWidthMM == 300)
        #expect(abs(sqPortrait.effectiveAspectRatio - 1.0) < 0.001)

        // Custom format clamps to sane physical range
        let clamped = PaperConfiguration(format: .custom(widthMM: 40, heightMM: 5000))
        #expect(clamped.effectiveWidthMM == 100)
        #expect(clamped.effectiveHeightMM == 1200)
    }

    @Test("Physical scale independence (mm/texel) across A5 vs A1")
    func physicalScaleIndependenceAcrossFormats() {
        let a5 = PaperConfiguration(format: .a5)
        let a1 = PaperConfiguration(format: .a1)

        let dimsA5 = a5.gridDimensions()
        let dimsA1 = a1.gridDimensions()

        // Multiples of 16 for Metal threadgroup efficiency
        #expect(dimsA5.width % 16 == 0)
        #expect(dimsA5.height % 16 == 0)
        #expect(dimsA1.width % 16 == 0)
        #expect(dimsA1.height % 16 == 0)

        // A1 spans far more millimeters per texel than A5 -> finer relative capillary pattern
        let mmA5 = a5.millimetersPerTexel(gridWidth: dimsA5.width)
        let mmA1 = a1.millimetersPerTexel(gridWidth: dimsA1.width)
        #expect(mmA1 > mmA5 * 3.5)
    }

    @Test("Rigid backing board underneath eliminates wet buckling")
    func rigidBackingBoardEliminatesBuckling() {
        let defaultPreset = PaperConfiguration.studioDefault
        #expect(defaultPreset.base == .oilPaper)
        #expect(defaultPreset.gsm == 300)
        #expect(defaultPreset.supportMode == .rigidBoard)
        #expect(defaultPreset.effectiveBuckleFactor == 0.0)

        let thinFreeCellulose = PaperConfiguration(
            format: .a2,
            base: .cellulose,
            gsm: 180,
            supportMode: .freeSheet
        )
        #expect(thinFreeCellulose.effectiveBuckleFactor > 0.5)

        let freeYupo = PaperConfiguration(
            format: .a2,
            base: .yupo,
            gsm: 200,
            supportMode: .freeSheet
        )
        #expect(freeYupo.effectiveBuckleFactor == 0.0)
    }

    @Test("Cold water has higher surface tension than warm water")
    func waterTemperatureSurfaceTensionTrend() {
        let cold = PhysicsParameters(waterTemperatureC: 5.0)
        let warm = PhysicsParameters(waterTemperatureC: 35.0)
        #expect(cold.waterSurfaceTensionMNm > warm.waterSurfaceTensionMNm)
    }

    // MARK: - TiltController & Predictability Math

    @Test("Horizon calibration cancels resting couch angle")
    func horizonCalibrationCancelsCouchRestingAngle() {
        let couchRef = simd_normalize(SIMD3<Float>(0, -0.7071, -0.7071))
        let zeroDeg = TiltMath.relativeTiltDegrees(currentGravity: couchRef, referenceGravity: couchRef)
        #expect(abs(zeroDeg.x) < 0.05)
        #expect(abs(zeroDeg.y) < 0.05)

        let tilted = simd_normalize(couchRef + SIMD3<Float>(sin(15.0 * .pi / 180.0), 0, 0))
        let deg = TiltMath.relativeTiltDegrees(currentGravity: tilted, referenceGravity: couchRef)
        #expect(deg.x > 10.0)
        #expect(deg.x < 20.0)
    }

    @Test("Upside-down calibration remains finite without NaN")
    func upsideDownReferenceProducesFiniteAngles() {
        let upsideDown = SIMD3<Float>(0, 0, 1)
        let deg = TiltMath.relativeTiltDegrees(currentGravity: upsideDown, referenceGravity: upsideDown)
        #expect(deg.x.isFinite && deg.y.isFinite)
        #expect(abs(deg.x) < 0.05)
        #expect(abs(deg.y) < 0.05)
    }

    @Test("Deadzone, S-curve micro-control, and max tilt clamp")
    func deadzoneCurveAndClamp() {
        let tuning = TiltTuning(deadzoneDegrees: 2.5, maxTiltDegrees: 45.0, linearityBlend: 0.35)

        // Hand tremor inside deadzone -> completely zero
        let tremor = TiltMath.shapeTilt(rawDegrees: SIMD2<Float>(1.8, -1.2), tuning: tuning)
        #expect(tremor.degrees == .zero)
        #expect(tremor.gravity2D == .zero)

        // Fine tilt slightly above deadzone -> gentle non-zero micro control
        let gentle = TiltMath.shapeTilt(rawDegrees: SIMD2<Float>(10.0, 0), tuning: tuning)
        #expect(gentle.degrees.x > 0.5)
        #expect(gentle.degrees.x < 10.0)

        // Extreme accidental flip (75°) -> softly clamped to maxTiltDegrees
        let extreme = TiltMath.shapeTilt(rawDegrees: SIMD2<Float>(75.0, 0), tuning: tuning)
        #expect(abs(extreme.degrees.x - 45.0) < 0.05)
        #expect(abs(extreme.gravity2D.x - sin(45.0 * .pi / 180.0)) < 0.005)
    }

    @Test("Shake gating rejects accidental Pencil taps but passes deliberate flicks")
    func shakeGatingRejectsPencilTap() {
        let tap = TiltMath.gateShakeImpulse(rawUserAccel2D: SIMD2<Float>(0.18, -0.10), thresholdG: 0.45)
        #expect(tap == .zero)

        let flick = TiltMath.gateShakeImpulse(rawUserAccel2D: SIMD2<Float>(0.95, 0.0), thresholdG: 0.45)
        #expect(flick.x > 0.4)
    }

    @Test("Auto-clutch freezes gravity while touching canvas and resumes on release")
    @MainActor
    func tiltControllerAutoClutchFreezesGravityWhileDrawing() {
        let controller = TiltController()
        controller.inputMode = .virtualTable
        controller.setVirtualTilt(degrees: SIMD2<Float>(25, 0))

        for _ in 0..<20 {
            _ = controller.step(dt: 1.0 / 60.0)
        }
        #expect(!controller.currentTilt.isFrozen)
        #expect(controller.currentTilt.gravity2D.x > 0.1)

        controller.setTouchDrawing(true)
        let frozenTilt = controller.step(dt: 1.0 / 60.0)
        #expect(frozenTilt.isFrozen)
        #expect(frozenTilt.gravity2D == .zero)

        controller.setTouchDrawing(false)
        let resumedTilt = controller.step(dt: 1.0 / 60.0)
        #expect(!resumedTilt.isFrozen)
        #expect(resumedTilt.gravity2D.x > 0.1)
    }

    // MARK: - Headless Metal GPU Pipeline Tests

    @Test("Metal shaders compile at runtime and generate valid paper and water fields")
    func metalShadersCompileAndGeneratePaperAndWater() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            // Skip cleanly on headless CI runners without a Metal GPU.
            return
        }

        let sim = try FluidSimulation(device: device, paperConfig: .studioDefault)
        let coldStats = try #require(sim.sampleTextureStats(isWater: false))
        #expect(!coldStats.hasNonFinite)
        #expect(coldStats.minR >= 0.0)
        #expect(coldStats.maxR <= 1.0)
        let coldSpread = coldStats.maxR - coldStats.minR

        // Rough grain exhibits wider elevation spread than Hot Press
        try sim.rebuildSheet(config: PaperConfiguration(base: .cotton, grain: .rough, initialWetness: .dry))
        let roughStats = try #require(sim.sampleTextureStats(isWater: false))
        #expect(!roughStats.hasNonFinite)
        let roughSpread = roughStats.maxR - roughStats.minR

        try sim.rebuildSheet(config: PaperConfiguration(base: .cotton, grain: .hotPress, initialWetness: .dry))
        let hotStats = try #require(sim.sampleTextureStats(isWater: false))
        let hotSpread = hotStats.maxR - hotStats.minR

        #expect(roughSpread > hotSpread)
        #expect(coldSpread > 0.05)

        // Dry paper starts with 0 surface water; water brush adds finite water
        let dryWaterBefore = try #require(sim.sampleTextureStats(isWater: true))
        #expect(abs(dryWaterBefore.meanR) < 0.0001)

        sim.applyWaterBrush(sheetUV: SIMD2<Float>(0.5, 0.5), radiusMM: 40.0, surfaceAmount: 0.5, internalAmount: 0.5)
        let dryWaterAfter = try #require(sim.sampleTextureStats(isWater: true))
        #expect(!dryWaterAfter.hasNonFinite)
        #expect(dryWaterAfter.meanR > 0.05)
        #expect(dryWaterAfter.meanG > 0.05)

        // Yupo synthetic paper has 0 internal pore absorption even when mirror-wet
        try sim.rebuildSheet(config: PaperConfiguration(base: .yupo, grain: .hotPress, initialWetness: .mirrorWet))
        let yupoWater = try #require(sim.sampleTextureStats(isWater: true))
        #expect(!yupoWater.hasNonFinite)
        #expect(yupoWater.meanR > 0.5)
        #expect(abs(yupoWater.meanG) < 0.0001)
    }
}
