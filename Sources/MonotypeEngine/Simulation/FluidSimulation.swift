import Foundation
import CoreGraphics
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

/// Multi-phase GPU fluid simulation engine (Water + Non-Miscible Floating Oil Membrane
/// + 2nd-Order Sharp MacCormack Advection + 3D Sheet Creases/Corner Lifts + Kubelka-Munk Optics).
public final class FluidSimulation {
    public let device: MTLDevice
    public let commandQueue: MTLCommandQueue

    public private(set) var paperConfig: PaperConfiguration
    public private(set) var physicsParams: PhysicsParameters
    public private(set) var tilt: TiltVector = .flat
    public private(set) var sheetBend: SheetBendState = .flat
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
    private let advectPredictPipeline: MTLComputePipelineState
    private let advectCorrectPipeline: MTLComputePipelineState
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

    // MacCormack predictor scratch textures (eliminates numerical blur!)
    private var waterHat: MTLTexture?
    private var oilHat: MTLTexture?
    private var mobileKHat: MTLTexture?
    private var mobileSHat: MTLTexture?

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
        self.advectPredictPipeline = try shaders.makeComputePipeline(
            device: metalDevice,
            library: shaders.dynamicsLibrary,
            functionName: "advectPredict"
        )
        self.advectCorrectPipeline = try shaders.makeComputePipeline(
            device: metalDevice,
            library: shaders.dynamicsLibrary,
            functionName: "advectCorrectAndDeposit"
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

    /// Rebuilds GPU textures (if format changed) and regenerates paper substrate + clean fields.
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

            self.waterHat = try allocateTexture(width: dims.width, height: dims.height, label: "waterHat")
            self.oilHat = try allocateTexture(width: dims.width, height: dims.height, label: "oilHat")
            self.mobileKHat = try allocateTexture(width: dims.width, height: dims.height, label: "mobileKHat")
            self.mobileSHat = try allocateTexture(width: dims.width, height: dims.height, label: "mobileSHat")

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

    public func triggerWaterDrain(duration: Float = 1.4) {
        drainRemainingSeconds = max(drainRemainingSeconds, duration)
    }

    public func updateControlState(
        tilt: TiltVector,
        physics: PhysicsParameters,
        sheetBend: SheetBendState = .flat
    ) {
        self.tilt = tilt
        self.physicsParams = physics
        self.sheetBend = sheetBend
    }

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
            pointerIndicator: pointerInd,
            bend: sheetBend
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

        // 1. Continuous Press-and-Hold Emulsion Pour / Water / Tissue Blot
        if let pour = activePour,
           pour.sheetUV.x >= 0, pour.sheetUV.x <= 1,
           pour.sheetUV.y >= 0, pour.sheetUV.y <= 1,
           let wIn = waterSrc, let wOut = waterDst,
           let oIn = oilSrc, let oOut = oilDst,
           let mkIn = mobileKSrc, let mkOut = mobileKDst,
           let msIn = mobileSSrc, let msOut = mobileSDst {

            pourTickCounter &+= 1
            let rate = pour.recipe.flowRate * clampedDt

            let waterShare = max(0.15, min(0.95, pour.recipe.waterInMixRatio))
            let oilShare = max(0.12, 1.0 - waterShare * 0.62)
            let waterFlux: Float
            let oilFlux: Float
            let radialPush: Float

            switch pour.mode {
            case .oilWaterMix:
                waterFlux = 3.8 * waterShare * rate
                oilFlux = 2.9 * oilShare * rate
                radialPush = (105.0 + 75.0 * pour.recipe.flowRate) * (0.65 + 0.55 * waterShare)
            case .pureWater:
                waterFlux = 4.2 * rate
                oilFlux = 0.0
                radialPush = 120.0 * pour.recipe.flowRate
            case .tissueBlot:
                waterFlux = 2.8 * rate
                oilFlux = 0.0
                radialPush = 0.0
            }

            let radiusMM = (pour.mode == .tissueBlot)
                ? pour.recipe.nozzleRadiusMM * 1.95
                : pour.recipe.nozzleRadiusMM
            let radiusUV = radiusMM / paperConfig.effectiveHeightMM

            var pourUniforms = PourUniforms(
                gridWidth: gridWidth,
                gridHeight: gridHeight,
                centerUV: pour.sheetUV,
                pigmentK: pour.recipe.pigment.absorptionK,
                pigmentS: pour.recipe.pigment.scatteringS,
                heavyWeight: pour.recipe.pigment.sedimentationWeight,
                oilLooseness: pour.recipe.initialSolventFraction,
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
            swapFluidOnly()
        }

        // 2. Sharp 2nd-Order MacCormack Multi-Phase Sub-Steps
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
                bend: sheetBend,
                drainFactor: activeDrain,
                fastDryBoost: fastDry,
                time: time + Float(stepIdx) * subDt
            )

            // Pass A: Forces, Critical Tilt Gravity & 3D Crease Slopes
            if let wIn = waterSrc, let wOut = waterDst,
               let oIn = oilSrc, let oOut = oilDst,
               let dkIn = depositKSrc {
                encoder.setComputePipelineState(forceStepPipeline)
                encoder.setTexture(paperTex, index: 0)
                encoder.setTexture(wIn, index: 1)
                encoder.setTexture(wOut, index: 2)
                encoder.setTexture(oIn, index: 3)
                encoder.setTexture(oOut, index: 4)
                encoder.setTexture(dkIn, index: 5)
                encoder.setBytes(&stepUniforms, length: MemoryLayout<FluidStepUniforms>.stride, index: 0)
                dispatch2D(encoder: encoder, pipeline: forceStepPipeline, width: gridWidth, height: gridHeight)
                swapWaterOilOnly()
            }

            // Pass B1: MacCormack Forward Prediction (phi_hat)
            if let wIn = waterSrc, let wHat = waterHat,
               let oIn = oilSrc, let oHat = oilHat,
               let mkIn = mobileKSrc, let mkHat = mobileKHat,
               let msIn = mobileSSrc, let msHat = mobileSHat {
                encoder.setComputePipelineState(advectPredictPipeline)
                encoder.setTexture(wIn, index: 0)
                encoder.setTexture(wHat, index: 1)
                encoder.setTexture(oIn, index: 2)
                encoder.setTexture(oHat, index: 3)
                encoder.setTexture(mkIn, index: 4)
                encoder.setTexture(mkHat, index: 5)
                encoder.setTexture(msIn, index: 6)
                encoder.setTexture(msHat, index: 7)
                encoder.setBytes(&stepUniforms, length: MemoryLayout<FluidStepUniforms>.stride, index: 0)
                dispatch2D(encoder: encoder, pipeline: advectPredictPipeline, width: gridWidth, height: gridHeight)
            }

            // Pass B2: Sharp MacCormack Correction + Contact Rim Contour + Dry-Paper Imprinting
            if let wOrig = waterSrc, let wHat = waterHat, let wOut = waterDst,
               let oOrig = oilSrc, let oHat = oilHat, let oOut = oilDst,
               let mkOrig = mobileKSrc, let mkHat = mobileKHat, let mkOut = mobileKDst,
               let msOrig = mobileSSrc, let msHat = mobileSHat, let msOut = mobileSDst,
               let dkIn = depositKSrc, let dkOut = depositKDst,
               let dsIn = depositSSrc, let dsOut = depositSDst {
                encoder.setComputePipelineState(advectCorrectPipeline)
                encoder.setTexture(paperTex, index: 0)
                encoder.setTexture(wOrig, index: 1)
                encoder.setTexture(wHat, index: 2)
                encoder.setTexture(wOut, index: 3)
                encoder.setTexture(oOrig, index: 4)
                encoder.setTexture(oHat, index: 5)
                encoder.setTexture(oOut, index: 6)
                encoder.setTexture(mkOrig, index: 7)
                encoder.setTexture(mkHat, index: 8)
                encoder.setTexture(mkOut, index: 9)
                encoder.setTexture(msOrig, index: 10)
                encoder.setTexture(msHat, index: 11)
                encoder.setTexture(msOut, index: 12)
                encoder.setTexture(dkIn, index: 13)
                encoder.setTexture(dkOut, index: 14)
                encoder.setTexture(dsIn, index: 15)
                encoder.setTexture(dsOut, index: 16)
                encoder.setBytes(&stepUniforms, length: MemoryLayout<FluidStepUniforms>.stride, index: 0)
                dispatch2D(encoder: encoder, pipeline: advectCorrectPipeline, width: gridWidth, height: gridHeight)
                swapAllPingPong()
            }
        }

        encoder.endEncoding()
    }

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
        case .water: tex = waterSrc
        case .oil: tex = oilSrc
        case .mobileK: tex = mobileKSrc
        case .mobileS: tex = mobileSSrc
        case .depositK: tex = depositKSrc
        case .depositS: tex = depositSSrc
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

    /// Renders the current studio sheet offscreen into a `CGImage` (for export & visual verification).
    public func renderOffscreenImage(width: Int = 1024, height: Int = 1440, time: Float = 1.0) -> CGImage? {
        guard let paperTex = paperStaticTex,
              let waterTex = waterSrc,
              let oilTex = oilSrc,
              let mkTex = mobileKSrc,
              let msTex = mobileSSrc,
              let dkTex = depositKSrc,
              let dsTex = depositSSrc else {
            return nil
        }

        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: width,
            height: height,
            mipmapped: false
        )
        desc.usage = [.renderTarget, .shaderRead]
        desc.storageMode = .shared
        guard let targetTex = device.makeTexture(descriptor: desc),
              let commandBuffer = commandQueue.makeCommandBuffer() else {
            return nil
        }

        let rpd = MTLRenderPassDescriptor()
        rpd.colorAttachments[0].texture = targetTex
        rpd.colorAttachments[0].loadAction = .clear
        rpd.colorAttachments[0].storeAction = .store
        rpd.colorAttachments[0].clearColor = MTLClearColor(red: 0.11, green: 0.095, blue: 0.085, alpha: 1.0)

        let vpSize = SIMD2<Float>(Float(width), Float(height))
        let sheetRect = computeSheetRect(viewportSize: vpSize, insetsPx: SIMD4<Float>(36, 36, 36, 36))

        var uniforms = StudioRenderUniforms(
            viewportSize: vpSize,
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
            pointerIndicator: .zero,
            bend: sheetBend
        )

        if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: rpd) {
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
        }

        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()

        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let bytesPerRow = width * 4
        targetTex.getBytes(&bytes, bytesPerRow: bytesPerRow, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)

        let cs = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: bytesPerRow,
            space: cs,
            bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }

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
