import Core
import UIKit

final class DashboardEmptyCell: UICollectionViewListCell {
    private let wireframeCard = UIView()
    private let barOne = UIView()
    private let barTwo = UIView()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let actionButton = UIButton(type: .system)
    private var onAction: () -> Void = {}

    override init(frame: CGRect) {
        super.init(frame: frame)
        configureLayout()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(
        isPending: Bool,
        retentionPolicy: PickedUpRetentionPolicy,
        onAddParcel: @escaping () -> Void
    ) {
        onAction = onAddParcel

        if isPending {
            titleLabel.text = String(localized: "No Pending Parcels")
            subtitleLabel.text = String(localized: "Paste an SMS or pick a photo")
            actionButton.isHidden = false
        } else {
            titleLabel.text = String(localized: "No Picked-Up Parcels")
            if let days = retentionPolicy.retentionDays {
                subtitleLabel.text = String(localized: "Kept for \(days) days")
            } else {
                subtitleLabel.text = String(localized: "Picked-up parcels stay here")
            }
            actionButton.isHidden = true
        }
        updateBorderColors()
    }
}

private extension DashboardEmptyCell {
    func configureLayout() {
        backgroundConfiguration = .clear()

        wireframeCard.translatesAutoresizingMaskIntoConstraints = false
        wireframeCard.backgroundColor = .clear
        wireframeCard.layer.cornerRadius = 12
        wireframeCard.layer.cornerCurve = .continuous
        wireframeCard.layer.borderWidth = 0.5

        barOne.translatesAutoresizingMaskIntoConstraints = false
        barOne.backgroundColor = TotePalette.surfaceMuted
        barOne.layer.cornerRadius = 2.5

        barTwo.translatesAutoresizingMaskIntoConstraints = false
        barTwo.backgroundColor = TotePalette.hairline
        barTwo.layer.cornerRadius = 2.5

        wireframeCard.addSubview(barOne)
        wireframeCard.addSubview(barTwo)

        titleLabel.font = UIFontMetrics(forTextStyle: .headline).scaledFont(
            for: .systemFont(ofSize: 17, weight: .semibold),
            maximumPointSize: 26
        )
        titleLabel.textColor = TotePalette.inkPrimary
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 0
        titleLabel.adjustsFontForContentSizeCategory = true

        subtitleLabel.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(
            for: .systemFont(ofSize: 14, weight: .regular),
            maximumPointSize: 22
        )
        subtitleLabel.textColor = TotePalette.inkSecondary
        subtitleLabel.textAlignment = .center
        subtitleLabel.numberOfLines = 0
        subtitleLabel.adjustsFontForContentSizeCategory = true

        var buttonConfig = UIButton.Configuration.filled()
        buttonConfig.baseBackgroundColor = TotePalette.primaryFill
        buttonConfig.baseForegroundColor = TotePalette.primaryForeground
        buttonConfig.cornerStyle = .capsule
        buttonConfig.title = String(localized: "Add Parcel")
        buttonConfig.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 22, bottom: 10, trailing: 22)
        actionButton.configuration = buttonConfig
        actionButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 40).isActive = true
        actionButton.addAction(
            UIAction { [weak self] _ in
                self?.onAction()
            },
            for: .touchUpInside
        )

        let stack = UIStackView(arrangedSubviews: [wireframeCard, titleLabel, subtitleLabel, actionButton])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 8
        stack.setCustomSpacing(18, after: wireframeCard)
        stack.setCustomSpacing(18, after: subtitleLabel)

        contentView.addSubview(stack)

        NSLayoutConstraint.activate([
            wireframeCard.widthAnchor.constraint(equalToConstant: 112),
            wireframeCard.heightAnchor.constraint(equalToConstant: 44),

            barOne.topAnchor.constraint(equalTo: wireframeCard.topAnchor, constant: 13),
            barOne.leadingAnchor.constraint(equalTo: wireframeCard.leadingAnchor, constant: 14),
            barOne.widthAnchor.constraint(equalTo: wireframeCard.widthAnchor, multiplier: 0.62, constant: -14),
            barOne.heightAnchor.constraint(equalToConstant: 5),

            barTwo.bottomAnchor.constraint(equalTo: wireframeCard.bottomAnchor, constant: -13),
            barTwo.leadingAnchor.constraint(equalTo: wireframeCard.leadingAnchor, constant: 14),
            barTwo.widthAnchor.constraint(equalTo: wireframeCard.widthAnchor, multiplier: 0.88, constant: -24),
            barTwo.heightAnchor.constraint(equalToConstant: 5),

            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 88),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -48),
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 32),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -32),
        ])

        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) { (cell: Self, _) in
            cell.updateBorderColors()
        }
        updateBorderColors()
    }

    func updateBorderColors() {
        wireframeCard.layer.borderColor = TotePalette.hairlineStrong.resolvedColor(with: traitCollection).cgColor
    }
}
