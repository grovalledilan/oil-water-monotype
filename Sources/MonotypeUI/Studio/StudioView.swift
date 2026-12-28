import SwiftUI
import simd
import MonotypeEngine

/// Open indie-game artist desk: zero modal popups — pigments, emulsion cup, paper standards, and tilt table
/// are immediately open around the live Metal paper sheet.
public struct StudioView: View {
    @State private var paperConfig: PaperConfiguration = .studioDefault
    @State private var physicsParams: PhysicsParameters = .studioDefault
    @State private var paintRecipe: PaintMixRecipe = .studioDefault
    @State private var sheetBend: SheetBendState = .flat
    @State private var tiltController = TiltController()

    @State private var activeTool: CanvasTool = .oilWaterMix
    @State private var isFastDrying: Bool = false
    @State private var resetToken: Int = 0
    @State private var drainToken: Int = 0

    @State private var showAllFormats: Bool = false
    @State private var showProPhysics: Bool = false

    public init() {}

    public var body: some View {
        ZStack {
            // Full-bleed Metal fluid studio canvas framed cleanly inside the open indie desk
            let topInset: Float = showAllFormats ? 158 : 74
            let rightInset: Float = showProPhysics ? 256 : 194
            MetalCanvasView(
                paperConfig: paperConfig,
                physicsParams: physicsParams,
                paintRecipe: paintRecipe,
                sheetBend: sheetBend,
                tiltController: tiltController,
                activeTool: activeTool,
                isFastDrying: isFastDrying,
                deskInsetsPt: SIMD4<Float>(246, topInset, rightInset, 22),
                resetToken: resetToken,
                drainToken: drainToken
            )
            .ignoresSafeArea()

            // Open Indie Artist Desk Chrome (NO modal sheets!)
            VStack(spacing: 10) {
                PaperStripBar(
                    config: $paperConfig,
                    isFastDrying: $isFastDrying,
                    showAllFormats: $showAllFormats,
                    showProPhysics: $showProPhysics,
                    onDrainWater: { drainToken += 1 },
                    onFreshSheet: {
                        isFastDrying = false
                        resetToken += 1
                    }
                )

                HStack(alignment: .top, spacing: 12) {
                    // Always-open Left Paint & Emulsion Desk
                    PaintDeskPanel(
                        recipe: $paintRecipe,
                        activeTool: $activeTool
                    )
                    .frame(maxHeight: .infinity, alignment: .top)

                    Spacer(minLength: 0)

                    // Right side: Inline Pro-Physics drawer (if toggled) + Always-open Brass Tilt Gimbal
                    VStack(alignment: .trailing, spacing: 10) {
                        if showProPhysics {
                            ProPhysicsDrawer(
                                physics: $physicsParams,
                                tiltController: tiltController
                            )
                            .frame(maxHeight: 280)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                        }

                        Spacer(minLength: 0)

                        TiltGimbalPuck(tiltController: tiltController, sheetBend: $sheetBend)
                    }
                }
            }
            .padding(14)
        }
        .preferredColorScheme(.dark)
        #if os(macOS)
        .focusable()
        .onKeyPress(.leftArrow) {
            tiltController.nudgeVirtualTilt(deltaDegrees: SIMD2<Float>(-8, 0))
            return .handled
        }
        .onKeyPress(.rightArrow) {
            tiltController.nudgeVirtualTilt(deltaDegrees: SIMD2<Float>(8, 0))
            return .handled
        }
        .onKeyPress(.upArrow) {
            tiltController.nudgeVirtualTilt(deltaDegrees: SIMD2<Float>(0, -8))
            return .handled
        }
        .onKeyPress(.downArrow) {
            tiltController.nudgeVirtualTilt(deltaDegrees: SIMD2<Float>(0, 8))
            return .handled
        }
        .onKeyPress(.space) {
            tiltController.isManuallyFrozen.toggle()
            return .handled
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "rR")) { _ in
            tiltController.calibrateHorizon()
            sheetBend = .flat
            return .handled
        }
        #endif
    }
}
