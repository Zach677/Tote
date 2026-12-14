import Core
import UIKit

final class ParcelDetailSheetViewController: UIViewController {
    let dependencies: AppDependencies
    private(set) var parcel: Parcel
    var onParcelUpdated: (Parcel) -> Void = { _ in }
    var onParcelDeleted: (Parcel) -> Void = { _ in }
    var onMarkCompleted: (Parcel.ID) -> Void = { _ in }

    private let scrollView = UIScrollView()
    private let contentStack = UIStackView()
    private let codeRowStack = UIStackView()
    private let codeLabel = UILabel()
    private let copyButton = UIButton(type: .system)
    private let codeHairline = HairlineView()
    private let detailsStack = UIStackView()
    private let primaryButton = UIButton(type: .system)
    private let toastView = CopyToastView()

    private var copyResetTask: Task<Void, Never>?

    init(parcel: Parcel, dependencies: AppDependencies) {
        self.parcel = parcel
        self.dependencies = dependencies
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        copyResetTask?.cancel()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = TotePalette.paper
        configureNavigationBar()
        configureLayout()
        render()
    }

    func copyCode() {
        guard parcel.hasPickupCode else { return }
        dependencies.clipboard.copy(parcel.pickupCode)
        UINotificationFeedbackGenerator(view: copyButton).notificationOccurred(.success)
        UIAccessibility.post(
            notification: .announcement,
            argument: String(localized: "Copied \(parcel.pickupCode)")
        )

        var config = copyButton.configuration ?? .plain()
        var titleAttr = AttributedString(String(localized: "Copied"))
        titleAttr.font = ParcelTypography.pillFont
        config.attributedTitle = titleAttr
        config.baseForegroundColor = TotePalette.inkPrimary
        copyButton.configuration = config

        copyResetTask?.cancel()
        copyResetTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled, let self else { return }
            configureCopyButtonDefault()
        }
    }

    func copyTrackingNumber() {
        guard parcel.hasTrackingNumber else { return }
        dependencies.clipboard.copy(parcel.trackingNumber)
        UINotificationFeedbackGenerator(view: view).notificationOccurred(.success)
        let message = String(localized: "Tracking number copied")
        UIAccessibility.post(notification: .announcement, argument: message)
        toastView.showMessage(message)
    }

    func pushEditParcel() {
        let editor = EditParcelViewController(
            mode: .editExisting(parcel),
            dependencies: dependencies,
            onSave: { [weak self] draft in
                self?.applyEditedDraft(draft)
            },
            onDelete: { [weak self] deleted in
                guard let self else { return }
                if (try? dependencies.parcelStore.delete(id: deleted.id)) != nil {
                    onParcelDeleted(deleted)
                }
                dismiss(animated: true)
            }
        )
        navigationController?.pushViewController(editor, animated: true)
    }

    @discardableResult
    func applyEditedDraft(_ draft: ParsedParcelDraft) -> Bool {
        do {
            let result = try dependencies.parcelStore.updateEditableFields(
                id: parcel.id,
                direction: draft.direction,
                channel: draft.channel,
                pickupCode: draft.pickupCode,
                trackingNumber: draft.trackingNumber,
                stationLabel: draft.stationLabel,
                note: draft.note
            )
            parcel = result.updated
            onParcelUpdated(result.updated)

            let isSignedIn = dependencies.yixiaoji.currentSession != nil
            let route = result.updated.detailRoute(isSignedInToYixiaoji: isSignedIn)
            guard route == .genericPickupCode || route == .genericDropoffCode else {
                dismiss(animated: true)
                return false
            }

            navigationController?.popViewController(animated: true)
            render()
            return true
        } catch {
            dismiss(animated: true)
            return false
        }
    }
}

private extension ParcelDetailSheetViewController {
    func configureNavigationBar() {
        navigationItem.largeTitleDisplayMode = .never
        TotePalette.applyPaperNavigationBar(to: navigationController?.navigationBar)

        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: String(localized: "Close"),
            primaryAction: UIAction { [weak self] _ in
                self?.dismiss(animated: true)
            }
        )
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: String(localized: "Edit"),
            primaryAction: UIAction { [weak self] _ in
                self?.pushEditParcel()
            }
        )
    }

    func configureLayout() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.alwaysBounceVertical = true
        scrollView.backgroundColor = TotePalette.paper
        view.addSubview(scrollView)

        contentStack.translatesAutoresizingMaskIntoConstraints = false
        contentStack.axis = .vertical
        contentStack.spacing = 16
        scrollView.addSubview(contentStack)

        toastView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(toastView)

        codeLabel.numberOfLines = 0
        codeLabel.lineBreakMode = .byCharWrapping
        codeLabel.adjustsFontForContentSizeCategory = true

        configureCopyButtonDefault()
        copyButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 30).isActive = true
        copyButton.setContentHuggingPriority(.required, for: .horizontal)
        copyButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        copyButton.addAction(
            UIAction { [weak self] _ in
                self?.copyCode()
            },
            for: .touchUpInside
        )

        codeRowStack.axis = .horizontal
        codeRowStack.alignment = .center
        codeRowStack.spacing = 12
        codeRowStack.addArrangedSubview(codeLabel)
        codeRowStack.addArrangedSubview(copyButton)

        detailsStack.axis = .vertical
        detailsStack.spacing = 0

        primaryButton.translatesAutoresizingMaskIntoConstraints = false
        primaryButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 48).isActive = true
        primaryButton.addAction(
            UIAction { [weak self] _ in
                guard let self else { return }
                onMarkCompleted(parcel.id)
                dismiss(animated: true)
            },
            for: .touchUpInside
        )

        contentStack.addArrangedSubview(codeRowStack)
        contentStack.addArrangedSubview(codeHairline)
        contentStack.addArrangedSubview(detailsStack)
        contentStack.addArrangedSubview(primaryButton)
        contentStack.setCustomSpacing(24, after: detailsStack)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            contentStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 16),
            contentStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -24),
            contentStack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: 20),
            contentStack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -20),

            toastView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            toastView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -16),
            toastView.leadingAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 20),
            toastView.trailingAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -20),
        ])

        registerForTraitChanges([
            UITraitUserInterfaceStyle.self,
            UITraitAccessibilityContrast.self,
            UITraitPreferredContentSizeCategory.self,
        ]) { (controller: Self, _) in
            controller.copyButton.layer.borderColor = TotePalette.hairlineStrong.resolvedColor(with: controller.traitCollection).cgColor
            controller.updateAdaptiveCodeRow()
        }
        updateAdaptiveCodeRow()
    }

    func updateAdaptiveCodeRow() {
        let isAX = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        codeRowStack.axis = isAX ? .vertical : .horizontal
        codeRowStack.alignment = isAX ? .leading : .center
    }

    func configureCopyButtonDefault() {
        var config = UIButton.Configuration.plain()
        config.baseForegroundColor = TotePalette.inkPrimary
        var titleAttr = AttributedString(String(localized: "Copy"))
        titleAttr.font = ParcelTypography.pillFont
        config.attributedTitle = titleAttr
        config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)
        copyButton.configuration = config
        copyButton.backgroundColor = .clear
        copyButton.layer.cornerRadius = 15
        copyButton.layer.cornerCurve = .continuous
        copyButton.layer.borderWidth = 0.5
        copyButton.layer.borderColor = TotePalette.hairlineStrong.resolvedColor(with: traitCollection).cgColor
    }

    func render() {
        title = parcel.direction == .outbound
            ? String(localized: "Drop-off Code")
            : String(localized: "Pickup Code")

        codeLabel.attributedText = ParcelTypography.attributedOpticalCode(
            parcel.pickupCode,
            isTrackingOnly: false,
            style: .sheetGenericLarge
        )
        codeLabel.accessibilityLabel = parcel.pickupCode

        for subview in detailsStack.arrangedSubviews {
            detailsStack.removeArrangedSubview(subview)
            subview.removeFromSuperview()
        }

        let station = parcel.stationLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        if !station.isEmpty {
            detailsStack.addArrangedSubview(
                makeDetailRow(
                    label: String(localized: "Station / Locker"),
                    value: station,
                    isMonospace: false,
                    onTap: nil
                )
            )
        }

        let note = parcel.note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !note.isEmpty {
            detailsStack.addArrangedSubview(
                makeDetailRow(
                    label: String(localized: "Note"),
                    value: note,
                    isMonospace: false,
                    onTap: nil
                )
            )
        }

        if parcel.hasTrackingNumber {
            detailsStack.addArrangedSubview(
                makeDetailRow(
                    label: String(localized: "Tracking Number"),
                    value: parcel.trackingNumber,
                    isMonospace: true,
                    onTap: { [weak self] in
                        self?.copyTrackingNumber()
                    }
                )
            )
        }

        let timeRow = makeTimeRow()
        detailsStack.addArrangedSubview(timeRow)

        var buttonConfig = UIButton.Configuration.filled()
        buttonConfig.cornerStyle = .capsule
        buttonConfig.baseBackgroundColor = TotePalette.primaryFill
        buttonConfig.baseForegroundColor = TotePalette.primaryForeground
        let buttonTitle = parcel.direction == .outbound
            ? String(localized: "Mark as Sent")
            : String(localized: "Mark as Picked Up")
        var attr = AttributedString(buttonTitle)
        attr.font = UIFontMetrics(forTextStyle: .body).scaledFont(
            for: .systemFont(ofSize: 15.5, weight: .semibold),
            maximumPointSize: 22
        )
        buttonConfig.attributedTitle = attr
        buttonConfig.contentInsets = NSDirectionalEdgeInsets(top: 13, leading: 20, bottom: 13, trailing: 20)
        primaryButton.configuration = buttonConfig
    }

    func makeDetailRow(
        label: String,
        value: String,
        isMonospace: Bool,
        onTap: (() -> Void)?
    ) -> UIView {
        let container = UIControl()
        container.translatesAutoresizingMaskIntoConstraints = false

        let keyLabel = UILabel()
        keyLabel.text = label
        keyLabel.font = ParcelTypography.rowMetaFont
        keyLabel.textColor = TotePalette.inkMuted
        keyLabel.adjustsFontForContentSizeCategory = true
        keyLabel.setContentHuggingPriority(.required, for: .horizontal)

        let valueLabel = UILabel()
        valueLabel.text = value
        valueLabel.font = isMonospace ? ParcelTypography.trackingNumberFont : .preferredFont(forTextStyle: .body)
        valueLabel.textColor = TotePalette.inkPrimary
        valueLabel.adjustsFontForContentSizeCategory = true
        valueLabel.numberOfLines = 0
        valueLabel.textAlignment = .right

        let rowStack = UIStackView(arrangedSubviews: [keyLabel, valueLabel])
        rowStack.translatesAutoresizingMaskIntoConstraints = false
        rowStack.axis = .horizontal
        rowStack.alignment = .center
        rowStack.spacing = 12
        rowStack.isUserInteractionEnabled = false

        if let onTap {
            let copyIcon = UIImageView(
                image: UIImage(
                    systemName: "doc.on.doc",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .regular)
                )
            )
            copyIcon.tintColor = TotePalette.inkMuted
            copyIcon.setContentHuggingPriority(.required, for: .horizontal)
            copyIcon.setContentCompressionResistancePriority(.required, for: .horizontal)
            rowStack.addArrangedSubview(copyIcon)

            container.isAccessibilityElement = true
            container.accessibilityTraits = .button
            container.accessibilityLabel = "\(label), \(value)"
            container.accessibilityHint = String(localized: "Copy tracking number")
            container.addAction(
                UIAction { _ in
                    onTap()
                },
                for: .touchUpInside
            )
        } else {
            container.isUserInteractionEnabled = false
        }

        let hairline = HairlineView()
        container.addSubview(rowStack)
        container.addSubview(hairline)

        NSLayoutConstraint.activate([
            rowStack.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
            rowStack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            rowStack.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            rowStack.bottomAnchor.constraint(equalTo: hairline.topAnchor, constant: -12),

            hairline.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            hairline.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            hairline.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])

        return container
    }

    func makeTimeRow() -> UIView {
        let now = dependencies.now()
        let elapsed = now.timeIntervalSince(parcel.createdAt)
        let isOverdueLocker = parcel.channel == .locker && parcel.direction == .pickup && elapsed > 24 * 3600

        let valueText: String
        let valueColor: UIColor
        if isOverdueLocker {
            let hours = Int(floor(elapsed / 3600))
            valueText = hours >= 48
                ? String(localized: "Stored \(hours / 24) days")
                : String(localized: "Stored \(hours) hr")
            valueColor = TotePalette.semanticWarning
        } else {
            valueText = ParcelListCell.formattedArrivalTime(parcel.createdAt, relativeTo: now)
            valueColor = TotePalette.inkSecondary
        }

        let container = UIView()
        let keyLabel = UILabel()
        keyLabel.text = parcel.channel.localizedName
        keyLabel.font = ParcelTypography.rowMetaFont
        keyLabel.textColor = TotePalette.inkMuted
        keyLabel.adjustsFontForContentSizeCategory = true

        let valueLabel = UILabel()
        valueLabel.text = valueText
        valueLabel.font = isOverdueLocker ? ParcelTypography.rowMetaMediumFont : ParcelTypography.rowMetaFont
        valueLabel.textColor = valueColor
        valueLabel.adjustsFontForContentSizeCategory = true
        valueLabel.textAlignment = .right

        let stack = UIStackView(arrangedSubviews: [keyLabel, valueLabel])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 12

        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -12),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        ])
        return container
    }
}
