import UIKit

final class QuickAddResultsHeaderView: UICollectionReusableView {
    private let titleLabel = UILabel()
    private let duplicateLabel = UILabel()
    private let hairlineView = HairlineView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        configureLayout()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(totalCount: Int, duplicateCount: Int) {
        titleLabel.text = String(localized: "\(totalCount) Found")
        if duplicateCount > 0 {
            duplicateLabel.text = String(localized: "\(duplicateCount) already pending")
            duplicateLabel.isHidden = false
        } else {
            duplicateLabel.text = nil
            duplicateLabel.isHidden = true
        }
    }
}

private extension QuickAddResultsHeaderView {
    func configureLayout() {
        backgroundColor = TotePalette.paper

        titleLabel.font = ParcelTypography.sectionHeaderTitleFont
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = TotePalette.inkMuted
        titleLabel.numberOfLines = 0

        duplicateLabel.font = ParcelTypography.sectionHeaderCountFont
        duplicateLabel.adjustsFontForContentSizeCategory = true
        duplicateLabel.textColor = TotePalette.inkMuted
        duplicateLabel.setContentHuggingPriority(.required, for: .horizontal)
        duplicateLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        let stackView = UIStackView(arrangedSubviews: [titleLabel, duplicateLabel])
        stackView.translatesAutoresizingMaskIntoConstraints = false
        stackView.axis = .horizontal
        stackView.alignment = .firstBaseline
        stackView.spacing = 8

        addSubview(stackView)
        addSubview(hairlineView)

        NSLayoutConstraint.activate([
            stackView.topAnchor.constraint(equalTo: topAnchor, constant: 18),
            stackView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            stackView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            stackView.bottomAnchor.constraint(equalTo: hairlineView.topAnchor, constant: -7),

            hairlineView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            hairlineView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            hairlineView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }
}
