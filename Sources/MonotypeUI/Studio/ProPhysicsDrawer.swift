import SwiftUI
import MonotypeEngine

/// Optional "Pro-Physics" drawer for fine tuning fluid constants and tilt ergonomics.
public struct ProPhysicsDrawer: View {
    @Binding var physics: PhysicsParameters
    @Bindable var tiltController: TiltController
    @Binding var brushRadiusMM: Float

    public init(
        physics: Binding<PhysicsParameters>,
        tiltController: TiltController,
        brushRadiusMM: Binding<Float>
    ) {
        self._physics = physics
        self.tiltController = tiltController
        self._brushRadiusMM = brushRadiusMM
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label("Про-физика", systemImage: "slider.horizontal.3")
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Button("Сброс") {
                        physics = .studioDefault
                        tiltController.tuning = .studioDefault
                    }
                    .font(.caption)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }

                Divider()

                // Tilt ergonomics
                groupTitle("Управление наклоном")

                if tiltController.isDeviceMotionSupported {
                    Picker("Режим", selection: $tiltController.inputMode) {
                        ForEach(TiltInputMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Toggle("Пауза наклона при касании", isOn: $tiltController.tuning.autoPauseWhileDrawing)
                    .font(.caption)

                sliderRow(
                    title: "Мёртвая зона",
                    valueText: String(format: "±%.1f°", tiltController.tuning.deadzoneDegrees),
                    value: $tiltController.tuning.deadzoneDegrees,
                    range: 0.0...6.0
                )

                sliderRow(
                    title: "Макс. угол",
                    valueText: String(format: "%.0f°", tiltController.tuning.maxTiltDegrees),
                    value: $tiltController.tuning.maxTiltDegrees,
                    range: 20.0...60.0
                )

                Divider()

                // Fluid physics parameters (used actively from Phase 2+)
                groupTitle("Параметры жидкостей")

                sliderRow(
                    title: "Радиус кисти",
                    valueText: String(format: "%.0f мм", brushRadiusMM),
                    value: $brushRadiusMM,
                    range: 6.0...60.0
                )

                sliderRow(
                    title: "Базовая вязкость масла",
                    valueText: viscosityLabel(physics.oilViscosity),
                    value: $physics.oilViscosity,
                    range: 0.0...1.0
                )

                sliderRow(
                    title: "Эффект Марангони",
                    valueText: String(format: "%.2f×", physics.marangoniStrength),
                    value: $physics.marangoniStrength,
                    range: 0.0...2.0
                )

                sliderRow(
                    title: "Когезия (линзы/ячейки)",
                    valueText: String(format: "%.2f×", physics.cohesionStrength),
                    value: $physics.cohesionStrength,
                    range: 0.0...2.0
                )

                sliderRow(
                    title: "Испарение растворителя",
                    valueText: String(format: "%.2f×", physics.solventEvaporationRate),
                    value: $physics.solventEvaporationRate,
                    range: 0.0...2.0
                )

                sliderRow(
                    title: "Температура воды",
                    valueText: String(format: "%.0f°C (%.1f мН/м)", physics.waterTemperatureC, physics.waterSurfaceTensionMNm),
                    value: $physics.waterTemperatureC,
                    range: 5.0...35.0
                )
            }
            .padding(14)
        }
        .frame(width: 265)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
        )
    }

    private func groupTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .textCase(.uppercase)
    }

    private func sliderRow(
        title: String,
        valueText: String,
        value: Binding<Float>,
        range: ClosedRange<Float>
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.caption)
                Spacer()
                Text(valueText)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: range)
                .controlSize(.small)
        }
    }

    private func viscosityLabel(_ v: Float) -> String {
        switch v {
        case ..<0.25: return "Жидкая"
        case 0.25..<0.60: return "Сливки"
        case 0.60..<0.85: return "Мёд"
        default: return "Паста"
        }
    }
}
