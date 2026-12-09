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
    private let clearButton = UIButton(type: .system)
    private let separatorView = UIView()
    private let textView = UITextView()
    private let placeholderLabel = UILabel()

    private var onTextChange: (String) -> Void = { _ in }
    private var onClear: () -> Void = {}
    private var onPasteLayoutChange: () -> Void = {}
    private var isSyncingPasteControlLayout = false
    private var pasteSyncTask: Task<Void, Never>?

    override init(frame: CGRect) {
        let pasteConfig = UIPasteControl.Configuration()
        pasteConfig.displayMode = .iconAndLabel
        pasteConfig.cornerStyle = .capsule
        pasteConfig.baseBackgroundColor = .tintColor
        pasteConfig.baseForegroundColor = ParcelTypography.accentForegroundColor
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
        pasteTarget: (any UIPasteConfigurationSupporting)?,
        onTextChange: @escaping (String) -> Void,
        onClear: @escaping () -> Void,
        onPasteLayoutChange: @escaping () -> Void = {}
    ) {
        self.onTextChange = onTextChange
        self.onClear = onClear
        self.onPasteLayoutChange = onPasteLayoutChange
        pasteControl.target = pasteTarget
        setText(text)
        if window != nil {
            ensurePasteControlLayout()
        }
    }

    func setText(_ text: String) {
        if textView.text != text {
            textView.text = text
        }
        updateEmptyUIState(isEmpty: text.isEmpty)
        if window != nil {
            syncPasteControlLayoutIfNeeded()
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
        topBar.translatesAutoresizingMaskIntoConstraints = false

        pasteControl.translatesAutoresizingMaskIntoConstraints = false
        pasteControl.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        pasteControl.setContentHuggingPriority(.defaultHigh, for: .vertical)
        pasteControl.setContentCompressionResistancePriority(UILayoutPriority(950), for: .horizontal)
        pasteControl.setContentCompressionResistancePriority(UILayoutPriority(950), for: .vertical)
        pasteControl.onIntrinsicSizeInvalidated = { [weak self] in
            self?.handlePasteControlIntrinsicSizeInvalidated()
        }

        var clearConfig = UIButton.Configuration.plain()
        clearConfig.title = String(localized: "Clear")
        clearConfig.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 10, bottom: 6, trailing: 4)
        clearButton.configuration = clearConfig
        clearButton.translatesAutoresizingMaskIntoConstraints = false
        clearButton.setContentHuggingPriority(.required, for: .horizontal)
        clearButton.setContentCompressionResistancePriority(UILayoutPriority(940), for: .horizontal)
        clearButton.isHidden = true
        clearButton.addAction(
            UIAction { [weak self] _ in
                self?.onClear()
            },
            for: .touchUpInside
        )

        topBar.addSubview(pasteControl)
        topBar.addSubview(clearButton)

        separatorView.translatesAutoresizingMaskIntoConstraints = false
        separatorView.backgroundColor = .separator

        textView.translatesAutoresizingMaskIntoConstraints = false
        textView.isScrollEnabled = false
        textView.backgroundColor = .clear
        textView.font = .preferredFont(forTextStyle: .body)
        textView.adjustsFontForContentSizeCategory = true
        textView.textColor = .label
        textView.textContainerInset = UIEdgeInsets(top: 8, left: 0, bottom: 8, right: 0)
        textView.textContainer.lineFragmentPadding = 0
        textView.delegate = self

        placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
        placeholderLabel.text = String(localized: "Paste or type a pickup message")
        placeholderLabel.font = .preferredFont(forTextStyle: .body)
        placeholderLabel.adjustsFontForContentSizeCategory = true
        placeholderLabel.textColor = .placeholderText
        placeholderLabel.numberOfLines = 0
        placeholderLabel.isUserInteractionEnabled = false

        contentView.addSubview(topBar)
        contentView.addSubview(separatorView)
        contentView.addSubview(textView)
        contentView.addSubview(placeholderLabel)

        let minPasteWidth = pasteControl.widthAnchor.constraint(greaterThanOrEqualToConstant: Self.minimumPasteWidth)
        minPasteWidth.priority = UILayoutPriority(900)

        let minPasteHeight = pasteControl.heightAnchor.constraint(greaterThanOrEqualToConstant: Self.minimumPasteHeight)
        minPasteHeight.priority = UILayoutPriority(900)

        let minTopBarHeight = topBar.heightAnchor.constraint(greaterThanOrEqualToConstant: Self.minimumPasteHeight)
        minTopBarHeight.priority = UILayoutPriority(900)

        let pasteToClearSpacing = pasteControl.trailingAnchor.constraint(
            lessThanOrEqualTo: clearButton.leadingAnchor,
            constant: -8
        )
        pasteToClearSpacing.priority = UILayoutPriority(999)

        let minTextHeight = textView.heightAnchor.constraint(greaterThanOrEqualToConstant: 96)
        minTextHeight.priority = .defaultHigh

        let separatorHeight = separatorView.heightAnchor.constraint(
            equalToConstant: 1.0 / max(traitCollection.displayScale, 2.0)
        )
        registerForTraitChanges([UITraitDisplayScale.self]) { (cell: Self, _) in
            separatorHeight.constant = 1.0 / max(cell.traitCollection.displayScale, 2.0)
        }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitUserInterfaceStyle.self]) { (cell: Self, _) in
            cell.ensurePasteControlLayout()
        }

        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
            topBar.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            topBar.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            minTopBarHeight,

            pasteControl.leadingAnchor.constraint(equalTo: topBar.leadingAnchor),
            pasteControl.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            pasteControl.topAnchor.constraint(greaterThanOrEqualTo: topBar.topAnchor),
            pasteControl.bottomAnchor.constraint(lessThanOrEqualTo: topBar.bottomAnchor),
            minPasteWidth,
            minPasteHeight,
            pasteToClearSpacing,

            clearButton.trailingAnchor.constraint(equalTo: topBar.trailingAnchor),
            clearButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            clearButton.topAnchor.constraint(greaterThanOrEqualTo: topBar.topAnchor),
            clearButton.bottomAnchor.constraint(lessThanOrEqualTo: topBar.bottomAnchor),

            separatorView.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 10),
            separatorView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            separatorView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            separatorHeight,

            textView.topAnchor.constraint(equalTo: separatorView.bottomAnchor, constant: 4),
            textView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -10),
            textView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            textView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            minTextHeight,

            placeholderLabel.topAnchor.constraint(equalTo: textView.topAnchor, constant: 8),
            placeholderLabel.leadingAnchor.constraint(equalTo: textView.leadingAnchor),
            placeholderLabel.trailingAnchor.constraint(equalTo: textView.trailingAnchor),
        ])
    }

    func updateEmptyUIState(isEmpty: Bool) {
        placeholderLabel.isHidden = !isEmpty
        clearButton.isHidden = isEmpty
    }

    func handlePasteControlIntrinsicSizeInvalidated() {
        guard !isSyncingPasteControlLayout, window != nil else { return }
        _ = syncPasteControlLayoutIfNeeded()
    }

    @discardableResult
    func syncPasteControlLayoutIfNeeded() -> Bool {
        // UIPasteControl resolves its out-of-process secure slot size asynchronously.
        // Force a cell re-layout once its intrinsic size is known so Auto Layout never
        // leaves the control stuck at its initial (0, 0) or minimum placeholder bounds.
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
        updateEmptyUIState(isEmpty: updatedText.isEmpty)
        onTextChange(updatedText)
    }
}

private final class ObservingPasteControl: UIPasteControl {
    var onIntrinsicSizeInvalidated: () -> Void = {}

    override func invalidateIntrinsicContentSize() {
        super.invalidateIntrinsicContentSize()
        onIntrinsicSizeInvalidated()
    }
}
