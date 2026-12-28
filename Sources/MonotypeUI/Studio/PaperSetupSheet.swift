import SwiftUI
import MonotypeEngine

/// Studio panel for configuring fine-art paper standard formats, orientation, base, grain, gsm, support, and wetness.
public struct PaperSetupSheet: View {
    @Binding var config: PaperConfiguration
    @Environment(\.dismiss) private var dismiss

    @State private var selectedCategory: PaperFormatCategory
    @State private var customWidthMM: Double
    @State private var customHeightMM: Double

    public init(config: Binding<PaperConfiguration>) {
        self._config = config
        let current = config.wrappedValue
        self._selectedCategory = State(initialValue: current.format.category)
        self._customWidthMM = State(initialValue: Double(Int(current.effectiveWidthMM)))
        self._customHeightMM = State(initialValue: Double(Int(current.effectiveHeightMM)))
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Параметры листа")
                        .font(.title3.weight(.semibold))
                    Text("\(Int(config.effectiveWidthMM)) × \(Int(config.effectiveHeightMM)) мм · \(config.base.displayName)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Готово") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    // Standard art paper categories
                    HStack {
                        sectionHeader("Стандарт и формат бумаги (влияет на масштаб ячеек)")
                        Spacer()
                        if !config.format.isSquare {
                            Picker("Ориентация", selection: $config.orientation) {
                                ForEach(PaperOrientation.allCases) { orient in
                                    Text(orient.displayName).tag(orient)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .frame(width: 170)
                        }
                    }

                    // Category selector pills
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(PaperFormatCategory.allCases) { cat in
                                Button {
                                    selectedCategory = cat
                                    if cat == .custom {
                                        config.format = .custom(
                                            widthMM: Int(customWidthMM),
                                            heightMM: Int(customHeightMM)
                                        )
                                    }
                                } label: {
                                    Text(cat.displayName)
                                        .font(.system(size: 12, weight: .medium))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(
                                            selectedCategory == cat ? Color.accentColor.opacity(0.28) : Color.white.opacity(0.07),
                                            in: Capsule()
                                        )
                                        .overlay(
                                            Capsule().strokeBorder(
                                                selectedCategory == cat ? Color.accentColor : Color.white.opacity(0.10),
                                                lineWidth: 1
                                            )
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    if selectedCategory == .custom {
                        customSizeControls
                    } else {
                        let presets = PaperFormat.presets(in: selectedCategory)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: 8)], spacing: 8) {
                            ForEach(presets) { format in
                                Button {
                                    config.format = format
                                    customWidthMM = Double(Int(format.widthMM))
                                    customHeightMM = Double(Int(format.heightMM))
                                } label: {
                                    VStack(spacing: 3) {
                                        Text(format.displayName)
                                            .font(.system(size: 13, weight: .semibold))
                                        Text(format.subtitle)
                                            .font(.system(size: 10))
                                            .foregroundStyle(.secondary)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 9)
                                    .background(
                                        config.format == format ? Color.accentColor.opacity(0.24) : Color.white.opacity(0.06),
                                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .strokeBorder(
                                                config.format == format ? Color.accentColor : Color.white.opacity(0.10),
                                                lineWidth: 1
                                            )
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    // Paper Base
                    sectionHeader("Основа бумаги")
                    VStack(spacing: 8) {
                        ForEach(PaperBase.allCases) { base in
                            Button {
                                config.base = base
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(base.displayName)
                                            .font(.system(size: 13, weight: .medium))
                                        Text(base.shortDescription)
                                            .font(.system(size: 11))
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if config.base == base {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(Color.accentColor)
                                    }
                                }
                                .padding(10)
                                .background(
                                    config.base == base ? Color.accentColor.opacity(0.18) : Color.white.opacity(0.05),
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    // Grain
                    sectionHeader("Фактура (зерно)")
                    Picker("Фактура", selection: $config.grain) {
                        ForEach(PaperGrain.allCases) { grain in
                            Text(grain.displayName).tag(grain)
                        }
                    }
                    .pickerStyle(.segmented)

                    // Weight (gsm)
                    HStack {
                        sectionHeader("Плотность бумаги")
                        Spacer()
                        Text("\(config.gsm) г/м²")
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: Binding(
                            get: { Double(config.gsm) },
                            set: { config.gsm = Int(($0 / 20.0).rounded() * 20) }
                        ),
                        in: 180...600,
                        step: 20
                    )

                    // Backing support (underneath only!)
                    sectionHeader("Опора под листом (снизу)")
                    Picker("Опора", selection: $config.supportMode) {
                        ForEach(SheetSupportMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    Text(
                        config.supportMode == .rigidBoard
                            ? "Лист лежит на жёстком планшете снизу — без волн и провисания в центре."
                            : "Свободный мокрый лист на весу: тонкая бумага коробится, а крупные форматы провисают к центру («эффект гамака»)."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)

                    // Initial Wetness
                    sectionHeader("Начальная смоченность")
                    Picker("Влажность", selection: $config.initialWetness) {
                        ForEach(SheetWetnessPreset.allCases) { preset in
                            Text(preset.displayName).tag(preset)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                .padding(.trailing, 4)
            }
        }
        .padding(20)
        #if os(macOS)
        .frame(minWidth: 500, minHeight: 590)
        #endif
    }

    private var customSizeControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Ширина")
                    .font(.caption)
                Spacer()
                Text("\(Int(customWidthMM)) мм (\(String(format: "%.1f", customWidthMM / 10.0)) см)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            Slider(value: $customWidthMM, in: 100...1000, step: 10)
                .onChange(of: customWidthMM) { _, _ in applyCustom() }

            HStack {
                Text("Высота")
                    .font(.caption)
                Spacer()
                Text("\(Int(customHeightMM)) мм (\(String(format: "%.1f", customHeightMM / 10.0)) см)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            Slider(value: $customHeightMM, in: 100...1000, step: 10)
                .onChange(of: customHeightMM) { _, _ in applyCustom() }
        }
        .padding(12)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func applyCustom() {
        config.format = .custom(widthMM: Int(customWidthMM), heightMM: Int(customHeightMM))
    }

    private func sectionHeader(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.secondary)
    }
}
