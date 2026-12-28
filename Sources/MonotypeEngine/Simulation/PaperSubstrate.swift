import Foundation
import simd

/// Categories of internationally recognized fine-art & printmaking paper standards.
public enum PaperFormatCategory: String, CaseIterable, Identifiable, Sendable {
    case isoA
    case fineArtImperial
    case usFineArt
    case square
    case custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .isoA: return "ISO A"
        case .fineArtImperial: return "Империал / Евро"
        case .usFineArt: return "US Галерея"
        case .square: return "Квадрат"
        case .custom: return "Свой размер"
        }
    }
}

/// Sheet orientation (automatically ignored for square formats).
public enum PaperOrientation: String, CaseIterable, Identifiable, Sendable {
    case portrait
    case landscape

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .portrait: return "Портрет"
        case .landscape: return "Альбом"
        }
    }
}

/// Standard fine-art and printmaking paper formats with exact physical millimeter dimensions.
public enum PaperFormat: Hashable, Identifiable, Sendable {
    // ISO A-series
    case a5
    case a4
    case a3
    case a2
    case a1

    // Fine-Art Watercolor / Printmaking (Imperial & European sheet standards)
    case quarterImperial   // 280 × 380 mm (11 × 15")
    case halfImperial      // 380 × 560 mm (15 × 22")
    case fullImperial      // 560 × 760 mm (22 × 30") — Arches / Fabriano standard
    case euro35x50         // 350 × 500 mm
    case euro50x70         // 500 × 700 mm
    case grand70x100       // 700 × 1000 mm

    // US Fine Art / Framing standards
    case us9x12            // 229 × 305 mm
    case us11x14           // 279 × 356 mm
    case us16x20           // 406 × 508 mm
    case us18x24           // 457 × 610 mm

    // Contemporary Square art formats
    case square20          // 200 × 200 mm
    case square30          // 300 × 300 mm
    case square50          // 500 × 500 mm

    // User-defined custom sheet dimensions in millimeters (clamped 100...1200 mm)
    case custom(widthMM: Int, heightMM: Int)

    public static let standardPresets: [PaperFormat] = [
        .a5, .a4, .a3, .a2, .a1,
        .quarterImperial, .halfImperial, .fullImperial, .euro35x50, .euro50x70, .grand70x100,
        .us9x12, .us11x14, .us16x20, .us18x24,
        .square20, .square30, .square50
    ]

    public static func presets(in category: PaperFormatCategory) -> [PaperFormat] {
        switch category {
        case .isoA:
            return [.a5, .a4, .a3, .a2, .a1]
        case .fineArtImperial:
            return [.quarterImperial, .halfImperial, .fullImperial, .euro35x50, .euro50x70, .grand70x100]
        case .usFineArt:
            return [.us9x12, .us11x14, .us16x20, .us18x24]
        case .square:
            return [.square20, .square30, .square50]
        case .custom:
            return []
        }
    }

    public var id: String {
        switch self {
        case .a5: return "a5"
        case .a4: return "a4"
        case .a3: return "a3"
        case .a2: return "a2"
        case .a1: return "a1"
        case .quarterImperial: return "quarterImperial"
        case .halfImperial: return "halfImperial"
        case .fullImperial: return "fullImperial"
        case .euro35x50: return "euro35x50"
        case .euro50x70: return "euro50x70"
        case .grand70x100: return "grand70x100"
        case .us9x12: return "us9x12"
        case .us11x14: return "us11x14"
        case .us16x20: return "us16x20"
        case .us18x24: return "us18x24"
        case .square20: return "square20"
        case .square30: return "square30"
        case .square50: return "square50"
        case .custom(let w, let h): return "custom-\(w)x\(h)"
        }
    }

    public var category: PaperFormatCategory {
        switch self {
        case .a5, .a4, .a3, .a2, .a1:
            return .isoA
        case .quarterImperial, .halfImperial, .fullImperial, .euro35x50, .euro50x70, .grand70x100:
            return .fineArtImperial
        case .us9x12, .us11x14, .us16x20, .us18x24:
            return .usFineArt
        case .square20, .square30, .square50:
            return .square
        case .custom:
            return .custom
        }
    }

    public var displayName: String {
        switch self {
        case .a5: return "A5"
        case .a4: return "A4"
        case .a3: return "A3"
        case .a2: return "A2"
        case .a1: return "A1"
        case .quarterImperial: return "1/4 Империал"
        case .halfImperial: return "1/2 Империал"
        case .fullImperial: return "Империал"
        case .euro35x50: return "35×50 см"
        case .euro50x70: return "50×70 см"
        case .grand70x100: return "70×100 см"
        case .us9x12: return "9×12\""
        case .us11x14: return "11×14\""
        case .us16x20: return "16×20\""
        case .us18x24: return "18×24\""
        case .square20: return "20×20 см"
        case .square30: return "30×30 см"
        case .square50: return "50×50 см"
        case .custom(let w, let h): return "\(w)×\(h) мм"
        }
    }

    /// Shorter/canonical portrait width in millimeters.
    public var widthMM: Float {
        switch self {
        case .a5: return 148
        case .a4: return 210
        case .a3: return 297
        case .a2: return 420
        case .a1: return 594
        case .quarterImperial: return 280
        case .halfImperial: return 380
        case .fullImperial: return 560
        case .euro35x50: return 350
        case .euro50x70: return 500
        case .grand70x100: return 700
        case .us9x12: return 229
        case .us11x14: return 279
        case .us16x20: return 406
        case .us18x24: return 457
        case .square20: return 200
        case .square30: return 300
        case .square50: return 500
        case .custom(let w, _): return Float(min(max(w, 100), 1200))
        }
    }

    /// Longer/canonical portrait height in millimeters.
    public var heightMM: Float {
        switch self {
        case .a5: return 210
        case .a4: return 297
        case .a3: return 420
        case .a2: return 594
        case .a1: return 841
        case .quarterImperial: return 380
        case .halfImperial: return 560
        case .fullImperial: return 760
        case .euro35x50: return 500
        case .euro50x70: return 700
        case .grand70x100: return 1000
        case .us9x12: return 305
        case .us11x14: return 356
        case .us16x20: return 508
        case .us18x24: return 610
        case .square20: return 200
        case .square30: return 300
        case .square50: return 500
        case .custom(_, let h): return Float(min(max(h, 100), 1200))
        }
    }

    public var isSquare: Bool {
        abs(widthMM - heightMM) < 0.5
    }

    public var subtitle: String {
        "\(Int(widthMM)) × \(Int(heightMM)) мм"
    }

    public var aspectRatio: Float {
        widthMM / max(heightMM, 1.0)
    }
}

/// Physical paper substrate bases with realistic absorption, oil barrier, and tint.
public enum PaperBase: String, CaseIterable, Identifiable, Sendable {
    case oilPaper
    case cotton
    case cellulose
    case yupo

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .oilPaper: return "Бумага для масла"
        case .cotton: return "100% хлопок"
        case .cellulose: return "Целлюлоза"
        case .yupo: return "Синтетика Yupo"
        }
    }

    public var shortDescription: String {
        switch self {
        case .oilPaper: return "Барьерный слой, чистые цвета без масляных ореолов"
        case .cotton: return "Долго держит влагу внутри, мягкие края и глубокие переходы"
        case .cellulose: return "Быстрое скольжение по воде, графичные резкие края"
        case .yupo: return "Нулевое впитывание, максимум ячеек и эффекта Марангони"
        }
    }

    public var porosity: Float {
        switch self {
        case .oilPaper: return 0.35
        case .cotton: return 0.95
        case .cellulose: return 0.55
        case .yupo: return 0.0
        }
    }

    public var oilBarrier: Float {
        switch self {
        case .oilPaper: return 0.95
        case .cotton: return 0.15
        case .cellulose: return 0.30
        case .yupo: return 1.0
        }
    }

    public var surfaceFriction: Float {
        switch self {
        case .oilPaper: return 0.32
        case .cotton: return 0.55
        case .cellulose: return 0.38
        case .yupo: return 0.06
        }
    }

    public var wetDarkening: Float {
        switch self {
        case .oilPaper: return 0.07
        case .cotton: return 0.14
        case .cellulose: return 0.10
        case .yupo: return 0.0
        }
    }

    public var buckleSusceptibility: Float {
        switch self {
        case .oilPaper: return 0.35
        case .cotton: return 0.55
        case .cellulose: return 0.90
        case .yupo: return 0.0
        }
    }

    public var baseColorRGB: SIMD3<Float> {
        switch self {
        case .oilPaper: return SIMD3<Float>(0.972, 0.966, 0.952) // Crisp Arches Huile Blanc-White
        case .cotton: return SIMD3<Float>(0.964, 0.948, 0.914)
        case .cellulose: return SIMD3<Float>(0.968, 0.964, 0.950)
        case .yupo: return SIMD3<Float>(0.986, 0.989, 0.993)
        }
    }
}

/// Paper surface tooth / grain roughness.
public enum PaperGrain: String, CaseIterable, Identifiable, Sendable {
    case hotPress
    case coldPress
    case rough

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .hotPress: return "Гладкая (Hot Press)"
        case .coldPress: return "Среднее зерно (Cold Press)"
        case .rough: return "Крупное зерно (Торшон)"
        }
    }

    public var grainAmplitude: Float {
        switch self {
        case .hotPress: return 0.16
        case .coldPress: return 0.52
        case .rough: return 0.95
        }
    }

    public var featureSizeMM: Float {
        switch self {
        case .hotPress: return 0.35
        case .coldPress: return 0.95
        case .rough: return 2.10
        }
    }

    public var dragMultiplier: Float {
        switch self {
        case .hotPress: return 0.55
        case .coldPress: return 1.0
        case .rough: return 1.65
        }
    }
}

/// Initial wetness state of the sheet before pouring oil paint.
public enum SheetWetnessPreset: String, CaseIterable, Identifiable, Sendable {
    case dry
    case dampGolden
    case mirrorWet

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .dry: return "Сухой лист"
        case .dampGolden: return "Умеренно влажный"
        case .mirrorWet: return "Мокрый с «зеркалом»"
        }
    }

    public var surfaceWater: Float {
        switch self {
        case .dry: return 0.0
        case .dampGolden: return 0.22
        case .mirrorWet: return 0.78
        }
    }

    public var internalWetness: Float {
        switch self {
        case .dry: return 0.0
        case .dampGolden: return 0.72
        case .mirrorWet: return 0.96
        }
    }
}

/// Underlying support / back-side softening of the paper sheet (nothing ever presses from above).
public enum SheetSupportMode: String, CaseIterable, Identifiable, Sendable {
    case rigidBoard
    case backWettedSoft
    case freeSheet

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .rigidBoard: return "Ровный планшет"
        case .backWettedSoft: return "Влажный оборот"
        case .freeSheet: return "Лист на весу"
        }
    }
}

/// Full configuration describing the physical paper sheet.
public struct PaperConfiguration: Equatable, Sendable {
    public var format: PaperFormat
    public var orientation: PaperOrientation
    public var base: PaperBase
    public var grain: PaperGrain
    public var gsm: Int
    public var supportMode: SheetSupportMode
    public var initialWetness: SheetWetnessPreset
    public var seed: UInt32

    public init(
        format: PaperFormat = .a4,
        orientation: PaperOrientation = .portrait,
        base: PaperBase = .oilPaper,
        grain: PaperGrain = .coldPress,
        gsm: Int = 300,
        supportMode: SheetSupportMode = .rigidBoard,
        initialWetness: SheetWetnessPreset = .dry,
        seed: UInt32 = 42
    ) {
        self.format = format
        self.orientation = orientation
        self.base = base
        self.grain = grain
        self.gsm = gsm
        self.supportMode = supportMode
        self.initialWetness = initialWetness
        self.seed = seed
    }

    /// Predictable default preset: A4 Oil Paper, 300 gsm, rigid backing board underneath.
    public static let studioDefault = PaperConfiguration()

    /// Actual sheet width in millimeters considering orientation.
    public var effectiveWidthMM: Float {
        if format.isSquare { return format.widthMM }
        switch orientation {
        case .portrait: return min(format.widthMM, format.heightMM)
        case .landscape: return max(format.widthMM, format.heightMM)
        }
    }

    /// Actual sheet height in millimeters considering orientation.
    public var effectiveHeightMM: Float {
        if format.isSquare { return format.heightMM }
        switch orientation {
        case .portrait: return max(format.widthMM, format.heightMM)
        case .landscape: return min(format.widthMM, format.heightMM)
        }
    }

    public var effectiveAspectRatio: Float {
        effectiveWidthMM / max(effectiveHeightMM, 1.0)
    }

    /// Area-balanced GPU grid dimensions (multiples of 16) keeping constant VRAM & FPS across all aspect ratios.
    public func gridDimensions(highDetail: Bool = false) -> (width: Int, height: Int) {
        let targetPixels: Float = highDetail ? 3_200_000 : 1_480_000
        let maxEdge: Int = highDetail ? 2560 : 1792
        let minEdge: Int = 320
        let aspect = effectiveAspectRatio

        func snap16(_ value: Float) -> Int {
            let clamped = min(max(Int(value.rounded()), minEdge), maxEdge)
            return max(minEdge, ((clamped + 8) / 16) * 16)
        }

        let w = snap16(sqrt(targetPixels * aspect))
        let h = snap16(sqrt(targetPixels / aspect))
        return (w, h)
    }

    /// Physical millimeters per simulation texel (drives physical scale independence across A5..Grand 70×100).
    public func millimetersPerTexel(gridWidth: Int) -> Float {
        effectiveWidthMM / Float(max(gridWidth, 1))
    }

    public var effectiveGrainAmplitude: Float {
        if base == .yupo {
            return min(grain.grainAmplitude * 0.12, 0.06)
        }
        return grain.grainAmplitude
    }

    /// Macro-deformation factor:
    /// - `.rigidBoard`: 0 (flat predictable plane)
    /// - `.backWettedSoft`: gentle organic softness from misting ONLY the back of stiff 300 gsm oil paper
    ///   (slower curving botanical/orchid flows while keeping the front receptive to oil imprinting!)
    /// - `.freeSheet`: full buckling & hammock sag on large/thin sheets
    public var effectiveBuckleFactor: Float {
        switch supportMode {
        case .rigidBoard:
            return 0.0
        case .backWettedSoft:
            return base == .yupo ? 0.0 : 0.34
        case .freeSheet:
            let gsmFactor = max(0.0, min(1.5, Float(380 - gsm) / 200.0))
            let diagMM = hypot(effectiveWidthMM, effectiveHeightMM)
            let sizeFactor = max(0.0, (diagMM - 260.0) / 420.0)
            return base.buckleSusceptibility * (0.45 * gsmFactor + 0.55 * sizeFactor)
        }
    }
}
