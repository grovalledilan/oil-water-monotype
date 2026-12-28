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
    public let minR: Float
    public let maxR: Float
    public let hasNonFinite: Bool
}

/// Core Metal simulation engine for Oil-Water Monotype (Phase 1: Paper Substrate, Wetness & Optical Tilt).
public final class FluidSimulation {
    public let device: MTLDevice
    public let commandQueue: MTLCommandQueue

    public private(set) var paperConfig: PaperConfiguration
    public private(set) var physicsParams: PhysicsParameters
    public private(set) var tilt: TiltVector = .flat
    public private(set) var gridWidth: Int = 0
    public private(set) var gridHeight: Int = 0
    public private(set) var lastSheetRect: SIMD4<Float> = SIMD4<Float>(0.1, 0.05, 0.8, 0.9)

    private let shaders: ShaderLibrary
    private let paperGenPipeline: MTLComputePipelineState
    private let initWaterPipeline: MTLComputePipelineState
    private let waterBrushPipeline: MTLComputePipelineState
    private let renderPipeline: MTLRenderPipelineState

    private var paperStaticTex: MTLTexture?
    private var waterTexA: MTLTexture?
    private var waterTexB: MTLTexture?
    private var waterIndex: Int = 0
    private var brushStrokeCounter: UInt32 = 1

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
        self.initWaterPipeline = try shaders.makeComputePipeline(
            device: metalDevice,
            library: shaders.paperLibrary,
            functionName: "initializeWaterField"
        )
        self.waterBrushPipeline = try shaders.makeComputePipeline(
            device: metalDevice,
            library: shaders.paperLibrary,
            functionName: "applyWaterBrush"
        )

        let renderDesc = MTLRenderPipelineDescriptor()
        renderDesc.vertexFunction = shaders.rendererLibrary.makeFunction(name: "studioFullscreenVertex")
        renderDesc.fragmentFunction = shaders.rendererLibrary.makeFunction(name: "studioPaperFragment")
        renderDesc.colorAttachments[0].pixelFormat = colorPixelFormat
        self.renderPipeline = try metalDevice.makeRenderPipelineState(descriptor: renderDesc)

        try rebuildSheet(config: paperConfig)
    }

    public var currentWaterTexture: MTLTexture? {
        waterIndex == 0 ? waterTexA : waterTexB
    }

    public var currentPaperTexture: MTLTexture? {
        paperStaticTex
    }

    /// Rebuilds textures and regenerates paper substrate and initial wetness on GPU.
    public func rebuildSheet(config: PaperConfiguration, highDetail: Bool = false) throws {
        self.paperConfig = config
        let dims = config.gridDimensions(highDetail: highDetail)

        if dims.width != gridWidth || dims.height != gridHeight || paperStaticTex == nil {
            self.gridWidth = dims.width
            self.gridHeight = dims.height
            self.paperStaticTex = try allocateTexture(width: dims.width, height: dims.height, label: "paperStaticTex")
            self.waterTexA = try allocateTexture(width: dims.width, height: dims.height, label: "waterTexA")
            self.waterTexB = try allocateTexture(width: dims.width, height: dims.height, label: "waterTexB")
            self.waterIndex = 0
        }

        guard let paperTex = paperStaticTex,
              let waterTex = currentWaterTexture,
              let commandBuffer = commandQueue.makeCommandBuffer() else {
            return
        }

        var uniforms = PaperGenUniforms(config: config, gridWidth: gridWidth, gridHeight: gridHeight)

        if let encoder = commandBuffer.makeComputeCommandEncoder() {
            encoder.setComputePipelineState(paperGenPipeline)
            encoder.setTexture(paperTex, index: 0)
            encoder.setBytes(&uniforms, length: MemoryLayout<PaperGenUniforms>.stride, index: 0)
            dispatch2D(encoder: encoder, pipeline: paperGenPipeline, width: gridWidth, height: gridHeight)

            encoder.setComputePipelineState(initWaterPipeline)
            encoder.setTexture(paperTex, index: 0)
            encoder.setTexture(waterTex, index: 1)
            encoder.setBytes(&uniforms, length: MemoryLayout<PaperGenUniforms>.stride, index: 0)
            dispatch2D(encoder: encoder, pipeline: initWaterPipeline, width: gridWidth, height: gridHeight)
            encoder.endEncoding()
        }

        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
    }

    /// Updates live tilt vector and physics settings for the next rendered frame.
    public func updateControlState(tilt: TiltVector, physics: PhysicsParameters) {
        self.tilt = tilt
        self.physicsParams = physics
    }

    /// Applies local wetting or fine mist spray onto the paper sheet (in normalized sheet UV [0..1]).
    public func applyWaterBrush(
        sheetUV: SIMD2<Float>,
        radiusMM: Float = 18.0,
        surfaceAmount: Float = 0.22,
        internalAmount: Float = 0.28,
        isMist: Bool = false
    ) {
        guard sheetUV.x >= 0, sheetUV.x <= 1, sheetUV.y >= 0, sheetUV.y <= 1,
              let paperTex = paperStaticTex,
              let waterSrc = (waterIndex == 0 ? waterTexA : waterTexB),
              let waterDst = (waterIndex == 0 ? waterTexB : waterTexA),
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeComputeCommandEncoder() else {
            return
        }

        brushStrokeCounter &+= 1
        let radiusUV = radiusMM / paperConfig.effectiveHeightMM

        var uniforms = WaterBrushUniforms(
            gridWidth: gridWidth,
            gridHeight: gridHeight,
            centerUV: sheetUV,
            radiusUV: radiusUV,
            surfaceAmount: surfaceAmount,
            internalAmount: internalAmount,
            porosity: paperConfig.base.porosity,
            isMist: isMist,
            seed: paperConfig.seed &+ brushStrokeCounter &* 37
        )

        encoder.setComputePipelineState(waterBrushPipeline)
        encoder.setTexture(paperTex, index: 0)
        encoder.setTexture(waterSrc, index: 1)
        encoder.setTexture(waterDst, index: 2)
        encoder.setBytes(&uniforms, length: MemoryLayout<WaterBrushUniforms>.stride, index: 0)
        dispatch2D(encoder: encoder, pipeline: waterBrushPipeline, width: gridWidth, height: gridHeight)
        encoder.endEncoding()

        commandBuffer.commit()
        waterIndex = 1 - waterIndex
    }

    /// Computes normalized sheet rect inside viewport (leaving comfortable dark studio margin).
    public func computeSheetRect(viewportSize: SIMD2<Float>, marginFraction: Float = 0.055) -> SIMD4<Float> {
        let vpW = max(viewportSize.x, 1)
        let vpH = max(viewportSize.y, 1)
        let vpAspect = vpW / vpH
        let sheetAspect = paperConfig.effectiveAspectRatio

        let availW = 1.0 - 2.0 * marginFraction
        let availH = 1.0 - 2.0 * marginFraction

        let normW: Float
        let normH: Float
        if vpAspect > sheetAspect {
            normH = availH
            normW = normH * (sheetAspect / vpAspect)
        } else {
            normW = availW
            normH = normW * (vpAspect / sheetAspect)
        }

        let minX = (1.0 - normW) * 0.5
        let minY = (1.0 - normH) * 0.5
        return SIMD4<Float>(minX, minY, normW, normH)
    }

    /// Converts normalized viewport UV ([0..1], top-left origin) to sheet UV ([0..1]).
    public func viewportToSheetUV(_ viewportUV: SIMD2<Float>) -> SIMD2<Float>? {
        let rect = lastSheetRect
        let u = (viewportUV.x - rect.x) / max(rect.z, 1e-5)
        let v = (viewportUV.y - rect.y) / max(rect.w, 1e-5)
        guard u >= 0, u <= 1, v >= 0, v <= 1 else { return nil }
        return SIMD2<Float>(u, v)
    }

    /// Encodes the studio paper & wet specular render pass into an MTKView drawable.
    public func render(
        to drawable: CAMetalDrawable,
        renderPassDescriptor: MTLRenderPassDescriptor,
        viewportSize: SIMD2<Float>,
        time: Float
    ) {
        guard let paperTex = paperStaticTex,
              let waterTex = currentWaterTexture,
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: renderPassDescriptor) else {
            return
        }

        let sheetRect = computeSheetRect(viewportSize: viewportSize)
        self.lastSheetRect = sheetRect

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
            isFrozen: tilt.isFrozen,
            sheetRect: sheetRect
        )

        encoder.setRenderPipelineState(renderPipeline)
        encoder.setFragmentTexture(paperTex, index: 0)
        encoder.setFragmentTexture(waterTex, index: 1)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<StudioRenderUniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()

        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    /// Reads back a downsampled sample of a GPU texture for automated verification tests.
    public func sampleTextureStats(isWater: Bool) -> TextureStats? {
        guard let tex = isWater ? currentWaterTexture : paperStaticTex else { return nil }

        // Synchronize any in-flight GPU work before reading.
        if let cb = commandQueue.makeCommandBuffer() {
            cb.commit()
            cb.waitUntilCompleted()
        }

        let sampleW = min(tex.width, 64)
        let sampleH = min(tex.height, 64)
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
        var minR: Float = .greatestFiniteMagnitude
        var maxR: Float = -.greatestFiniteMagnitude
        var nonFinite = false
        let pixelCount = sampleW * sampleH

        for i in 0..<pixelCount {
            let r = Float(buffer[i * 4])
            let g = Float(buffer[i * 4 + 1])
            if !r.isFinite || !g.isFinite {
                nonFinite = true
                continue
            }
            sumR += r
            sumG += g
            minR = min(minR, r)
            maxR = max(maxR, r)
        }

        return TextureStats(
            meanR: sumR / Float(pixelCount),
            meanG: sumG / Float(pixelCount),
            minR: minR,
            maxR: maxR,
            hasNonFinite: nonFinite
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
