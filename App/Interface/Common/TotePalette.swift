import UIKit

enum TotePalette {
    static let paper = dynamic(
        light: hex(0xFFFFFF),
        lightHighContrast: hex(0xFFFFFF),
        dark: hex(0x09090B),
        darkHighContrast: hex(0x000000)
    )

    static let surfaceSubtle = dynamic(
        light: hex(0xF6F6F7),
        lightHighContrast: hex(0xEBEBEF),
        dark: hex(0x131316),
        darkHighContrast: hex(0x1C1C22)
    )

    static let surfaceMuted = dynamic(
        light: hex(0xEFEFF2),
        lightHighContrast: hex(0xE2E2E8),
        dark: hex(0x1A1A1F),
        darkHighContrast: hex(0x26262E)
    )

    static let inkPrimary = dynamic(
        light: hex(0x111113),
        lightHighContrast: hex(0x000000),
        dark: hex(0xF5F5F7),
        darkHighContrast: hex(0xFFFFFF)
    )

    static let inkSecondary = dynamic(
        light: hex(0x6B6B72),
        lightHighContrast: hex(0x48484E),
        dark: hex(0x94949F),
        darkHighContrast: hex(0xB8B8C2)
    )

    static let inkMuted = dynamic(
        light: hex(0x7A7A84),
        lightHighContrast: hex(0x595960),
        dark: hex(0x7E7E8A),
        darkHighContrast: hex(0xA0A0AC)
    )

    static let codePrefixInk = dynamic(
        light: hex(0x8E8E96),
        lightHighContrast: hex(0x63636A),
        dark: hex(0x767682),
        darkHighContrast: hex(0x9A9AA6)
    )

    static let hairline = dynamic(
        light: hex(0x111113, alpha: 0.08),
        lightHighContrast: hex(0x111113, alpha: 0.18),
        dark: hex(0xFFFFFF, alpha: 0.09),
        darkHighContrast: hex(0xFFFFFF, alpha: 0.24)
    )

    static let hairlineStrong = dynamic(
        light: hex(0x111113, alpha: 0.22),
        lightHighContrast: hex(0x111113, alpha: 0.42),
        dark: hex(0xFFFFFF, alpha: 0.27),
        darkHighContrast: hex(0xFFFFFF, alpha: 0.48)
    )

    static let primaryFill = dynamic(
        light: hex(0x111113),
        lightHighContrast: hex(0x000000),
        dark: hex(0xF5F5F7),
        darkHighContrast: hex(0xFFFFFF)
    )

    static let primaryForeground = dynamic(
        light: hex(0xFFFFFF),
        lightHighContrast: hex(0xFFFFFF),
        dark: hex(0x09090B),
        darkHighContrast: hex(0x000000)
    )

    static let toastBackground = dynamic(
        light: hex(0x111113, alpha: 0.92),
        lightHighContrast: hex(0x000000),
        dark: hex(0x26262C, alpha: 0.94),
        darkHighContrast: hex(0x1C1C22)
    )

    static let toastForeground = dynamic(
        light: hex(0xFFFFFF),
        lightHighContrast: hex(0xFFFFFF),
        dark: hex(0xF5F5F7),
        darkHighContrast: hex(0xFFFFFF)
    )

    static let toastAction = dynamic(
        light: hex(0xFFFFFF, alpha: 0.86),
        lightHighContrast: hex(0xFFFFFF),
        dark: hex(0xF5F5F7),
        darkHighContrast: hex(0xFFFFFF)
    )

    static let semanticWarning = dynamic(
        light: hex(0xC2610C),
        lightHighContrast: hex(0x9A4B06),
        dark: hex(0xF59E0B),
        darkHighContrast: hex(0xFBBF24)
    )

    static let semanticSuccess = dynamic(
        light: hex(0x15803D),
        lightHighContrast: hex(0x116630),
        dark: hex(0x4ADE80),
        darkHighContrast: hex(0x6EE7B7)
    )

    static let semanticDanger = dynamic(
        light: hex(0xC81E1E),
        lightHighContrast: hex(0xA31414),
        dark: hex(0xFF5A52),
        darkHighContrast: hex(0xFF7A73)
    )

    static func hairlineThickness(for traitCollection: UITraitCollection) -> CGFloat {
        1.0 / max(traitCollection.displayScale, 2.0)
    }

    static func makeNavigationBarAppearance(showBottomHairline: Bool = false) -> UINavigationBarAppearance {
        let appearance = UINavigationBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = paper
        appearance.shadowColor = showBottomHairline ? hairline : .clear
        appearance.titleTextAttributes = [
            .foregroundColor: inkPrimary,
        ]
        appearance.largeTitleTextAttributes = [
            .foregroundColor: inkPrimary,
        ]
        return appearance
    }

    static func applyPaperNavigationBar(to navigationBar: UINavigationBar?, showScrollHairline: Bool = true) {
        guard let navigationBar else { return }
        let edgeAppearance = makeNavigationBarAppearance(showBottomHairline: false)
        let scrollAppearance = makeNavigationBarAppearance(showBottomHairline: showScrollHairline)
        navigationBar.standardAppearance = scrollAppearance
        navigationBar.scrollEdgeAppearance = edgeAppearance
        navigationBar.compactAppearance = scrollAppearance
        navigationBar.tintColor = inkPrimary
    }

    private static func dynamic(
        light: UIColor,
        lightHighContrast: UIColor,
        dark: UIColor,
        darkHighContrast: UIColor
    ) -> UIColor {
        UIColor { traits in
            let isHighContrast = traits.accessibilityContrast == .high
            if traits.userInterfaceStyle == .dark {
                return isHighContrast ? darkHighContrast : dark
            }
            return isHighContrast ? lightHighContrast : light
        }
    }

    private static func hex(_ value: UInt32, alpha: CGFloat = 1.0) -> UIColor {
        let red = CGFloat((value >> 16) & 0xFF) / 255.0
        let green = CGFloat((value >> 8) & 0xFF) / 255.0
        let blue = CGFloat(value & 0xFF) / 255.0
        return UIColor(red: red, green: green, blue: blue, alpha: alpha)
    }
}
