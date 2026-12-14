import Core
import UIKit

final class ParcelListCell: UICollectionViewListCell {
    struct ViewModel {
        let parcel: Parcel
        let isNamedStationSection: Bool
        let isYixiaojiSmartLocker: Bool
        let isLastInSection: Bool
        let now: Date
    }

    private let outerStack = UIStackView()
    private let leadingStack = UIStackView()
    private let trailingStack = UIStackView()
    private let codeLabel = UILabel()
    private let metaLabel = UILabel()
    private let unlockPillButton = HitExpandedButton(type: .system)
    private let checkCircleButton = CheckCircleButton()
    private let copyIconButton = UIButton(type: .system)
    private let restorePillButton = HitExpandedButton(type: .system)
    private let hairlineView = HairlineView()

    private var onUnlockTapped: () -> Void = {}
    private var onPrimaryTrailingTapped: () -> Void = {}
    private var isShowingUnlockPill = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        configureLayout()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        checkCircleButton.resetAppearance()
        onUnlockTapped = {}
        onPrimaryTrailingTapped = {}
    }

    func configure(
        with model: ViewModel,
        onUnlock: @escaping () -> Void,
        onPrimaryTrailingAction: @escaping () -> Void,
        customActions: [UIAccessibilityCustomAction]
    ) {
        let parcel = model.parcel
        onUnlockTapped = onUnlock
        onPrimaryTrailingTapped = onPrimaryTrailingAction
        isShowingUnlockPill = model.isYixiaojiSmartLocker

        if parcel.isPickedUp {
            let rawText = parcel.hasPickupCode ? parcel.pickupCode : parcel.trackingNumber
            codeLabel.attributedText = ParcelTypography.attributedOpticalCode(
                rawText,
                isTrackingOnly: !parcel.hasPickupCode,
                style: .dashboardPickedUp
            )
            codeLabel.accessibilityLabel = rawText
        } else if parcel.isTrackingOnly {
            codeLabel.attributedText = ParcelTypography.attributedOpticalCode(
                parcel.trackingNumber,
                isTrackingOnly: true,
                style: .dashboardTrackingOnly
            )
            codeLabel.accessibilityLabel = parcel.trackingNumber
        } else {
            codeLabel.attributedText = ParcelTypography.attributedOpticalCode(
                parcel.pickupCode,
                isTrackingOnly: false,
                style: .dashboardPending
            )
            codeLabel.accessibilityLabel = parcel.pickupCode
        }

        let metaResult = Self.buildMetaText(for: model)
        metaLabel.attributedText = metaResult.attributed
        metaLabel.isHidden = metaResult.plain.isEmpty

        unlockPillButton.isHidden = !model.isYixiaojiSmartLocker
        checkCircleButton.isHidden = parcel.isPickedUp || parcel.isTrackingOnly
        copyIconButton.isHidden = parcel.isPickedUp || !parcel.isTrackingOnly
        restorePillButton.isHidden = !parcel.isPickedUp

        checkCircleButton.resetAppearance()
        checkCircleButton.accessibilityLabel = parcel.direction == .outbound
            ? String(localized: "Mark as Sent")
            : String(localized: "Mark as Picked Up")

        hairlineView.isHidden = model.isLastInSection

        updateAdaptiveUnlockPlacement()
        updateBorderColors()

        accessibilityCustomActions = customActions
        accessibilityValue = metaResult.plain.isEmpty ? nil : metaResult.plain
    }

    static func buildMetaText(for model: ViewModel) -> (attributed: NSAttributedString, plain: String) {
        let parcel = model.parcel
        let baseFont = ParcelTypography.rowMetaFont
        let baseColor = TotePalette.inkSecondary

        if parcel.isPickedUp {
            let location = parcel.stationLabel.trimmingCharacters(in: .whitespacesAndNewlines)
            let prefix = location.isEmpty ? parcel.channel.localizedName : location
            let relative = (parcel.pickedUpAt ?? parcel.updatedAt).formatted(.relative(presentation: .named))
            let text = parcel.direction == .outbound
                ? String(localized: "\(prefix) · Sent \(relative)")
                : String(localized: "\(prefix) · Picked up \(relative)")
            return (
                NSAttributedString(string: text, attributes: [.font: baseFont, .foregroundColor: baseColor]),
                text
            )
        }

        if parcel.isTrackingOnly {
            let location = parcel.stationLabel.trimmingCharacters(in: .whitespacesAndNewlines)
            let carrier = location.isEmpty
                ? (parcel.channel == .other ? "" : parcel.channel.localizedName)
                : location
            let text = [carrier, String(localized: "No pickup code yet")]
                .filter { !$0.isEmpty }
                .joined(separator: " · ")
            return (
                NSAttributedString(string: text, attributes: [.font: baseFont, .foregroundColor: baseColor]),
                text
            )
        }

        if parcel.direction == .outbound {
            let station = parcel.stationLabel.trimmingCharacters(in: .whitespacesAndNewlines)
            let note = parcel.note.trimmingCharacters(in: .whitespacesAndNewlines)
            let parts = [station, note].filter { !$0.isEmpty }
            let text = parts.isEmpty ? Self.formattedArrivalTime(parcel.createdAt, relativeTo: model.now) : parts.joined(separator: " · ")
            return (
                NSAttributedString(string: text, attributes: [.font: baseFont, .foregroundColor: baseColor]),
                text
            )
        }

        if parcel.channel == .locker {
            let station = parcel.stationLabel.trimmingCharacters(in: .whitespacesAndNewlines)
            let elapsed = model.now.timeIntervalSince(parcel.createdAt)
            if elapsed > 24 * 3600 {
                let hours = Int(floor(elapsed / 3600))
                let overdueText = if hours >= 48 {
                    String(localized: "Stored \(hours / 24) days")
                } else {
                    String(localized: "Stored \(hours) hr")
                }
                let result = NSMutableAttributedString()
                if !station.isEmpty {
                    result.append(
                        NSAttributedString(
                            string: "\(station) · ",
                            attributes: [.font: baseFont, .foregroundColor: baseColor]
                        )
                    )
                }
                result.append(Self.warningDotAttachment(font: baseFont))
                result.append(
                    NSAttributedString(
                        string: " \(overdueText)",
                        attributes: [
                            .font: ParcelTypography.rowMetaMediumFont,
                            .foregroundColor: TotePalette.semanticWarning,
                        ]
                    )
                )
                let plain = station.isEmpty ? overdueText : "\(station) · \(overdueText)"
                return (result, plain)
            }

            let time = Self.formattedArrivalTime(parcel.createdAt, relativeTo: model.now)
            let text = [station, time].filter { !$0.isEmpty }.joined(separator: " · ")
            return (
                NSAttributedString(string: text, attributes: [.font: baseFont, .foregroundColor: baseColor]),
                text
            )
        }

        let note = parcel.note.trimmingCharacters(in: .whitespacesAndNewlines)
        let time = Self.formattedArrivalTime(parcel.createdAt, relativeTo: model.now)
        let parts: [String] = if model.isNamedStationSection {
            [note, time]
        } else {
            [parcel.stationLabel.trimmingCharacters(in: .whitespacesAndNewlines), note, time]
        }
        let text = parts.filter { !$0.isEmpty }.joined(separator: " · ")
        return (
            NSAttributedString(string: text, attributes: [.font: baseFont, .foregroundColor: baseColor]),
            text
        )
    }

    static func formattedArrivalTime(_ date: Date, relativeTo now: Date) -> String {
        let elapsed = max(0, now.timeIntervalSince(date))
        if elapsed < 3600 {
            let minutes = max(1, Int(floor(elapsed / 60)))
            return RelativeDateTimeFormatter().localizedString(fromTimeInterval: -TimeInterval(minutes * 60))
        }
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) {
            let timeStr = date.formatted(date: .omitted, time: .shortened)
            return String(localized: "Today \(timeStr)")
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday)
        {
            return date.formatted(.relative(presentation: .named))
        }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }

    static func warningDotAttachment(font: UIFont) -> NSAttributedString {
        let size: CGFloat = 5
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: size, height: size))
        let image = renderer.image { context in
            TotePalette.semanticWarning.setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 0, y: 0, width: size, height: size))
        }
        let attachment = NSTextAttachment()
        attachment.image = image
        let yOffset = (font.capHeight - size) * 0.5
        attachment.bounds = CGRect(x: 0, y: yOffset, width: size, height: size)
        return NSAttributedString(attachment: attachment)
    }
}

private extension ParcelListCell {
    func configureLayout() {
        backgroundConfiguration = nil
        configurationUpdateHandler = { cell, state in
            var bg = UIBackgroundConfiguration.clear()
            bg.backgroundColor = state.isHighlighted ? TotePalette.surfaceMuted : TotePalette.paper
            cell.backgroundConfiguration = bg
        }

        codeLabel.numberOfLines = 0
        codeLabel.lineBreakMode = .byCharWrapping
        codeLabel.adjustsFontForContentSizeCategory = true
        codeLabel.setContentCompressionResistancePriority(.required, for: .vertical)

        metaLabel.numberOfLines = 0
        metaLabel.adjustsFontForContentSizeCategory = true
        metaLabel.setContentCompressionResistancePriority(.required, for: .vertical)

        configurePillButton(
            unlockPillButton,
            title: String(localized: "Unlock"),
            textColor: TotePalette.inkPrimary,
            accessibilityLabel: String(localized: "Open locker controls")
        )
        unlockPillButton.addAction(
            UIAction { [weak self] _ in
                self?.onUnlockTapped()
            },
            for: .touchUpInside
        )

        configurePillButton(
            restorePillButton,
            title: String(localized: "Restore"),
            textColor: TotePalette.inkSecondary,
            accessibilityLabel: String(localized: "Restore")
        )
        restorePillButton.addAction(
            UIAction { [weak self] _ in
                self?.onPrimaryTrailingTapped()
            },
            for: .touchUpInside
        )

        checkCircleButton.addAction(
            UIAction { [weak self] _ in
                self?.handleCheckCircleTapped()
            },
            for: .touchUpInside
        )

        var copyConfig = UIButton.Configuration.plain()
        copyConfig.image = UIImage(
            systemName: "doc.on.doc",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .regular)
        )
        copyConfig.baseForegroundColor = TotePalette.inkMuted
        copyIconButton.configuration = copyConfig
        copyIconButton.accessibilityLabel = String(localized: "Copy tracking number")
        copyIconButton.translatesAutoresizingMaskIntoConstraints = false
        copyIconButton.widthAnchor.constraint(equalToConstant: 44).isActive = true
        copyIconButton.heightAnchor.constraint(equalToConstant: 44).isActive = true
        copyIconButton.addAction(
            UIAction { [weak self] _ in
                self?.onPrimaryTrailingTapped()
            },
            for: .touchUpInside
        )

        leadingStack.axis = .vertical
        leadingStack.alignment = .leading
        leadingStack.spacing = 4
        leadingStack.addArrangedSubview(codeLabel)
        leadingStack.addArrangedSubview(metaLabel)

        trailingStack.axis = .horizontal
        trailingStack.alignment = .center
        trailingStack.spacing = 8
        trailingStack.setContentHuggingPriority(.required, for: .horizontal)
        trailingStack.setContentCompressionResistancePriority(.required, for: .horizontal)
        trailingStack.addArrangedSubview(unlockPillButton)
        trailingStack.addArrangedSubview(checkCircleButton)
        trailingStack.addArrangedSubview(copyIconButton)
        trailingStack.addArrangedSubview(restorePillButton)

        outerStack.translatesAutoresizingMaskIntoConstraints = false
        outerStack.axis = .horizontal
        outerStack.alignment = .center
        outerStack.spacing = 12
        outerStack.addArrangedSubview(leadingStack)
        outerStack.addArrangedSubview(trailingStack)

        contentView.addSubview(outerStack)
        contentView.addSubview(hairlineView)

        let minHeight = contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: 60)
        minHeight.priority = UILayoutPriority(999)

        NSLayoutConstraint.activate([
            minHeight,
            outerStack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 13),
            outerStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -13),
            outerStack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            outerStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -9),

            hairlineView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            hairlineView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            hairlineView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
        ])

        registerForTraitChanges([
            UITraitUserInterfaceStyle.self,
            UITraitAccessibilityContrast.self,
            UITraitPreferredContentSizeCategory.self,
        ]) { (cell: Self, _) in
            cell.updateBorderColors()
            cell.updateAdaptiveUnlockPlacement()
        }
    }

    func configurePillButton(
        _ button: HitExpandedButton,
        title: String,
        textColor: UIColor,
        accessibilityLabel: String
    ) {
        var config = UIButton.Configuration.plain()
        config.baseForegroundColor = textColor
        var attr = AttributedString(title)
        attr.font = ParcelTypography.pillFont
        config.attributedTitle = attr
        config.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 11, bottom: 5, trailing: 11)
        button.configuration = config
        button.backgroundColor = .clear
        button.layer.cornerRadius = 14
        button.layer.cornerCurve = .continuous
        button.layer.borderWidth = 0.5
        button.layer.borderColor = TotePalette.hairlineStrong.resolvedColor(with: traitCollection).cgColor
        button.accessibilityLabel = accessibilityLabel
        button.translatesAutoresizingMaskIntoConstraints = false
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 28).isActive = true
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    func updateBorderColors() {
        let strongCG = TotePalette.hairlineStrong.resolvedColor(with: traitCollection).cgColor
        unlockPillButton.layer.borderColor = strongCG
        restorePillButton.layer.borderColor = strongCG
        checkCircleButton.updateBorderColor(for: traitCollection)
    }

    func updateAdaptiveUnlockPlacement() {
        let isAX = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        let shouldPlaceInLeading = isAX && isShowingUnlockPill

        if shouldPlaceInLeading {
            if unlockPillButton.superview !== leadingStack {
                trailingStack.removeArrangedSubview(unlockPillButton)
                leadingStack.addArrangedSubview(unlockPillButton)
            }
        } else if unlockPillButton.superview !== trailingStack {
            leadingStack.removeArrangedSubview(unlockPillButton)
            trailingStack.insertArrangedSubview(unlockPillButton, at: 0)
        }
    }

    func handleCheckCircleTapped() {
        guard !checkCircleButton.isPendingCompletion else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let action = onPrimaryTrailingTapped
        checkCircleButton.animateChecked {
            action()
        }
    }
}

private final class HitExpandedButton: UIButton {
    override func point(inside point: CGPoint, with _: UIEvent?) -> Bool {
        let dx = min(0, (bounds.width - 44) * 0.5)
        let dy = min(0, (bounds.height - 44) * 0.5)
        return bounds.insetBy(dx: dx, dy: dy).contains(point)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height * 0.5
    }
}

private final class CheckCircleButton: UIControl {
    private let circleView = UIView()
    private let checkImageView = UIImageView()
    private var animationTask: Task<Void, Never>?
    private var isCommitted = false

    var isPendingCompletion: Bool {
        isCommitted || animationTask != nil
    }

    deinit {
        animationTask?.cancel()
    }

    override var intrinsicContentSize: CGSize {
        CGSize(width: 44, height: 44)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        isAccessibilityElement = true
        accessibilityTraits = .button

        circleView.translatesAutoresizingMaskIntoConstraints = false
        circleView.isUserInteractionEnabled = false
        circleView.layer.cornerRadius = 11
        circleView.layer.borderWidth = 1.5
        circleView.backgroundColor = .clear

        let checkConfig = UIImage.SymbolConfiguration(pointSize: 11, weight: .bold)
        checkImageView.translatesAutoresizingMaskIntoConstraints = false
        checkImageView.image = UIImage(systemName: "checkmark", withConfiguration: checkConfig)
        checkImageView.tintColor = TotePalette.primaryForeground
        checkImageView.isHidden = true
        checkImageView.isUserInteractionEnabled = false

        addSubview(circleView)
        circleView.addSubview(checkImageView)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 44),
            heightAnchor.constraint(equalToConstant: 44),

            circleView.centerXAnchor.constraint(equalTo: centerXAnchor),
            circleView.centerYAnchor.constraint(equalTo: centerYAnchor),
            circleView.widthAnchor.constraint(equalToConstant: 22),
            circleView.heightAnchor.constraint(equalToConstant: 22),

            checkImageView.centerXAnchor.constraint(equalTo: circleView.centerXAnchor),
            checkImageView.centerYAnchor.constraint(equalTo: circleView.centerYAnchor),
        ])

        updateBorderColor(for: traitCollection)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateBorderColor(for traits: UITraitCollection) {
        circleView.layer.borderColor = TotePalette.hairlineStrong.resolvedColor(with: traits).cgColor
    }

    func resetAppearance() {
        animationTask?.cancel()
        animationTask = nil
        isCommitted = false
        circleView.backgroundColor = .clear
        circleView.layer.borderWidth = 1.5
        checkImageView.isHidden = true
        updateBorderColor(for: traitCollection)
    }

    func animateChecked(completion: @escaping () -> Void) {
        guard !isCommitted, animationTask == nil else { return }
        isCommitted = true
        circleView.backgroundColor = TotePalette.primaryFill
        circleView.layer.borderWidth = 0
        checkImageView.isHidden = false

        if UIAccessibility.isReduceMotionEnabled {
            completion()
            return
        }

        animationTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(140))
            guard let self, !Task.isCancelled else { return }
            animationTask = nil
            completion()
        }
    }
}
