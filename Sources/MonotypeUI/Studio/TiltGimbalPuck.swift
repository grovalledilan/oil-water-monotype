import SwiftUI
import simd
import MonotypeEngine

/// Tactile brass & walnut 2D Virtual Tilt Gimbal + horizon bubble + shake impulse trigger.
public struct TiltGimbalPuck: View {
    @Bindable var tiltController: TiltController

    private let diameter: CGFloat = 122

    public init(tiltController: TiltController) {
        self.tiltController = tiltController
    }

    public var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: "gyroscope")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(IndieTheme.brass)
                Text("Наклон листа")
                    .font(.system(size: 11.5, weight: .bold, design: .rounded))
                    .foregroundStyle(IndieTheme.parchment)
            }

            ZStack {
                // Recessed compass dish
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [IndieTheme.recessedWell.opacity(0.95), Color.black.opacity(0.65)],
                            center: .center,
                            startRadius: 4,
                            endRadius: diameter * 0.52
                        )
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(
                                tiltController.isEffectivelyFrozen ? IndieTheme.terracotta : IndieTheme.brass.opacity(0.65),
                                lineWidth: 1.8
                            )
                    )

                // Concentric angle rings
                Circle()
                    .stroke(IndieTheme.parchment.opacity(0.12), style: StrokeStyle(lineWidth: 0.9, dash: [3, 3]))
                    .frame(width: diameter * 0.56, height: diameter * 0.56)

                Circle()
                    .stroke(IndieTheme.brass.opacity(0.26), lineWidth: 0.9)
                    .frame(width: diameter * 0.16, height: diameter * 0.16)

                // Brass crosshairs
                Path { path in
                    path.move(to: CGPoint(x: diameter * 0.5, y: 10))
                    path.addLine(to: CGPoint(x: diameter * 0.5, y: diameter - 10))
                    path.move(to: CGPoint(x: 10, y: diameter * 0.5))
                    path.addLine(to: CGPoint(x: diameter - 10, y: diameter * 0.5))
                }
                .stroke(IndieTheme.parchment.opacity(0.12), lineWidth: 0.8)

                // Live vector & brass marble handle
                let maxDeg = max(tiltController.tuning.maxTiltDegrees, 15.0)
                let deg = tiltController.inputMode == .virtualTable
                    ? tiltController.virtualTargetDegrees
                    : tiltController.currentTilt.tiltDegrees
                let normX = CGFloat(max(-1.0, min(1.0, deg.x / maxDeg)))
                let normY = CGFloat(max(-1.0, min(1.0, deg.y / maxDeg)))
                let radius = diameter * 0.40

                Path { path in
                    let center = CGPoint(x: diameter * 0.5, y: diameter * 0.5)
                    let tip = CGPoint(x: center.x + normX * radius, y: center.y + normY * radius)
                    path.move(to: center)
                    path.addLine(to: tip)
                }
                .stroke(
                    tiltController.isEffectivelyFrozen ? IndieTheme.terracotta : IndieTheme.brass,
                    style: StrokeStyle(lineWidth: 2.2, lineCap: .round)
                )

                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Color.white.opacity(0.95), tiltController.isEffectivelyFrozen ? IndieTheme.terracotta : IndieTheme.brass],
                            center: .topLeading,
                            startRadius: 1,
                            endRadius: 10
                        )
                    )
                    .frame(width: 16, height: 16)
                    .shadow(color: Color.black.opacity(0.55), radius: 3, y: 2)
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
                        let maxR = diameter * 0.40
                        let dx = Float((value.location.x - center) / maxR)
                        let dy = Float((value.location.y - center) / maxR)
                        let maxDeg = tiltController.tuning.maxTiltDegrees
                        tiltController.setVirtualTilt(degrees: SIMD2<Float>(dx * maxDeg, dy * maxDeg))
                    }
            )
            .onTapGesture(count: 2) {
                tiltController.levelFlat()
            }

            let liveDeg = tiltController.currentTilt.tiltDegrees
            Text(String(format: "X %+.0f°  ·  Y %+.0f°", liveDeg.x, liveDeg.y))
                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                .foregroundStyle(IndieTheme.mutedParchment)

            // Quick Freeze / Level 0° / Shake buttons
            HStack(spacing: 5) {
                Button {
                    tiltController.isManuallyFrozen.toggle()
                } label: {
                    Image(systemName: tiltController.isManuallyFrozen ? "pause.fill" : "play.fill")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(tiltController.isManuallyFrozen ? Color.black : IndieTheme.parchment)
                        .frame(width: 34, height: 26)
                        .background(
                            tiltController.isManuallyFrozen ? IndieTheme.terracotta : IndieTheme.recessedWell,
                            in: Capsule()
                        )
                }
                .buttonStyle(.plain)
                .help("Пауза гравитации (Space)")

                Button {
                    tiltController.calibrateHorizon()
                } label: {
                    Text("0°")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(IndieTheme.parchment)
                        .frame(width: 38, height: 26)
                        .background(IndieTheme.recessedWell, in: Capsule())
                }
                .buttonStyle(.plain)
                .help("Выровнять лист в горизонт 0° (R)")

                Button {
                    tiltController.triggerManualShakeImpulse()
                } label: {
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(IndieTheme.brass)
                        .frame(width: 34, height: 26)
                        .background(IndieTheme.recessedWell, in: Capsule())
                }
                .buttonStyle(.plain)
                .help("Лёгкий встрях листа (вихрь)")
            }
        }
        .padding(11)
        .indieTray(cornerRadius: 18)
    }
}
