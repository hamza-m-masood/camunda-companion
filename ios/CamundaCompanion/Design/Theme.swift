import SwiftUI
import UIKit

/// Brand palette, gradients and shared metrics for Camunda Companion.
///
/// Colours are defined as literal sRGB components (the app icon and the widget
/// extension use the same values) so the UI renders identically without an asset
/// catalogue entry.
enum Brand {
    // MARK: Core palette

    /// Primary brand orange — #F26B28.
    static let orange = Color(red: 0.949, green: 0.420, blue: 0.157)
    /// Warm amber — #FFA23A.
    static let amber = Color(red: 1.000, green: 0.635, blue: 0.227)
    /// Deep navy — #131A2E.
    static let navy = Color(red: 0.075, green: 0.102, blue: 0.180)
    /// Darkest navy used behind the brand glow on the lock screen.
    static let night = Color(red: 0.043, green: 0.059, blue: 0.110)
    /// Soft slate for secondary accents.
    static let slate = Color(red: 0.420, green: 0.463, blue: 0.553)

    // MARK: Semantic tints

    static let green = Color(red: 0.204, green: 0.659, blue: 0.353)
    static let blue = Color(red: 0.214, green: 0.478, blue: 0.922)
    static let red = Color(red: 0.878, green: 0.267, blue: 0.239)

    // MARK: Gradients

    /// Signature orange → amber gradient.
    static let gradient = LinearGradient(
        colors: [orange, amber],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    /// Night-sky gradient for surfaces that carry white text (lock screen).
    static let nightGradient = LinearGradient(
        colors: [night, navy],
        startPoint: .top,
        endPoint: .bottom
    )

    // MARK: Surfaces

    /// Page background — adapts to light and dark mode.
    static let background = Color(uiColor: .systemGroupedBackground)
    /// Elevated card surface — adapts to light and dark mode.
    static let card = Color(uiColor: .secondarySystemGroupedBackground)
    /// Hairline border around cards and pills.
    static let hairline = Color.primary.opacity(0.06)

    // MARK: Metrics

    static let cornerRadius: CGFloat = 18
    static let smallCornerRadius: CGFloat = 12

    // MARK: Helpers

    /// Builds a colour that resolves to `light` in light mode and `dark` in dark
    /// mode, so tinted labels stay legible on both.
    static func adaptive(light: UIColor, dark: UIColor) -> Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : light
        })
    }
}
