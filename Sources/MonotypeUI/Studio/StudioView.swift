import SwiftUI
import simd
import MonotypeEngine

/// Minimalist full-screen artist studio workspace (sheet ~92% of viewport + floating controls).
public struct StudioView: View {
    @State private var paperConfig: PaperConfiguration = .studioDefault
    @State private var physicsParams: PhysicsParameters = .studioDefault
    @State private var tiltController = TiltController()

    @State private var activeTool: CanvasTool = .waterBrush
    @State private var brushRadiusMM: Float = 22.0
    @State private var resetToken: Int = 0

    @State private var showPaperSheet: Bool = false
    @State private var showProPhysics: Bool = false

    public init() {}

    public var body: some View {
        ZStack {
            // Full-bleed Metal studio canvas
            MetalCanvasView(
                paperConfig: paperConfig,
                physicsParams: physicsParams,
                tiltController: tiltController,
                activeTool: activeTool,
                brushRadiusMM: brushRadiusMM,
                resetToken: resetToken
            )
            .ignoresSafeArea()

            // Minimal floating HUD chrome
            VStack {
                topBar
                    .padding(.top, 14)
                    .padding(.horizontal, 18)

                Spacer()

                HStack(alignment: .bottom) {
                    toolDock
                    Spacer()
                    TiltGimbalPuck(tiltController: tiltController)
                }
                .padding(.bottom, 18)
                .padding(.horizontal, 18)
            }

            // Optional collapsible "Pro-Physics" side drawer
            if showProPhysics {
                HStack {
                    Spacer()
                    ProPhysicsDrawer(
                        physics: $physicsParams,
                        tiltController: tiltController,
                        brushRadiusMM: $brushRadiusMM
                    )
                    .padding(.top, 64)
                    .padding(.bottom, 210)
                    .padding(.trailing, 18)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showPaperSheet) {
            PaperSetupSheet(config: $paperConfig)
        }
        #if os(macOS)
        .focusable()
        .onKeyPress(.leftArrow) {
            tiltController.nudgeVirtualTilt(deltaDegrees: SIMD2<Float>(-4, 0))
            return .handled
        }
        .onKeyPress(.rightArrow) {
            tiltController.nudgeVirtualTilt(deltaDegrees: SIMD2<Float>(4, 0))
            return .handled
        }
        .onKeyPress(.upArrow) {
            tiltController.nudgeVirtualTilt(deltaDegrees: SIMD2<Float>(0, -4))
            return .handled
        }
        .onKeyPress(.downArrow) {
            tiltController.nudgeVirtualTilt(deltaDegrees: SIMD2<Float>(0, 4))
            return .handled
        }
        .onKeyPress(.space) {
            tiltController.isManuallyFrozen.toggle()
            return .handled
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "rR")) { _ in
            tiltController.calibrateHorizon()
            return .handled
        }
        #endif
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            // Active paper sheet badge
            Button {
                showPaperSheet = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "doc.plaintext")
                        .font(.system(size: 12, weight: .semibold))
                    Text(sheetBadgeTitle)
                        .font(.system(size: 12, weight: .medium))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
            }
            .buttonStyle(.plain)

            Spacer()

            // Fresh sheet reset
            Button {
                resetToken += 1
            } label: {
                Label("Новый лист", systemImage: "arrow.counterclockwise")
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
            }
            .buttonStyle(.plain)

            // Pro-Physics toggle
            Button {
                withAnimation(.snappy(duration: 0.22)) {
                    showProPhysics.toggle()
                }
            } label: {
                Label("Про-физика", systemImage: "slider.horizontal.3")
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(
                        showProPhysics ? AnyShapeStyle(Color.accentColor.opacity(0.32)) : AnyShapeStyle(.ultraThinMaterial),
                        in: Capsule()
                    )
                    .overlay(
                        Capsule().strokeBorder(
                            showProPhysics ? Color.accentColor.opacity(0.8) : Color.white.opacity(0.14),
                            lineWidth: 1
                        )
                    )
            }
            .buttonStyle(.plain)
        }
    }

    private var sheetBadgeTitle: String {
        let orient = (!paperConfig.format.isSquare && paperConfig.orientation == .landscape) ? " (Альбом)" : ""
        return "\(paperConfig.format.displayName)\(orient) · \(paperConfig.base.displayName) · \(paperConfig.gsm) г/м²"
    }

    private var toolDock: some View {
        HStack(spacing: 6) {
            ForEach(CanvasTool.allCases) { tool in
                Button {
                    activeTool = tool
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: tool.systemImage)
                            .font(.system(size: 12, weight: .semibold))
                        Text(tool.displayName)
                            .font(.system(size: 12, weight: .medium))
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .background(
                        activeTool == tool ? Color.accentColor.opacity(0.32) : Color.clear,
                        in: Capsule()
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(5)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
    }
}
