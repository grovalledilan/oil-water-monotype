import SwiftUI
import simd
import MonotypeEngine

/// Open right-side Indie Tilt & Sheet-Bend Desk:
/// - Steep critical tilt compass up to 78° (with red-brass steep zone > 50°)
/// - 4 interactive Corner-Lift toggles (TL / TR / BL / BR — mimics lifting sheet edges by hand!)
/// - Light Paper Crease / Fold presets (Залом ╱, Залом ╲, Жёлоб V, Жёлоб ═, Волна) + depth slider
/// - Sharp Flick ("Рывок"), Pause ("Space"), and Level 0° ("R")
public struct TiltGimbalPuck: View {
    @Bindable var tiltController: TiltController
    @Binding var sheetBend: SheetBendState

    private let diameter: CGFloat = 126

    public init(tiltController: TiltController, sheetBend: Binding<SheetBendState>) {
        self.tiltController = tiltController
        self._sheetBend = sheetBend
    }

    public var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 5) {
                Image(systemName: "gyroscope")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(IndieTheme.brass)
                Text("Наклон и заломы")
                    .font(.system(size: 11.5, weight: .bold, design: .rounded))
                    .foregroundStyle(IndieTheme.parchment)
            }

            // Steep Brass Tilt Compass (up to 78°!)
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [IndieTheme.recessedWell.opacity(0.95), Color.black.opacity(0.68)],
                            center: .center,
                            startRadius: 4,
                            endRadius: diameter * 0.52
                        )
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(
                                tiltController.isEffectivelyFrozen ? IndieTheme.terracotta : IndieTheme.brass.opacity(0.70),
                                lineWidth: 1.8
                            )
                    )

                // Critical steep-surge outer ring (> 50°)
                Circle()
                    .stroke(IndieTheme.terracotta.opacity(0.32), style: StrokeStyle(lineWidth: 1.0, dash: [4, 3]))
                    .frame(width: diameter * 0.66, height: diameter * 0.66)

                // Gentle tilt reference ring
                Circle()
                    .stroke(IndieTheme.brass.opacity(0.24), lineWidth: 0.8)
                    .frame(width: diameter * 0.28, height: diameter * 0.28)

                // Crosshairs
                Path { path in
                    path.move(to: CGPoint(x: diameter * 0.5, y: 10))
                    path.addLine(to: CGPoint(x: diameter * 0.5, y: diameter - 10))
                    path.move(to: CGPoint(x: 10, y: diameter * 0.5))
                    path.addLine(to: CGPoint(x: diameter - 10, y: diameter * 0.5))
                }
                .stroke(IndieTheme.parchment.opacity(0.12), lineWidth: 0.8)

                // Live vector & brass marble handle
                let maxDeg = max(tiltController.tuning.maxTiltDegrees, 30.0)
                let deg = tiltController.inputMode == .virtualTable
                    ? tiltController.virtualTargetDegrees
                    : tiltController.currentTilt.tiltDegrees
                let normX = CGFloat(max(-1.0, min(1.0, deg.x / maxDeg)))
                let normY = CGFloat(max(-1.0, min(1.0, deg.y / maxDeg)))
                let radius = diameter * 0.41
                let isSteep = simd_length(deg) > 48.0

                Path { path in
                    let center = CGPoint(x: diameter * 0.5, y: diameter * 0.5)
                    let tip = CGPoint(x: center.x + normX * radius, y: center.y + normY * radius)
                    path.move(to: center)
                    path.addLine(to: tip)
                }
                .stroke(
                    tiltController.isEffectivelyFrozen ? IndieTheme.terracotta : (isSteep ? IndieTheme.terracotta : IndieTheme.brass),
                    style: StrokeStyle(lineWidth: 2.4, lineCap: .round)
                )

                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Color.white.opacity(0.95), isSteep ? IndieTheme.terracotta : IndieTheme.brass],
                            center: .topLeading,
                            startRadius: 1,
                            endRadius: 10
                        )
                    )
                    .frame(width: 17, height: 17)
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

            let liveDeg = tiltController.currentTilt.tiltDegrees
            Text(String(format: "X %+.0f°  ·  Y %+.0f°", liveDeg.x, liveDeg.y))
                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                .foregroundStyle(simd_length(liveDeg) > 48 ? IndieTheme.terracotta : IndieTheme.mutedParchment)

            // Quick Freeze / Flat 0° / Sharp Flick
            HStack(spacing: 5) {
                Button {
                    tiltController.isManuallyFrozen.toggle()
                } label: {
                    Image(systemName: tiltController.isManuallyFrozen ? "pause.fill" : "play.fill")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(tiltController.isManuallyFrozen ? Color.black : IndieTheme.parchment)
                        .frame(width: 38, height: 26)
                        .background(
                            tiltController.isManuallyFrozen ? IndieTheme.terracotta : IndieTheme.recessedWell,
                            in: Capsule()
                        )
                }
                .buttonStyle(.plain)
                .help("Пауза гравитации (Space)")

                Button {
                    tiltController.calibrateHorizon()
                    sheetBend = .flat
                } label: {
                    Text("0°")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(IndieTheme.parchment)
                        .frame(width: 40, height: 26)
                        .background(IndieTheme.recessedWell, in: Capsule())
                }
                .buttonStyle(.plain)
                .help("Выровнять лист и убрать заломы (R)")

                Button {
                    tiltController.triggerManualShakeImpulse()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 9.5, weight: .bold))
                        Text("Рывок")
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                    }
                    .foregroundStyle(Color.black)
                    .padding(.horizontal, 8)
                    .frame(height: 26)
                    .background(IndieTheme.brass, in: Capsule())
                }
                .buttonStyle(.plain)
                .help("Резкий рывок листа для стремительной волны")
            }

            Divider().overlay(IndieTheme.warmBorder)

            // Interactive Corner-Lift Controls (mimics lifting sheet corners with both hands!)
            VStack(spacing: 5) {
                Text("ПОДНЯТЬ УГЛЫ")
                    .font(.system(size: 9.5, weight: .bold, design: .rounded))
                    .foregroundStyle(IndieTheme.mutedParchment)

                HStack(spacing: 6) {
                    cornerButton(label: "↖", isLifted: sheetBend.cornerLift.x > 0.1) {
                        sheetBend.cornerLift.x = sheetBend.cornerLift.x > 0.1 ? 0.0 : 0.72
                    }
                    cornerButton(label: "↗", isLifted: sheetBend.cornerLift.y > 0.1) {
                        sheetBend.cornerLift.y = sheetBend.cornerLift.y > 0.1 ? 0.0 : 0.72
                    }
                    cornerButton(label: "↙", isLifted: sheetBend.cornerLift.z > 0.1) {
                        sheetBend.cornerLift.z = sheetBend.cornerLift.z > 0.1 ? 0.0 : 0.72
                    }
                    cornerButton(label: "↘", isLifted: sheetBend.cornerLift.w > 0.1) {
                        sheetBend.cornerLift.w = sheetBend.cornerLift.w > 0.1 ? 0.0 : 0.72
                    }
                }
            }

            // Light Paper Crease / Fold Presets ("Лёгкие заломы")
            VStack(spacing: 5) {
                Text("ЛЁГКИЙ ЗАЛОМ ЛИСТА")
                    .font(.system(size: 9.5, weight: .bold, design: .rounded))
                    .foregroundStyle(IndieTheme.mutedParchment)

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 5), GridItem(.flexible(), spacing: 5)], spacing: 5) {
                    ForEach(SheetCreasePreset.allCases) { preset in
                        let selected = sheetBend.creasePreset == preset
                        Button {
                            sheetBend.applyPreset(preset)
                        } label: {
                            Text(preset.displayName)
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5)
                                .foregroundStyle(selected ? Color.black : IndieTheme.parchment)
                                .background(
                                    selected ? IndieTheme.brass : IndieTheme.recessedWell,
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(selected ? Color.white.opacity(0.4) : IndieTheme.warmBorder, lineWidth: 0.8)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }

                if sheetBend.creasePreset != .flat {
                    HStack(spacing: 6) {
                        Text("Изгиб")
                            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(IndieTheme.mutedParchment)
                        Slider(value: $sheetBend.creaseDepth, in: 0.15...1.0)
                            .tint(IndieTheme.brass)
                            .controlSize(.small)
                    }
                    .padding(.top, 2)
                }
            }
        }
        .padding(11)
        .frame(width: 172)
        .indieTray(cornerRadius: 18)
    }

    private func cornerButton(label: String, isLifted: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 13, weight: .bold))
                .frame(maxWidth: .infinity)
                .frame(height: 26)
                .foregroundStyle(isLifted ? Color.black : IndieTheme.parchment)
                .background(
                    isLifted ? IndieTheme.brass : IndieTheme.recessedWell,
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(isLifted ? Color.white.opacity(0.45) : IndieTheme.warmBorder, lineWidth: 0.8)
                )
        }
        .buttonStyle(.plain)
    }
}
