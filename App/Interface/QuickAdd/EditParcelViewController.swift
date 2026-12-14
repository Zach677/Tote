import Core
import UIKit

nonisolated enum EditParcelField: Hashable {
    case channel
    case pickupCode
    case station
    case trackingNumber
    case note
}

final class EditParcelViewController: UIViewController {
    enum Mode {
        case new
        case edit(ParsedParcelDraft)
        case editExisting(Parcel)
    }

    private let mode: Mode
    private let dependencies: AppDependencies?
    private let onSave: (ParsedParcelDraft) -> Void
    private let onDelete: ((Parcel) -> Void)?
    private(set) var draft: ParsedParcelDraft
    private var didSelectChannelManually = false

    private let scrollView = UIScrollView()
    private let contentStack = UIStackView()
    private let directionSegment = UISegmentedControl(items: [
        String(localized: "Pickup"),
        String(localized: "Return / Drop-off"),
    ])

    private let codeRow = HairlineFieldRow()
    private let trackingRow = HairlineFieldRow()
    private let channelContainer = UIView()
    private let channelTitleLabel = UILabel()
    private let channelPillsView = WrappingPillFlowView()
    private let channelHairline = HairlineView()
    private let stationRow = HairlineFieldRow()
    private let noteRow = HairlineFieldRow()
    private let validationFooterLabel = UILabel()
    private let deleteButton = UIButton(type: .system)

    private var channelButtons: [PickupChannel: UIButton] = [:]
    private var saveButton: UIBarButtonItem!

    init(
        mode: Mode,
        dependencies: AppDependencies? = nil,
        onSave: @escaping (ParsedParcelDraft) -> Void,
        onDelete: ((Parcel) -> Void)? = nil
    ) {
        self.mode = mode
        self.dependencies = dependencies
        self.onSave = onSave
        self.onDelete = onDelete

        switch mode {
        case .new:
            let initialChannel = dependencies?.preferences.lastUsedChannel ?? .station
            draft = ParsedParcelDraft(direction: .pickup, channel: initialChannel)
            didSelectChannelManually = false
        case let .edit(existing):
            draft = existing
            didSelectChannelManually = true
        case let .editExisting(parcel):
            draft = ParsedParcelDraft(
                id: parcel.id,
                direction: parcel.direction,
                pickupCode: parcel.pickupCode,
                trackingNumber: parcel.trackingNumber,
                channel: parcel.channel,
                stationLabel: parcel.stationLabel,
                note: parcel.note,
                lockerMAC: parcel.lockerMAC,
                lockerSiteID: parcel.lockerSiteID
            )
            didSelectChannelManually = true
        }
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = TotePalette.paper
        configureNavigationBar()
        configureFormLayout()
        syncFormFromDraft()
        updateSaveButtonState()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        expandSheetToLargeIfNeeded()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        expandSheetToLargeIfNeeded()
    }

    private func expandSheetToLargeIfNeeded() {
        guard let sheet = navigationController?.sheetPresentationController else { return }
        if !sheet.detents.contains(where: { $0.identifier == .large }) {
            sheet.detents.append(.large())
        }
        guard sheet.selectedDetentIdentifier != .large else { return }
        if let coordinator = transitionCoordinator {
            coordinator.animate(alongsideTransition: { _ in
                sheet.selectedDetentIdentifier = .large
            })
        } else {
            sheet.animateChanges {
                sheet.selectedDetentIdentifier = .large
            }
        }
    }

    func selectDirection(_ direction: ParcelDirection) {
        draft.direction = direction
        directionSegment.selectedSegmentIndex = direction == .pickup ? 0 : 1
        updateDirectionDependentCopy()
    }

    func selectChannel(_ channel: PickupChannel) {
        didSelectChannelManually = true
        draft.channel = channel
        updateChannelPillStyles()
    }

    func updateField(_ field: EditParcelField, value: String) {
        switch field {
        case .pickupCode:
            draft.pickupCode = value
            autoInferChannelIfAllowed()
        case .station:
            draft.stationLabel = value
        case .trackingNumber:
            draft.trackingNumber = value
            autoInferChannelIfAllowed()
        case .note:
            draft.note = value
        case .channel:
            break
        }
        updateSaveButtonState()
    }

    func commitSave() {
        guard draft.isValid else { return }
        if case .new = mode {
            dependencies?.preferences.lastUsedChannel = draft.channel
        }
        onSave(draft)
    }

    var isSaveEnabled: Bool {
        saveButton?.isEnabled ?? draft.isValid
    }
}

private extension EditParcelViewController {
    func configureNavigationBar() {
        switch mode {
        case .new:
            title = String(localized: "Enter Manually")
        case .edit, .editExisting:
            title = String(localized: "Edit Parcel")
        }
        navigationItem.largeTitleDisplayMode = .never

        if navigationController?.viewControllers.first === self {
            navigationItem.leftBarButtonItem = UIBarButtonItem(
                title: String(localized: "Cancel"),
                primaryAction: UIAction { [weak self] _ in
                    self?.dismiss(animated: true)
                }
            )
        }

        saveButton = UIBarButtonItem.makePrimaryCapsuleItem(
            title: String(localized: "Save"),
            isEnabled: draft.isValid
        ) { [weak self] in
            self?.handleSaveTapped()
        }
        navigationItem.rightBarButtonItem = saveButton
    }

    @objc func handleSaveTapped() {
        commitSave()
    }

    func configureFormLayout() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.alwaysBounceVertical = true
        scrollView.keyboardDismissMode = .interactive
        scrollView.backgroundColor = TotePalette.paper
        view.addSubview(scrollView)

        contentStack.translatesAutoresizingMaskIntoConstraints = false
        contentStack.axis = .vertical
        contentStack.spacing = 0
        scrollView.addSubview(contentStack)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            contentStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 14),
            contentStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -32),
            contentStack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: 20),
            contentStack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -20),
        ])

        directionSegment.selectedSegmentIndex = draft.direction == .pickup ? 0 : 1
        directionSegment.backgroundColor = TotePalette.surfaceSubtle
        directionSegment.selectedSegmentTintColor = TotePalette.paper
        directionSegment.setTitleTextAttributes([.foregroundColor: TotePalette.inkSecondary], for: .normal)
        directionSegment.setTitleTextAttributes([.foregroundColor: TotePalette.inkPrimary], for: .selected)
        directionSegment.addAction(
            UIAction { [weak self] _ in
                guard let self else { return }
                let direction: ParcelDirection = directionSegment.selectedSegmentIndex == 0 ? .pickup : .outbound
                selectDirection(direction)
            },
            for: .valueChanged
        )

        codeRow.configure(
            label: String(localized: "Pickup Code"),
            placeholder: String(localized: "e.g. 3-2-1048"),
            font: ParcelTypography.formCodeInputFont,
            keyboardType: .asciiCapable,
            autocapitalizationType: .allCharacters,
            disableCorrections: true,
            returnKeyType: .next,
            onTextChange: { [weak self] text in
                self?.updateField(.pickupCode, value: text)
            },
            onReturn: { [weak self] in
                self?.trackingRow.focusField()
            }
        )

        trackingRow.configure(
            label: String(localized: "Tracking Number"),
            placeholder: String(localized: "Optional, e.g. SF1000200030"),
            font: ParcelTypography.trackingNumberFont,
            keyboardType: .asciiCapable,
            autocapitalizationType: .allCharacters,
            disableCorrections: true,
            returnKeyType: .next,
            onTextChange: { [weak self] text in
                self?.updateField(.trackingNumber, value: text)
            },
            onReturn: { [weak self] in
                self?.stationRow.focusField()
            }
        )

        configureChannelRow()

        stationRow.configure(
            label: String(localized: "Station / Locker"),
            placeholder: String(localized: "e.g. Xinghe Cainiao Station"),
            font: .preferredFont(forTextStyle: .body),
            keyboardType: .default,
            autocapitalizationType: .words,
            disableCorrections: false,
            returnKeyType: .next,
            onTextChange: { [weak self] text in
                self?.updateField(.station, value: text)
            },
            onReturn: { [weak self] in
                self?.noteRow.focusField()
            }
        )

        noteRow.configure(
            label: String(localized: "Note"),
            placeholder: String(localized: "Optional, e.g. West shelf, return item"),
            font: .preferredFont(forTextStyle: .body),
            keyboardType: .default,
            autocapitalizationType: .sentences,
            disableCorrections: false,
            returnKeyType: .done,
            onTextChange: { [weak self] text in
                self?.updateField(.note, value: text)
            },
            onReturn: { [weak self] in
                self?.view.endEditing(true)
            }
        )

        validationFooterLabel.text = String(localized: "Enter a code or tracking number to save")
        validationFooterLabel.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(
            for: .systemFont(ofSize: 12, weight: .regular),
            maximumPointSize: 18
        )
        validationFooterLabel.textColor = TotePalette.inkMuted
        validationFooterLabel.numberOfLines = 0
        validationFooterLabel.adjustsFontForContentSizeCategory = true

        contentStack.addArrangedSubview(directionSegment)
        contentStack.setCustomSpacing(16, after: directionSegment)
        contentStack.addArrangedSubview(codeRow)
        contentStack.addArrangedSubview(trackingRow)
        contentStack.addArrangedSubview(channelContainer)
        contentStack.addArrangedSubview(stationRow)
        contentStack.addArrangedSubview(noteRow)
        contentStack.setCustomSpacing(12, after: noteRow)
        contentStack.addArrangedSubview(validationFooterLabel)

        if case let .editExisting(parcel) = mode, onDelete != nil {
            var deleteConfig = UIButton.Configuration.plain()
            deleteConfig.baseForegroundColor = TotePalette.semanticDanger
            var deleteAttr = AttributedString(String(localized: "Delete Parcel"))
            deleteAttr.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(
                for: .systemFont(ofSize: 14.5, weight: .medium),
                maximumPointSize: 20
            )
            deleteConfig.attributedTitle = deleteAttr
            deleteConfig.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 20, bottom: 12, trailing: 20)
            deleteButton.configuration = deleteConfig
            deleteButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            deleteButton.addAction(
                UIAction { [weak self] _ in
                    self?.presentDeleteConfirmation(for: parcel)
                },
                for: .touchUpInside
            )
            contentStack.setCustomSpacing(24, after: validationFooterLabel)
            contentStack.addArrangedSubview(deleteButton)
        }

        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) { (controller: Self, _) in
            controller.updateChannelPillStyles()
        }
    }

    func configureChannelRow() {
        channelTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        channelTitleLabel.text = String(localized: "Channel")
        channelTitleLabel.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(
            for: .systemFont(ofSize: 12, weight: .regular),
            maximumPointSize: 18
        )
        channelTitleLabel.textColor = TotePalette.inkMuted
        channelTitleLabel.adjustsFontForContentSizeCategory = true

        channelPillsView.translatesAutoresizingMaskIntoConstraints = false
        var pills: [UIButton] = []
        for channel in PickupChannel.allCases {
            let button = UIButton(type: .system)
            button.layer.cornerRadius = 15
            button.layer.cornerCurve = .continuous
            button.addAction(
                UIAction { [weak self] _ in
                    self?.selectChannel(channel)
                },
                for: .touchUpInside
            )
            channelButtons[channel] = button
            pills.append(button)
        }
        channelPillsView.setButtons(pills)

        channelContainer.addSubview(channelTitleLabel)
        channelContainer.addSubview(channelPillsView)
        channelContainer.addSubview(channelHairline)

        NSLayoutConstraint.activate([
            channelTitleLabel.topAnchor.constraint(equalTo: channelContainer.topAnchor, constant: 12),
            channelTitleLabel.leadingAnchor.constraint(equalTo: channelContainer.leadingAnchor),
            channelTitleLabel.trailingAnchor.constraint(equalTo: channelContainer.trailingAnchor),

            channelPillsView.topAnchor.constraint(equalTo: channelTitleLabel.bottomAnchor, constant: 10),
            channelPillsView.leadingAnchor.constraint(equalTo: channelContainer.leadingAnchor),
            channelPillsView.trailingAnchor.constraint(equalTo: channelContainer.trailingAnchor),
            channelPillsView.bottomAnchor.constraint(equalTo: channelHairline.topAnchor, constant: -12),

            channelHairline.leadingAnchor.constraint(equalTo: channelContainer.leadingAnchor),
            channelHairline.trailingAnchor.constraint(equalTo: channelContainer.trailingAnchor),
            channelHairline.bottomAnchor.constraint(equalTo: channelContainer.bottomAnchor),
        ])
    }

    func syncFormFromDraft() {
        directionSegment.selectedSegmentIndex = draft.direction == .pickup ? 0 : 1
        codeRow.setText(draft.pickupCode)
        trackingRow.setText(draft.trackingNumber)
        stationRow.setText(draft.stationLabel)
        noteRow.setText(draft.note)
        updateDirectionDependentCopy()
        updateChannelPillStyles()
    }

    func updateDirectionDependentCopy() {
        if draft.direction == .outbound {
            codeRow.updateCopy(
                label: String(localized: "Drop-off Code"),
                placeholder: String(localized: "e.g. TH-9048")
            )
            stationRow.updateCopy(
                label: String(localized: "Station / Locker"),
                placeholder: String(localized: "e.g. Maple Rd Return Point")
            )
        } else {
            codeRow.updateCopy(
                label: String(localized: "Pickup Code"),
                placeholder: String(localized: "e.g. 3-2-1048")
            )
            stationRow.updateCopy(
                label: String(localized: "Station / Locker"),
                placeholder: String(localized: "e.g. Xinghe Cainiao Station")
            )
        }
    }

    func updateChannelPillStyles() {
        let borderColor = TotePalette.hairlineStrong.resolvedColor(with: traitCollection).cgColor
        for channel in PickupChannel.allCases {
            guard let button = channelButtons[channel] else { continue }
            let isSelected = channel == draft.channel
            var config = UIButton.Configuration.plain()
            config.baseForegroundColor = isSelected ? TotePalette.primaryForeground : TotePalette.inkSecondary
            var attr = AttributedString(channel.localizedName)
            attr.font = ParcelTypography.pillFont
            config.attributedTitle = attr
            config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 13, bottom: 6, trailing: 13)
            button.configuration = config
            button.backgroundColor = isSelected ? TotePalette.primaryFill : .clear
            button.layer.borderWidth = isSelected ? 0 : 0.5
            button.layer.borderColor = borderColor
            button.accessibilityTraits = isSelected ? [.button, .selected] : [.button]
        }
        channelPillsView.setNeedsLayout()
    }

    func autoInferChannelIfAllowed() {
        guard case .new = mode, !didSelectChannelManually else { return }
        let parser = dependencies?.parser ?? PickupParser()
        if let inferred = parser.inferChannel(
            pickupCode: draft.pickupCode,
            trackingNumber: draft.trackingNumber
        ) {
            draft.channel = inferred
            updateChannelPillStyles()
        }
    }

    func updateSaveButtonState() {
        saveButton?.updatePrimaryCapsule(title: String(localized: "Save"), isEnabled: draft.isValid)
        validationFooterLabel.isHidden = draft.isValid
    }

    func presentDeleteConfirmation(for parcel: Parcel) {
        let alert = UIAlertController(
            title: String(localized: "Delete This Parcel?"),
            message: nil,
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(
            UIAlertAction(title: String(localized: "Delete"), style: .destructive) { [weak self] _ in
                self?.onDelete?(parcel)
            }
        )
        present(alert, animated: true)
    }
}

private final class HairlineFieldRow: UIControl {
    private let titleLabel = UILabel()
    private let textField = UITextField()
    private let hairlineView = HairlineView()
    private var onTextChange: (String) -> Void = { _ in }
    private var onReturn: () -> Void = {}

    override init(frame: CGRect) {
        super.init(frame: frame)
        configureLayout()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(
        label: String,
        placeholder: String,
        font: UIFont,
        keyboardType: UIKeyboardType,
        autocapitalizationType: UITextAutocapitalizationType,
        disableCorrections: Bool,
        returnKeyType: UIReturnKeyType,
        onTextChange: @escaping (String) -> Void,
        onReturn: @escaping () -> Void
    ) {
        titleLabel.text = label
        textField.attributedPlaceholder = NSAttributedString(
            string: placeholder,
            attributes: [.foregroundColor: TotePalette.inkMuted]
        )
        textField.font = font
        textField.keyboardType = keyboardType
        textField.autocapitalizationType = autocapitalizationType
        textField.autocorrectionType = disableCorrections ? .no : .default
        textField.smartDashesType = disableCorrections ? .no : .default
        textField.smartQuotesType = disableCorrections ? .no : .default
        textField.returnKeyType = returnKeyType
        self.onTextChange = onTextChange
        self.onReturn = onReturn
    }

    func updateCopy(label: String, placeholder: String) {
        titleLabel.text = label
        textField.attributedPlaceholder = NSAttributedString(
            string: placeholder,
            attributes: [.foregroundColor: TotePalette.inkMuted]
        )
    }

    func setText(_ text: String) {
        textField.text = text
    }

    func focusField() {
        textField.becomeFirstResponder()
    }

    private func configureLayout() {
        addAction(
            UIAction { [weak self] _ in
                self?.textField.becomeFirstResponder()
            },
            for: .touchUpInside
        )

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(
            for: .systemFont(ofSize: 12, weight: .regular),
            maximumPointSize: 18
        )
        titleLabel.textColor = TotePalette.inkMuted
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.numberOfLines = 0
        titleLabel.isUserInteractionEnabled = false

        textField.translatesAutoresizingMaskIntoConstraints = false
        textField.adjustsFontForContentSizeCategory = true
        textField.textColor = TotePalette.inkPrimary
        textField.clearButtonMode = .whileEditing
        textField.addAction(
            UIAction { [weak self] _ in
                guard let self else { return }
                onTextChange(textField.text ?? "")
            },
            for: .editingChanged
        )
        textField.addAction(
            UIAction { [weak self] _ in
                self?.onReturn()
            },
            for: .primaryActionTriggered
        )

        addSubview(titleLabel)
        addSubview(textField)
        addSubview(hairlineView)

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor),

            textField.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 6),
            textField.leadingAnchor.constraint(equalTo: leadingAnchor),
            textField.trailingAnchor.constraint(equalTo: trailingAnchor),
            textField.heightAnchor.constraint(greaterThanOrEqualToConstant: 32),
            textField.bottomAnchor.constraint(equalTo: hairlineView.topAnchor, constant: -10),

            hairlineView.leadingAnchor.constraint(equalTo: leadingAnchor),
            hairlineView.trailingAnchor.constraint(equalTo: trailingAnchor),
            hairlineView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }
}

private final class WrappingPillFlowView: UIView {
    private var buttons: [UIButton] = []
    private var heightConstraint: NSLayoutConstraint?
    private let horizontalSpacing: CGFloat = 8
    private let verticalSpacing: CGFloat = 8

    override init(frame: CGRect) {
        super.init(frame: frame)
        let constraint = heightAnchor.constraint(equalToConstant: 34)
        constraint.priority = .defaultHigh
        constraint.isActive = true
        heightConstraint = constraint
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setButtons(_ buttons: [UIButton]) {
        for existing in self.buttons {
            existing.removeFromSuperview()
        }
        self.buttons = buttons
        for button in buttons {
            button.translatesAutoresizingMaskIntoConstraints = true
            addSubview(button)
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let availableWidth = bounds.width
        guard availableWidth > 0 else { return }

        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0

        for button in buttons {
            let measured = measureButton(button, maxWidth: availableWidth)
            let width = min(max(44, ceil(measured.width)), availableWidth)
            let height = max(30, ceil(measured.height))
            if x > 0, x + width > availableWidth {
                x = 0
                y += rowHeight + verticalSpacing
                rowHeight = 0
            }
            button.frame = CGRect(x: x, y: y, width: width, height: height)
            button.layer.cornerRadius = height * 0.5
            x += width + horizontalSpacing
            rowHeight = max(rowHeight, height)
        }

        let totalHeight = max(30, y + rowHeight)
        if let heightConstraint, abs(heightConstraint.constant - totalHeight) > 0.5 {
            heightConstraint.constant = totalHeight
        }
    }

    private func measureButton(_ button: UIButton, maxWidth: CGFloat) -> CGSize {
        let fitting = button.systemLayoutSizeFitting(
            CGSize(width: maxWidth, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .fittingSizeLevel,
            verticalFittingPriority: .fittingSizeLevel
        )
        if fitting.width.isFinite, fitting.height.isFinite, fitting.width > 0, fitting.height > 0 {
            return fitting
        }
        let fallback = button.sizeThatFits(CGSize(width: maxWidth, height: 1000))
        return CGSize(
            width: fallback.width.isFinite ? fallback.width : 80,
            height: fallback.height.isFinite ? fallback.height : 32
        )
    }
}
