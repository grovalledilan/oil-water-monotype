import Foundation
import simd

/// Preset light bends and creases of the flexible paper sheet (inspired by real Arches 300 gsm handling).
public enum SheetCreasePreset: String, CaseIterable, Identifiable, Sendable {
    case flat
    case diagSlash     // Light diagonal crease (/) — channels waves into dramatic diagonal orchid wings
    case diagBackslash // Opposite diagonal crease (\)
    case centerGutter  // Vertical V-chute (lifting both left & right sides like hands forming an orchid)
    case horizontalV   // Horizontal V-chute
    case softWave      // Supple double curve (typical of back-wetted 300 gsm paper)

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .flat: return "Ровно"
        case .diagSlash: return "Залом ╱"
        case .diagBackslash: return "Залом ╲"
        case .centerGutter: return "Жёлоб V"
        case .horizontalV: return "Жёлоб ═"
        case .softWave: return "Волна"
        }
    }

    /// Crease axis angle in radians (direction along the fold valley).
    public var angleRadians: Float {
        switch self {
        case .flat: return 0
        case .diagSlash: return -.pi / 4.0
        case .diagBackslash: return .pi / 4.0
        case .centerGutter: return .pi / 2.0
        case .horizontalV: return 0.0
        case .softWave: return .pi / 6.0
        }
    }
}

/// Real-time 3D sheet bending & light creasing state applied to both gravity flow and paper lighting.
public struct SheetBendState: Equatable, Sendable {
    public var creasePreset: SheetCreasePreset
    /// Depth of the light paper fold/crease (0 = flat, 0.45 = gentle crease, 1.0 = pronounced sharp valley).
    public var creaseDepth: Float
    /// Individual corner lifts in [0..1]: x = Top-Left, y = Top-Right, z = Bottom-Left, w = Bottom-Right.
    public var cornerLift: SIMD4<Float>

    public init(
        creasePreset: SheetCreasePreset = .flat,
        creaseDepth: Float = 0.0,
        cornerLift: SIMD4<Float> = .zero
    ) {
        self.creasePreset = creasePreset
        self.creaseDepth = creaseDepth
        self.cornerLift = cornerLift
    }

    public static let flat = SheetBendState()

    public mutating func applyPreset(_ preset: SheetCreasePreset) {
        self.creasePreset = preset
        switch preset {
        case .flat:
            self.creaseDepth = 0.0
            self.cornerLift = .zero
        case .diagSlash:
            self.creaseDepth = 0.58
            self.cornerLift = SIMD4<Float>(0.35, 0.0, 0.0, 0.35)
        case .diagBackslash:
            self.creaseDepth = 0.58
            self.cornerLift = SIMD4<Float>(0.0, 0.35, 0.35, 0.0)
        case .centerGutter:
            self.creaseDepth = 0.65
            self.cornerLift = SIMD4<Float>(0.45, 0.45, 0.45, 0.45)
        case .horizontalV:
            self.creaseDepth = 0.60
            self.cornerLift = SIMD4<Float>(0.40, 0.40, 0.40, 0.40)
        case .softWave:
            self.creaseDepth = 0.48
            self.cornerLift = SIMD4<Float>(0.22, 0.0, 0.0, 0.28)
        }
    }

    /// Packed crease parameters for GPU: x = depth, y = cos(angle), z = sin(angle), w = mode (0=V-crease, 1=softWave).
    public var packedCreaseParams: SIMD4<Float> {
        let a = creasePreset.angleRadians
        let mode: Float = (creasePreset == .softWave) ? 1.0 : 0.0
        let effectiveDepth = (creasePreset == .flat) ? 0.0 : creaseDepth
        return SIMD4<Float>(effectiveDepth, cos(a), sin(a), mode)
    }
}
