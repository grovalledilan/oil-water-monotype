import Foundation
import Metal
import MetalKit
import simd

public enum FluidSimulationError: Error, LocalizedError {
    case metalUnavailable
    case commandQueueFailed
    case textureAllocationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .metalUnavailable:
            return "Устройство Metal недоступно на данной системе."
        case .commandQueueFailed:
            return "Не удалось создать MTLCommandQueue."
        case .textureAllocationFailed(let name):
            return "Не удалось выделить GPU-текстуру: \(name)"
        }
    }
}

/// Summary statistics from GPU textures (used by automated physics tests).
public struct TextureStats: Sendable {
    public let meanR: Float
    public let meanG: Float
    public let meanB: Float
    public let minR: Float
    public let maxR: Float
    public let nonZeroCount: Int
    public let hasNonFinite: Bool
}

/// Describes an active press-and-hold pouring state evaluated every simulation frame.
public struct ActivePourInput: Equatable, Sendable {
    public var sheetUV: SIMD2<Float>
    public var pointerVelocityTexelsPerSec: SIMD2<Float>
    public var holdDuration: Float
    public var mode: PourKernelMode
    public var recipe: PaintMixRecipe

    public init(
        sheetUV: SIMD2<Float>,
        pointerVelocityTexelsPerSec: SIMD2<Float> = .zero,
        holdDuration: Float = 0,
        mode: PourKernelMode = .oilWaterMix,
        recipe: PaintMixRecipe = .studioDefault
    ) {
        self.sheetUV = sheetUV
        self.pointerVelocityTexelsPerSec = pointerVelocityTexelsPerSec
        self.holdDuration = holdDuration
        self.mode = mode
        self.recipe = recipe
    }
}

/// Multi-phase GPU fluid simulation engine (Water + Oil+Solvent + Kubelka-Munk Pigments + Paper Substrate).
public final class FluidSimulation {
    public let device: MTLDevice
    public let commandQueue: MTLCommandQueue

    public private(set) var paperConfig: PaperConfiguration
    public private(set) var physicsParams: PhysicsParameters
    public private(set) var tilt: TiltVector = .flat
    public private(set) var gridWidth: Int = 0
    public private(set) var gridHeight: Int = 0
    public private(set) var lastSheetRect: SIMD4<Float> = SIMD4<Float>(0.2, 0.08, 0.6, 0.84)

    public var isFastDrying: Bool = false
    private var drainRemainingSeconds: Float = 0.0
    private var pourTickCounter: UInt32 = 1

    private let shaders: ShaderLibrary
    private let paperGenPipeline: MTLComputePipelineState
    private let initFluidPipeline: MTLComputePipelineState
    private let pourPipeline: MTLComputePipelineState
    private let forceStepPipeline: MTLComputePipelineState
    private let advectDepositPipeline: MTLComputePipelineState
    private let renderPipeline: MTLRenderPipelineState

    // Static paper substrate
    private var paperStaticTex: MTLTexture?

    // Ping-pong dynamic fluid & pigment textures (RGBA16Float)
    private var waterA: MTLTexture?
    private var waterB: MTLTexture?
    private var oilA: MTLTexture?
    private var oilB: MTLTexture?
    private var mobileKA: MTLTexture?
    private var mobileKB: MTLTexture?
    private var mobileSA: MTLTexture?
    private var mobileSB: MTLTexture?
    private var depositKA: MTLTexture?
    private var depositKB: MTLTexture?
    private var depositSA: MTLTexture?
    private var depositSB: MTLTexture?

    private var waterOilPing: Int = 0
    private var mobilePing: Int = 0
    private var depositPing: Int = 0

    public init(
        device: MTLDevice? = MTLCreateSystemDefaultDevice(),
        paperConfig: PaperConfiguration = .studioDefault,
        physicsParams: PhysicsParameters = .studioDefault,
        colorPixelFormat: MTLPixelFormat = .bgra8Unorm
    ) throws {
        guard let metalDevice = device else {
            throw FluidSimulationError.metalUnavailable
        }
        guard let queue = metalDevice.makeCommandQueue() else {
            throw FluidSimulationError.commandQueueFailed
        }

        self.device = metalDevice
        self.commandQueue = queue
        self.paperConfig = paperConfig
        self.physicsParams = physicsParams

        self.shaders = try ShaderLibrary(device: metalDevice)
        self.paperGenPipeline = try shaders.makeComputePipeline(
            device: metalDevice,
            library: shaders.paperLibrary,
            functionName: "generatePaperSubstrate"
        )
        self.initFluidPipeline = try shaders.makeComputePipeline(
            device: metalDevice,
            library: shaders.paperLibrary,
            functionName: "initializeFluidFields"
        )
        self.pourPipeline = try shaders.makeComputePipeline(
            device: metalDevice,
            library: shaders.dynamicsLibrary,
            functionName: "applyContinuousPour"
        )
        self.forceStepPipeline = try shaders.makeComputePipeline(
            device: metalDevice,
            library: shaders.dynamicsLibrary,
            functionName: "stepWaterAndOilForces"
        )
        self.advectDepositPipeline = try shaders.makeComputePipeline(
            device: metalDevice,
            library: shaders.dynamicsLibrary,
            functionName: "advectAndDeposit"
        )

        let renderDesc = MTLRenderPipelineDescriptor()
        renderDesc.vertexFunction = shaders.rendererLibrary.makeFunction(name: "studioFullscreenVertex")
        renderDesc.fragmentFunction = shaders.rendererLibrary.makeFunction(name: "studioPaperFragment")
        renderDesc.colorAttachments[0].pixelFormat = colorPixelFormat
        self.renderPipeline = try metalDevice.makeRenderPipelineState(descriptor: renderDesc)

        try rebuildSheet(config: paperConfig)
    }

    private var waterSrc: MTLTexture? { waterOilPing == 0 ? waterA : waterB }
    private var waterDst: MTLTexture? { waterOilPing == 0 ? waterB : waterA }
    private var oilSrc: MTLTexture? { waterOilPing == 0 ? oilA : oilB }
    private var oilDst: MTLTexture? { waterOilPing == 0 ? oilB : oilA }
    private var mobileKSrc: MTLTexture? { mobilePing == 0 ? mobileKA : mobileKB }
    private var mobileKDst: MTLTexture? { mobilePing == 0 ? mobileKB : mobileKA }
    private var mobileSSrc: MTLTexture? { mobilePing == 0 ? mobileSA : mobileSB }
    private var mobileSDst: MTLTexture? { mobilePing == 0 ? mobileSB : mobileSA }
    private var depositKSrc: MTLTexture? { depositPing == 0 ? depositKA : depositKB }
    private var depositKDst: MTLTexture? { depositPing == 0 ? depositKB : depositKA }
    private var depositSSrc: MTLTexture? { depositPing == 0 ? depositSA : depositSB }
    private var depositSDst: MTLTexture? { depositPing == 0 ? depositSB : depositSA }

    /// Rebuilds textures (if format changed) and regenerates paper substrate + clean wetness fields.
    public func rebuildSheet(config: PaperConfiguration, highDetail: Bool = false) throws {
        self.paperConfig = config
        self.drainRemainingSeconds = 0.0
        let dims = config.gridDimensions(highDetail: highDetail)

        if dims.width != gridWidth || dims.height != gridHeight || paperStaticTex == nil {
            self.gridWidth = dims.width
            self.gridHeight = dims.height
            self.paperStaticTex = try allocateTexture(width: dims.width, height: dims.height, label: "paperStaticTex")
            self.waterA = try allocateTexture(width: dims.width, height: dims.height, label: "waterA")
            self.waterB = try allocateTexture(width: dims.width, height: dims.height, label: "waterB")
            self.oilA = try allocateTexture(width: dims.width, height: dims.height, label: "oilA")
            self.oilB = try allocateTexture(width: dims.width, height: dims.height, label: "oilB")
            self.mobileKA = try allocateTexture(width: dims.width, height: dims.height, label: "mobileKA")
            self.mobileKB = try allocateTexture(width: dims.width, height: dims.height, label: "mobileKB")
            self.mobileSA = try allocateTexture(width: dims.width, height: dims.height, label: "mobileSA")
            self.mobileSB = try allocateTexture(width: dims.width, height: dims.height, label: "mobileSB")
            self.depositKA = try allocateTexture(width: dims.width, height: dims.height, label: "depositKA")
            self.depositKB = try allocateTexture(width: dims.width, height: dims.height, label: "depositKB")
            self.depositSA = try allocateTexture(width: dims.width, height: dims.height, label: "depositSA")
            self.depositSB = try allocateTexture(width: dims.width, height: dims.height, label: "depositSB")
            self.waterOilPing = 0
            self.mobilePing = 0
            self.depositPing = 0
        }

        guard let paperTex = paperStaticTex,
              let wA = waterA, let wB = waterB,
              let oA = oilA, let oB = oilB,
              let mkA = mobileKA, let mkB = mobileKB,
              let msA = mobileSA, let msB = mobileSB,
              let dkA = depositKA, let dkB = depositKB,
              let dsA = depositSA, let dsB = depositSB,
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeComputeCommandEncoder() else {
            return
        }

        var uniforms = PaperGenUniforms(config: config, gridWidth: gridWidth, gridHeight: gridHeight)

        encoder.setComputePipelineState(paperGenPipeline)
        encoder.setTexture(paperTex, index: 0)
        encoder.setBytes(&uniforms, length: MemoryLayout<PaperGenUniforms>.stride, index: 0)
        dispatch2D(encoder: encoder, pipeline: paperGenPipeline, width: gridWidth, height: gridHeight)

        // Initialize BOTH ping-pong halves so read/write swaps always start completely clean.
        encoder.setComputePipelineState(initFluidPipeline)
        encoder.setBytes(&uniforms, length: MemoryLayout<PaperGenUniforms>.stride, index: 0)

        encoder.setTexture(paperTex, index: 0)
        encoder.setTexture(wA, index: 1)
        encoder.setTexture(oA, index: 2)
        encoder.setTexture(mkA, index: 3)
        encoder.setTexture(msA, index: 4)
        encoder.setTexture(dkA, index: 5)
        encoder.setTexture(dsA, index: 6)
        dispatch2D(encoder: encoder, pipeline: initFluidPipeline, width: gridWidth, height: gridHeight)

        encoder.setTexture(paperTex, index: 0)
        encoder.setTexture(wB, index: 1)
        encoder.setTexture(oB, index: 2)
        encoder.setTexture(mkB, index: 3)
        encoder.setTexture(msB, index: 4)
        encoder.setTexture(dkB, index: 5)
        encoder.setTexture(dsB, index: 6)
        dispatch2D(encoder: encoder, pipeline: initFluidPipeline, width: gridWidth, height: gridHeight)

        encoder.endEncoding()
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        self.waterOilPing = 0
        self.mobilePing = 0
        self.depositPing = 0
    }

    /// Triggers a smooth water drain pulse to gently land floating oil patterns onto the paper fibers.
    public func triggerWaterDrain(duration: Float = 1.4) {
        drainRemainingSeconds = max(drainRemainingSeconds, duration)
    }

    public func updateControlState(tilt: TiltVector, physics: PhysicsParameters) {
        self.tilt = tilt
        self.physicsParams = physics
    }

    /// Advances the physics simulation by one frame (`dt`), optionally pouring continuously while held.
    /// Can be called headlessly in unit tests or paired with `render(...)`.
    public func stepSimulation(
        dt: Float,
        time: Float,
        activePour: ActivePourInput? = nil,
        substeps: Int = 6,
        waitUntilCompleted: Bool = false
    ) {
        guard let commandBuffer = commandQueue.makeCommandBuffer() else { return }
        encodeSimulationPasses(
            into: commandBuffer,
            dt: dt,
            time: time,
            activePour: activePour,
            substeps: substeps
        )
        commandBuffer.commit()
        if waitUntilCompleted {
            commandBuffer.waitUntilCompleted()
        }
    }

    /// Computes normalized sheet rect inside the open visible workspace (respecting open indie desk panels).
    /// `insets` = `(leftPt, topPt, rightPt, bottomPt)` in logical points scaled to drawable pixels.
    public func computeSheetRect(
        viewportSize: SIMD2<Float>,
        insetsPx: SIMD4<Float> = SIMD4<Float>(24, 24, 24, 24)
    ) -> SIMD4<Float> {
        let vpW = max(viewportSize.x, 1)
        let vpH = max(viewportSize.y, 1)

        let leftNorm = min(max(insetsPx.x / vpW, 0.02), 0.45)
        let topNorm = min(max(insetsPx.y / vpH, 0.02), 0.40)
        let rightNorm = min(max(insetsPx.z / vpW, 0.02), 0.45)
        let bottomNorm = min(max(insetsPx.w / vpH, 0.02), 0.40)

        let availW = max(1.0 - leftNorm - rightNorm, 0.15)
        let availH = max(1.0 - topNorm - bottomNorm, 0.15)
        let availAspect = (availW * vpW) / (availH * vpH)
        let sheetAspect = paperConfig.effectiveAspectRatio

        let normW: Float
        let normH: Float
        if availAspect > sheetAspect {
            normH = availH
            normW = normH * (sheetAspect * vpH / vpW)
        } else {
            normW = availW
            normH = normW * (vpW / (sheetAspect * vpH))
        }

        let minX = leftNorm + (availW - normW) * 0.5
        let minY = topNorm + (availH - normH) * 0.5
        return SIMD4<Float>(minX, minY, normW, normH)
    }

    public func viewportToSheetUV(_ viewportUV: SIMD2<Float>) -> SIMD2<Float>? {
        let rect = lastSheetRect
        let u = (viewportUV.x - rect.x) / max(rect.z, 1e-5)
        let v = (viewportUV.y - rect.y) / max(rect.w, 1e-5)
        guard u >= 0, u <= 1, v >= 0, v <= 1 else { return nil }
        return SIMD2<Float>(u, v)
    }

    /// Executes simulation step + full Kubelka-Munk studio render in a single command buffer.
    public func stepAndRender(
        to drawable: CAMetalDrawable,
        renderPassDescriptor: MTLRenderPassDescriptor,
        viewportSize: SIMD2<Float>,
        insetsPx: SIMD4<Float>,
        dt: Float,
        time: Float,
        activePour: ActivePourInput?
    ) {
        guard let commandBuffer = commandQueue.makeCommandBuffer() else { return }

        encodeSimulationPasses(
            into: commandBuffer,
            dt: dt,
            time: time,
            activePour: activePour,
            substeps: 6
        )

        guard let paperTex = paperStaticTex,
              let waterTex = waterSrc,
              let oilTex = oilSrc,
              let mkTex = mobileKSrc,
              let msTex = mobileSSrc,
              let dkTex = depositKSrc,
              let dsTex = depositSSrc,
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: renderPassDescriptor) else {
            commandBuffer.commit()
            return
        }

        let sheetRect = computeSheetRect(viewportSize: viewportSize, insetsPx: insetsPx)
        self.lastSheetRect = sheetRect

        var pointerInd = SIMD4<Float>.zero
        if let pour = activePour {
            let radUV = pour.recipe.nozzleRadiusMM / paperConfig.effectiveHeightMM
            pointerInd = SIMD4<Float>(pour.sheetUV.x, pour.sheetUV.y, radUV, 1.0)
        }

        var uniforms = StudioRenderUniforms(
            viewportSize: viewportSize,
            sheetAspect: paperConfig.effectiveAspectRatio,
            time: time,
            paperColor: paperConfig.base.baseColorRGB,
            wetDarkening: paperConfig.base.wetDarkening,
            tiltDegrees: tilt.tiltDegrees,
            gravity2D: tilt.gravity2D,
            grainAmplitude: paperConfig.effectiveGrainAmplitude,
            mmPerTexel: paperConfig.millimetersPerTexel(gridWidth: gridWidth),
            buckleFactor: paperConfig.effectiveBuckleFactor,
            oilBarrier: paperConfig.base.oilBarrier,
            sheetRect: sheetRect,
            pointerIndicator: pointerInd
        )

        encoder.setRenderPipelineState(renderPipeline)
        encoder.setFragmentTexture(paperTex, index: 0)
        encoder.setFragmentTexture(waterTex, index: 1)
        encoder.setFragmentTexture(oilTex, index: 2)
        encoder.setFragmentTexture(mkTex, index: 3)
        encoder.setFragmentTexture(msTex, index: 4)
        encoder.setFragmentTexture(dkTex, index: 5)
        encoder.setFragmentTexture(dsTex, index: 6)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<StudioRenderUniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()

        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    private func encodeSimulationPasses(
        into commandBuffer: MTLCommandBuffer,
        dt: Float,
        time: Float,
        activePour: ActivePourInput?,
        substeps: Int
    ) {
        let clampedDt = min(max(dt, 1.0 / 240.0), 1.0 / 24.0)
        let activeDrain: Float = drainRemainingSeconds > 0 ? 1.0 : 0.0
        drainRemainingSeconds = max(0, drainRemainingSeconds - clampedDt)
        let fastDry: Float = isFastDrying ? 18.0 : 1.0

        guard let paperTex = paperStaticTex,
              let encoder = commandBuffer.makeComputeCommandEncoder() else {
            return
        }

        // 1. Continuous Press-and-Hold Pouring Pass (injects water + oil+solvent+pigment every held frame!)
        if let pour = activePour,
           pour.sheetUV.x >= 0, pour.sheetUV.x <= 1,
           pour.sheetUV.y >= 0, pour.sheetUV.y <= 1,
           let wIn = waterSrc, let wOut = waterDst,
           let oIn = oilSrc, let oOut = oilDst,
           let mkIn = mobileKSrc, let mkOut = mobileKDst,
           let msIn = mobileSSrc, let msOut = mobileSDst {

            pourTickCounter &+= 1
            let rate = pour.recipe.flowRate * clampedDt

            // Water arrives TOGETHER with oil paint in oilWaterMix mode!
            let waterShare = max(0.05, min(0.95, pour.recipe.waterInMixRatio))
            let oilShare = max(0.10, 1.0 - waterShare * 0.65)
            let waterFlux: Float
            let oilFlux: Float
            let radialPush: Float

            switch pour.mode {
            case .oilWaterMix:
                waterFlux = 3.4 * waterShare * rate
                oilFlux = 2.8 * oilShare * rate
                radialPush = (66.0 + 52.0 * pour.recipe.flowRate) * (0.65 + 0.55 * waterShare)
            case .pureWater:
                waterFlux = 3.8 * rate
                oilFlux = 0.0
                radialPush = 78.0 * pour.recipe.flowRate
            case .tissueBlot:
                waterFlux = 2.6 * rate
                oilFlux = 0.0
                radialPush = 0.0
            case .solventDrop:
                waterFlux = 0.0
                oilFlux = 2.5 * rate
                radialPush = 92.0 * pour.recipe.flowRate
            }

            let radiusMM = (pour.mode == .tissueBlot)
                ? pour.recipe.nozzleRadiusMM * 1.9
                : pour.recipe.nozzleRadiusMM
            let radiusUV = radiusMM / paperConfig.effectiveHeightMM

            var pourUniforms = PourUniforms(
                gridWidth: gridWidth,
                gridHeight: gridHeight,
                centerUV: pour.sheetUV,
                pigmentK: pour.recipe.pigment.absorptionK,
                pigmentS: pour.recipe.pigment.scatteringS,
                heavyWeight: pour.recipe.pigment.sedimentationWeight,
                solventFraction: pour.recipe.initialSolventFraction,
                radiusUV: radiusUV,
                waterFlux: waterFlux,
                oilFlux: oilFlux,
                radialPush: radialPush,
                porosity: paperConfig.base.porosity,
                holdDuration: pour.holdDuration,
                mode: pour.mode,
                emulsionStyle: pour.recipe.emulsionStyle,
                oilConcentration: pour.recipe.oilConcentration,
                seed: paperConfig.seed &+ pourTickCounter &* 29,
                pointerVelocity: pour.pointerVelocityTexelsPerSec
            )

            encoder.setComputePipelineState(pourPipeline)
            encoder.setTexture(paperTex, index: 0)
            encoder.setTexture(wIn, index: 1)
            encoder.setTexture(wOut, index: 2)
            encoder.setTexture(oIn, index: 3)
            encoder.setTexture(oOut, index: 4)
            encoder.setTexture(mkIn, index: 5)
            encoder.setTexture(mkOut, index: 6)
            encoder.setTexture(msIn, index: 7)
            encoder.setTexture(msOut, index: 8)
            encoder.setBytes(&pourUniforms, length: MemoryLayout<PourUniforms>.stride, index: 0)
            dispatch2D(encoder: encoder, pipeline: pourPipeline, width: gridWidth, height: gridHeight)

            // Copy unchanged deposit textures conceptually by swapping only after full step;
            // to keep deposit ping aligned with fluid ping, swap ping for fluid AND synchronize deposit via copy?
            // Even cleaner: pour only modifies water/oil/mobileK/mobileS, so we encode 1 blit/copy?
            // Actually, we simply pass depositSrc -> depositDst during advectAndDeposit!
            // So after pour swaps ping, depositSrc must stay valid: therefore we keep deposit copy OR run pour in-place?
            // Wait: simpler & faster -> swap `ping` here, AND copy depositSrc -> depositDst? No: just keep a separate depositPing!
            swapFluidOnly()
        }

        // 2. Coupled Multi-Phase Fluid Sub-Steps
        let count = max(1, substeps)
        let subDt = clampedDt / Float(count)

        for stepIdx in 0..<count {
            var stepUniforms = FluidStepUniforms(
                gridWidth: gridWidth,
                gridHeight: gridHeight,
                dt: subDt,
                config: paperConfig,
                physics: physicsParams,
                tilt: tilt,
                drainFactor: activeDrain,
                fastDryBoost: fastDry,
                time: time + Float(stepIdx) * subDt
            )

            // Pass A: Forces & Velocities (waterSrc -> waterDst, oilSrc -> oilDst)
            if let wIn = waterSrc, let wOut = waterDst,
               let oIn = oilSrc, let oOut = oilDst,
               let mkIn = mobileKSrc, let dkIn = depositKSrc {
                encoder.setComputePipelineState(forceStepPipeline)
                encoder.setTexture(paperTex, index: 0)
                encoder.setTexture(wIn, index: 1)
                encoder.setTexture(wOut, index: 2)
                encoder.setTexture(oIn, index: 3)
                encoder.setTexture(oOut, index: 4)
                encoder.setTexture(mkIn, index: 5)
                encoder.setTexture(dkIn, index: 6)
                encoder.setBytes(&stepUniforms, length: MemoryLayout<FluidStepUniforms>.stride, index: 0)
                dispatch2D(encoder: encoder, pipeline: forceStepPipeline, width: gridWidth, height: gridHeight)
                swapWaterOilOnly()
            }

            // Pass B: Conservative Advection, Evaporation, Sedimentation & Deposition
            if let wIn = waterSrc, let wOut = waterDst,
               let oIn = oilSrc, let oOut = oilDst,
               let mkIn = mobileKSrc, let mkOut = mobileKDst,
               let msIn = mobileSSrc, let msOut = mobileSDst,
               let dkIn = depositKSrc, let dkOut = depositKDst,
               let dsIn = depositSSrc, let dsOut = depositSDst {
                encoder.setComputePipelineState(advectDepositPipeline)
                encoder.setTexture(paperTex, index: 0)
                encoder.setTexture(wIn, index: 1)
                encoder.setTexture(wOut, index: 2)
                encoder.setTexture(oIn, index: 3)
                encoder.setTexture(oOut, index: 4)
                encoder.setTexture(mkIn, index: 5)
                encoder.setTexture(mkOut, index: 6)
                encoder.setTexture(msIn, index: 7)
                encoder.setTexture(msOut, index: 8)
                encoder.setTexture(dkIn, index: 9)
                encoder.setTexture(dkOut, index: 10)
                encoder.setTexture(dsIn, index: 11)
                encoder.setTexture(dsOut, index: 12)
                encoder.setBytes(&stepUniforms, length: MemoryLayout<FluidStepUniforms>.stride, index: 0)
                dispatch2D(encoder: encoder, pipeline: advectDepositPipeline, width: gridWidth, height: gridHeight)
                swapAllPingPong()
            }
        }

        encoder.endEncoding()
    }

    // Independent ping-pong swaps keep every texture's read/write parity 100% exact without extra blits!
    private func swapFluidOnly() {
        waterOilPing = 1 - waterOilPing
        mobilePing = 1 - mobilePing
    }

    private func swapWaterOilOnly() {
        waterOilPing = 1 - waterOilPing
    }

    private func swapAllPingPong() {
        waterOilPing = 1 - waterOilPing
        mobilePing = 1 - mobilePing
        depositPing = 1 - depositPing
    }

    /// Reads back a region of any simulation texture for automated physics verification tests.
    public enum InspectionLayer: Sendable {
        case paper
        case water
        case oil
        case mobileK
        case mobileS
        case depositK
        case depositS
    }

    public func sampleTextureStats(layer: InspectionLayer, centeredBoxSize: Int = 128) -> TextureStats? {
        let tex: MTLTexture?
        switch layer {
        case .paper: tex = paperStaticTex
        case .water: tex = activeWaterTex
        case .oil: tex = activeOilTex
        case .mobileK: tex = activeMobileKTex
        case .mobileS: tex = activeMobileSTex
        case .depositK: tex = activeDepositKTex
        case .depositS: tex = activeDepositSTex
        }
        guard let tex else { return nil }

        if let cb = commandQueue.makeCommandBuffer() {
            cb.commit()
            cb.waitUntilCompleted()
        }

        let sampleW = min(tex.width, centeredBoxSize)
        let sampleH = min(tex.height, centeredBoxSize)
        let floatsPerPixel = 4
        var buffer = [Float16](repeating: 0, count: sampleW * sampleH * floatsPerPixel)
        let bytesPerRow = sampleW * floatsPerPixel * MemoryLayout<Float16>.stride

        let originX = (tex.width - sampleW) / 2
        let originY = (tex.height - sampleH) / 2
        let region = MTLRegionMake2D(originX, originY, sampleW, sampleH)

        buffer.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            tex.getBytes(base, bytesPerRow: bytesPerRow, from: region, mipmapLevel: 0)
        }

        var sumR: Float = 0
        var sumG: Float = 0
        var sumB: Float = 0
        var minR: Float = .greatestFiniteMagnitude
        var maxR: Float = -.greatestFiniteMagnitude
        var nonZero = 0
        var nonFinite = false
        let pixelCount = sampleW * sampleH

        for i in 0..<pixelCount {
            let r = Float(buffer[i * 4])
            let g = Float(buffer[i * 4 + 1])
            let b = Float(buffer[i * 4 + 2])
            let a = Float(buffer[i * 4 + 3])
            if !r.isFinite || !g.isFinite || !b.isFinite || !a.isFinite {
                nonFinite = true
                continue
            }
            if r > 0.005 || g > 0.005 || b > 0.005 {
                nonZero += 1
            }
            sumR += r
            sumG += g
            sumB += b
            minR = min(minR, r)
            maxR = max(maxR, r)
        }

        return TextureStats(
            meanR: sumR / Float(pixelCount),
            meanG: sumG / Float(pixelCount),
            meanB: sumB / Float(pixelCount),
            minR: minR,
            maxR: maxR,
            nonZeroCount: nonZero,
            hasNonFinite: nonFinite
        )
    }

    /// Backwards-compatible helper for Phase 1 paper/water checks.
    public func sampleTextureStats(isWater: Bool) -> TextureStats? {
        sampleTextureStats(layer: isWater ? .water : .paper, centeredBoxSize: 64)
    }

    private var activeWaterTex: MTLTexture? { waterOilPing == 0 ? waterA : waterB }
    private var activeOilTex: MTLTexture? { waterOilPing == 0 ? oilA : oilB }
    private var activeMobileKTex: MTLTexture? { mobilePing == 0 ? mobileKA : mobileKB }
    private var activeMobileSTex: MTLTexture? { mobilePing == 0 ? mobileSA : mobileSB }
    private var activeDepositKTex: MTLTexture? { depositPing == 0 ? depositKA : depositKB }
    private var activeDepositSTex: MTLTexture? { depositPing == 0 ? depositSA : depositSB }

    private func allocateTexture(width: Int, height: Int, label: String) throws -> MTLTexture {
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba16Float,
            width: width,
            height: height,
            mipmapped: false
        )
        desc.usage = [.shaderRead, .shaderWrite]
        desc.storageMode = .shared
        guard let tex = device.makeTexture(descriptor: desc) else {
            throw FluidSimulationError.textureAllocationFailed(label)
        }
        tex.label = label
        return tex
    }

    private func dispatch2D(
        encoder: MTLComputeCommandEncoder,
        pipeline: MTLComputePipelineState,
        width: Int,
        height: Int
    ) {
        let tgW = min(pipeline.threadExecutionWidth, 16)
        let tgH = max(1, min(pipeline.maxTotalThreadsPerThreadgroup / tgW, 16))
        let threadsPerGroup = MTLSize(width: tgW, height: tgH, depth: 1)
        let threadgroups = MTLSize(
            width: (width + tgW - 1) / tgW,
            height: (height + tgH - 1) / tgH,
            depth: 1
        )
        encoder.dispatchThreadgroups(threadgroups, threadsPerThreadgroup: threadsPerGroup)
    }
}
