import Foundation
import simd

/// Authentic oil paint pigment with physical density, opacity, and Kubelka-Munk optical coefficients (K, S).
public struct OilPigment: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let shortName: String
    /// Physical pigment density in g/cm³ (light organic ~1.4-1.6 vs heavy mineral ~3.5-4.8).
    public let densityGcm3: Float
    /// Kubelka-Munk absorption coefficients per unit pigment concentration (R, G, B).
    public let absorptionK: SIMD3<Float>
    /// Kubelka-Munk scattering coefficients per unit pigment concentration (R, G, B).
    public let scatteringS: SIMD3<Float>
    /// Preview display RGB for the tactile paint jar swatch.
    public let swatchRGB: SIMD3<Float>

    public init(
        id: String,
        name: String,
        shortName: String,
        densityGcm3: Float,
        absorptionK: SIMD3<Float>,
        scatteringS: SIMD3<Float>,
        swatchRGB: SIMD3<Float>
    ) {
        self.id = id
        self.name = name
        self.shortName = shortName
        self.densityGcm3 = densityGcm3
        self.absorptionK = absorptionK
        self.scatteringS = scatteringS
        self.swatchRGB = swatchRGB
    }

    /// Normalized mineral sedimentation weight [0 = floating organic glaze, 1 = heavy granulating mineral].
    public var sedimentationWeight: Float {
        min(max((densityGcm3 - 1.3) / 3.3, 0.0), 1.0)
    }

    public var isHeavyMineral: Bool {
        densityGcm3 >= 2.3
    }

    /// Analytic Kubelka-Munk reflectance of a single pigment layer over a given background reflectance.
    /// Matches the exact Metal fragment shader equation for unit-test verification.
    public static func kubelkaMunkReflectance(
        background: SIMD3<Float>,
        kDepth: SIMD3<Float>,
        sDepth: SIMD3<Float>
    ) -> SIMD3<Float> {
        func channel(_ rg: Float, _ kd: Float, _ sd: Float) -> Float {
            if kd <= 1e-5 && sd <= 1e-5 { return rg }
            if sd < 1e-4 {
                return rg * exp(-2.0 * kd)
            }
            let a = 1.0 + kd / sd
            let b = sqrt(max(a * a - 1.0, 0.0))
            let bs = min(b * sd, 12.0)
            let u: Float
            let v: Float
            if bs < 1e-3 {
                u = sd * (1.0 + (bs * bs) / 6.0)
                v = 1.0 + 0.5 * bs * bs
            } else {
                u = sinh(bs) / max(b, 1e-5)
                v = cosh(bs)
            }
            let num = u * (1.0 - a * rg) + v * rg
            let den = u * (a - rg) + v
            return min(max(num / max(den, 1e-5), 0.0), 1.0)
        }

        return SIMD3<Float>(
            channel(background.x, kDepth.x, sDepth.x),
            channel(background.y, kDepth.y, sDepth.y),
            channel(background.z, kDepth.z, sDepth.z)
        )
    }
}

/// Curated studio palette balancing heavy granulating minerals and luminous organic glazes.
public enum PigmentCatalog {
    public static let ivoryBlack = OilPigment(
        id: "ivory_black",
        name: "Чёрный (Сажа / Кость)",
        shortName: "Чёрный",
        densityGcm3: 1.85,
        absorptionK: SIMD3<Float>(3.35, 3.25, 3.10),
        scatteringS: SIMD3<Float>(0.04, 0.04, 0.05),
        swatchRGB: SIMD3<Float>(0.10, 0.10, 0.11)
    )

    public static let phthaloBlue = OilPigment(
        id: "phthalo_blue",
        name: "Берлинская лазурь / Индиго",
        shortName: "Синий",
        densityGcm3: 1.85,
        absorptionK: SIMD3<Float>(3.85, 1.22, 0.20),
        scatteringS: SIMD3<Float>(0.02, 0.08, 0.22),
        swatchRGB: SIMD3<Float>(0.07, 0.24, 0.56)
    )

    public static let indianYellow = OilPigment(
        id: "indian_yellow",
        name: "Индийская жёлтая",
        shortName: "Жёлтая",
        densityGcm3: 1.4,
        absorptionK: SIMD3<Float>(0.04, 0.26, 3.65),
        scatteringS: SIMD3<Float>(0.22, 0.16, 0.02),
        swatchRGB: SIMD3<Float>(0.93, 0.72, 0.08)
    )

    public static let quinacridoneRose = OilPigment(
        id: "quinacridone_rose",
        name: "Хинакридон розовый",
        shortName: "Кармин",
        densityGcm3: 1.5,
        absorptionK: SIMD3<Float>(0.18, 3.35, 1.05),
        scatteringS: SIMD3<Float>(0.14, 0.03, 0.09),
        swatchRGB: SIMD3<Float>(0.78, 0.11, 0.36)
    )

    public static let cadmiumRed = OilPigment(
        id: "cadmium_red",
        name: "Кадмий красный",
        shortName: "Кадмий",
        densityGcm3: 4.6,
        absorptionK: SIMD3<Float>(0.18, 2.95, 3.35),
        scatteringS: SIMD3<Float>(1.45, 0.16, 0.09),
        swatchRGB: SIMD3<Float>(0.84, 0.18, 0.12)
    )

    public static let yellowOchre = OilPigment(
        id: "yellow_ochre",
        name: "Охра золотистая",
        shortName: "Охра",
        densityGcm3: 3.5,
        absorptionK: SIMD3<Float>(0.34, 0.86, 2.45),
        scatteringS: SIMD3<Float>(1.15, 0.76, 0.22),
        swatchRGB: SIMD3<Float>(0.78, 0.56, 0.20)
    )

    public static let ultramarine = OilPigment(
        id: "ultramarine",
        name: "Ультрамарин",
        shortName: "Ультра",
        densityGcm3: 2.35,
        absorptionK: SIMD3<Float>(2.55, 1.58, 0.14),
        scatteringS: SIMD3<Float>(0.18, 0.26, 0.98),
        swatchRGB: SIMD3<Float>(0.14, 0.22, 0.74)
    )

    public static let burntUmber = OilPigment(
        id: "burnt_umber",
        name: "Умбра жжёная",
        shortName: "Умбра",
        densityGcm3: 3.6,
        absorptionK: SIMD3<Float>(1.75, 2.55, 3.25),
        scatteringS: SIMD3<Float>(0.34, 0.20, 0.13),
        swatchRGB: SIMD3<Float>(0.30, 0.17, 0.11)
    )

    public static let titaniumWhite = OilPigment(
        id: "titanium_white",
        name: "Титановые белила",
        shortName: "Белила",
        densityGcm3: 4.2,
        absorptionK: SIMD3<Float>(0.02, 0.03, 0.05),
        scatteringS: SIMD3<Float>(2.85, 2.80, 2.70),
        swatchRGB: SIMD3<Float>(0.96, 0.95, 0.93)
    )

    public static let allPigments: [OilPigment] = [
        ivoryBlack,
        phthaloBlue,
        ultramarine,
        burntUmber,
        quinacridoneRose,
        cadmiumRed,
        yellowOchre,
        indianYellow,
        titaniumWhite
    ]
}

/// How the oil+solvent and cold water emulsion was combined in the pouring cup.
public enum EmulsionStyle: UInt32, CaseIterable, Identifiable, Sendable {
    /// Oil thinned with solvent poured gently onto water -> silky flowing veils & wispy fabric ribbons.
    case oilIntoWaterVeil = 0
    /// Water poured into thinned oil and poured immediately -> buoyant bubbles, droplets & lace cells.
    case waterIntoOilBubbles = 1

    public var id: UInt32 { rawValue }

    public var displayName: String {
        switch self {
        case .oilIntoWaterVeil: return "Вуаль"
        case .waterIntoOilBubbles: return "Пузырьки"
        }
    }

    public var subtitle: String {
        switch self {
        case .oilIntoWaterVeil: return "Масло → в воду"
        case .waterIntoOilBubbles: return "Вода → в масло"
        }
    }
}

/// Active paint-mix recipe poured when pressing and holding on the sheet.
public struct PaintMixRecipe: Equatable, Sendable {
    public var pigment: OilPigment
    public var emulsionStyle: EmulsionStyle
    /// Fraction of cold water carried together with the thinned oil paint (0.15...0.92).
    public var waterInMixRatio: Float
    /// Oil pigment concentration / body (0.0 = airy watery veil, 0.45 = balanced medium, 0.90 = bold dark rich).
    public var oilConcentration: Float
    /// Nozzle pour stream radius in physical millimeters.
    public var nozzleRadiusMM: Float
    /// Flow rate multiplier (controls how fast a held puddle swells outward).
    public var flowRate: Float

    public init(
        pigment: OilPigment = PigmentCatalog.phthaloBlue,
        emulsionStyle: EmulsionStyle = .oilIntoWaterVeil,
        waterInMixRatio: Float = 0.68,
        oilConcentration: Float = 0.48,
        nozzleRadiusMM: Float = 15.0,
        flowRate: Float = 1.0
    ) {
        self.pigment = pigment
        self.emulsionStyle = emulsionStyle
        self.waterInMixRatio = waterInMixRatio
        self.oilConcentration = oilConcentration
        self.nozzleRadiusMM = nozzleRadiusMM
        self.flowRate = flowRate
    }

    /// Initial volatile solvent (White Spirit) fraction in the oil film.
    public var initialSolventFraction: Float {
        min(max(0.95 - oilConcentration * 0.68, 0.14), 0.96)
    }

    public static let studioDefault = PaintMixRecipe()
}
