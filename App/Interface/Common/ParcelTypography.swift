import Core
import UIKit

enum ParcelTypography {
    enum OpticalCodeStyle {
        case dashboardPending
        case dashboardTrackingOnly
        case dashboardPickedUp
        case sheetSmartLocker
        case sheetGenericLarge
        case quickAddDraft
    }

    static var dashboardTitleFont: UIFont {
        UIFontMetrics(forTextStyle: .title2).scaledFont(
            for: .systemFont(ofSize: 26, weight: .bold),
            maximumPointSize: 30
        )
    }

    static var dashboardCountFont: UIFont {
        UIFontMetrics(forTextStyle: .subheadline).scaledFont(
            for: .monospacedSystemFont(ofSize: 14, weight: .medium),
            maximumPointSize: 18
        )
    }

    static var sectionHeaderTitleFont: UIFont {
        UIFontMetrics(forTextStyle: .caption1).scaledFont(
            for: .systemFont(ofSize: 12, weight: .semibold),
            maximumPointSize: 18
        )
    }

    static var sectionHeaderCountFont: UIFont {
        UIFontMetrics(forTextStyle: .caption1).scaledFont(
            for: .monospacedSystemFont(ofSize: 11.5, weight: .regular),
            maximumPointSize: 18
        )
    }

    static var rowMetaFont: UIFont {
        UIFontMetrics(forTextStyle: .footnote).scaledFont(
            for: .systemFont(ofSize: 13, weight: .regular),
            maximumPointSize: 20
        )
    }

    static var rowMetaMediumFont: UIFont {
        UIFontMetrics(forTextStyle: .footnote).scaledFont(
            for: .systemFont(ofSize: 13, weight: .medium),
            maximumPointSize: 20
        )
    }

    static var formCodeInputFont: UIFont {
        UIFontMetrics(forTextStyle: .title2).scaledFont(
            for: .monospacedSystemFont(ofSize: 23, weight: .semibold),
            maximumPointSize: 34
        )
    }

    static var trackingNumberFont: UIFont {
        UIFontMetrics(forTextStyle: .callout).scaledFont(
            for: .monospacedSystemFont(ofSize: 16, weight: .medium),
            maximumPointSize: 26
        )
    }

    static var compartmentHeroFont: UIFont {
        UIFontMetrics(forTextStyle: .largeTitle).scaledFont(
            for: .monospacedSystemFont(ofSize: 56, weight: .semibold),
            maximumPointSize: 70
        )
    }

    static var overdueAmountFont: UIFont {
        UIFontMetrics(forTextStyle: .largeTitle).scaledFont(
            for: .monospacedSystemFont(ofSize: 34, weight: .semibold),
            maximumPointSize: 44
        )
    }

    static var toastFont: UIFont {
        UIFontMetrics(forTextStyle: .subheadline).scaledFont(
            for: .monospacedDigitSystemFont(ofSize: 13.5, weight: .medium),
            maximumPointSize: 18
        )
    }

    static var toastActionFont: UIFont {
        UIFontMetrics(forTextStyle: .subheadline).scaledFont(
            for: .systemFont(ofSize: 13.5, weight: .semibold),
            maximumPointSize: 18
        )
    }

    static var pillFont: UIFont {
        UIFontMetrics(forTextStyle: .footnote).scaledFont(
            for: .systemFont(ofSize: 12.5, weight: .medium),
            maximumPointSize: 18
        )
    }

    static var accentForegroundColor: UIColor {
        TotePalette.primaryForeground
    }

    static func attributedOpticalCode(
        _ rawText: String,
        isTrackingOnly: Bool,
        style: OpticalCodeStyle
    ) -> NSAttributedString {
        let displayText = isTrackingOnly
            ? rawText
            : PickupCodeDisplayFormatter.formattedDisplayCode(rawText)
        let split = PickupCodeDisplayFormatter.split(displayText)

        let prefixFont: UIFont
        let highlightFont: UIFont
        let prefixColor: UIColor
        let highlightColor: UIColor
        let kern: CGFloat

        switch style {
        case .dashboardPending:
            prefixFont = UIFontMetrics(forTextStyle: .title2).scaledFont(
                for: .monospacedSystemFont(ofSize: 22, weight: .medium),
                maximumPointSize: 38
            )
            highlightFont = UIFontMetrics(forTextStyle: .title2).scaledFont(
                for: .monospacedSystemFont(ofSize: 22, weight: .semibold),
                maximumPointSize: 38
            )
            prefixColor = TotePalette.codePrefixInk
            highlightColor = TotePalette.inkPrimary
            kern = -0.4

        case .dashboardTrackingOnly:
            prefixFont = UIFontMetrics(forTextStyle: .callout).scaledFont(
                for: .monospacedSystemFont(ofSize: 16, weight: .regular),
                maximumPointSize: 26
            )
            highlightFont = UIFontMetrics(forTextStyle: .callout).scaledFont(
                for: .monospacedSystemFont(ofSize: 16, weight: .semibold),
                maximumPointSize: 26
            )
            prefixColor = TotePalette.codePrefixInk
            highlightColor = TotePalette.inkPrimary
            kern = -0.2

        case .dashboardPickedUp:
            prefixFont = UIFontMetrics(forTextStyle: .title3).scaledFont(
                for: .monospacedSystemFont(ofSize: 19, weight: .regular),
                maximumPointSize: 32
            )
            highlightFont = UIFontMetrics(forTextStyle: .title3).scaledFont(
                for: .monospacedSystemFont(ofSize: 19, weight: .medium),
                maximumPointSize: 32
            )
            prefixColor = TotePalette.inkMuted
            highlightColor = TotePalette.inkSecondary
            kern = -0.3

        case .sheetSmartLocker:
            prefixFont = UIFontMetrics(forTextStyle: .largeTitle).scaledFont(
                for: .monospacedSystemFont(ofSize: 34, weight: .medium),
                maximumPointSize: 48
            )
            highlightFont = UIFontMetrics(forTextStyle: .largeTitle).scaledFont(
                for: .monospacedSystemFont(ofSize: 34, weight: .semibold),
                maximumPointSize: 48
            )
            prefixColor = TotePalette.codePrefixInk
            highlightColor = TotePalette.inkPrimary
            kern = -0.8

        case .sheetGenericLarge:
            prefixFont = UIFontMetrics(forTextStyle: .largeTitle).scaledFont(
                for: .monospacedSystemFont(ofSize: 42, weight: .medium),
                maximumPointSize: 56
            )
            highlightFont = UIFontMetrics(forTextStyle: .largeTitle).scaledFont(
                for: .monospacedSystemFont(ofSize: 42, weight: .semibold),
                maximumPointSize: 56
            )
            prefixColor = TotePalette.codePrefixInk
            highlightColor = TotePalette.inkPrimary
            kern = -1.0

        case .quickAddDraft:
            prefixFont = UIFontMetrics(forTextStyle: .title3).scaledFont(
                for: .monospacedSystemFont(ofSize: 19, weight: .medium),
                maximumPointSize: 32
            )
            highlightFont = UIFontMetrics(forTextStyle: .title3).scaledFont(
                for: .monospacedSystemFont(ofSize: 19, weight: .semibold),
                maximumPointSize: 32
            )
            prefixColor = TotePalette.codePrefixInk
            highlightColor = TotePalette.inkPrimary
            kern = -0.3
        }

        let attributed = NSMutableAttributedString()
        if !split.prefix.isEmpty {
            attributed.append(
                NSAttributedString(
                    string: split.prefix,
                    attributes: [
                        .font: prefixFont,
                        .foregroundColor: prefixColor,
                        .kern: kern,
                    ]
                )
            )
        }
        if !split.highlight.isEmpty {
            attributed.append(
                NSAttributedString(
                    string: split.highlight,
                    attributes: [
                        .font: highlightFont,
                        .foregroundColor: highlightColor,
                        .kern: kern,
                    ]
                )
            )
        }
        return attributed
    }
}
