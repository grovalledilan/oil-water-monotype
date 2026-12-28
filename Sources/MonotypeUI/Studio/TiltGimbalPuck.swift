import SwiftUI
import simd
import MonotypeEngine

/// Compact 2D Virtual Tilt Table puck & live horizon bubble indicator.
public struct TiltGimbalPuck: View {
    @Bindable var tiltController: TiltController

    private let diameter: CGFloat = 112

    public init(tiltController: TiltController) {
        self.tiltController = tiltController
    }

    public var body: some View {
        VStack(spacing: 8) {
            ZStack {
                // Translucent instrument dial
                Circle()
                    .fill(.ultraThinMaterial)
                    .overlay(
                        Circle()
                            .strokeBorder(
                                tiltController.isEffectivelyFrozen ? Color.orange.opacity(0.7) : Color.white.opacity(0.22),
                                lineWidth: 1.2
                            )
                    )

                // Concentric reference rings (deadzone + mid + max)
                Circle()
                    .stroke(Color.white.opacity(0.10), style: StrokeStyle(lineWidth: 0.8, dash: [3, 3]))
                    .frame(width: diameter * 0.52, height: diameter * 0.52)

                Circle()
                    .stroke(Color.white.opacity(0.18), lineWidth: 0.8)
                    .frame(width: diameter * 0.14, height: diameter * 0.14)

                // Crosshair axes
                Path { path in
                    path.move(to: CGPoint(x: diameter * 0.5, y: 10))
                    path.addLine(to: CGPoint(x: diameter * 0.5, y: diameter - 10))
                    path.move(to: CGPoint(x: 10, y: diameter * 0.5))
                    path.addLine(to: CGPoint(x: diameter - 10, y: diameter * 0.5))
                }
                .stroke(Color.white.opacity(0.12), lineWidth: 0.8)

                // Live bubble / gravity handle
                let maxDeg = max(tiltController.tuning.maxTiltDegrees, 15.0)
                let deg = tiltController.inputMode == .virtualTable
                    ? tiltController.virtualTargetDegrees
                    : tiltController.currentTilt.tiltDegrees
                let normX = CGFloat(max(-1.0, min(1.0, deg.x / maxDeg)))
                let normY = CGFloat(max(-1.0, min(1.0, deg.y / maxDeg)))
                let radius = diameter * 0.41

                // Vector line from center
                Path { path in
                    let center = CGPoint(x: diameter * 0.5, y: diameter * 0.5)
                    let tip = CGPoint(x: center.x + normX * radius, y: center.y + normY * radius)
                    path.move(to: center)
                    path.addLine(to: tip)
                }
                .stroke(
                    tiltController.isEffectivelyFrozen ? Color.orange.opacity(0.6) : Color.cyan.opacity(0.75),
                    lineWidth: 1.8
                )

                // Gravity puck dot
                Circle()
                    .fill(tiltController.isEffectivelyFrozen ? Color.orange : Color.cyan)
                    .frame(width: 14, height: 14)
                    .shadow(color: Color.black.opacity(0.4), radius: 3, y: 1)
                    .offset(x: normX * radius, y: normY * radius)
            }
            .frame(width: diameter, height: diameter)
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if tiltController.inputMode != .virtualTable {
                            tiltController.inputMode = .virtualTable
                        }
                        let center = diameter * 0.5
                        let maxR = diameter * 0.41
                        let dx = Float((value.location.x - center) / maxR)
                        let dy = Float((value.location.y - center) / maxR)
                        let maxDeg = tiltController.tuning.maxTiltDegrees
                        tiltController.setVirtualTilt(degrees: SIMD2<Float>(dx * maxDeg, dy * maxDeg))
                    }
            )
            .onTapGesture(count: 2) {
                tiltController.levelFlat()
            }

            // Angle readout
            let liveDeg = tiltController.currentTilt.tiltDegrees
            Text(String(format: "X %+.0f° · Y %+.0f°", liveDeg.x, liveDeg.y))
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)

            // Quick Freeze (Clutch) + Level 0° buttons
            HStack(spacing: 6) {
                Button {
                    tiltController.isManuallyFrozen.toggle()
                } label: {
                    Label(
                        tiltController.isManuallyFrozen ? "Пауза" : "Живой",
                        systemImage: tiltController.isManuallyFrozen ? "pause.circle.fill" : "waveform.path"
                    )
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        tiltController.isManuallyFrozen
                            ? Color.orange.opacity(0.28)
                            : Color.white.opacity(0.08),
                        in: Capsule()
                    )
                }
                .buttonStyle(.plain)

                Button {
                    tiltController.calibrateHorizon()
                } label: {
                    Text("0°")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.08), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("Выровнять лист в горизонт 0° (R)")
            }
        }
        .padding(10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
        )
    }
}
