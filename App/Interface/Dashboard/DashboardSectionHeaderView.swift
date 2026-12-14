import UIKit

final class DashboardSectionHeaderView: UICollectionReusableView {
    private let titleLabel = UILabel()
    private let countLabel = UILabel()
    private let hairlineView = HairlineView()
    private var topSpacingConstraint: NSLayoutConstraint?

    private(set) var displayedCount = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        configureLayout()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(title: String, count: Int, isFirstSection: Bool) {
        titleLabel.attributedText = NSAttributedString(
            string: title,
            attributes: [
                .font: ParcelTypography.sectionHeaderTitleFont,
                .foregroundColor: TotePalette.inkMuted,
                .kern: 0.3,
            ]
        )
        displayedCount = count
        countLabel.text = "\(count)"
        topSpacingConstraint?.constant = isFirstSection ? 8 : 22
    }
}

private extension DashboardSectionHeaderView {
    func configureLayout() {
        backgroundColor = TotePalette.paper

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.numberOfLines = 0

        countLabel.translatesAutoresizingMaskIntoConstraints = false
        countLabel.font = ParcelTypography.sectionHeaderCountFont
        countLabel.adjustsFontForContentSizeCategory = true
        countLabel.textColor = TotePalette.inkMuted
        countLabel.setContentHuggingPriority(.required, for: .horizontal)
        countLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        let rowStack = UIStackView(arrangedSubviews: [titleLabel, countLabel])
        rowStack.translatesAutoresizingMaskIntoConstraints = false
        rowStack.axis = .horizontal
        rowStack.alignment = .firstBaseline
        rowStack.spacing = 8

        addSubview(rowStack)
        addSubview(hairlineView)

        let topConstraint = rowStack.topAnchor.constraint(equalTo: topAnchor, constant: 22)
        topSpacingConstraint = topConstraint

        NSLayoutConstraint.activate([
            topConstraint,
            rowStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            rowStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            rowStack.bottomAnchor.constraint(equalTo: hairlineView.topAnchor, constant: -7),

            hairlineView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            hairlineView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            hairlineView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }
}
