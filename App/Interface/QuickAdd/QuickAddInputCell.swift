import UIKit

final class QuickAddInputCell: UICollectionViewListCell {
    private static let minimumPasteWidth: CGFloat = 44
    private static let minimumPasteHeight: CGFloat = 34
    private static let pasteSyncDelays: [Duration] = [
        .milliseconds(50),
        .milliseconds(100),
        .milliseconds(150),
        .milliseconds(250),
        .milliseconds(400),
        .milliseconds(600),
    ]

    private let topBar = UIView()
    private let pasteControl: ObservingPasteControl
    private let pickPhotoButton = UIButton(type: .system)
    private let clearButton = UIButton(type: .system)
    private let topHairline = HairlineView()
    private let ocrStatusStack = UIStackView()
    private let ocrSpinner = UIActivityIndicatorView(style: .medium)
    private let ocrStatusLabel = UILabel()
    private let thumbnailStripContainer = UIStackView()
    private let thumbnailScrollView = UIScrollView()
    private let thumbnailRowStack = UIStackView()
    private let thumbnailCaptionLabel = UILabel()
    private let textView = UITextView()
    private let placeholderLabel = UILabel()
    private let bottomHairline = HairlineView()

    private var onTextChange: (String) -> Void = { _ in }
    private var onPickPhoto: () -> Void = {}
    private var onClear: () -> Void = {}
    private var onPasteLayoutChange: () -> Void = {}
    private var isSyncingPasteControlLayout = false
    private var pasteSyncTask: Task<Void, Never>?
    private var hasAnyContent = false
    private var horizontalTopBarConstraints: [NSLayoutConstraint] = []
    private var stackedTopBarConstraints: [NSLayoutConstraint] = []
    private var placeholderBottomConstraint: NSLayoutConstraint?
    private var isUsingStackedTopBarLayout = false

    override init(frame: CGRect) {
        let pasteConfig = UIPasteControl.Configuration()
        pasteConfig.displayMode = .iconAndLabel
        pasteConfig.cornerStyle = .capsule
        pasteConfig.baseBackgroundColor = TotePalette.surfaceSubtle
        pasteConfig.baseForegroundColor = TotePalette.inkPrimary
        pasteControl = ObservingPasteControl(configuration: pasteConfig)

        super.init(frame: frame)
        configureLayout()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        pasteSyncTask?.cancel()
        pasteSyncTask = nil
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            ensurePasteControlLayout()
        } else {
            pasteSyncTask?.cancel()
            pasteSyncTask = nil
        }
    }

    func configure(
        text: String,
        hasDrafts: Bool,
        isRecognizingImages: Bool,
        recognizingImageCount: Int,
        ocrThumbnails: [UIImage],
        ocrNotice: String?,
        pasteTarget: (any UIPasteConfigurationSupporting)?,
        onTextChange: @escaping (String) -> Void,
        onPickPhoto: @escaping () -> Void,
        onClear: @escaping () -> Void,
        onPasteLayoutChange: @escaping () -> Void = {}
    ) {
        self.onTextChange = onTextChange
        self.onPickPhoto = onPickPhoto
        self.onClear = onClear
        self.onPasteLayoutChange = onPasteLayoutChange
        pasteControl.target = pasteTarget

        if textView.text != text {
            textView.text = text
        }

        updateOCRState(
            isRecognizing: isRecognizingImages,
            imageCount: recognizingImageCount,
            thumbnails: ocrThumbnails,
            notice: ocrNotice
        )

        let hasContent = !text.isEmpty || hasDrafts || !ocrThumbnails.isEmpty
        updateContentState(isEmptyText: text.isEmpty, hasContent: hasContent, animated: false)

        if window != nil {
            ensurePasteControlLayout()
        }
    }

    func setText(_ text: String, hasDrafts: Bool = false, hasThumbnails: Bool = false) {
        if textView.text != text {
            textView.text = text
        }
        updateContentState(
            isEmptyText: text.isEmpty,
            hasContent: !text.isEmpty || hasDrafts || hasThumbnails,
            animated: true
        )
        if window != nil {
            syncPasteControlLayoutIfNeeded()
        }
    }

    func updateOCRState(
        isRecognizing: Bool,
        imageCount: Int,
        thumbnails: [UIImage],
        notice: String?
    ) {
        if isRecognizing {
            ocrStatusStack.isHidden = false
            ocrSpinner.startAnimating()
            ocrStatusLabel.text = imageCount <= 1
                ? String(localized: "Reading photo…")
                : String(localized: "Reading \(imageCount) photos…")
        } else {
            ocrSpinner.stopAnimating()
            if let notice, !notice.isEmpty {
                ocrStatusStack.isHidden = false
                ocrStatusLabel.text = notice
            } else {
                ocrStatusStack.isHidden = true
                ocrStatusLabel.text = nil
            }
        }

        for view in thumbnailRowStack.arrangedSubviews {
            thumbnailRowStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        if thumbnails.isEmpty {
            thumbnailStripContainer.isHidden = true
            thumbnailCaptionLabel.text = nil
        } else {
            thumbnailStripContainer.isHidden = false
            let borderColor = TotePalette.hairlineStrong.resolvedColor(with: traitCollection).cgColor
            for image in thumbnails.prefix(5) {
                let imageView = UIImageView(image: image)
                imageView.translatesAutoresizingMaskIntoConstraints = false
                imageView.contentMode = .scaleAspectFill
                imageView.clipsToBounds = true
                imageView.backgroundColor = TotePalette.surfaceSubtle
                imageView.layer.cornerRadius = 8
                imageView.layer.cornerCurve = .continuous
                imageView.layer.borderWidth = 0.5
                imageView.layer.borderColor = borderColor
                NSLayoutConstraint.activate([
                    imageView.widthAnchor.constraint(equalToConstant: 44),
                    imageView.heightAnchor.constraint(equalToConstant: 52),
                ])
                thumbnailRowStack.addArrangedSubview(imageView)
            }
            thumbnailCaptionLabel.text = String(localized: "Processed on this iPhone. Photos are never saved.")
        }
    }

    func ensurePasteControlLayout() {
        guard window != nil else { return }
        if syncPasteControlLayoutIfNeeded() {
            pasteSyncTask?.cancel()
            pasteSyncTask = nil
            return
        }

        pasteSyncTask?.cancel()
        pasteSyncTask = Task { @MainActor [weak self] in
            for delay in Self.pasteSyncDelays {
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled, let self, window != nil else { return }
                if syncPasteControlLayoutIfNeeded() {
                    pasteSyncTask = nil
                    return
                }
            }
            self?.pasteSyncTask = nil
        }
    }
}

private extension QuickAddInputCell {
    func configureLayout() {
        backgroundConfiguration = UIBackgroundConfiguration.clear()
        contentView.backgroundColor = TotePalette.paper

        topBar.translatesAutoresizingMaskIntoConstraints = false

        // Keep ObservingPasteControl anchored directly inside topBar (never an unconstrained UIStackView)
        // so its out-of-process secure slot never collapses to (0, 0).
        pasteControl.translatesAutoresizingMaskIntoConstraints = false
        pasteControl.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        pasteControl.setContentHuggingPriority(.defaultHigh, for: .vertical)
        pasteControl.setContentCompressionResistancePriority(UILayoutPriority(950), for: .horizontal)
        pasteControl.setContentCompressionResistancePriority(UILayoutPriority(950), for: .vertical)
        pasteControl.onIntrinsicSizeInvalidated = { [weak self] in
            self?.handlePasteControlIntrinsicSizeInvalidated()
        }

        pickPhotoButton.translatesAutoresizingMaskIntoConstraints = false
        pickPhotoButton.setContentHuggingPriority(.required, for: .horizontal)
        pickPhotoButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        pickPhotoButton.addAction(
            UIAction { [weak self] _ in
                self?.onPickPhoto()
            },
            for: .touchUpInside
        )
        updatePickPhotoAppearance()

        var clearConfig = UIButton.Configuration.plain()
        clearConfig.baseForegroundColor = TotePalette.inkMuted
        var clearTitle = AttributedString(String(localized: "Clear"))
        clearTitle.font = ParcelTypography.rowMetaFont
        clearConfig.attributedTitle = clearTitle
        clearConfig.titleLineBreakMode = .byClipping
        clearConfig.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 2)
        clearButton.configuration = clearConfig
        clearButton.translatesAutoresizingMaskIntoConstraints = false
        clearButton.setContentHuggingPriority(.required, for: .horizontal)
        clearButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        clearButton.isHidden = true
        clearButton.addAction(
            UIAction { [weak self] _ in
                self?.onClear()
            },
            for: .touchUpInside
        )

        topBar.addSubview(pasteControl)
        topBar.addSubview(pickPhotoButton)
        topBar.addSubview(clearButton)

        ocrSpinner.color = TotePalette.inkSecondary
        ocrSpinner.hidesWhenStopped = true

        ocrStatusLabel.font = ParcelTypography.rowMetaFont
        ocrStatusLabel.textColor = TotePalette.inkSecondary
        ocrStatusLabel.adjustsFontForContentSizeCategory = true
        ocrStatusLabel.numberOfLines = 0

        ocrStatusStack.axis = .horizontal
        ocrStatusStack.alignment = .center
        ocrStatusStack.spacing = 8
        ocrStatusStack.addArrangedSubview(ocrSpinner)
        ocrStatusStack.addArrangedSubview(ocrStatusLabel)
        ocrStatusStack.isHidden = true

        thumbnailScrollView.translatesAutoresizingMaskIntoConstraints = false
        thumbnailScrollView.showsHorizontalScrollIndicator = false
        thumbnailScrollView.heightAnchor.constraint(equalToConstant: 54).isActive = true

        thumbnailRowStack.translatesAutoresizingMaskIntoConstraints = false
        thumbnailRowStack.axis = .horizontal
        thumbnailRowStack.alignment = .center
        thumbnailRowStack.spacing = 8
        thumbnailScrollView.addSubview(thumbnailRowStack)

        NSLayoutConstraint.activate([
            thumbnailRowStack.topAnchor.constraint(equalTo: thumbnailScrollView.contentLayoutGuide.topAnchor),
            thumbnailRowStack.bottomAnchor.constraint(equalTo: thumbnailScrollView.contentLayoutGuide.bottomAnchor),
            thumbnailRowStack.leadingAnchor.constraint(equalTo: thumbnailScrollView.contentLayoutGuide.leadingAnchor),
            thumbnailRowStack.trailingAnchor.constraint(equalTo: thumbnailScrollView.contentLayoutGuide.trailingAnchor),
            thumbnailRowStack.heightAnchor.constraint(equalTo: thumbnailScrollView.frameLayoutGuide.heightAnchor),
        ])

        thumbnailCaptionLabel.font = .preferredFont(forTextStyle: .caption1)
        thumbnailCaptionLabel.textColor = TotePalette.inkMuted
        thumbnailCaptionLabel.adjustsFontForContentSizeCategory = true
        thumbnailCaptionLabel.numberOfLines = 0

        thumbnailStripContainer.axis = .vertical
        thumbnailStripContainer.spacing = 6
        thumbnailStripContainer.addArrangedSubview(thumbnailScrollView)
        thumbnailStripContainer.addArrangedSubview(thumbnailCaptionLabel)
        thumbnailStripContainer.isHidden = true

        textView.translatesAutoresizingMaskIntoConstraints = false
        textView.isScrollEnabled = false
        textView.backgroundColor = .clear
        textView.font = .preferredFont(forTextStyle: .body)
        textView.adjustsFontForContentSizeCategory = true
        textView.textColor = TotePalette.inkPrimary
        textView.textContainerInset = UIEdgeInsets(top: 10, left: 0, bottom: 10, right: 0)
        textView.textContainer.lineFragmentPadding = 0
        textView.delegate = self

        placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
        placeholderLabel.text = String(localized: "Paste a pickup SMS or pick a photo")
        placeholderLabel.font = .preferredFont(forTextStyle: .body)
        placeholderLabel.adjustsFontForContentSizeCategory = true
        placeholderLabel.textColor = TotePalette.inkMuted
        placeholderLabel.numberOfLines = 0
        placeholderLabel.isUserInteractionEnabled = false
        placeholderLabel.setContentCompressionResistancePriority(.required, for: .vertical)

        let bodyStack = UIStackView(arrangedSubviews: [ocrStatusStack, thumbnailStripContainer, textView])
        bodyStack.translatesAutoresizingMaskIntoConstraints = false
        bodyStack.axis = .vertical
        bodyStack.spacing = 8

        contentView.addSubview(topBar)
        contentView.addSubview(topHairline)
        contentView.addSubview(bodyStack)
        contentView.addSubview(placeholderLabel)
        contentView.addSubview(bottomHairline)

        let minPasteWidth = pasteControl.widthAnchor.constraint(greaterThanOrEqualToConstant: Self.minimumPasteWidth)
        minPasteWidth.priority = UILayoutPriority(900)

        let minPasteHeight = pasteControl.heightAnchor.constraint(greaterThanOrEqualToConstant: Self.minimumPasteHeight)
        minPasteHeight.priority = UILayoutPriority(900)

        let minPhotoHeight = pickPhotoButton.heightAnchor.constraint(greaterThanOrEqualToConstant: Self.minimumPasteHeight)
        minPhotoHeight.priority = UILayoutPriority(900)

        let minTopBarHeight = topBar.heightAnchor.constraint(greaterThanOrEqualToConstant: Self.minimumPasteHeight)
        minTopBarHeight.priority = UILayoutPriority(900)

        let photoToClearSpacing = pickPhotoButton.trailingAnchor.constraint(
            lessThanOrEqualTo: clearButton.leadingAnchor,
            constant: -8
        )
        photoToClearSpacing.priority = UILayoutPriority(999)

        let pasteToClearSpacing = pasteControl.trailingAnchor.constraint(
            lessThanOrEqualTo: clearButton.leadingAnchor,
            constant: -8
        )
        pasteToClearSpacing.priority = UILayoutPriority(999)

        let photoTrailingStacked = pickPhotoButton.trailingAnchor.constraint(
            lessThanOrEqualTo: topBar.trailingAnchor
        )
        photoTrailingStacked.priority = UILayoutPriority(999)

        horizontalTopBarConstraints = [
            pasteControl.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            pasteControl.bottomAnchor.constraint(lessThanOrEqualTo: topBar.bottomAnchor),

            pickPhotoButton.leadingAnchor.constraint(equalTo: pasteControl.trailingAnchor, constant: 8),
            pickPhotoButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            pickPhotoButton.topAnchor.constraint(greaterThanOrEqualTo: topBar.topAnchor),
            pickPhotoButton.bottomAnchor.constraint(lessThanOrEqualTo: topBar.bottomAnchor),
            photoToClearSpacing,

            clearButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            clearButton.bottomAnchor.constraint(lessThanOrEqualTo: topBar.bottomAnchor),
        ]

        stackedTopBarConstraints = [
            pasteControl.topAnchor.constraint(equalTo: topBar.topAnchor),
            pasteToClearSpacing,

            clearButton.centerYAnchor.constraint(equalTo: pasteControl.centerYAnchor),

            pickPhotoButton.leadingAnchor.constraint(equalTo: topBar.leadingAnchor),
            pickPhotoButton.topAnchor.constraint(equalTo: pasteControl.bottomAnchor, constant: 8),
            photoTrailingStacked,
            pickPhotoButton.bottomAnchor.constraint(equalTo: topBar.bottomAnchor),
        ]

        let minTextHeight = textView.heightAnchor.constraint(greaterThanOrEqualToConstant: 88)
        minTextHeight.priority = .defaultHigh

        let placeholderBottom = placeholderLabel.bottomAnchor.constraint(
            lessThanOrEqualTo: textView.bottomAnchor,
            constant: -10
        )
        placeholderBottom.priority = UILayoutPriority(999)
        placeholderBottomConstraint = placeholderBottom

        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
            topBar.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            topBar.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            minTopBarHeight,

            pasteControl.leadingAnchor.constraint(equalTo: topBar.leadingAnchor),
            pasteControl.topAnchor.constraint(greaterThanOrEqualTo: topBar.topAnchor),
            minPasteWidth,
            minPasteHeight,
            minPhotoHeight,

            clearButton.trailingAnchor.constraint(equalTo: topBar.trailingAnchor),
            clearButton.topAnchor.constraint(greaterThanOrEqualTo: topBar.topAnchor),

            topHairline.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 10),
            topHairline.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            topHairline.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),

            bodyStack.topAnchor.constraint(equalTo: topHairline.bottomAnchor, constant: 6),
            bodyStack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            bodyStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            bodyStack.bottomAnchor.constraint(equalTo: bottomHairline.topAnchor, constant: -6),
            minTextHeight,

            placeholderLabel.topAnchor.constraint(equalTo: textView.topAnchor, constant: 10),
            placeholderLabel.leadingAnchor.constraint(equalTo: textView.leadingAnchor),
            placeholderLabel.trailingAnchor.constraint(equalTo: textView.trailingAnchor),
            placeholderBottom,

            bottomHairline.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            bottomHairline.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            bottomHairline.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
        ])

        registerForTraitChanges([
            UITraitPreferredContentSizeCategory.self,
            UITraitUserInterfaceStyle.self,
            UITraitAccessibilityContrast.self,
        ]) { (cell: Self, _) in
            cell.updatePickPhotoAppearance()
            cell.clearButton.invalidateIntrinsicContentSize()
            cell.updateTopBarAdaptiveLayout(notifyLayoutChange: true)
            cell.updateBorderColors()
            cell.ensurePasteControlLayout()
            cell.onPasteLayoutChange()
        }
        updateTopBarAdaptiveLayout(notifyLayoutChange: false)
        updateBorderColors()
    }

    func updatePickPhotoAppearance() {
        let scaledFont = UIFontMetrics(forTextStyle: .subheadline).scaledFont(
            for: .systemFont(ofSize: 13.5, weight: .medium),
            maximumPointSize: 24,
            compatibleWith: traitCollection
        )
        var photoConfig = UIButton.Configuration.filled()
        photoConfig.cornerStyle = .capsule
        photoConfig.baseBackgroundColor = TotePalette.surfaceSubtle
        photoConfig.baseForegroundColor = TotePalette.inkPrimary
        photoConfig.image = UIImage(
            systemName: "photo",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: scaledFont.pointSize, weight: .medium)
        )
        photoConfig.imagePadding = 6
        var photoTitle = AttributedString(String(localized: "Pick Photo"))
        photoTitle.font = scaledFont
        photoConfig.attributedTitle = photoTitle
        photoConfig.titleLineBreakMode = .byTruncatingTail
        photoConfig.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 13, bottom: 7, trailing: 13)
        pickPhotoButton.configuration = photoConfig
        pickPhotoButton.invalidateIntrinsicContentSize()
    }

    func updateTopBarAdaptiveLayout(notifyLayoutChange: Bool) {
        let shouldStack = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        let neitherActive = horizontalTopBarConstraints.first?.isActive != true
            && stackedTopBarConstraints.first?.isActive != true
        let didChange = shouldStack != isUsingStackedTopBarLayout || neitherActive
        guard didChange else { return }

        isUsingStackedTopBarLayout = shouldStack
        if shouldStack {
            NSLayoutConstraint.deactivate(horizontalTopBarConstraints)
            NSLayoutConstraint.activate(stackedTopBarConstraints)
        } else {
            NSLayoutConstraint.deactivate(stackedTopBarConstraints)
            NSLayoutConstraint.activate(horizontalTopBarConstraints)
        }
        topBar.setNeedsLayout()
        setNeedsLayout()
        if notifyLayoutChange {
            onPasteLayoutChange()
        }
    }

    func updateBorderColors() {
        for view in thumbnailRowStack.arrangedSubviews {
            view.layer.borderColor = TotePalette.hairlineStrong.resolvedColor(with: traitCollection).cgColor
        }
    }

    func updateContentState(isEmptyText: Bool, hasContent: Bool, animated: Bool) {
        placeholderLabel.isHidden = !isEmptyText
        placeholderBottomConstraint?.isActive = isEmptyText
        clearButton.isHidden = !hasContent
        hasAnyContent = hasContent

        let targetAlpha: CGFloat = hasContent ? 0.50 : 1.0
        let applyAlpha = {
            self.pasteControl.alpha = targetAlpha
            self.pickPhotoButton.alpha = targetAlpha
        }
        if animated, !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(withDuration: 0.20, animations: applyAlpha)
        } else {
            applyAlpha()
        }
    }

    func handlePasteControlIntrinsicSizeInvalidated() {
        guard !isSyncingPasteControlLayout, window != nil else { return }
        _ = syncPasteControlLayoutIfNeeded()
    }

    @discardableResult
    func syncPasteControlLayoutIfNeeded() -> Bool {
        let intrinsic = pasteControl.intrinsicContentSize
        guard intrinsic.width > 0, intrinsic.height > 0 else {
            return false
        }

        let currentSize = pasteControl.bounds.size
        let sizeMismatch = abs(currentSize.width - intrinsic.width) > 0.5
            || abs(currentSize.height - intrinsic.height) > 0.5
        let subviewNeedsSize = pasteControl.subviews.contains {
            $0.bounds.width < 1 || $0.bounds.height < 1
        }

        if sizeMismatch {
            isSyncingPasteControlLayout = true
            pasteControl.invalidateIntrinsicContentSize()
            isSyncingPasteControlLayout = false

            pasteControl.setNeedsLayout()
            topBar.setNeedsLayout()
            setNeedsLayout()
            invalidateIntrinsicContentSize()
            layoutIfNeeded()
            onPasteLayoutChange()
        } else if subviewNeedsSize {
            pasteControl.setNeedsLayout()
            pasteControl.layoutIfNeeded()
        }

        let settledSize = pasteControl.bounds.size
        let settledMatch = abs(settledSize.width - intrinsic.width) <= 0.5
            && abs(settledSize.height - intrinsic.height) <= 0.5
        let subviewsSettled = pasteControl.subviews.allSatisfy {
            $0.bounds.width >= 1 && $0.bounds.height >= 1
        }
        return settledMatch && subviewsSettled
    }
}

extension QuickAddInputCell: UITextViewDelegate {
    func textViewDidChange(_ textView: UITextView) {
        let updatedText = textView.text ?? ""
        onTextChange(updatedText)
        updateContentState(
            isEmptyText: updatedText.isEmpty,
            hasContent: !updatedText.isEmpty || !thumbnailRowStack.arrangedSubviews.isEmpty,
            animated: true
        )
    }
}

private final class ObservingPasteControl: UIPasteControl {
    var onIntrinsicSizeInvalidated: () -> Void = {}

    override func invalidateIntrinsicContentSize() {
        super.invalidateIntrinsicContentSize()
        onIntrinsicSizeInvalidated()
    }
}
