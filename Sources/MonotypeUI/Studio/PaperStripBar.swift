import SwiftUI
import MonotypeEngine

/// Always-open top drafting strip: instant 1-click paper format, base, grain, support, drain/dry & fresh sheet.
/// Zero modal popups — optional inline drop-down strip expands right below for every fine-art paper standard.
public struct PaperStripBar: View {
    @Binding var config: PaperConfiguration
    @Binding var isFastDrying: Bool
    @Binding var showAllFormats: Bool
    @Binding var showProPhysics: Bool
    let onDrainWater: () -> Void
    let onFreshSheet: () -> Void

    @State private var selectedCategory: PaperFormatCategory = .isoA
    @State private var customW: Double = 300
    @State private var customH: Double = 400

    private let quickFormats: [PaperFormat] = [
        .a4, .a3, .fullImperial, .a1, .euro50x70, .square30
    ]

    public init(
        config: Binding<PaperConfiguration>,
        isFastDrying: Binding<Bool>,
        showAllFormats: Binding<Bool>,
        showProPhysics: Binding<Bool>,
        onDrainWater: @escaping () -> Void,
        onFreshSheet: @escaping () -> Void
    ) {
        self._config = config
        self._isFastDrying = isFastDrying
        self._showAllFormats = showAllFormats
        self._showProPhysics = showProPhysics
        self.onDrainWater = onDrainWater
        self.onFreshSheet = onFreshSheet
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Primary always-open drafting bar (horizontally scrollable left controls + pinned actions on right)
            HStack(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        // Format quick selector + expand all art standards inline
                        HStack(spacing: 4) {
                            ForEach(quickFormats) { fmt in
                                chip(
                                    title: fmt == .fullImperial ? "56×76" : fmt.displayName,
                                    isSelected: config.format == fmt
                                ) {
                                    config.format = fmt
                                }
                            }

                            Button {
                                withAnimation(.snappy(duration: 0.2)) {
                                    showAllFormats.toggle()
                                }
                            } label: {
                                HStack(spacing: 3) {
                                    Text("Ещё")
                                    Image(systemName: showAllFormats ? "chevron.up" : "chevron.down")
                                        .font(.system(size: 8.5, weight: .bold))
                                }
                                .font(.system(size: 11, weight: .bold, design: .rounded))
                                .foregroundStyle(showAllFormats ? Color.black : IndieTheme.brass)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(
                                    showAllFormats ? IndieTheme.brass : IndieTheme.recessedWell,
                                    in: Capsule()
                                )
                            }
                            .buttonStyle(.plain)

                            // Portrait / Landscape instant flip
                            if !config.format.isSquare {
                                Button {
                                    config.orientation = (config.orientation == .portrait) ? .landscape : .portrait
                                } label: {
                                    Image(systemName: config.orientation == .portrait ? "rectangle.portrait" : "rectangle")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(IndieTheme.parchment)
                                        .padding(6)
                                        .background(IndieTheme.recessedWell, in: Circle())
                                }
                                .buttonStyle(.plain)
                                .help(config.orientation == .portrait ? "Переключить в альбомную ориентацию" : "Переключить в портретную ориентацию")
                            }
                        }

                        separator

                        // Paper Base (1-click always open!)
                        HStack(spacing: 4) {
                            chip(title: "Масло", isSelected: config.base == .oilPaper) { config.base = .oilPaper }
                            chip(title: "Хлопок", isSelected: config.base == .cotton) { config.base = .cotton }
                            chip(title: "Целлюл.", isSelected: config.base == .cellulose) { config.base = .cellulose }
                            chip(title: "Yupo", isSelected: config.base == .yupo) { config.base = .yupo }
                        }

                        separator

                        // Grain (1-click)
                        HStack(spacing: 4) {
                            chip(title: "Гладк.", isSelected: config.grain == .hotPress) { config.grain = .hotPress }
                            chip(title: "Средн.", isSelected: config.grain == .coldPress) { config.grain = .coldPress }
                            chip(title: "Торшон", isSelected: config.grain == .rough) { config.grain = .rough }
                        }
                    }
                }

                // Direct Workshop Actions
                HStack(spacing: 6) {
                    actionChip(
                        title: "Слить воду",
                        icon: "water.waves.and.arrow.trianglehead.down",
                        tint: IndieTheme.teal,
                        active: false,
                        action: onDrainWater
                    )

                    actionChip(
                        title: isFastDrying ? "Сушка..." : "Подсушить",
                        icon: "wind",
                        tint: IndieTheme.brass,
                        active: isFastDrying
                    ) {
                        isFastDrying.toggle()
                    }

                    actionChip(
                        title: "Новый лист",
                        icon: "sparkles.rectangle.stack",
                        tint: IndieTheme.terracotta,
                        active: false,
                        action: onFreshSheet
                    )

                    Button {
                        withAnimation(.snappy(duration: 0.2)) {
                            showProPhysics.toggle()
                        }
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(showProPhysics ? Color.black : IndieTheme.parchment)
                            .padding(7)
                            .background(
                                showProPhysics ? IndieTheme.brass : IndieTheme.recessedWell,
                                in: Circle()
                            )
                    }
                    .buttonStyle(.plain)
                    .help("Про-физика и тонкие параметры")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .indieTray(cornerRadius: 15)

            // Inline expandable drawer for ALL fine-art paper standards + wetness + back-wet lifehack!
            if showAllFormats {
                expandedPaperStrip
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
    }

    private var expandedPaperStrip: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                // Fine-Art Standard Category tabs
                HStack(spacing: 5) {
                    ForEach(PaperFormatCategory.allCases) { cat in
                        chip(title: cat.displayName, isSelected: selectedCategory == cat) {
                            selectedCategory = cat
                            if cat == .custom {
                                config.format = .custom(widthMM: Int(customW), heightMM: Int(customH))
                            }
                        }
                    }
                }

                Spacer()

                // Starting front wetness (Default: Dry for crisp Arches oil imprinting!)
                HStack(spacing: 4) {
                    Text("Лицо:")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(IndieTheme.mutedParchment)
                    ForEach(SheetWetnessPreset.allCases) { wet in
                        chip(title: shortWetLabel(wet), isSelected: config.initialWetness == wet) {
                            config.initialWetness = wet
                        }
                    }
                }

                separator

                // Support / Back-side softening lifehack
                HStack(spacing: 4) {
                    Text("Оборот:")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(IndieTheme.mutedParchment)
                    ForEach(SheetSupportMode.allCases) { mode in
                        chip(title: mode.displayName, isSelected: config.supportMode == mode) {
                            config.supportMode = mode
                        }
                    }
                }
            }

            // Standard formats list or Custom millimeter sliders
            if selectedCategory == .custom {
                HStack(spacing: 18) {
                    HStack(spacing: 8) {
                        Text("Ширина: \(Int(customW)) мм")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(IndieTheme.parchment)
                        Slider(value: $customW, in: 100...1000, step: 10)
                            .frame(width: 150)
                            .tint(IndieTheme.brass)
                            .onChange(of: customW) { _, _ in
                                config.format = .custom(widthMM: Int(customW), heightMM: Int(customH))
                            }
                    }
                    HStack(spacing: 8) {
                        Text("Высота: \(Int(customH)) мм")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(IndieTheme.parchment)
                        Slider(value: $customH, in: 100...1000, step: 10)
                            .frame(width: 150)
                            .tint(IndieTheme.brass)
                            .onChange(of: customH) { _, _ in
                                config.format = .custom(widthMM: Int(customW), heightMM: Int(customH))
                            }
                    }
                    Spacer()
                }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(PaperFormat.presets(in: selectedCategory)) { fmt in
                            let selected = config.format == fmt
                            Button {
                                config.format = fmt
                                customW = Double(Int(fmt.widthMM))
                                customH = Double(Int(fmt.heightMM))
                            } label: {
                                VStack(spacing: 1) {
                                    Text(fmt.displayName)
                                        .font(.system(size: 11, weight: .bold, design: .rounded))
                                    Text(fmt.subtitle)
                                        .font(.system(size: 9))
                                        .opacity(0.75)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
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
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .indieTray(cornerRadius: 14)
    }

    private var separator: some View {
        Rectangle()
            .fill(IndieTheme.warmBorder)
            .frame(width: 1, height: 18)
    }

    private func chip(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: isSelected ? .bold : .medium, design: .rounded))
                .foregroundStyle(isSelected ? Color.black : IndieTheme.parchment)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                    isSelected ? IndieTheme.brass : IndieTheme.recessedWell,
                    in: Capsule()
                )
                .overlay(
                    Capsule().strokeBorder(isSelected ? Color.white.opacity(0.4) : IndieTheme.warmBorder, lineWidth: 0.8)
                )
        }
        .buttonStyle(.plain)
    }

    private func actionChip(
        title: String,
        icon: String,
        tint: Color,
        active: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .bold))
                Text(title)
                    .font(.system(size: 11, weight: .bold, design: .rounded))
            }
            .foregroundStyle(active ? Color.black : IndieTheme.parchment)
            .padding(.horizontal, 9)
            .padding(.vertical, 5.5)
            .background(
                active ? tint : IndieTheme.recessedWell,
                in: Capsule()
            )
            .overlay(
                Capsule().strokeBorder(tint.opacity(active ? 0.9 : 0.45), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private func shortWetLabel(_ w: SheetWetnessPreset) -> String {
        switch w {
        case .dry: return "Сухой"
        case .dampGolden: return "Влажный"
        case .mirrorWet: return "Зеркало"
        }
    }
}
