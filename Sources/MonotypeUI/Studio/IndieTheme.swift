import SwiftUI

/// Tactile indie-game studio palette (warm oiled walnut, parchment ink, antique brass, ceramic glaze).
public enum IndieTheme {
    public static let woodSurface = Color(red: 0.155, green: 0.132, blue: 0.114).opacity(0.94)
    public static let recessedWell = Color(red: 0.102, green: 0.088, blue: 0.078)
    public static let warmBorder = Color(red: 0.94, green: 0.85, blue: 0.72).opacity(0.18)
    public static let brass = Color(red: 0.90, green: 0.69, blue: 0.35)
    public static let terracotta = Color(red: 0.85, green: 0.44, blue: 0.32)
    public static let teal = Color(red: 0.35, green: 0.74, blue: 0.72)
    public static let parchment = Color(red: 0.96, green: 0.92, blue: 0.85)
    public static let mutedParchment = Color(red: 0.74, green: 0.68, blue: 0.61)
}

/// Reusable tactile wooden-tray card modifier for the open indie workshop panels.
struct IndieTrayModifier: ViewModifier {
    var cornerRadius: CGFloat = 16

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(IndieTheme.woodSurface)
                    .shadow(color: Color.black.opacity(0.45), radius: 12, y: 6)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color(red: 0.98, green: 0.90, blue: 0.76).opacity(0.26),
                                Color.black.opacity(0.35)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1.2
                    )
            )
    }
}

extension View {
    func indieTray(cornerRadius: CGFloat = 16) -> some View {
        modifier(IndieTrayModifier(cornerRadius: cornerRadius))
    }
}
