import UIKit

final class HairlineView: UIView {
    private var thicknessConstraint: NSLayoutConstraint?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = TotePalette.hairline
        translatesAutoresizingMaskIntoConstraints = false
        let constraint = heightAnchor.constraint(equalToConstant: TotePalette.hairlineThickness(for: traitCollection))
        constraint.isActive = true
        thicknessConstraint = constraint

        registerForTraitChanges([UITraitDisplayScale.self]) { (view: Self, _) in
            view.thicknessConstraint?.constant = TotePalette.hairlineThickness(for: view.traitCollection)
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
