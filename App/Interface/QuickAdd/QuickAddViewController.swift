import Core
import Foundation
import PhotosUI
import UIKit
import UniformTypeIdentifiers

nonisolated enum QuickAddSection: Hashable {
    case input
    case results
    case unparsed
    case manualEntry
}

nonisolated enum QuickAddItem: Hashable {
    case input
    case draft(UUID)
    case unparsed
    case manualEntry
}

final class QuickAddViewController: UIViewController {
    private static let maximumOCRPhotos = 5

    let dependencies: AppDependencies
    let existingParcels: [Parcel]
    let onComplete: (AddParcelsResult) -> Void

    private(set) var inputText = ""
    private(set) var drafts: [ParsedParcelDraft] = []
    private(set) var classifiedDrafts: [ClassifiedDraft] = []
    private(set) var isRecognizingImages = false
    private(set) var recognizingImageCount = 0
    private(set) var ocrThumbnails: [UIImage] = []
    private(set) var ocrNotice: String?

    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<QuickAddSection, QuickAddItem>!
    private var addButton: UIBarButtonItem!
    private weak var inputCell: QuickAddInputCell?
    private var ocrTask: Task<Void, Never>?
    private var ocrGeneration = 0

    var addableDrafts: [ParsedParcelDraft] {
        classifiedDrafts.compactMap { item in
            switch item.kind {
            case .new, .upgradeTrackingOnly:
                item.draft
            case .duplicate:
                nil
            }
        }
    }

    var duplicateCount: Int {
        classifiedDrafts.count(where: {
            if case .duplicate = $0.kind {
                return true
            }
            return false
        })
    }

    var hasUnsavedDrafts: Bool {
        !addableDrafts.isEmpty
    }

    init(
        dependencies: AppDependencies,
        existingParcels: [Parcel],
        onComplete: @escaping (AddParcelsResult) -> Void
    ) {
        self.dependencies = dependencies
        self.existingParcels = existingParcels
        self.onComplete = onComplete
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        ocrTask?.cancel()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = TotePalette.paper

        let pasteConfig = UIPasteConfiguration(forAccepting: NSString.self)
        pasteConfig.addTypeIdentifiers(forAccepting: UIImage.self)
        if !pasteConfig.acceptableTypeIdentifiers.contains(UTType.image.identifier) {
            pasteConfig.acceptableTypeIdentifiers.append(UTType.image.identifier)
        }
        pasteConfiguration = pasteConfig

        configureNavigationBar()
        configureCollectionView()
        configureDataSource()
        applySnapshot(animatingDifferences: false)
        updateActionState()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.presentationController?.delegate = self
        syncModalPresentationLock()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        inputCell?.ensurePasteControlLayout()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if isBeingDismissed || navigationController?.isBeingDismissed == true {
            cancelActiveOCR(clearThumbnails: true)
        }
    }

    override func paste(itemProviders: [NSItemProvider]) {
        let textProvider = itemProviders.first { $0.canLoadObject(ofClass: NSString.self) }
        let imageProviders = itemProviders.filter { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }

        if let textProvider {
            let generation = ocrGeneration
            Task { @MainActor [weak self] in
                let pasted = await Self.loadTextInMemory(from: textProvider)
                guard let self, ocrGeneration == generation else { return }
                if !pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    cancelActiveOCR(clearThumbnails: true)
                    updateInputText(pasted, syncInputCell: true)
                } else if !imageProviders.isEmpty {
                    recognizeImages(from: imageProviders)
                }
            }
            return
        }

        if !imageProviders.isEmpty {
            recognizeImages(from: imageProviders)
        }
    }

    func presentPhotoPicker() {
        var configuration = PHPickerConfiguration()
        configuration.selectionLimit = Self.maximumOCRPhotos
        configuration.filter = .images
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = self
        guard presentedViewController == nil, viewIfLoaded?.window != nil else { return }
        present(picker, animated: true)
    }

    func recognizeImages(from providers: [NSItemProvider]) {
        let limitedProviders = Array(providers.prefix(Self.maximumOCRPhotos))
        guard !limitedProviders.isEmpty else { return }

        ocrTask?.cancel()
        ocrGeneration += 1
        let generation = ocrGeneration
        isRecognizingImages = true
        recognizingImageCount = limitedProviders.count
        ocrThumbnails = []
        ocrNotice = nil
        syncInputCellOCRState()

        let recognizer = dependencies.imageRecognizer
        ocrTask = Task { [weak self] in
            var loadedData: [Data] = []
            for provider in limitedProviders {
                if Task.isCancelled { return }
                if let data = await Self.loadImageDataInMemory(from: provider) {
                    loadedData.append(data)
                }
            }
            guard !Task.isCancelled else { return }

            var thumbnails: [UIImage] = []
            var recognizedSegments: [String] = []
            for data in loadedData {
                if Task.isCancelled { return }
                if let thumb = VisionImageTextRecognizer.makePreviewThumbnail(from: data) {
                    thumbnails.append(thumb)
                }
                if let text = try? await recognizer.recognizeText(from: data) {
                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        recognizedSegments.append(trimmed)
                    }
                }
            }

            guard !Task.isCancelled, let self, ocrGeneration == generation else { return }
            isRecognizingImages = false
            recognizingImageCount = 0
            ocrThumbnails = thumbnails

            if recognizedSegments.isEmpty {
                ocrNotice = String(localized: "No text found in photo")
                syncInputCellOCRState()
                inputCell?.setText(
                    inputText,
                    hasDrafts: !classifiedDrafts.isEmpty,
                    hasThumbnails: !ocrThumbnails.isEmpty
                )
                applySnapshot(animatingDifferences: false)
                refreshInputCellSizingIfNeeded()
            } else {
                ocrNotice = nil
                syncInputCellOCRState()
                let combined = recognizedSegments.joined(separator: "\n\n")
                applyParsedInputText(combined, syncInputCell: true)
            }
        }
    }

    func recognizeImageDataList(_ imageDataList: [Data]) async {
        let limited = Array(imageDataList.prefix(Self.maximumOCRPhotos))
        guard !limited.isEmpty else { return }

        ocrTask?.cancel()
        ocrGeneration += 1
        let generation = ocrGeneration
        isRecognizingImages = true
        recognizingImageCount = limited.count
        ocrThumbnails = []
        ocrNotice = nil
        syncInputCellOCRState()

        var thumbnails: [UIImage] = []
        var recognizedSegments: [String] = []
        for data in limited {
            guard !Task.isCancelled, ocrGeneration == generation else { return }
            if let thumb = VisionImageTextRecognizer.makePreviewThumbnail(from: data) {
                thumbnails.append(thumb)
            }
            if let text = try? await dependencies.imageRecognizer.recognizeText(from: data) {
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    recognizedSegments.append(trimmed)
                }
            }
        }

        guard !Task.isCancelled, ocrGeneration == generation else { return }
        isRecognizingImages = false
        recognizingImageCount = 0
        ocrThumbnails = thumbnails
        if recognizedSegments.isEmpty {
            ocrNotice = String(localized: "No text found in photo")
            syncInputCellOCRState()
            inputCell?.setText(
                inputText,
                hasDrafts: !classifiedDrafts.isEmpty,
                hasThumbnails: !ocrThumbnails.isEmpty
            )
            applySnapshot(animatingDifferences: false)
            refreshInputCellSizingIfNeeded()
        } else {
            ocrNotice = nil
            syncInputCellOCRState()
            applyParsedInputText(recognizedSegments.joined(separator: "\n\n"), syncInputCell: true)
        }
    }

    func updateInputText(_ text: String, syncInputCell: Bool = true) {
        cancelActiveOCR(clearThumbnails: text.isEmpty)
        ocrNotice = nil
        syncInputCellOCRState()
        applyParsedInputText(text, syncInputCell: syncInputCell)
    }

    func updateDraft(_ updatedDraft: ParsedParcelDraft) {
        guard let index = drafts.firstIndex(where: { $0.id == updatedDraft.id }) else { return }
        drafts[index] = updatedDraft
        classifiedDrafts = dependencies.deduplicator.classify(drafts, against: existingParcels)
        updateActionState()
        applySnapshot(animatingDifferences: false)
    }

    func updateDraftChannel(id: UUID, channel: PickupChannel) {
        guard let index = drafts.firstIndex(where: { $0.id == id }),
              drafts[index].channel != channel
        else { return }
        drafts[index].channel = channel
        classifiedDrafts = dependencies.deduplicator.classify(drafts, against: existingParcels)
        updateActionState()
        applySnapshot(animatingDifferences: false)
    }

    func removeDraft(id: UUID) {
        drafts.removeAll { $0.id == id }
        classifiedDrafts = dependencies.deduplicator.classify(drafts, against: existingParcels)
        updateActionState()
        applySnapshot(animatingDifferences: true)
    }

    @discardableResult
    func commitParsedDrafts() -> AddParcelsResult? {
        let toAdd = addableDrafts
        guard !toAdd.isEmpty else { return nil }

        do {
            let result = try dependencies.parcelStore.add(toAdd, source: .pasted)
            cancelActiveOCR(clearThumbnails: true)
            onComplete(result)
            dismiss(animated: true)
            return result
        } catch {
            presentStoreErrorAlert()
            return nil
        }
    }

    @discardableResult
    func commitManualDraft(_ draft: ParsedParcelDraft) -> AddParcelsResult? {
        guard draft.isValid else { return nil }

        do {
            let result = try dependencies.parcelStore.add([draft], source: .manual)
            if result.added.isEmpty, result.updated.isEmpty, result.skippedDuplicateCount > 0 {
                presentManualDuplicateAlert()
                return result
            }
            cancelActiveOCR(clearThumbnails: true)
            onComplete(result)
            dismiss(animated: true)
            return result
        } catch {
            presentStoreErrorAlert()
            return nil
        }
    }

    func pushManualEntry() {
        let editor = EditParcelViewController(mode: .new, dependencies: dependencies) { [weak self] draft in
            self?.commitManualDraft(draft)
        }
        navigationController?.pushViewController(editor, animated: true)
    }

    func pushEditDraft(_ draft: ParsedParcelDraft) {
        let editor = EditParcelViewController(mode: .edit(draft), dependencies: dependencies) { [weak self] updated in
            self?.updateDraft(updated)
            self?.navigationController?.popViewController(animated: true)
        }
        navigationController?.pushViewController(editor, animated: true)
    }

    func currentSections() -> [QuickAddSection] {
        dataSource.snapshot().sectionIdentifiers
    }

    func currentItems(in section: QuickAddSection) -> [QuickAddItem] {
        dataSource.snapshot().itemIdentifiers(inSection: section)
    }
}

private extension QuickAddViewController {
    func applyParsedInputText(_ text: String, syncInputCell: Bool) {
        inputText = text
        drafts = dependencies.parser.parse(text)
        classifiedDrafts = dependencies.deduplicator.classify(drafts, against: existingParcels)
        if syncInputCell {
            inputCell?.setText(
                text,
                hasDrafts: !classifiedDrafts.isEmpty,
                hasThumbnails: !ocrThumbnails.isEmpty
            )
        }
        updateActionState()
        applySnapshot(animatingDifferences: false)
        collectionView.performBatchUpdates(nil)
    }

    func cancelActiveOCR(clearThumbnails: Bool) {
        ocrTask?.cancel()
        ocrTask = nil
        ocrGeneration += 1
        isRecognizingImages = false
        recognizingImageCount = 0
        if clearThumbnails {
            ocrThumbnails = []
            ocrNotice = nil
        }
        inputCell?.updateOCRState(
            isRecognizing: false,
            imageCount: 0,
            thumbnails: ocrThumbnails,
            notice: ocrNotice
        )
    }

    func syncInputCellOCRState() {
        if let inputCell {
            inputCell.updateOCRState(
                isRecognizing: isRecognizingImages,
                imageCount: recognizingImageCount,
                thumbnails: ocrThumbnails,
                notice: ocrNotice
            )
            refreshInputCellSizingIfNeeded()
        } else {
            reconfigureInputRow()
        }
    }

    func reconfigureInputRow() {
        guard dataSource != nil else { return }
        var snapshot = dataSource.snapshot()
        if snapshot.itemIdentifiers.contains(.input) {
            snapshot.reconfigureItems([.input])
            dataSource.apply(snapshot, animatingDifferences: false)
        }
    }

    nonisolated static func loadTextInMemory(from provider: NSItemProvider) async -> String {
        await withCheckedContinuation { continuation in
            provider.loadObject(ofClass: NSString.self) { object, _ in
                continuation.resume(returning: (object as? String) ?? "")
            }
        }
    }

    nonisolated static func loadImageDataInMemory(from provider: NSItemProvider) async -> Data? {
        guard provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) else { return nil }
        return await withCheckedContinuation { continuation in
            provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                continuation.resume(returning: data)
            }
        }
    }

    func configureNavigationBar() {
        title = String(localized: "Add Parcel")
        navigationItem.largeTitleDisplayMode = .never
        TotePalette.applyPaperNavigationBar(to: navigationController?.navigationBar)

        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: String(localized: "Cancel"),
            primaryAction: UIAction { [weak self] _ in
                self?.handleCloseTapped()
            }
        )

        addButton = UIBarButtonItem.makePrimaryCapsuleItem(
            title: String(localized: "Add"),
            isEnabled: false
        ) { [weak self] in
            self?.handleAddTapped()
        }
        navigationItem.rightBarButtonItem = addButton
    }

    func configureCollectionView() {
        let layout = UICollectionViewCompositionalLayout { [weak self] sectionIndex, layoutEnvironment in
            let section = self?.dataSource?.sectionIdentifier(for: sectionIndex)
            var config = UICollectionLayoutListConfiguration(appearance: .plain)
            config.backgroundColor = TotePalette.paper
            config.showsSeparators = false

            switch section {
            case .input:
                config.headerMode = .none
                config.footerMode = .supplementary
            case .results:
                config.headerMode = .supplementary
                config.footerMode = .none
                config.trailingSwipeActionsConfigurationProvider = { [weak self] indexPath in
                    self?.makeDraftSwipeActions(for: indexPath)
                }
            case .manualEntry, .unparsed, .none:
                config.headerMode = .none
                config.footerMode = .none
            }
            return NSCollectionLayoutSection.list(using: config, layoutEnvironment: layoutEnvironment)
        }

        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = TotePalette.paper
        collectionView.keyboardDismissMode = .interactive
        collectionView.selfSizingInvalidation = .enabledIncludingConstraints
        collectionView.delegate = self

        view.addSubview(collectionView)

        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
    }

    func makeDraftSwipeActions(for indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard case let .draft(draftID) = dataSource.itemIdentifier(for: indexPath) else {
            return nil
        }
        let deleteAction = UIContextualAction(
            style: .destructive,
            title: String(localized: "Delete")
        ) { [weak self] _, _, completion in
            self?.removeDraft(id: draftID)
            completion(true)
        }
        deleteAction.backgroundColor = TotePalette.semanticDanger
        deleteAction.image = UIImage(systemName: "trash")
        let config = UISwipeActionsConfiguration(actions: [deleteAction])
        config.performsFirstActionWithFullSwipe = true
        return config
    }

    func configureDataSource() {
        let inputRegistration = UICollectionView.CellRegistration<QuickAddInputCell, Void> { [weak self] cell, _, _ in
            guard let self else { return }
            inputCell = cell
            cell.configure(
                text: inputText,
                hasDrafts: !classifiedDrafts.isEmpty,
                isRecognizingImages: isRecognizingImages,
                recognizingImageCount: recognizingImageCount,
                ocrThumbnails: ocrThumbnails,
                ocrNotice: ocrNotice,
                pasteTarget: self,
                onTextChange: { [weak self] text in
                    self?.updateInputText(text, syncInputCell: false)
                },
                onPickPhoto: { [weak self] in
                    self?.presentPhotoPicker()
                },
                onClear: { [weak self] in
                    self?.updateInputText("", syncInputCell: true)
                },
                onPasteLayoutChange: { [weak self] in
                    self?.refreshInputCellSizingIfNeeded()
                }
            )
        }

        let manualRegistration = UICollectionView.CellRegistration<QuickAddManualEntryCell, Void> { [weak self] cell, _, _ in
            cell.configure { [weak self] in
                self?.pushManualEntry()
            }
        }

        let draftRegistration = UICollectionView.CellRegistration<QuickAddDraftCell, UUID> { [weak self] cell, indexPath, draftID in
            guard let self,
                  let item = classifiedDrafts.first(where: { $0.id == draftID })
            else { return }
            let isLast = indexPath.item >= classifiedDrafts.count - 1
            cell.configure(
                item: item,
                isLast: isLast,
                channelMenu: makeDraftChannelMenu(for: item.draft)
            )
        }

        let unparsedRegistration = UICollectionView.CellRegistration<QuickAddUnparsedCell, Void> { [weak self] cell, _, _ in
            cell.configure { [weak self] in
                self?.pushManualEntry()
            }
        }

        let headerRegistration = UICollectionView.SupplementaryRegistration<QuickAddResultsHeaderView>(
            elementKind: UICollectionView.elementKindSectionHeader
        ) { [weak self] headerView, _, _ in
            guard let self else { return }
            headerView.configure(
                totalCount: classifiedDrafts.count,
                duplicateCount: duplicateCount
            )
        }

        let footerRegistration = UICollectionView.SupplementaryRegistration<QuickAddPrivacyFooterView>(
            elementKind: UICollectionView.elementKindSectionFooter
        ) { [weak self] footerView, _, _ in
            guard let self else { return }
            let showPrivacy = inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && classifiedDrafts.isEmpty
                && ocrThumbnails.isEmpty
            footerView.configure(
                text: showPrivacy ? String(localized: "Processed on this iPhone. Photos are never saved.") : nil
            )
        }

        dataSource = UICollectionViewDiffableDataSource<QuickAddSection, QuickAddItem>(
            collectionView: collectionView
        ) { collectionView, indexPath, item in
            switch item {
            case .input:
                collectionView.dequeueConfiguredReusableCell(using: inputRegistration, for: indexPath, item: ())
            case .manualEntry:
                collectionView.dequeueConfiguredReusableCell(using: manualRegistration, for: indexPath, item: ())
            case let .draft(id):
                collectionView.dequeueConfiguredReusableCell(using: draftRegistration, for: indexPath, item: id)
            case .unparsed:
                collectionView.dequeueConfiguredReusableCell(using: unparsedRegistration, for: indexPath, item: ())
            }
        }

        dataSource.supplementaryViewProvider = { collectionView, elementKind, indexPath in
            if elementKind == UICollectionView.elementKindSectionHeader {
                return collectionView.dequeueConfiguredReusableSupplementary(using: headerRegistration, for: indexPath)
            }
            if elementKind == UICollectionView.elementKindSectionFooter {
                return collectionView.dequeueConfiguredReusableSupplementary(using: footerRegistration, for: indexPath)
            }
            return nil
        }
    }

    func makeDraftChannelMenu(for draft: ParsedParcelDraft) -> UIMenu {
        let actions = PickupChannel.allCases.map { channel in
            UIAction(
                title: channel.localizedName,
                state: channel == draft.channel ? .on : .off
            ) { [weak self] _ in
                self?.updateDraftChannel(id: draft.id, channel: channel)
            }
        }
        return UIMenu(options: .singleSelection, children: actions)
    }

    func applySnapshot(animatingDifferences: Bool) {
        let existingItems = Set(dataSource.snapshot().itemIdentifiers)
        var snapshot = NSDiffableDataSourceSnapshot<QuickAddSection, QuickAddItem>()

        snapshot.appendSections([.input])
        snapshot.appendItems([.input], toSection: .input)

        let trimmedInput = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !classifiedDrafts.isEmpty {
            snapshot.appendSections([.results])
            snapshot.appendItems(classifiedDrafts.map { .draft($0.id) }, toSection: .results)
        } else if !trimmedInput.isEmpty {
            snapshot.appendSections([.unparsed])
            snapshot.appendItems([.unparsed], toSection: .unparsed)
        }

        if trimmedInput.isEmpty || !classifiedDrafts.isEmpty {
            snapshot.appendSections([.manualEntry])
            snapshot.appendItems([.manualEntry], toSection: .manualEntry)
        }

        let itemsToReconfigure = snapshot.itemIdentifiers.filter { item in
            if case .draft = item {
                return existingItems.contains(item)
            }
            return false
        }
        if !itemsToReconfigure.isEmpty {
            snapshot.reconfigureItems(itemsToReconfigure)
        }

        dataSource.apply(snapshot, animatingDifferences: animatingDifferences)
        refreshResultsSupplementaryViews()
    }

    func refreshResultsSupplementaryViews() {
        if let inputSectionIndex = dataSource.snapshot().indexOfSection(.input),
           let footer = collectionView.supplementaryView(
               forElementKind: UICollectionView.elementKindSectionFooter,
               at: IndexPath(item: 0, section: inputSectionIndex)
           ) as? QuickAddPrivacyFooterView
        {
            let showPrivacy = inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && classifiedDrafts.isEmpty
                && ocrThumbnails.isEmpty
            footer.configure(
                text: showPrivacy ? String(localized: "Processed on this iPhone. Photos are never saved.") : nil
            )
        }

        guard let resultsSectionIndex = dataSource.snapshot().indexOfSection(.results) else { return }
        let indexPath = IndexPath(item: 0, section: resultsSectionIndex)
        if let header = collectionView.supplementaryView(
            forElementKind: UICollectionView.elementKindSectionHeader,
            at: indexPath
        ) as? QuickAddResultsHeaderView {
            header.configure(totalCount: classifiedDrafts.count, duplicateCount: duplicateCount)
        }
    }

    func updateActionState() {
        let count = addableDrafts.count
        let title = count > 0
            ? String(localized: "Add \(count)")
            : String(localized: "Add")
        addButton.updatePrimaryCapsule(title: title, isEnabled: count > 0)
        syncModalPresentationLock()
    }

    func syncModalPresentationLock() {
        let locked = hasUnsavedDrafts
        isModalInPresentation = locked
        navigationController?.isModalInPresentation = locked
    }

    func refreshInputCellSizingIfNeeded() {
        guard viewIfLoaded?.window != nil else { return }
        UIView.performWithoutAnimation {
            collectionView.performBatchUpdates(nil)
        }
    }

    @objc func handleAddTapped() {
        commitParsedDrafts()
    }

    func handleCloseTapped() {
        if hasUnsavedDrafts {
            presentDiscardConfirmation()
        } else {
            cancelActiveOCR(clearThumbnails: true)
            dismiss(animated: true)
        }
    }

    func presentDiscardConfirmation() {
        let alert = UIAlertController(
            title: String(localized: "Discard Found Parcels?"),
            message: nil,
            preferredStyle: .actionSheet
        )
        alert.addAction(
            UIAlertAction(title: String(localized: "Discard"), style: .destructive) { [weak self] _ in
                self?.cancelActiveOCR(clearThumbnails: true)
                self?.dismiss(animated: true)
            }
        )
        alert.addAction(UIAlertAction(title: String(localized: "Keep Editing"), style: .cancel))
        alert.popoverPresentationController?.barButtonItem = navigationItem.leftBarButtonItem
        present(alert, animated: true)
    }

    func presentManualDuplicateAlert() {
        let alert = UIAlertController(
            title: String(localized: "Already pending"),
            message: String(localized: "Parcels already in your list are not added again."),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        let host = navigationController?.topViewController ?? self
        guard host.presentedViewController == nil, host.viewIfLoaded?.window != nil else { return }
        host.present(alert, animated: true)
    }

    func presentStoreErrorAlert() {
        let alert = UIAlertController(
            title: String(localized: "Couldn’t Save Parcels"),
            message: String(localized: "Please try again."),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        guard presentedViewController == nil, viewIfLoaded?.window != nil else { return }
        present(alert, animated: true)
    }
}

extension QuickAddViewController: PHPickerViewControllerDelegate {
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard !results.isEmpty else { return }
        recognizeImages(from: results.map(\.itemProvider))
    }
}

extension QuickAddViewController: UICollectionViewDelegate {
    func collectionView(_: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return false }
        return isSelectable(item)
    }

    func collectionView(_: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return false }
        return isSelectable(item)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }

        switch item {
        case .manualEntry:
            pushManualEntry()
        case let .draft(draftID):
            guard let classified = classifiedDrafts.first(where: { $0.id == draftID }) else { return }
            if case .duplicate = classified.kind {
                return
            }
            pushEditDraft(classified.draft)
        case .input, .unparsed:
            break
        }
    }

    private func isSelectable(_ item: QuickAddItem) -> Bool {
        switch item {
        case .manualEntry:
            return true
        case let .draft(draftID):
            guard let classified = classifiedDrafts.first(where: { $0.id == draftID }) else { return false }
            if case .duplicate = classified.kind {
                return false
            }
            return true
        case .input, .unparsed:
            return false
        }
    }
}

extension QuickAddViewController: UIAdaptivePresentationControllerDelegate {
    func presentationControllerDidAttemptToDismiss(_: UIPresentationController) {
        presentDiscardConfirmation()
    }
}

private final class QuickAddDraftCell: UICollectionViewListCell {
    private let codeLabel = UILabel()
    private let metaLabel = UILabel()
    private let channelButton = UIButton(type: .system)
    private let hairlineView = HairlineView()
    private let outerStack = UIStackView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        configureLayout()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(item: ClassifiedDraft, isLast: Bool, channelMenu: UIMenu) {
        let draft = item.draft
        let isDuplicate = if case .duplicate = item.kind { true } else { false }
        let isUpgrade = if case .upgradeTrackingOnly = item.kind { true } else { false }

        let rawCode = draft.hasPickupCode ? draft.pickupCode : draft.trackingNumber
        codeLabel.attributedText = ParcelTypography.attributedOpticalCode(
            rawCode,
            isTrackingOnly: !draft.hasPickupCode,
            style: .quickAddDraft
        )
        codeLabel.accessibilityLabel = rawCode

        var metaParts: [String] = []
        if draft.direction == .outbound {
            metaParts.append("↗")
        }
        if isDuplicate {
            metaParts.append(String(localized: "Already pending"))
        } else {
            let station = draft.stationLabel.trimmingCharacters(in: .whitespacesAndNewlines)
            let note = draft.note.trimmingCharacters(in: .whitespacesAndNewlines)
            if !station.isEmpty { metaParts.append(station) }
            if !note.isEmpty { metaParts.append(note) }
            if isUpgrade {
                metaParts.append(String(localized: "Updates existing tracking"))
            } else if metaParts.isEmpty, draft.hasPickupCode, draft.hasTrackingNumber {
                metaParts.append(draft.trackingNumber)
            }
        }
        let metaText = metaParts.joined(separator: " · ").replacingOccurrences(of: "↗ · ", with: "↗ ")
        metaLabel.text = metaText
        metaLabel.isHidden = metaText.isEmpty

        if isDuplicate {
            channelButton.isHidden = true
        } else {
            channelButton.isHidden = false
            var config = UIButton.Configuration.plain()
            config.baseForegroundColor = TotePalette.inkSecondary
            var attr = AttributedString(draft.channel.localizedName)
            attr.font = ParcelTypography.pillFont
            config.attributedTitle = attr
            config.image = UIImage(
                systemName: "chevron.down",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 9, weight: .medium)
            )
            config.imagePlacement = .trailing
            config.imagePadding = 4
            config.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 10, bottom: 5, trailing: 10)
            channelButton.configuration = config
            channelButton.menu = channelMenu
            channelButton.accessibilityLabel = String(localized: "Change channel")
        }

        outerStack.alpha = isDuplicate ? 0.42 : 1.0
        hairlineView.isHidden = isLast
        updateBorderColor()
    }

    private func configureLayout() {
        backgroundConfiguration = nil
        configurationUpdateHandler = { cell, state in
            var bg = UIBackgroundConfiguration.clear()
            bg.backgroundColor = state.isHighlighted ? TotePalette.surfaceMuted : TotePalette.paper
            cell.backgroundConfiguration = bg
        }

        codeLabel.numberOfLines = 0
        codeLabel.lineBreakMode = .byCharWrapping
        codeLabel.adjustsFontForContentSizeCategory = true

        metaLabel.font = ParcelTypography.rowMetaFont
        metaLabel.textColor = TotePalette.inkSecondary
        metaLabel.numberOfLines = 2
        metaLabel.adjustsFontForContentSizeCategory = true

        channelButton.showsMenuAsPrimaryAction = true
        channelButton.backgroundColor = .clear
        channelButton.layer.cornerRadius = 14
        channelButton.layer.cornerCurve = .continuous
        channelButton.layer.borderWidth = 0.5
        channelButton.setContentHuggingPriority(.required, for: .horizontal)
        channelButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        let leftStack = UIStackView(arrangedSubviews: [codeLabel, metaLabel])
        leftStack.axis = .vertical
        leftStack.spacing = 4

        outerStack.translatesAutoresizingMaskIntoConstraints = false
        outerStack.axis = .horizontal
        outerStack.alignment = .center
        outerStack.spacing = 12
        outerStack.addArrangedSubview(leftStack)
        outerStack.addArrangedSubview(channelButton)

        contentView.addSubview(outerStack)
        contentView.addSubview(hairlineView)

        NSLayoutConstraint.activate([
            outerStack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
            outerStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12),
            outerStack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            outerStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),

            hairlineView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            hairlineView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            hairlineView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
        ])

        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) { (cell: Self, _) in
            cell.updateBorderColor()
        }
    }

    private func updateBorderColor() {
        channelButton.layer.borderColor = TotePalette.hairlineStrong.resolvedColor(with: traitCollection).cgColor
    }
}

private final class QuickAddUnparsedCell: UICollectionViewListCell {
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let manualButton = UIButton(type: .system)
    private var onTap: () -> Void = {}

    override init(frame: CGRect) {
        super.init(frame: frame)
        configureLayout()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(onManualEntry: @escaping () -> Void) {
        onTap = onManualEntry
        manualButton.layer.borderColor = TotePalette.hairlineStrong.resolvedColor(with: traitCollection).cgColor
    }

    private func configureLayout() {
        backgroundConfiguration = .clear()

        titleLabel.text = String(localized: "No Pickup Code Found")
        titleLabel.font = UIFontMetrics(forTextStyle: .headline).scaledFont(
            for: .systemFont(ofSize: 16, weight: .semibold),
            maximumPointSize: 24
        )
        titleLabel.textColor = TotePalette.inkPrimary
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 0
        titleLabel.adjustsFontForContentSizeCategory = true

        subtitleLabel.text = String(localized: "Check the text, or enter manually")
        subtitleLabel.font = ParcelTypography.rowMetaFont
        subtitleLabel.textColor = TotePalette.inkSecondary
        subtitleLabel.textAlignment = .center
        subtitleLabel.numberOfLines = 0
        subtitleLabel.adjustsFontForContentSizeCategory = true

        var config = UIButton.Configuration.plain()
        config.baseForegroundColor = TotePalette.inkPrimary
        var attr = AttributedString(String(localized: "Enter Manually"))
        attr.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(
            for: .systemFont(ofSize: 14, weight: .medium),
            maximumPointSize: 20
        )
        config.attributedTitle = attr
        config.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 18, bottom: 8, trailing: 18)
        manualButton.configuration = config
        manualButton.layer.cornerRadius = 18
        manualButton.layer.cornerCurve = .continuous
        manualButton.layer.borderWidth = 0.5
        manualButton.addAction(
            UIAction { [weak self] _ in
                self?.onTap()
            },
            for: .touchUpInside
        )

        let stack = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel, manualButton])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 8
        stack.setCustomSpacing(14, after: subtitleLabel)

        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 28),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -20),
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -24),
        ])

        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) { (cell: Self, _) in
            cell.manualButton.layer.borderColor = TotePalette.hairlineStrong.resolvedColor(with: cell.traitCollection).cgColor
        }
    }
}

private final class QuickAddManualEntryCell: UICollectionViewListCell {
    private let button = UIButton(type: .system)
    private var onTap: () -> Void = {}

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundConfiguration = .clear()

        var config = UIButton.Configuration.plain()
        config.baseForegroundColor = TotePalette.inkSecondary
        var attr = AttributedString(String(localized: "Enter Manually"))
        attr.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(
            for: .systemFont(ofSize: 14, weight: .medium),
            maximumPointSize: 20
        )
        config.attributedTitle = attr
        config.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 20, bottom: 12, trailing: 20)
        button.configuration = config
        button.translatesAutoresizingMaskIntoConstraints = false
        button.addAction(
            UIAction { [weak self] _ in
                self?.onTap()
            },
            for: .touchUpInside
        )

        contentView.addSubview(button)
        NSLayoutConstraint.activate([
            button.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
            button.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -16),
            button.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(onTap: @escaping () -> Void) {
        self.onTap = onTap
    }
}

private final class QuickAddPrivacyFooterView: UICollectionReusableView {
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(
            for: .systemFont(ofSize: 12, weight: .regular),
            maximumPointSize: 18
        )
        label.textColor = TotePalette.inkMuted
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0

        addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(text: String?) {
        label.text = text
        label.isHidden = text == nil
    }
}
