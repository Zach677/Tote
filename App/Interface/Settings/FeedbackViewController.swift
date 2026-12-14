import Foundation
import PhotosUI
import UIKit
import UniformTypeIdentifiers

nonisolated enum FeedbackSection: Hashable {
    case message
    case screenshots
    case error
}

nonisolated enum FeedbackItem: Hashable {
    case messageInput
    case screenshotStrip
    case addScreenshots
    case errorMessage(String)
}

final class FeedbackViewController: UIViewController {
    let dependencies: AppDependencies
    var onFeedbackSent: () -> Void = {}

    private(set) var messageText = ""
    private(set) var selectedImages: [UIImage] = []
    private(set) var isSending = false
    private(set) var errorMessage: String?

    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<FeedbackSection, FeedbackItem>!
    private var cancelButton: UIBarButtonItem!
    private var sendButton: UIBarButtonItem!
    private var sendTask: Task<Void, Never>?
    private var imageLoadTask: Task<Void, Never>?
    private var lastMessageEditable = true

    var hasUnsavedDraft: Bool {
        !messageText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !selectedImages.isEmpty
    }

    var canSend: Bool {
        !isSending
            && messageText.count <= FeedbackConfig.maximumMessageLength
            && hasUnsavedDraft
    }

    init(dependencies: AppDependencies) {
        self.dependencies = dependencies
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        sendTask?.cancel()
        imageLoadTask?.cancel()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = TotePalette.paper
        configureNavigationBar()
        configureCollectionView()
        configureDataSource()
        applySnapshot(animatingDifferences: false)
        updateNavigationItems()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.presentationController?.delegate = self
        updateNavigationItems()
    }

    func updateMessage(_ text: String) {
        messageText = text
        if errorMessage != nil {
            errorMessage = nil
            applySnapshot(animatingDifferences: false)
        }
        updateNavigationItems()
    }

    func appendImages(_ newImages: [UIImage]) {
        guard !newImages.isEmpty else { return }
        let remaining = max(0, FeedbackConfig.maximumImages - selectedImages.count)
        guard remaining > 0 else { return }
        selectedImages.append(contentsOf: newImages.prefix(remaining))
        errorMessage = nil
        applySnapshot(animatingDifferences: false)
        updateNavigationItems()
    }

    func removeImage(at index: Int) {
        guard !isSending, selectedImages.indices.contains(index) else { return }
        selectedImages.remove(at: index)
        applySnapshot(animatingDifferences: false)
        updateNavigationItems()
    }

    func presentImagePicker() {
        guard !isSending, selectedImages.count < FeedbackConfig.maximumImages else { return }
        var configuration = PHPickerConfiguration()
        configuration.selectionLimit = FeedbackConfig.maximumImages - selectedImages.count
        configuration.filter = .images
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = self
        guard presentedViewController == nil, viewIfLoaded?.window != nil else { return }
        present(picker, animated: true)
    }

    @discardableResult
    func submitFeedback() async -> Bool {
        guard canSend else { return false }

        view.endEditing(true)
        isSending = true
        errorMessage = nil
        updateNavigationItems()
        applySnapshot(animatingDifferences: false)

        defer {
            isSending = false
            updateNavigationItems()
            applySnapshot(animatingDifferences: false)
        }

        do {
            try await dependencies.feedback.sendFeedback(
                message: messageText,
                images: selectedImages
            )
            UINotificationFeedbackGenerator(view: view).notificationOccurred(.success)
            onFeedbackSent()
            presentThankYouAlert()
            return true
        } catch is CancellationError {
            return false
        } catch {
            UINotificationFeedbackGenerator(view: view).notificationOccurred(.error)
            errorMessage = error.localizedDescription
            return false
        }
    }
}

private extension FeedbackViewController {
    func configureNavigationBar() {
        title = String(localized: "Send Feedback")
        navigationItem.largeTitleDisplayMode = .never
        TotePalette.applyPaperNavigationBar(to: navigationController?.navigationBar)

        cancelButton = UIBarButtonItem(
            title: String(localized: "Cancel"),
            primaryAction: UIAction { [weak self] _ in
                self?.handleCancelTapped()
            }
        )
        navigationItem.leftBarButtonItem = cancelButton

        sendButton = UIBarButtonItem.makePrimaryCapsuleItem(
            title: String(localized: "Send"),
            isEnabled: canSend
        ) { [weak self] in
            self?.startSendTask()
        }
        navigationItem.rightBarButtonItem = sendButton
    }

    func handleCancelTapped() {
        if hasUnsavedDraft {
            presentDiscardDraftConfirmation()
        } else {
            dismiss(animated: true)
        }
    }

    func presentDiscardDraftConfirmation() {
        guard presentedViewController == nil, viewIfLoaded?.window != nil else { return }
        let alert = UIAlertController(
            title: String(localized: "Discard Draft?"),
            message: nil,
            preferredStyle: .actionSheet
        )
        alert.addAction(
            UIAlertAction(title: String(localized: "Discard"), style: .destructive) { [weak self] _ in
                self?.dismiss(animated: true)
            }
        )
        alert.addAction(UIAlertAction(title: String(localized: "Keep Editing"), style: .cancel))
        alert.popoverPresentationController?.barButtonItem = cancelButton
        present(alert, animated: true)
    }

    func configureCollectionView() {
        let layout = UICollectionViewCompositionalLayout { [weak self] sectionIndex, layoutEnvironment in
            let section = self?.dataSource?.sectionIdentifier(for: sectionIndex)
            var config = UICollectionLayoutListConfiguration(appearance: .plain)
            config.backgroundColor = TotePalette.paper
            config.showsSeparators = false
            config.headerMode = .none
            config.footerMode = section == .screenshots ? .supplementary : .none
            return NSCollectionLayoutSection.list(using: config, layoutEnvironment: layoutEnvironment)
        }

        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = TotePalette.paper
        collectionView.keyboardDismissMode = .interactive
        collectionView.delegate = self

        view.addSubview(collectionView)

        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
    }

    func configureDataSource() {
        let messageRegistration = UICollectionView.CellRegistration<FeedbackMessageCell, Void> { [weak self] cell, _, _ in
            guard let self else { return }
            cell.configure(
                text: messageText,
                isEditable: !isSending
            ) { [weak self] updated in
                self?.handleMessageTextChanged(updated)
            }
        }

        let stripRegistration = UICollectionView.CellRegistration<FeedbackScreenshotsCell, Void> { [weak self] cell, _, _ in
            guard let self else { return }
            cell.configure(
                images: selectedImages,
                isEnabled: !isSending
            ) { [weak self] index in
                self?.removeImage(at: index)
            }
        }

        let addScreenshotsRegistration = UICollectionView.CellRegistration<SettingsHairlineRowCell, Void> { [weak self] cell, _, _ in
            guard let self else { return }
            let enabled = !isSending && selectedImages.count < FeedbackConfig.maximumImages
            cell.configure(
                title: String(localized: "Add Screenshots"),
                titleColor: enabled ? TotePalette.inkPrimary : TotePalette.inkMuted,
                accessory: .chevron,
                isLast: true
            )
        }

        let errorRegistration = UICollectionView.CellRegistration<UICollectionViewListCell, String> { cell, _, message in
            var content = UIListContentConfiguration.cell()
            content.text = message
            content.textProperties.font = .preferredFont(forTextStyle: .footnote)
            content.textProperties.color = TotePalette.semanticDanger
            content.textProperties.adjustsFontForContentSizeCategory = true
            content.textProperties.numberOfLines = 0
            content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 8, leading: 20, bottom: 8, trailing: 20)
            cell.contentConfiguration = content
            cell.backgroundConfiguration = .clear()
            cell.accessories = []
        }

        let screenshotsFooterRegistration = UICollectionView.SupplementaryRegistration<SettingsGroupFooterView>(
            elementKind: UICollectionView.elementKindSectionFooter
        ) { footerView, _, _ in
            footerView.configure(
                text: String(
                    localized: "Up to 4 screenshots. App version and device model are sent along. Hide visible pickup codes or phone numbers in text and screenshots before sending."
                )
            )
        }

        dataSource = UICollectionViewDiffableDataSource<FeedbackSection, FeedbackItem>(
            collectionView: collectionView
        ) { collectionView, indexPath, item in
            switch item {
            case .messageInput:
                collectionView.dequeueConfiguredReusableCell(using: messageRegistration, for: indexPath, item: ())
            case .screenshotStrip:
                collectionView.dequeueConfiguredReusableCell(using: stripRegistration, for: indexPath, item: ())
            case .addScreenshots:
                collectionView.dequeueConfiguredReusableCell(using: addScreenshotsRegistration, for: indexPath, item: ())
            case let .errorMessage(message):
                collectionView.dequeueConfiguredReusableCell(using: errorRegistration, for: indexPath, item: message)
            }
        }

        dataSource.supplementaryViewProvider = { [weak self] collectionView, elementKind, indexPath in
            guard elementKind == UICollectionView.elementKindSectionFooter,
                  self?.dataSource.sectionIdentifier(for: indexPath.section) == .screenshots
            else {
                return nil
            }
            return collectionView.dequeueConfiguredReusableSupplementary(
                using: screenshotsFooterRegistration,
                for: indexPath
            )
        }
    }

    func applySnapshot(animatingDifferences: Bool) {
        let existingItems = Set(dataSource.snapshot().itemIdentifiers)
        var snapshot = NSDiffableDataSourceSnapshot<FeedbackSection, FeedbackItem>()

        snapshot.appendSections([.message, .screenshots])
        snapshot.appendItems([.messageInput], toSection: .message)

        var screenshotItems: [FeedbackItem] = []
        if !selectedImages.isEmpty {
            screenshotItems.append(.screenshotStrip)
        }
        screenshotItems.append(.addScreenshots)
        snapshot.appendItems(screenshotItems, toSection: .screenshots)

        if let errorMessage, !errorMessage.isEmpty {
            snapshot.appendSections([.error])
            snapshot.appendItems([.errorMessage(errorMessage)], toSection: .error)
        }

        let reconfigureItems = snapshot.itemIdentifiers.filter { item in
            item != .messageInput && existingItems.contains(item)
        }
        if !reconfigureItems.isEmpty {
            snapshot.reconfigureItems(reconfigureItems)
        }
        let messageEditable = !isSending
        if existingItems.contains(.messageInput), lastMessageEditable != messageEditable {
            lastMessageEditable = messageEditable
            snapshot.reconfigureItems([.messageInput])
        }

        dataSource.apply(snapshot, animatingDifferences: animatingDifferences)
    }

    func updateNavigationItems() {
        let locked = isSending || hasUnsavedDraft
        isModalInPresentation = locked
        navigationController?.isModalInPresentation = locked
        cancelButton?.isEnabled = !isSending

        if isSending {
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.color = TotePalette.inkSecondary
            spinner.startAnimating()
            navigationItem.rightBarButtonItem = UIBarButtonItem(customView: spinner)
        } else {
            sendButton?.updatePrimaryCapsule(title: String(localized: "Send"), isEnabled: canSend)
            navigationItem.rightBarButtonItem = sendButton
        }
    }

    func handleMessageTextChanged(_ text: String) {
        messageText = text
        if errorMessage != nil {
            errorMessage = nil
            applySnapshot(animatingDifferences: false)
        }
        updateNavigationItems()
        collectionView.collectionViewLayout.invalidateLayout()
    }

    func startSendTask() {
        sendTask?.cancel()
        sendTask = Task { [weak self] in
            _ = await self?.submitFeedback()
        }
    }

    func presentThankYouAlert() {
        guard presentedViewController == nil, viewIfLoaded?.window != nil else { return }
        let alert = UIAlertController(
            title: String(localized: "Thank You"),
            message: String(localized: "Your feedback has been sent."),
            preferredStyle: .alert
        )
        alert.addAction(
            UIAlertAction(title: String(localized: "Done"), style: .default) { [weak self] _ in
                self?.dismiss(animated: true)
            }
        )
        present(alert, animated: true)
    }

    nonisolated static func loadImage(from provider: NSItemProvider) async -> UIImage? {
        guard provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) else { return nil }
        return await withCheckedContinuation { continuation in
            provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                guard let data, let image = UIImage(data: data) else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: image)
            }
        }
    }
}

extension FeedbackViewController: UICollectionViewDelegate {
    func collectionView(_: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return false }
        return item == .addScreenshots && !isSending && selectedImages.count < FeedbackConfig.maximumImages
    }

    func collectionView(_: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return false }
        return item == .addScreenshots && !isSending && selectedImages.count < FeedbackConfig.maximumImages
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard dataSource.itemIdentifier(for: indexPath) == .addScreenshots else { return }
        presentImagePicker()
    }
}

extension FeedbackViewController: UIAdaptivePresentationControllerDelegate {
    func presentationControllerDidAttemptToDismiss(_: UIPresentationController) {
        guard !isSending, hasUnsavedDraft else { return }
        presentDiscardDraftConfirmation()
    }
}

extension FeedbackViewController: PHPickerViewControllerDelegate {
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard !results.isEmpty else { return }

        let providers = results.map(\.itemProvider)
        imageLoadTask?.cancel()
        imageLoadTask = Task { [weak self] in
            var loaded: [UIImage] = []
            for provider in providers {
                if Task.isCancelled {
                    return
                }
                if let image = await Self.loadImage(from: provider) {
                    loaded.append(image)
                }
            }
            guard !Task.isCancelled else { return }
            self?.appendImages(loaded)
        }
    }
}

private final class FeedbackMessageCell: UICollectionViewListCell {
    private let textView = UITextView()
    private let placeholderLabel = UILabel()
    private let bottomHairline = HairlineView()
    private var onTextChange: (String) -> Void = { _ in }

    override init(frame: CGRect) {
        super.init(frame: frame)
        configureLayout()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(
        text: String,
        isEditable: Bool,
        onTextChange: @escaping (String) -> Void
    ) {
        self.onTextChange = onTextChange
        if textView.text != text {
            textView.text = text
        }
        textView.isEditable = isEditable
        placeholderLabel.isHidden = !text.isEmpty
    }

    private func configureLayout() {
        backgroundConfiguration = .clear()
        contentView.backgroundColor = TotePalette.paper

        textView.translatesAutoresizingMaskIntoConstraints = false
        textView.isScrollEnabled = false
        textView.backgroundColor = .clear
        textView.font = .preferredFont(forTextStyle: .body)
        textView.adjustsFontForContentSizeCategory = true
        textView.textColor = TotePalette.inkPrimary
        textView.textContainerInset = UIEdgeInsets(top: 12, left: 0, bottom: 12, right: 0)
        textView.textContainer.lineFragmentPadding = 0
        textView.accessibilityLabel = String(localized: "Feedback")
        textView.delegate = self

        placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
        placeholderLabel.text = String(localized: "What happened, or what would you like to see?")
        placeholderLabel.font = .preferredFont(forTextStyle: .body)
        placeholderLabel.adjustsFontForContentSizeCategory = true
        placeholderLabel.textColor = TotePalette.inkMuted
        placeholderLabel.numberOfLines = 0
        placeholderLabel.isUserInteractionEnabled = false

        contentView.addSubview(textView)
        contentView.addSubview(placeholderLabel)
        contentView.addSubview(bottomHairline)

        let minHeight = textView.heightAnchor.constraint(greaterThanOrEqualToConstant: 132)
        minHeight.priority = .defaultHigh

        NSLayoutConstraint.activate([
            textView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 4),
            textView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            textView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            textView.bottomAnchor.constraint(equalTo: bottomHairline.topAnchor, constant: -4),
            minHeight,

            placeholderLabel.topAnchor.constraint(equalTo: textView.topAnchor, constant: 12),
            placeholderLabel.leadingAnchor.constraint(equalTo: textView.leadingAnchor),
            placeholderLabel.trailingAnchor.constraint(equalTo: textView.trailingAnchor),

            bottomHairline.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            bottomHairline.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            bottomHairline.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
        ])
    }
}

extension FeedbackMessageCell: UITextViewDelegate {
    func textViewDidChange(_ textView: UITextView) {
        let updated = textView.text ?? ""
        placeholderLabel.isHidden = !updated.isEmpty
        onTextChange(updated)
    }
}

private final class FeedbackScreenshotsCell: UICollectionViewListCell {
    private let scrollView = UIScrollView()
    private let stackView = UIStackView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        configureLayout()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(
        images: [UIImage],
        isEnabled: Bool,
        onRemove: @escaping (Int) -> Void
    ) {
        for view in stackView.arrangedSubviews {
            stackView.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        for (index, image) in images.enumerated() {
            let container = UIView()
            container.translatesAutoresizingMaskIntoConstraints = false

            let imageView = UIImageView(image: image)
            imageView.translatesAutoresizingMaskIntoConstraints = false
            imageView.contentMode = .scaleAspectFill
            imageView.clipsToBounds = true
            imageView.layer.cornerRadius = 10
            imageView.layer.cornerCurve = .continuous

            let removeButton = UIButton(type: .system)
            removeButton.translatesAutoresizingMaskIntoConstraints = false
            let symbolConfig = UIImage.SymbolConfiguration(paletteColors: [.white, UIColor.black.withAlphaComponent(0.65)])
            removeButton.setImage(
                UIImage(systemName: "xmark.circle.fill", withConfiguration: symbolConfig),
                for: .normal
            )
            removeButton.accessibilityLabel = String(localized: "Remove Screenshot")
            removeButton.isEnabled = isEnabled
            removeButton.addAction(
                UIAction { _ in
                    onRemove(index)
                },
                for: .touchUpInside
            )

            container.addSubview(imageView)
            container.addSubview(removeButton)

            NSLayoutConstraint.activate([
                container.widthAnchor.constraint(equalToConstant: 76),
                container.heightAnchor.constraint(equalToConstant: 76),

                imageView.topAnchor.constraint(equalTo: container.topAnchor, constant: 4),
                imageView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                imageView.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -4),
                imageView.bottomAnchor.constraint(equalTo: container.bottomAnchor),

                removeButton.topAnchor.constraint(equalTo: container.topAnchor),
                removeButton.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                removeButton.widthAnchor.constraint(equalToConstant: 24),
                removeButton.heightAnchor.constraint(equalToConstant: 24),
            ])

            stackView.addArrangedSubview(container)
        }
    }

    private func configureLayout() {
        backgroundConfiguration = .clear()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.alwaysBounceHorizontal = false

        stackView.translatesAutoresizingMaskIntoConstraints = false
        stackView.axis = .horizontal
        stackView.spacing = 10
        stackView.alignment = .center

        contentView.addSubview(scrollView)
        scrollView.addSubview(stackView)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
            scrollView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -8),
            scrollView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            scrollView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            scrollView.heightAnchor.constraint(equalToConstant: 76),

            stackView.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            stackView.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            stackView.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            stackView.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor),
        ])
    }
}
