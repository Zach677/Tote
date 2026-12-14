import UIKit

extension UIBarButtonItem {
    static func prominentIconItem(
        systemName: String,
        accessibilityLabel: String,
        isEnabled: Bool = true,
        primaryAction: UIAction
    ) -> UIBarButtonItem {
        let item = UIBarButtonItem(primaryAction: primaryAction)
        item.style = .prominent
        item.image = prominentSymbolImage(systemName: systemName, isEnabled: isEnabled)
        item.accessibilityLabel = accessibilityLabel
        item.isEnabled = isEnabled
        return item
    }

    static func prominentSymbolImage(systemName: String, isEnabled: Bool) -> UIImage? {
        let color: UIColor = isEnabled ? TotePalette.primaryForeground : TotePalette.inkMuted
        return UIImage(systemName: systemName)?
            .withTintColor(color, renderingMode: .alwaysOriginal)
    }

    static func makePrimaryCapsuleItem(
        title: String,
        isEnabled: Bool = true,
        action: @escaping () -> Void
    ) -> UIBarButtonItem {
        let button = UIButton(type: .system)
        button.addAction(
            UIAction { _ in
                action()
            },
            for: .touchUpInside
        )
        let item = UIBarButtonItem(customView: button)
        item.hidesSharedBackground = true
        item.updatePrimaryCapsule(title: title, isEnabled: isEnabled)
        return item
    }

    func updatePrimaryCapsule(title: String? = nil, isEnabled: Bool) {
        self.isEnabled = isEnabled
        guard let button = customView as? UIButton else {
            if let title {
                self.title = title
            }
            return
        }

        let resolvedTitle = title ?? button.accessibilityLabel ?? ""
        var config = UIButton.Configuration.filled()
        config.cornerStyle = .capsule
        config.baseBackgroundColor = isEnabled ? TotePalette.primaryFill : TotePalette.surfaceSubtle
        config.baseForegroundColor = isEnabled ? TotePalette.primaryForeground : TotePalette.inkMuted
        config.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 14, bottom: 7, trailing: 14)

        var attr = AttributedString(resolvedTitle)
        attr.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(
            for: .systemFont(ofSize: 14, weight: .semibold),
            maximumPointSize: 18
        )
        config.attributedTitle = attr
        button.configuration = config
        button.isEnabled = isEnabled
        button.accessibilityLabel = resolvedTitle
        button.sizeToFit()
        button.frame.size.height = max(34, button.frame.size.height)
    }

    func applyProminentTitleContrast() {
        let enabledColor = TotePalette.primaryForeground
        setTitleTextAttributes([.foregroundColor: enabledColor], for: .normal)
        setTitleTextAttributes([.foregroundColor: enabledColor], for: .highlighted)
        setTitleTextAttributes([.foregroundColor: enabledColor.withAlphaComponent(0.65)], for: .disabled)
    }

    func updateProminentIconEnabled(_ isEnabled: Bool, systemName: String) {
        self.isEnabled = isEnabled
        image = Self.prominentSymbolImage(systemName: systemName, isEnabled: isEnabled)
    }
}
