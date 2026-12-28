import SwiftUI
import MetalKit
import MonotypeEngine

/// Active direct-interaction tool on the studio paper sheet.
public enum CanvasTool: String, CaseIterable, Identifiable, Sendable {
    case oilWaterMix   // Primary: pours cold water + floating non-miscible oil emulsion continuously while held!
    case pureWater     // Additional clear water puddle / stream
    case tissueBlot    // Soft tissue paper / roll blotting standing water & softly lifting spots
    case tiltDrag      // Steep direct hand-tilt drag across the canvas

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .oilWaterMix: return "Эмульсия"
        case .pureWater: return "Доп. вода"
        case .tissueBlot: return "Салфетка"
        case .tiltDrag: return "Наклон"
        }
    }

    public var hint: String {
        switch self {
        case .oilWaterMix: return "Зажми и держи — льётся вода с плавающей плёнкой масла, пятно растёт"
        case .pureWater: return "Доливает чистую воду (расширяет лужу и двигает шёлковые прожилки)"
        case .tissueBlot: return "Промакивает стоячую воду, фиксирует отпечаток и мягко снимает излишки"
        case .tiltDrag: return "Резко тяни по листу, чтобы круто наклонить бумагу (до 78°)"
        }
    }

    public var systemImage: String {
        switch self {
        case .oilWaterMix: return "drop.halffull"
        case .pureWater: return "drop.fill"
        case .tissueBlot: return "doc.on.doc"
        case .tiltDrag: return "hand.draw.fill"
        }
    }

    public var pourKernelMode: PourKernelMode? {
        switch self {
        case .oilWaterMix: return .oilWaterMix
        case .pureWater: return .pureWater
        case .tissueBlot: return .tissueBlot
        case .tiltDrag: return nil
        }
    }
}

/// Shared coordinator managing the Metal multi-phase loop and continuous press-and-hold pouring.
@MainActor
public final class MetalCanvasCoordinator: NSObject, MTKViewDelegate {
    public let simulation: FluidSimulation?
    public let initError: String?
    public let tiltController: TiltController

    public var paperConfig: PaperConfiguration
    public var physicsParams: PhysicsParameters
    public var paintRecipe: PaintMixRecipe
    public var sheetBend: SheetBendState = .flat
    public var activeTool: CanvasTool = .oilWaterMix
    public var isFastDrying: Bool = false
    /// Content insets in logical points (left, top, right, bottom) keeping the paper framed cleanly among open desk panels.
    public var deskInsetsPt: SIMD4<Float> = SIMD4<Float>(246, 86, 180, 26)

    // Continuous press-and-hold state evaluated every GPU frame (even when pointer stops moving!)
    private var isPointerHolding: Bool = false
    private var heldViewportUV: SIMD2<Float> = .zero
    private var pointerVelocityUV: SIMD2<Float> = .zero
    private var holdDuration: Float = 0.0

    private var lastFrameTimestamp: CFTimeInterval = CACurrentMediaTime()
    private var elapsedTime: Float = 0
    private var lastResetToken: Int = 0
    private var lastDrainToken: Int = 0

    public init(
        paperConfig: PaperConfiguration,
        physicsParams: PhysicsParameters,
        paintRecipe: PaintMixRecipe,
        tiltController: TiltController
    ) {
        self.paperConfig = paperConfig
        self.physicsParams = physicsParams
        self.paintRecipe = paintRecipe
        self.tiltController = tiltController
        do {
            self.simulation = try FluidSimulation(
                paperConfig: paperConfig,
                physicsParams: physicsParams,
                colorPixelFormat: .bgra8Unorm
            )
            self.initError = nil
        } catch {
            self.simulation = nil
            self.initError = error.localizedDescription
        }
        super.init()
    }

    public func syncConfiguration(
        paperConfig: PaperConfiguration,
        physicsParams: PhysicsParameters,
        paintRecipe: PaintMixRecipe,
        sheetBend: SheetBendState,
        activeTool: CanvasTool,
        isFastDrying: Bool,
        deskInsetsPt: SIMD4<Float>,
        resetToken: Int,
        drainToken: Int
    ) {
        self.physicsParams = physicsParams
        self.paintRecipe = paintRecipe
        self.sheetBend = sheetBend
        self.activeTool = activeTool
        self.isFastDrying = isFastDrying
        self.deskInsetsPt = deskInsetsPt
        self.simulation?.isFastDrying = isFastDrying

        if drainToken != lastDrainToken {
            self.lastDrainToken = drainToken
            self.simulation?.triggerWaterDrain(duration: 1.5)
        }

        let needsRebuild = (paperConfig != self.paperConfig) || (resetToken != lastResetToken)
        if needsRebuild {
            self.paperConfig = paperConfig
            self.lastResetToken = resetToken
            try? simulation?.rebuildSheet(config: paperConfig)
        }
    }

    public func handlePointerDown(normalizedViewportPoint: SIMD2<Float>) {
        if activeTool == .tiltDrag {
            isPointerHolding = false
            tiltController.setTouchDrawing(false)
            return
        }
        isPointerHolding = true
        heldViewportUV = normalizedViewportPoint
        pointerVelocityUV = .zero
        holdDuration = 0.0
        tiltController.setTouchDrawing(true)
    }

    public func handlePointerDrag(normalizedViewportPoint: SIMD2<Float>, deltaViewport: SIMD2<Float>) {
        if activeTool == .tiltDrag {
            tiltController.nudgeVirtualTilt(deltaDegrees: deltaViewport * 140.0)
            return
        }
        isPointerHolding = true
        heldViewportUV = normalizedViewportPoint
        // Smooth velocity carry for graceful dragging; decays to 0 as soon as pointer stops moving while held!
        pointerVelocityUV = pointerVelocityUV * 0.5 + deltaViewport * 28.0
        tiltController.setTouchDrawing(true)
    }

    public func handlePointerUp() {
        isPointerHolding = false
        pointerVelocityUV = .zero
        holdDuration = 0.0
        tiltController.setTouchDrawing(false)
    }

    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    public func draw(in view: MTKView) {
        guard let sim = simulation,
              let drawable = view.currentDrawable,
              let rpd = view.currentRenderPassDescriptor else {
            return
        }

        let now = CACurrentMediaTime()
        let dt = Float(min(max(now - lastFrameTimestamp, 1.0 / 240.0), 1.0 / 24.0))
        lastFrameTimestamp = now
        elapsedTime += dt

        let tilt = tiltController.step(dt: dt)
        sim.updateControlState(tilt: tilt, physics: physicsParams, sheetBend: sheetBend)

        let vpSize = SIMD2<Float>(Float(view.drawableSize.width), Float(view.drawableSize.height))
        let scale: Float
        #if os(macOS)
        scale = Float(view.window?.backingScaleFactor ?? 2.0)
        #else
        scale = Float(view.contentScaleFactor)
        #endif
        let insetsPx = deskInsetsPt * scale

        // Build continuous hold-to-pour input every single frame while pointer/finger stays pressed!
        var activePour: ActivePourInput? = nil
        if isPointerHolding, let mode = activeTool.pourKernelMode {
            holdDuration += dt
            // Decay drag velocity rapidly when finger/mouse rests stationary on one spot
            pointerVelocityUV *= exp(-16.0 * dt)

            if let sheetUV = sim.viewportToSheetUV(heldViewportUV) {
                let velTexels = SIMD2<Float>(
                    pointerVelocityUV.x * Float(sim.gridWidth),
                    pointerVelocityUV.y * Float(sim.gridHeight)
                )
                activePour = ActivePourInput(
                    sheetUV: sheetUV,
                    pointerVelocityTexelsPerSec: velTexels,
                    holdDuration: holdDuration,
                    mode: mode,
                    recipe: paintRecipe
                )
            }
        }

        sim.stepAndRender(
            to: drawable,
            renderPassDescriptor: rpd,
            viewportSize: vpSize,
            insetsPx: insetsPx,
            dt: dt,
            time: elapsedTime,
            activePour: activePour
        )
    }
}

#if os(macOS)
import AppKit

final class InteractiveMTKView: MTKView {
    var onPointerDown: ((SIMD2<Float>) -> Void)?
    var onPointerDrag: ((SIMD2<Float>, SIMD2<Float>) -> Void)?
    var onPointerUp: (() -> Void)?
    private var lastNormalizedPoint: SIMD2<Float>?

    override var acceptsFirstResponder: Bool { true }

    private func normalizedPoint(for event: NSEvent) -> SIMD2<Float> {
        let local = convert(event.locationInWindow, from: nil)
        let w = max(Float(bounds.width), 1)
        let h = max(Float(bounds.height), 1)
        return SIMD2<Float>(Float(local.x) / w, 1.0 - Float(local.y) / h)
    }

    override func mouseDown(with event: NSEvent) {
        let pt = normalizedPoint(for: event)
        lastNormalizedPoint = pt
        onPointerDown?(pt)
    }

    override func mouseDragged(with event: NSEvent) {
        let pt = normalizedPoint(for: event)
        let delta = pt - (lastNormalizedPoint ?? pt)
        lastNormalizedPoint = pt
        onPointerDrag?(pt, delta)
    }

    override func mouseUp(with event: NSEvent) {
        lastNormalizedPoint = nil
        onPointerUp?()
    }
}

public struct MetalCanvasView: NSViewRepresentable {
    public let paperConfig: PaperConfiguration
    public let physicsParams: PhysicsParameters
    public let paintRecipe: PaintMixRecipe
    public let sheetBend: SheetBendState
    public let tiltController: TiltController
    public let activeTool: CanvasTool
    public let isFastDrying: Bool
    public let deskInsetsPt: SIMD4<Float>
    public let resetToken: Int
    public let drainToken: Int

    public init(
        paperConfig: PaperConfiguration,
        physicsParams: PhysicsParameters,
        paintRecipe: PaintMixRecipe,
        sheetBend: SheetBendState,
        tiltController: TiltController,
        activeTool: CanvasTool,
        isFastDrying: Bool,
        deskInsetsPt: SIMD4<Float>,
        resetToken: Int,
        drainToken: Int
    ) {
        self.paperConfig = paperConfig
        self.physicsParams = physicsParams
        self.paintRecipe = paintRecipe
        self.sheetBend = sheetBend
        self.tiltController = tiltController
        self.activeTool = activeTool
        self.isFastDrying = isFastDrying
        self.deskInsetsPt = deskInsetsPt
        self.resetToken = resetToken
        self.drainToken = drainToken
    }

    public func makeCoordinator() -> MetalCanvasCoordinator {
        MetalCanvasCoordinator(
            paperConfig: paperConfig,
            physicsParams: physicsParams,
            paintRecipe: paintRecipe,
            tiltController: tiltController
        )
    }

    public func makeNSView(context: Context) -> MTKView {
        let view = InteractiveMTKView(frame: .zero, device: context.coordinator.simulation?.device)
        view.colorPixelFormat = .bgra8Unorm
        view.clearColor = MTLClearColor(red: 0.11, green: 0.095, blue: 0.085, alpha: 1.0)
        view.preferredFramesPerSecond = 120
        view.isPaused = false
        view.enableSetNeedsDisplay = false
        view.delegate = context.coordinator
        view.onPointerDown = { [weak c = context.coordinator] pt in c?.handlePointerDown(normalizedViewportPoint: pt) }
        view.onPointerDrag = { [weak c = context.coordinator] pt, d in c?.handlePointerDrag(normalizedViewportPoint: pt, deltaViewport: d) }
        view.onPointerUp = { [weak c = context.coordinator] in c?.handlePointerUp() }
        return view
    }

    public func updateNSView(_ nsView: MTKView, context: Context) {
        context.coordinator.syncConfiguration(
            paperConfig: paperConfig,
            physicsParams: physicsParams,
            paintRecipe: paintRecipe,
            sheetBend: sheetBend,
            activeTool: activeTool,
            isFastDrying: isFastDrying,
            deskInsetsPt: deskInsetsPt,
            resetToken: resetToken,
            drainToken: drainToken
        )
    }
}
#elseif os(iOS)
import UIKit

final class InteractiveMTKView: MTKView {
    var onPointerDown: ((SIMD2<Float>) -> Void)?
    var onPointerDrag: ((SIMD2<Float>, SIMD2<Float>) -> Void)?
    var onPointerUp: (() -> Void)?
    private var lastNormalizedPoint: SIMD2<Float>?

    private func normalizedPoint(for touch: UITouch) -> SIMD2<Float> {
        let local = touch.location(in: self)
        let w = max(Float(bounds.width), 1)
        let h = max(Float(bounds.height), 1)
        return SIMD2<Float>(Float(local.x) / w, Float(local.y) / h)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        let pt = normalizedPoint(for: touch)
        lastNormalizedPoint = pt
        onPointerDown?(pt)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        let pt = normalizedPoint(for: touch)
        let delta = pt - (lastNormalizedPoint ?? pt)
        lastNormalizedPoint = pt
        onPointerDrag?(pt, delta)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        lastNormalizedPoint = nil
        onPointerUp?()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        lastNormalizedPoint = nil
        onPointerUp?()
    }
}

public struct MetalCanvasView: UIViewRepresentable {
    public let paperConfig: PaperConfiguration
    public let physicsParams: PhysicsParameters
    public let paintRecipe: PaintMixRecipe
    public let sheetBend: SheetBendState
    public let tiltController: TiltController
    public let activeTool: CanvasTool
    public let isFastDrying: Bool
    public let deskInsetsPt: SIMD4<Float>
    public let resetToken: Int
    public let drainToken: Int

    public init(
        paperConfig: PaperConfiguration,
        physicsParams: PhysicsParameters,
        paintRecipe: PaintMixRecipe,
        sheetBend: SheetBendState,
        tiltController: TiltController,
        activeTool: CanvasTool,
        isFastDrying: Bool,
        deskInsetsPt: SIMD4<Float>,
        resetToken: Int,
        drainToken: Int
    ) {
        self.paperConfig = paperConfig
        self.physicsParams = physicsParams
        self.paintRecipe = paintRecipe
        self.sheetBend = sheetBend
        self.tiltController = tiltController
        self.activeTool = activeTool
        self.isFastDrying = isFastDrying
        self.deskInsetsPt = deskInsetsPt
        self.resetToken = resetToken
        self.drainToken = drainToken
    }

    public func makeCoordinator() -> MetalCanvasCoordinator {
        MetalCanvasCoordinator(
            paperConfig: paperConfig,
            physicsParams: physicsParams,
            paintRecipe: paintRecipe,
            tiltController: tiltController
        )
    }

    public func makeUIView(context: Context) -> MTKView {
        let view = InteractiveMTKView(frame: .zero, device: context.coordinator.simulation?.device)
        view.colorPixelFormat = .bgra8Unorm
        view.clearColor = MTLClearColor(red: 0.11, green: 0.095, blue: 0.085, alpha: 1.0)
        view.preferredFramesPerSecond = 120
        view.isPaused = false
        view.enableSetNeedsDisplay = false
        view.delegate = context.coordinator
        view.onPointerDown = { [weak c = context.coordinator] pt in c?.handlePointerDown(normalizedViewportPoint: pt) }
        view.onPointerDrag = { [weak c = context.coordinator] pt, d in c?.handlePointerDrag(normalizedViewportPoint: pt, deltaViewport: d) }
        view.onPointerUp = { [weak c = context.coordinator] in c?.handlePointerUp() }
        return view
    }

    public func updateUIView(_ uiView: MTKView, context: Context) {
        context.coordinator.syncConfiguration(
            paperConfig: paperConfig,
            physicsParams: physicsParams,
            paintRecipe: paintRecipe,
            sheetBend: sheetBend,
            activeTool: activeTool,
            isFastDrying: isFastDrying,
            deskInsetsPt: deskInsetsPt,
            resetToken: resetToken,
            drainToken: drainToken
        )
    }
}
#endif
