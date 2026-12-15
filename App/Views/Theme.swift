import SwiftUI

enum OpenDiveTheme {
    static let accent = Color(red: 0.13, green: 0.47, blue: 0.92)
    static let accentSecondary = Color(red: 0.20, green: 0.72, blue: 0.78)
    static let success = Color(red: 0.15, green: 0.66, blue: 0.38)
    static let warning = Color(red: 0.92, green: 0.58, blue: 0.12)
    static let danger = Color(red: 0.88, green: 0.26, blue: 0.24)
    static let cardBackground = Color(nsColor: NSColor.controlBackgroundColor)
    static let windowBackground = Color(nsColor: NSColor.windowBackgroundColor)
    static let subtleBorder = Color.primary.opacity(0.08)

    static let logoGradient = LinearGradient(
        colors: [accent, accentSecondary],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

struct OpenDiveCardModifier: ViewModifier {
    var padding: CGFloat = 14

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(OpenDiveTheme.cardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(OpenDiveTheme.subtleBorder, lineWidth: 1)
            )
    }
}

extension View {
    func openDiveCard(padding: CGFloat = 14) -> some View {
        modifier(OpenDiveCardModifier(padding: padding))
    }
}

struct OpenDiveLogo: View {
    var size: CGFloat = 34

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(OpenDiveTheme.logoGradient)
            Image(systemName: "sparkle.magnifyingglass")
                .font(.system(size: size * 0.48, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .shadow(color: OpenDiveTheme.accent.opacity(0.25), radius: 6, y: 2)
    }
}

struct StatusPill: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.12)))
    }
}
