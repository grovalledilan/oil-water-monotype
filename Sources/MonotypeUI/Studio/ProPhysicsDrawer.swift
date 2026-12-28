import SwiftUI
import MonotypeEngine

/// Inline collapsible "Pro-Physics" side panel in warm indie workshop style.
public struct ProPhysicsDrawer: View {
    @Binding var physics: PhysicsParameters
    @Bindable var tiltController: TiltController

    public init(
        physics: Binding<PhysicsParameters>,
        tiltController: TiltController
    ) {
        self._physics = physics
        self.tiltController = tiltController
    }

    public var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 11) {
                HStack {
                    Label("Про-физика", systemImage: "slider.horizontal.3")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(IndieTheme.brass)
                    Spacer()
                    Button("Сброс") {
                        physics = .studioDefault
                        tiltController.tuning = .studioDefault
                    }
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(IndieTheme.mutedParchment)
                    .buttonStyle(.plain)
                }

                Divider().overlay(IndieTheme.warmBorder)

                if tiltController.isDeviceMotionSupported {
                    Picker("Режим наклона", selection: $tiltController.inputMode) {
                        ForEach(TiltInputMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                sliderRow(
                    title: "Марангони (разлёт)",
                    valueText: String(format: "%.2f×", physics.marangoniStrength),
                    value: $physics.marangoniStrength,
                    range: 0.0...2.0
                )

                sliderRow(
                    title: "Когезия (ячейки/линзы)",
                    valueText: String(format: "%.2f×", physics.cohesionStrength),
                    value: $physics.cohesionStrength,
                    range: 0.0...2.0
                )

                sliderRow(
                    title: "Вязкость масла",
                    valueText: viscosityLabel(physics.oilViscosity),
                    value: $physics.oilViscosity,
                    range: 0.0...1.0
                )

                sliderRow(
                    title: "Испарение уайт-спирита",
                    valueText: String(format: "%.2f×", physics.solventEvaporationRate),
                    value: $physics.solventEvaporationRate,
                    range: 0.0...2.5
                )

                sliderRow(
                    title: "Сила гравитации",
                    valueText: String(format: "%.2f×", physics.gravityScale),
                    value: $physics.gravityScale,
                    range: 0.2...2.0
                )

                sliderRow(
                    title: "Температура воды",
                    valueText: String(format: "%.0f°C", physics.waterTemperatureC),
                    value: $physics.waterTemperatureC,
                    range: 5.0...35.0
                )

                Divider().overlay(IndieTheme.warmBorder)

                sliderRow(
                    title: "Мёртвая зона наклона",
                    valueText: String(format: "±%.1f°", tiltController.tuning.deadzoneDegrees),
                    value: $tiltController.tuning.deadzoneDegrees,
                    range: 0.0...6.0
                )

                sliderRow(
                    title: "Предел угла",
                    valueText: String(format: "%.0f°", tiltController.tuning.maxTiltDegrees),
                    value: $tiltController.tuning.maxTiltDegrees,
                    range: 20.0...60.0
                )
            }
            .padding(12)
        }
        .frame(width: 230)
        .indieTray(cornerRadius: 16)
    }

    private func sliderRow(
        title: String,
        valueText: String,
        value: Binding<Float>,
        range: ClosedRange<Float>
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title)
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(IndieTheme.parchment)
                Spacer()
                Text(valueText)
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(IndieTheme.brass)
            }
            Slider(value: value, in: range)
                .tint(IndieTheme.brass)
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
