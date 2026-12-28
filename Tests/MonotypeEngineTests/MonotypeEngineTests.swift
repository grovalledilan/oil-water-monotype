import Testing
import Metal
import simd
@testable import MonotypeEngine
@testable import MonotypeUI

@Suite("MonotypeEngine Phase 2 Physics & TiltController")
struct MonotypeEngineTests {

    // MARK: - Struct Layout Parity (Swift <-> Metal)

    @Test("Uniform byte strides match Metal static_asserts")
    func uniformByteStridesMatchMetalStaticAsserts() {
        #expect(MemoryLayout<PaperGenUniforms>.stride == 64)
        #expect(MemoryLayout<PourUniforms>.stride == 96)
        #expect(MemoryLayout<FluidStepUniforms>.stride == 96)
        #expect(MemoryLayout<StudioRenderUniforms>.stride == 96)
    }

    // MARK: - Kubelka-Munk Subtractive Optics

    @Test("Kubelka-Munk mixing: Phthalo Blue + Indian Yellow yields vivid green, not gray")
    func kubelkaMunkBlueAndYellowMakeGreen() {
        let whitePaper = SIMD3<Float>(0.96, 0.95, 0.92)
        let kMix = (PigmentCatalog.phthaloBlue.absorptionK + PigmentCatalog.indianYellow.absorptionK) * 0.45
        let sMix = (PigmentCatalog.phthaloBlue.scatteringS + PigmentCatalog.indianYellow.scatteringS) * 0.45

        let result = OilPigment.kubelkaMunkReflectance(background: whitePaper, kDepth: kMix, sDepth: sMix)
        // Green channel must clearly dominate both red and blue!
        #expect(result.y > result.x * 1.8)
        #expect(result.y > result.z * 1.8)
        #expect(result.y > 0.25)
    }

    @Test("Kubelka-Munk scattering: Titanium White covers dark background cleanly")
    func kubelkaMunkTitaniumWhiteScattersOverDark() {
        let darkBg = SIMD3<Float>(0.05, 0.05, 0.08)
        let result = OilPigment.kubelkaMunkReflectance(
            background: darkBg,
            kDepth: PigmentCatalog.titaniumWhite.absorptionK * 1.5,
            sDepth: PigmentCatalog.titaniumWhite.scatteringS * 1.5
        )
        #expect(result.x > 0.65)
        #expect(result.y > 0.65)
        #expect(result.z > 0.60)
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

        let sqPortrait = PaperConfiguration(format: .square30, orientation: .portrait)
        let sqLandscape = PaperConfiguration(format: .square30, orientation: .landscape)
        #expect(sqPortrait.effectiveWidthMM == 300)
        #expect(sqLandscape.effectiveWidthMM == 300)
        #expect(abs(sqPortrait.effectiveAspectRatio - 1.0) < 0.001)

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

        #expect(dimsA5.width % 16 == 0)
        #expect(dimsA5.height % 16 == 0)
        #expect(dimsA1.width % 16 == 0)
        #expect(dimsA1.height % 16 == 0)

        let mmA5 = a5.millimetersPerTexel(gridWidth: dimsA5.width)
        let mmA1 = a1.millimetersPerTexel(gridWidth: dimsA1.width)
        #expect(mmA1 > mmA5 * 3.5)
    }

    @Test("Default sheet is dry Oil Paper on rigid board; back-wetted adds subtle softness")
    func paperSupportModesAndDefaults() {
        let defaultPreset = PaperConfiguration.studioDefault
        #expect(defaultPreset.base == .oilPaper)
        #expect(defaultPreset.gsm == 300)
        #expect(defaultPreset.initialWetness == .dry)
        #expect(defaultPreset.supportMode == .rigidBoard)
        #expect(defaultPreset.effectiveBuckleFactor == 0.0)

        let backWet = PaperConfiguration(base: .oilPaper, supportMode: .backWettedSoft)
        #expect(backWet.effectiveBuckleFactor > 0.2)
        #expect(backWet.effectiveBuckleFactor < 0.5)

        let thinFreeCellulose = PaperConfiguration(format: .a2, base: .cellulose, gsm: 180, supportMode: .freeSheet)
        #expect(thinFreeCellulose.effectiveBuckleFactor > 0.5)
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

    @Test("Deadzone, S-curve micro-control, and max tilt clamp")
    func deadzoneCurveAndClamp() {
        let tuning = TiltTuning(deadzoneDegrees: 2.5, maxTiltDegrees: 45.0, linearityBlend: 0.35)

        let tremor = TiltMath.shapeTilt(rawDegrees: SIMD2<Float>(1.8, -1.2), tuning: tuning)
        #expect(tremor.degrees == .zero)
        #expect(tremor.gravity2D == .zero)

        let gentle = TiltMath.shapeTilt(rawDegrees: SIMD2<Float>(10.0, 0), tuning: tuning)
        #expect(gentle.degrees.x > 0.5)
        #expect(gentle.degrees.x < 10.0)

        let extreme = TiltMath.shapeTilt(rawDegrees: SIMD2<Float>(75.0, 0), tuning: tuning)
        #expect(abs(extreme.degrees.x - 45.0) < 0.05)
    }

    @Test("Auto-clutch freezes gravity in deviceMotion mode while allowing tilted desktop pours")
    @MainActor
    func tiltControllerAutoClutchBehavior() {
        let controller = TiltController()

        // Desktop virtual table stays active while pouring onto an intentionally tilted sheet
        controller.inputMode = .virtualTable
        controller.setVirtualTilt(degrees: SIMD2<Float>(25, 0))
        for _ in 0..<20 { _ = controller.step(dt: 1.0 / 60.0) }
        controller.setTouchDrawing(true)
        let deskTilt = controller.step(dt: 1.0 / 60.0)
        #expect(!deskTilt.isFrozen)
        #expect(deskTilt.gravity2D.x > 0.1)

        // Device Motion mode (iPhone/iPad) engages auto-clutch while touching canvas
        controller.inputMode = .deviceMotion
        let gRef = SIMD3<Float>(0, 0, -1)
        let gTilted = simd_normalize(SIMD3<Float>(0.45, 0, -0.89))
        controller.ingestMotionSample(gravity: gRef)
        controller.calibrateHorizon()
        controller.ingestMotionSample(gravity: gTilted)
        controller.setTouchDrawing(true)
        let frozenMotion = controller.step(dt: 1.0 / 60.0)
        #expect(frozenMotion.isFrozen)
        #expect(frozenMotion.gravity2D == .zero)

        controller.setTouchDrawing(false)
        for _ in 0..<15 { _ = controller.step(dt: 1.0 / 60.0) }
        #expect(!controller.currentTilt.isFrozen)
        #expect(controller.currentTilt.gravity2D.x > 0.1)
    }

    // MARK: - Headless Metal GPU Multi-Phase Fluid Physics Tests

    @Test("Press-and-hold emulsion pour grows puddle physically, imprints on dry paper, and blots with tissue")
    func metalMultiPhasePourGrowthImprintAndBlot() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            return
        }

        let sim = try FluidSimulation(device: device, paperConfig: .studioDefault)
        let recipe = PaintMixRecipe(
            pigment: PigmentCatalog.phthaloBlue,
            emulsionStyle: .oilIntoWaterVeil,
            waterInMixRatio: 0.70,
            oilConcentration: 0.55,
            nozzleRadiusMM: 12.0,
            flowRate: 1.2
        )

        // 1. Hold pointer completely stationary at center for 10 frames (~0.17s)
        var t: Float = 0
        let dt: Float = 1.0 / 60.0
        for i in 0..<10 {
            let pour = ActivePourInput(
                sheetUV: SIMD2<Float>(0.5, 0.5),
                pointerVelocityTexelsPerSec: .zero,
                holdDuration: Float(i) * dt,
                mode: .oilWaterMix,
                recipe: recipe
            )
            sim.stepSimulation(dt: dt, time: t, activePour: pour, substeps: 6, waitUntilCompleted: i == 9)
            t += dt
        }

        let waterEarly = try #require(sim.sampleTextureStats(layer: .water, centeredBoxSize: 256))
        let oilEarly = try #require(sim.sampleTextureStats(layer: .oil, centeredBoxSize: 256))
        let kEarly = try #require(sim.sampleTextureStats(layer: .mobileK, centeredBoxSize: 256))
        #expect(!waterEarly.hasNonFinite && !oilEarly.hasNonFinite && !kEarly.hasNonFinite)
        #expect(waterEarly.nonZeroCount > 100)
        #expect(oilEarly.nonZeroCount > 80)
        #expect(kEarly.meanR > 0.001) // Phthalo Blue strongly absorbs Red

        // 2. Continue holding stationary at the EXACT same spot for 35 more frames (~0.6s more)
        //    -> Hydrostatic pressure + Marangoni + radial impingement MUST physically expand the puddle!
        for i in 10..<45 {
            let pour = ActivePourInput(
                sheetUV: SIMD2<Float>(0.5, 0.5),
                pointerVelocityTexelsPerSec: .zero,
                holdDuration: Float(i) * dt,
                mode: .oilWaterMix,
                recipe: recipe
            )
            sim.stepSimulation(dt: dt, time: t, activePour: pour, substeps: 6, waitUntilCompleted: i == 44)
            t += dt
        }

        let waterLater = try #require(sim.sampleTextureStats(layer: .water, centeredBoxSize: 256))
        let oilLater = try #require(sim.sampleTextureStats(layer: .oil, centeredBoxSize: 256))
        #expect(!waterLater.hasNonFinite && !oilLater.hasNonFinite)
        #expect(waterLater.nonZeroCount > Int(Float(waterEarly.nonZeroCount) * 1.25))
        #expect(oilLater.nonZeroCount > Int(Float(oilEarly.nonZeroCount) * 1.20))

        // 3. Tilt the sheet so the puddle rolls across dry white paper -> must imprint onto depositK!
        let tilted = TiltVector(
            gravity2D: SIMD2<Float>(0.5, 0.0),
            tiltDegrees: SIMD2<Float>(30.0, 0.0),
            shakeImpulse: .zero,
            isFrozen: false
        )
        sim.updateControlState(tilt: tilted, physics: .studioDefault)
        for i in 0..<25 {
            sim.stepSimulation(dt: dt, time: t, activePour: nil, substeps: 6, waitUntilCompleted: i == 24)
            t += dt
        }

        let depositAfterRoll = try #require(sim.sampleTextureStats(layer: .depositK, centeredBoxSize: 256))
        #expect(!depositAfterRoll.hasNonFinite)
        #expect(depositAfterRoll.nonZeroCount > 100)
        #expect(depositAfterRoll.meanR > 0.0005)

        // 4. Tissue blot ("Салфетка") over center significantly reduces standing surface water
        let waterBeforeBlot = try #require(sim.sampleTextureStats(layer: .water, centeredBoxSize: 128))
        for i in 0..<12 {
            let blot = ActivePourInput(
                sheetUV: SIMD2<Float>(0.5, 0.5),
                holdDuration: Float(i) * dt,
                mode: .tissueBlot,
                recipe: recipe
            )
            sim.stepSimulation(dt: dt, time: t, activePour: blot, substeps: 4, waitUntilCompleted: i == 11)
            t += dt
        }
        let waterAfterBlot = try #require(sim.sampleTextureStats(layer: .water, centeredBoxSize: 128))
        #expect(!waterAfterBlot.hasNonFinite)
        #expect(waterAfterBlot.meanR < waterBeforeBlot.meanR * 0.7)
    }

    @Test("Yupo synthetic paper retains zero internal pore absorption when mirror-wet")
    func yupoHasZeroInternalAbsorption() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }

        let sim = try FluidSimulation(
            device: device,
            paperConfig: PaperConfiguration(base: .yupo, grain: .hotPress, initialWetness: .mirrorWet)
        )
        let yupoWater = try #require(sim.sampleTextureStats(layer: .water, centeredBoxSize: 64))
        #expect(!yupoWater.hasNonFinite)
        #expect(yupoWater.meanR > 0.5)
        #expect(abs(yupoWater.meanG) < 0.0001)
    }
}
