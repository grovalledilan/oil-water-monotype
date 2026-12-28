import SwiftUI
import MonotypeEngine

/// Always-open left indie workbench: tactile oil pigment jars, cup emulsion recipe, and studio tools.
public struct PaintDeskPanel: View {
    @Binding var recipe: PaintMixRecipe
    @Binding var activeTool: CanvasTool

    public init(recipe: Binding<PaintMixRecipe>, activeTool: Binding<CanvasTool>) {
        self._recipe = recipe
        self._activeTool = activeTool
    }

    public var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 12) {
                // Header
                HStack(spacing: 6) {
                    Image(systemName: "paintpalette.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(IndieTheme.brass)
                    Text("Стол красок")
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(IndieTheme.parchment)
                    Spacer()
                }

                // 5 Tactile Tools Grid
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                    ForEach(CanvasTool.allCases) { tool in
                        toolTile(tool)
                    }
                }

                Divider().overlay(IndieTheme.warmBorder)

                // 9 Tactile Ceramic Oil Pigment Jars (3x3)
                HStack {
                    Text("МАСЛЯНЫЕ ПИГМЕНТЫ")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(IndieTheme.mutedParchment)
                    Spacer()
                    Text(recipe.pigment.isHeavyMineral ? "Тяж. минерал" : "Лёгк. вуаль")
                        .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(IndieTheme.brass)
                }

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: 3), spacing: 8) {
                    ForEach(PigmentCatalog.allPigments) { pigment in
                        pigmentJar(pigment)
                    }
                }

                Divider().overlay(IndieTheme.warmBorder)

                // Emulsion Preparation Mode ("Масло -> в воду" vs "Вода -> в масло")
                VStack(alignment: .leading, spacing: 6) {
                    Text("ЗАМЕС В СТАКАНЕ")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(IndieTheme.mutedParchment)

                    HStack(spacing: 6) {
                        ForEach(EmulsionStyle.allCases) { style in
                            let selected = recipe.emulsionStyle == style
                            Button {
                                recipe.emulsionStyle = style
                                activeTool = .oilWaterMix
                            } label: {
                                VStack(spacing: 1) {
                                    Text(style.displayName)
                                        .font(.system(size: 11, weight: .bold, design: .rounded))
                                    Text(style.subtitle)
                                        .font(.system(size: 9))
                                        .opacity(0.75)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .foregroundStyle(selected ? Color.black : IndieTheme.parchment)
                                .background(
                                    selected ? IndieTheme.brass : IndieTheme.recessedWell,
                                    in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .strokeBorder(selected ? Color.white.opacity(0.45) : IndieTheme.warmBorder, lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                // Recipe sliders directly open on the desk!
                VStack(alignment: .leading, spacing: 9) {
                    indieSlider(
                        title: "Вода в смеси",
                        valueLabel: "\(Int((recipe.waterInMixRatio * 100).rounded()))%",
                        value: $recipe.waterInMixRatio,
                        range: 0.15...0.92,
                        tint: IndieTheme.teal
                    )

                    indieSlider(
                        title: "Насыщ. масла",
                        valueLabel: concentrationLabel(recipe.oilConcentration),
                        value: $recipe.oilConcentration,
                        range: 0.08...0.92,
                        tint: IndieTheme.brass
                    )

                    indieSlider(
                        title: "Размер струи",
                        valueLabel: "\(Int(recipe.nozzleRadiusMM.rounded())) мм",
                        value: $recipe.nozzleRadiusMM,
                        range: 6.0...34.0,
                        tint: IndieTheme.parchment
                    )

                    indieSlider(
                        title: "Напор налива",
                        valueLabel: String(format: "%.1f×", recipe.flowRate),
                        value: $recipe.flowRate,
                        range: 0.4...2.0,
                        tint: IndieTheme.terracotta
                    )
                }

                // Tactile gameplay tip
                Text(activeTool.hint)
                    .font(.system(size: 10.5, weight: .medium, design: .rounded))
                    .foregroundStyle(IndieTheme.mutedParchment)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(IndieTheme.recessedWell, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            .padding(12)
        }
        .frame(width: 222)
        .indieTray(cornerRadius: 18)
    }

    private func toolTile(_ tool: CanvasTool) -> some View {
        let selected = activeTool == tool
        return Button {
            activeTool = tool
        } label: {
            HStack(spacing: 5) {
                Image(systemName: tool.systemImage)
                    .font(.system(size: 11, weight: .bold))
                Text(tool.displayName)
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .padding(.horizontal, 6)
            .foregroundStyle(selected ? Color.black : IndieTheme.parchment)
            .background(
                selected ? IndieTheme.brass : IndieTheme.recessedWell,
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(selected ? Color.white.opacity(0.45) : IndieTheme.warmBorder, lineWidth: 1)
            )
            .shadow(color: selected ? IndieTheme.brass.opacity(0.32) : .clear, radius: 5, y: 2)
        }
        .buttonStyle(.plain)
    }

    private func pigmentJar(_ pigment: OilPigment) -> some View {
        let selected = recipe.pigment.id == pigment.id
        let color = Color(
            red: Double(pigment.swatchRGB.x),
            green: Double(pigment.swatchRGB.y),
            blue: Double(pigment.swatchRGB.z)
        )

        return Button {
            recipe.pigment = pigment
            if activeTool == .tiltDrag || activeTool == .tissueBlot {
                activeTool = .oilWaterMix
            }
        } label: {
            VStack(spacing: 4) {
                ZStack {
                    // Ceramic well rim
                    Circle()
                        .fill(IndieTheme.recessedWell)
                        .frame(width: 44, height: 44)
                        .overlay(
                            Circle()
                                .strokeBorder(
                                    selected ? IndieTheme.brass : IndieTheme.warmBorder,
                                    lineWidth: selected ? 2.4 : 1.0
                                )
                        )

                    // Glossy oil paint fill
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [color.opacity(0.95), color],
                                center: .topLeading,
                                startRadius: 2,
                                endRadius: 22
                            )
                        )
                        .frame(width: 34, height: 34)
                        .overlay(
                            // Wet oil specular highlight crescent
                            Circle()
                                .trim(from: 0.56, to: 0.78)
                                .stroke(Color.white.opacity(0.42), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                                .frame(width: 24, height: 24)
                        )
                }
                .scaleEffect(selected ? 1.06 : 1.0)
                .shadow(color: selected ? IndieTheme.brass.opacity(0.35) : .clear, radius: 6, y: 2)

                Text(pigment.shortName)
                    .font(.system(size: 9.5, weight: selected ? .bold : .medium, design: .rounded))
                    .foregroundStyle(selected ? IndieTheme.brass : IndieTheme.parchment)
                    .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
        .help("\(pigment.name) (\(String(format: "%.1f", pigment.densityGcm3)) г/см³)")
    }

    private func indieSlider(
        title: String,
        valueLabel: String,
        value: Binding<Float>,
        range: ClosedRange<Float>,
        tint: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title)
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(IndieTheme.parchment)
                Spacer()
                Text(valueLabel)
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(tint)
            }
            Slider(value: value, in: range)
                .tint(tint)
                .controlSize(.small)
        }
    }

    private func concentrationLabel(_ c: Float) -> String {
        switch c {
        case ..<0.28: return "Вуаль"
        case 0.28..<0.62: return "Средняя"
        default: return "Густая"
        }
    }
}
