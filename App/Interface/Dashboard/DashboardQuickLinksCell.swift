import UIKit

final class DashboardQuickLinksCell: UICollectionViewListCell {
    private let scrollView = UIScrollView()
    private let stackView = UIStackView()
    private var pillButtons: [UIButton] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        configureLayout()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(links: [HomeQuickLink], onTap: @escaping (HomeQuickLink) -> Void) {
        for view in stackView.arrangedSubviews {
            stackView.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        pillButtons.removeAll()

        for link in links {
            let button = UIButton(type: .system)
            var config = UIButton.Configuration.plain()
            config.baseForegroundColor = TotePalette.inkSecondary
            var attr = AttributedString(link.localizedTitle)
            attr.font = ParcelTypography.pillFont
            config.attributedTitle = attr
            config.image = UIImage(
                systemName: "arrow.up.forward",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .medium)
            )
            config.imagePlacement = .trailing
            config.imagePadding = 5
            config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)
            button.configuration = config
            button.backgroundColor = .clear
            button.layer.cornerRadius = 16
            button.layer.cornerCurve = .continuous
            button.layer.borderWidth = 0.5
            button.layer.borderColor = TotePalette.hairlineStrong.resolvedColor(with: traitCollection).cgColor
            button.accessibilityLabel = link.accessibilityLabel
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 32).isActive = true
            button.addAction(
                UIAction { _ in
                    onTap(link)
                },
                for: .touchUpInside
            )
            stackView.addArrangedSubview(button)
            pillButtons.append(button)
        }
    }
}

private extension DashboardQuickLinksCell {
    func configureLayout() {
        backgroundConfiguration = UIBackgroundConfiguration.clear()

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.alwaysBounceHorizontal = false

        stackView.translatesAutoresizingMaskIntoConstraints = false
        stackView.axis = .horizontal
        stackView.alignment = .center
        stackView.spacing = 8

        contentView.addSubview(scrollView)
        scrollView.addSubview(stackView)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 2),
            scrollView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -10),
            scrollView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            scrollView.heightAnchor.constraint(greaterThanOrEqualToConstant: 36),

            stackView.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            stackView.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            stackView.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 20),
            stackView.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -20),
            stackView.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor),
        ])

        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) { (cell: Self, _) in
            let color = TotePalette.hairlineStrong.resolvedColor(with: cell.traitCollection).cgColor
            for button in cell.pillButtons {
                button.layer.borderColor = color
            }
        }
    }
}
