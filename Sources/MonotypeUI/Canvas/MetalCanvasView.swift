import SwiftUI
import MetalKit
import MonotypeEngine

/// Active Phase 1 direct-touch tool on the paper sheet.
public enum CanvasTool: String, CaseIterable, Identifiable, Sendable {
    case waterBrush
    case mistSpray
    case tiltDrag

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .waterBrush: return "Кисть воды"
        case .mistSpray: return "Пульверизатор"
        case .tiltDrag: return "Наклон рукой"
        }
    }

    public var systemImage: String {
        switch self {
        case .waterBrush: return "drop.fill"
        case .mistSpray: return "sprinkler.and.droplets.fill"
        case .tiltDrag: return "hand.draw.fill"
        }
    }
}

/// Shared coordinator managing the Metal simulation lifecycle and MTKView draw loop.
@MainActor
public final class MetalCanvasCoordinator: NSObject, MTKViewDelegate {
    public let simulation: FluidSimulation?
    public let initError: String?
    public let tiltController: TiltController

    public var paperConfig: PaperConfiguration
    public var physicsParams: PhysicsParameters
    public var activeTool: CanvasTool = .waterBrush
    public var brushRadiusMM: Float = 22.0

    private var lastFrameTimestamp: CFTimeInterval = CACurrentMediaTime()
    private var elapsedTime: Float = 0
    private var lastResetToken: Int = 0

    public init(
        paperConfig: PaperConfiguration,
        physicsParams: PhysicsParameters,
        tiltController: TiltController
    ) {
        self.paperConfig = paperConfig
        self.physicsParams = physicsParams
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
        activeTool: CanvasTool,
        brushRadiusMM: Float,
        resetToken: Int
    ) {
        self.physicsParams = physicsParams
        self.activeTool = activeTool
        self.brushRadiusMM = brushRadiusMM

        let needsRebuild = (paperConfig != self.paperConfig) || (resetToken != lastResetToken)
        if needsRebuild {
            self.paperConfig = paperConfig
            self.lastResetToken = resetToken
            try? simulation?.rebuildSheet(config: paperConfig)
        }
    }

    public func handleCanvasPointer(
        normalizedViewportPoint: SIMD2<Float>,
        deltaViewport: SIMD2<Float>,
        isEnded: Bool
    ) {
        if isEnded {
            tiltController.setTouchDrawing(false)
            return
        }

        switch activeTool {
        case .waterBrush, .mistSpray:
            tiltController.setTouchDrawing(true)
            guard let sim = simulation,
                  let sheetUV = sim.viewportToSheetUV(normalizedViewportPoint) else {
                return
            }
            let isMist = (activeTool == .mistSpray)
            sim.applyWaterBrush(
                sheetUV: sheetUV,
                radiusMM: isMist ? brushRadiusMM * 1.65 : brushRadiusMM,
                surfaceAmount: isMist ? 0.14 : 0.24,
                internalAmount: isMist ? 0.18 : 0.30,
                isMist: isMist
            )
        case .tiltDrag:
            tiltController.setTouchDrawing(false)
            tiltController.nudgeVirtualTilt(deltaDegrees: deltaViewport * 65.0)
        }
    }

    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        // Drawable resize handled dynamically every frame via viewportSize.
    }

    public func draw(in view: MTKView) {
        guard let sim = simulation,
              let drawable = view.currentDrawable,
              let rpd = view.currentRenderPassDescriptor else {
            return
        }

        let now = CACurrentMediaTime()
        let dt = Float(min(max(now - lastFrameTimestamp, 1.0 / 240.0), 0.05))
        lastFrameTimestamp = now
        elapsedTime += dt

        let tilt = tiltController.step(dt: dt)
        sim.updateControlState(tilt: tilt, physics: physicsParams)

        let vpSize = SIMD2<Float>(Float(view.drawableSize.width), Float(view.drawableSize.height))
        sim.render(
            to: drawable,
            renderPassDescriptor: rpd,
            viewportSize: vpSize,
            time: elapsedTime
        )
    }
}

#if os(macOS)
import AppKit

/// Interactive MTKView subclass on macOS forwarding mouse drags cleanly to the studio canvas.
final class InteractiveMTKView: MTKView {
    var onPointerEvent: ((SIMD2<Float>, SIMD2<Float>, Bool) -> Void)?
    private var lastNormalizedPoint: SIMD2<Float>?

    override var acceptsFirstResponder: Bool { true }

    private func normalizedPoint(for event: NSEvent) -> SIMD2<Float> {
        let local = convert(event.locationInWindow, from: nil)
        let w = max(Float(bounds.width), 1)
        let h = max(Float(bounds.height), 1)
        // Convert AppKit bottom-left origin to top-left UV matching Metal viewport.
        let u = Float(local.x) / w
        let v = 1.0 - Float(local.y) / h
        return SIMD2<Float>(u, v)
    }

    override func mouseDown(with event: NSEvent) {
        let pt = normalizedPoint(for: event)
        lastNormalizedPoint = pt
        onPointerEvent?(pt, .zero, false)
    }

    override func mouseDragged(with event: NSEvent) {
        let pt = normalizedPoint(for: event)
        let delta = pt - (lastNormalizedPoint ?? pt)
        lastNormalizedPoint = pt
        onPointerEvent?(pt, delta, false)
    }

    override func mouseUp(with event: NSEvent) {
        let pt = normalizedPoint(for: event)
        lastNormalizedPoint = nil
        onPointerEvent?(pt, .zero, true)
    }
}

public struct MetalCanvasView: NSViewRepresentable {
    public let paperConfig: PaperConfiguration
    public let physicsParams: PhysicsParameters
    public let tiltController: TiltController
    public let activeTool: CanvasTool
    public let brushRadiusMM: Float
    public let resetToken: Int

    public init(
        paperConfig: PaperConfiguration,
        physicsParams: PhysicsParameters,
        tiltController: TiltController,
        activeTool: CanvasTool,
        brushRadiusMM: Float,
        resetToken: Int
    ) {
        self.paperConfig = paperConfig
        self.physicsParams = physicsParams
        self.tiltController = tiltController
        self.activeTool = activeTool
        self.brushRadiusMM = brushRadiusMM
        self.resetToken = resetToken
    }

    public final class Holder {
        var lastResetToken: Int = 0
    }

    public func makeCoordinator() -> MetalCanvasCoordinator {
        MetalCanvasCoordinator(
            paperConfig: paperConfig,
            physicsParams: physicsParams,
            tiltController: tiltController
        )
    }

    public func makeNSView(context: Context) -> MTKView {
        let view = InteractiveMTKView(frame: .zero, device: context.coordinator.simulation?.device)
        view.colorPixelFormat = .bgra8Unorm
        view.clearColor = MTLClearColor(red: 0.09, green: 0.09, blue: 0.09, alpha: 1.0)
        view.preferredFramesPerSecond = 120
        view.isPaused = false
        view.enableSetNeedsDisplay = false
        view.delegate = context.coordinator
        view.onPointerEvent = { [weak coordinator = context.coordinator] pt, delta, ended in
            coordinator?.handleCanvasPointer(
                normalizedViewportPoint: pt,
                deltaViewport: delta,
                isEnded: ended
            )
        }
        return view
    }

    public func updateNSView(_ nsView: MTKView, context: Context) {
        context.coordinator.syncConfiguration(
            paperConfig: paperConfig,
            physicsParams: physicsParams,
            activeTool: activeTool,
            brushRadiusMM: brushRadiusMM,
            resetToken: resetToken
        )
    }
}
#elseif os(iOS)
import UIKit

/// Interactive MTKView subclass on iOS/iPadOS forwarding touch and Apple Pencil strokes cleanly.
final class InteractiveMTKView: MTKView {
    var onPointerEvent: ((SIMD2<Float>, SIMD2<Float>, Bool) -> Void)?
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
        onPointerEvent?(pt, .zero, false)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        let pt = normalizedPoint(for: touch)
        let delta = pt - (lastNormalizedPoint ?? pt)
        lastNormalizedPoint = pt
        onPointerEvent?(pt, delta, false)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        let pt = normalizedPoint(for: touch)
        lastNormalizedPoint = nil
        onPointerEvent?(pt, .zero, true)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        lastNormalizedPoint = nil
        onPointerEvent?(.zero, .zero, true)
    }
}

public struct MetalCanvasView: UIViewRepresentable {
    public let paperConfig: PaperConfiguration
    public let physicsParams: PhysicsParameters
    public let tiltController: TiltController
    public let activeTool: CanvasTool
    public let brushRadiusMM: Float
    public let resetToken: Int

    public init(
        paperConfig: PaperConfiguration,
        physicsParams: PhysicsParameters,
        tiltController: TiltController,
        activeTool: CanvasTool,
        brushRadiusMM: Float,
        resetToken: Int
    ) {
        self.paperConfig = paperConfig
        self.physicsParams = physicsParams
        self.tiltController = tiltController
        self.activeTool = activeTool
        self.brushRadiusMM = brushRadiusMM
        self.resetToken = resetToken
    }

    public func makeCoordinator() -> MetalCanvasCoordinator {
        MetalCanvasCoordinator(
            paperConfig: paperConfig,
            physicsParams: physicsParams,
            tiltController: tiltController
        )
    }

    public func makeUIView(context: Context) -> MTKView {
        let view = InteractiveMTKView(frame: .zero, device: context.coordinator.simulation?.device)
        view.colorPixelFormat = .bgra8Unorm
        view.clearColor = MTLClearColor(red: 0.09, green: 0.09, blue: 0.09, alpha: 1.0)
        view.preferredFramesPerSecond = 120
        view.isPaused = false
        view.enableSetNeedsDisplay = false
        view.delegate = context.coordinator
        view.onPointerEvent = { [weak coordinator = context.coordinator] pt, delta, ended in
            coordinator?.handleCanvasPointer(
                normalizedViewportPoint: pt,
                deltaViewport: delta,
                isEnded: ended
            )
        }
        return view
    }

    public func updateUIView(_ uiView: MTKView, context: Context) {
        context.coordinator.syncConfiguration(
            paperConfig: paperConfig,
            physicsParams: physicsParams,
            activeTool: activeTool,
            brushRadiusMM: brushRadiusMM,
            resetToken: resetToken
        )
    }
}
#endif
