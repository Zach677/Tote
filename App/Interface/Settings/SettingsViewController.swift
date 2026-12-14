import Core
import Foundation
import UIKit

nonisolated enum SettingsSection: Hashable {
    case autoImport
    case homeAndExtensions
    case dataAndPrivacy
    case feedbackAndAbout
}

nonisolated enum SettingsItem: Hashable {
    case autoImport
    case homeQuickLinks
    case yixiaojiLocker
    case pickedUpRetention
    case sendFeedback
    case aboutTote
}

final class SettingsViewController: UIViewController {
    let dependencies: AppDependencies
    var onParcelsChanged: () -> Void = {}
    var onPreferencesChanged: () -> Void = {}
    private(set) var isSyncingYixiaoji = false
    private(set) var lastSyncSummary: String?

    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<SettingsSection, SettingsItem>!

    var isYixiaojiSignedIn: Bool {
        dependencies.yixiaoji.currentSession != nil
    }

    init(dependencies: AppDependencies) {
        self.dependencies = dependencies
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
        configureCollectionView()
        configureDataSource()
        applySnapshot(animatingDifferences: false)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        applySnapshot(animatingDifferences: false)
    }

    func pushAutoImportGuide() {
        let controller = AutoImportGuideViewController(dependencies: dependencies)
        controller.onImportStateChanged = { [weak self] in
            self?.applySnapshot(animatingDifferences: false)
        }
        navigationController?.pushViewController(controller, animated: true)
    }

    func pushHomeQuickLinks() {
        let controller = HomeQuickLinksViewController(dependencies: dependencies)
        controller.onChanged = { [weak self] in
            guard let self else { return }
            applySnapshot(animatingDifferences: false)
            onPreferencesChanged()
        }
        navigationController?.pushViewController(controller, animated: true)
    }

    func pushYixiaojiSettings() {
        let controller = YixiaojiSettingsViewController(dependencies: dependencies)
        controller.onParcelsChanged = { [weak self] in
            self?.onParcelsChanged()
        }
        controller.onSessionChanged = { [weak self] in
            self?.applySnapshot(animatingDifferences: false)
            self?.onPreferencesChanged()
        }
        navigationController?.pushViewController(controller, animated: true)
    }

    func pushYixiaojiLogin() {
        let existingUsername = dependencies.yixiaoji.currentSession?.username ?? ""
        let loginController = YixiaojiLoginViewController(
            dependencies: dependencies,
            initialUsername: existingUsername
        ) { [weak self] _ in
            guard let self else { return }
            lastSyncSummary = nil
            navigationController?.popViewController(animated: true)
            applySnapshot(animatingDifferences: false)
            onPreferencesChanged()
        }
        navigationController?.pushViewController(loginController, animated: true)
    }

    func signOutYixiaoji() {
        dependencies.yixiaoji.logout()
        lastSyncSummary = nil
        applySnapshot(animatingDifferences: false)
        onPreferencesChanged()
    }

    func openYixiaojiInSafari() {
        dependencies.launcher.open(AppDependencies.yixiaojiWebFallbackURL) { _ in }
    }

    func openShortcut(_ preset: PresetShortcut) {
        dependencies.launcher.open(preset.iCloudURL) { [weak self] success in
            guard let self else { return }
            if success {
                if preset == .importSMS {
                    dependencies.preferences.hasOpenedShortcutImport = true
                    applySnapshot(animatingDifferences: false)
                }
            } else {
                presentShortcutOpenFailureAlert()
            }
        }
    }

    func selectRetentionPolicy(_ newPolicy: PickedUpRetentionPolicy) {
        guard newPolicy != dependencies.preferences.pickedUpRetentionPolicy else { return }
        let prunedCount = (try? dependencies.parcelStore.countPickedUpParcelsPruned(by: newPolicy)) ?? 0
        guard prunedCount > 0 else {
            commitRetentionPolicyChange(newPolicy)
            return
        }

        let alert = UIAlertController(
            title: String(localized: "Remove \(prunedCount) Older Records?"),
            message: String(localized: "Switching to \(newPolicy.localizedTitle) will remove older picked-up records right away."),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(
            UIAlertAction(title: String(localized: "Remove"), style: .destructive) { [weak self] _ in
                self?.commitRetentionPolicyChange(newPolicy)
            }
        )
        if presentedViewController == nil, viewIfLoaded?.window != nil {
            present(alert, animated: true)
        }
    }

    func commitRetentionPolicyChange(_ newPolicy: PickedUpRetentionPolicy) {
        dependencies.preferences.pickedUpRetentionPolicy = newPolicy
        _ = try? dependencies.parcelStore.load()
        dependencies.notificationCenter.post(name: .totePreferencesDidChange, object: nil)
        onParcelsChanged()
        onPreferencesChanged()
        applySnapshot(animatingDifferences: false)
    }

    func presentFeedback() {
        let feedbackController = FeedbackViewController(dependencies: dependencies)
        let navigationController = UINavigationController(rootViewController: feedbackController)
        TotePalette.applyPaperNavigationBar(to: navigationController.navigationBar)
        navigationController.presentationController?.delegate = feedbackController
        if let sheet = navigationController.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = true
        }
        guard presentedViewController == nil, viewIfLoaded?.window != nil else { return }
        present(navigationController, animated: true)
    }

    @discardableResult
    func syncYixiaojiNow() async -> AddParcelsResult? {
        guard isYixiaojiSignedIn, !isSyncingYixiaoji else { return nil }
        isSyncingYixiaoji = true
        defer {
            isSyncingYixiaoji = false
        }

        do {
            let baselineParcels = try dependencies.parcelStore.load()
            let batch = try await dependencies.yixiaoji.fetchPendingParcels()
            let result = try dependencies.parcelStore.syncSyncedParcels(
                batch.parcels.map { $0.makeDraft() },
                markMissingSyncedLockerParcelsPickedUp: !batch.isTruncated,
                baselineParcels: baselineParcels
            )
            let totalChanged = result.added.count + result.updated.count + result.markedPickedUpCount
            if totalChanged > 0 {
                onParcelsChanged()
                lastSyncSummary = String(localized: "Updated \(totalChanged) parcels")
            } else {
                lastSyncSummary = String(localized: "Up to date")
            }
            return result
        } catch is CancellationError {
            return nil
        } catch let apiError as YixiaojiAPIError {
            switch apiError {
            case .sessionExpired, .notSignedIn:
                lastSyncSummary = String(localized: "Yixiaoji session expired")
            case let .serverError(message), let .invalidCredentials(message), let .storageError(message):
                lastSyncSummary = message.isEmpty ? String(localized: "Couldn’t Sync Yixiaoji") : message
            case .missingCabinetSelection, .unlockUnconfirmed, .invalidResponse, .networkError:
                lastSyncSummary = String(localized: "Check your connection, then try again.")
            }
            return nil
        } catch {
            lastSyncSummary = String(localized: "Couldn’t Sync Yixiaoji")
            return nil
        }
    }
}

private extension SettingsViewController {
    func configureNavigationBar() {
        title = String(localized: "Settings")
        navigationItem.largeTitleDisplayMode = .never
        TotePalette.applyPaperNavigationBar(to: navigationController?.navigationBar)
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: String(localized: "Close"),
            primaryAction: UIAction { [weak self] _ in
                self?.dismiss(animated: true)
            }
        )
    }

    func configureCollectionView() {
        let layout = UICollectionViewCompositionalLayout { [weak self] sectionIndex, layoutEnvironment in
            let section = self?.dataSource?.sectionIdentifier(for: sectionIndex)
            var config = UICollectionLayoutListConfiguration(appearance: .plain)
            config.backgroundColor = TotePalette.paper
            config.showsSeparators = false
            config.headerMode = .supplementary
            config.footerMode = section == .dataAndPrivacy ? .supplementary : .none
            return NSCollectionLayoutSection.list(using: config, layoutEnvironment: layoutEnvironment)
        }

        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = TotePalette.paper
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
        let rowRegistration = UICollectionView.CellRegistration<SettingsHairlineRowCell, SettingsItem> { [weak self] cell, indexPath, item in
            guard let self else { return }
            let section = dataSource.sectionIdentifier(for: indexPath.section)
            let count = section.map { dataSource.snapshot().itemIdentifiers(inSection: $0).count } ?? 1
            let isLast = indexPath.item >= count - 1
            configureCell(cell, for: item, isLast: isLast)
        }

        let headerRegistration = UICollectionView.SupplementaryRegistration<SettingsGroupHeaderView>(
            elementKind: UICollectionView.elementKindSectionHeader
        ) { [weak self] headerView, _, indexPath in
            guard let self, let section = dataSource.sectionIdentifier(for: indexPath.section) else { return }
            let title = switch section {
            case .autoImport:
                String(localized: "Auto-Import")
            case .homeAndExtensions:
                String(localized: "Home & Extensions")
            case .dataAndPrivacy:
                String(localized: "Data & Privacy")
            case .feedbackAndAbout:
                String(localized: "Feedback & About")
            }
            headerView.configure(title: title, isFirst: indexPath.section == 0)
        }

        let footerRegistration = UICollectionView.SupplementaryRegistration<SettingsGroupFooterView>(
            elementKind: UICollectionView.elementKindSectionFooter
        ) { footerView, _, _ in
            footerView.configure(
                text: String(localized: "Parcels stay on this iPhone. Photos used for reading are never uploaded or saved.")
            )
        }

        dataSource = UICollectionViewDiffableDataSource<SettingsSection, SettingsItem>(
            collectionView: collectionView
        ) { collectionView, indexPath, item in
            collectionView.dequeueConfiguredReusableCell(using: rowRegistration, for: indexPath, item: item)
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

    func configureCell(_ cell: SettingsHairlineRowCell, for item: SettingsItem, isLast: Bool) {
        switch item {
        case .autoImport:
            let summary = dependencies.preferences.hasOpenedShortcutImport
                ? String(localized: "Imported")
                : String(localized: "Not Set Up")
            cell.configure(
                title: String(localized: "Shortcuts & Auto-Import"),
                summary: summary,
                accessory: .chevron,
                isLast: isLast
            )

        case .homeQuickLinks:
            let selectedCount = dependencies.preferences.homeQuickLinks.count
            let summary = selectedCount == 0
                ? String(localized: "Off")
                : String(localized: "\(selectedCount) Selected")
            cell.configure(
                title: String(localized: "Home Quick Links"),
                summary: summary,
                accessory: .chevron,
                isLast: isLast
            )

        case .yixiaojiLocker:
            let summary = if let session = dependencies.yixiaoji.currentSession {
                session.defaultSiteName.isEmpty
                    ? String(localized: "Signed In")
                    : session.defaultSiteName
            } else {
                String(localized: "Not Signed In")
            }
            cell.configure(
                title: String(localized: "Yixiaoji Locker"),
                summary: summary,
                accessory: .chevron,
                isLast: isLast
            )

        case .pickedUpRetention:
            let policy = dependencies.preferences.pickedUpRetentionPolicy
            cell.configure(
                title: String(localized: "Keep Picked-Up History"),
                summary: policy.localizedTitle,
                accessory: .menu(makeRetentionMenu()),
                isLast: isLast
            )

        case .sendFeedback:
            cell.configure(
                title: String(localized: "Send Feedback"),
                summary: nil,
                accessory: .chevron,
                isLast: isLast
            )

        case .aboutTote:
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
            cell.configure(
                title: String(localized: "About Tote"),
                summary: version,
                accessory: .none,
                isLast: isLast
            )
        }
    }

    func makeRetentionMenu() -> UIMenu {
        let current = dependencies.preferences.pickedUpRetentionPolicy
        let actions = PickedUpRetentionPolicy.allCases.map { policy in
            UIAction(
                title: policy.localizedTitle,
                state: policy == current ? .on : .off
            ) { [weak self] _ in
                self?.selectRetentionPolicy(policy)
            }
        }
        return UIMenu(options: .singleSelection, children: actions)
    }

    func applySnapshot(animatingDifferences: Bool) {
        let existingItems = Set(dataSource.snapshot().itemIdentifiers)
        var snapshot = NSDiffableDataSourceSnapshot<SettingsSection, SettingsItem>()
        snapshot.appendSections([.autoImport, .homeAndExtensions, .dataAndPrivacy, .feedbackAndAbout])
        snapshot.appendItems([.autoImport], toSection: .autoImport)
        snapshot.appendItems([.homeQuickLinks, .yixiaojiLocker], toSection: .homeAndExtensions)
        snapshot.appendItems([.pickedUpRetention], toSection: .dataAndPrivacy)
        snapshot.appendItems([.sendFeedback, .aboutTote], toSection: .feedbackAndAbout)

        let reconfigureItems = snapshot.itemIdentifiers.filter { existingItems.contains($0) }
        if !reconfigureItems.isEmpty {
            snapshot.reconfigureItems(reconfigureItems)
        }
        dataSource.apply(snapshot, animatingDifferences: animatingDifferences)
    }

    func presentShortcutOpenFailureAlert() {
        let alert = UIAlertController(
            title: String(localized: "Can’t Open Shortcuts"),
            message: String(localized: "Check your connection and make sure Apple Shortcuts is installed."),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        guard presentedViewController == nil, viewIfLoaded?.window != nil else { return }
        present(alert, animated: true)
    }
}

extension SettingsViewController: UICollectionViewDelegate {
    func collectionView(_: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return false }
        return item != .aboutTote && item != .pickedUpRetention
    }

    func collectionView(_: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return false }
        return item != .aboutTote && item != .pickedUpRetention
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        switch item {
        case .autoImport:
            pushAutoImportGuide()
        case .homeQuickLinks:
            pushHomeQuickLinks()
        case .yixiaojiLocker:
            pushYixiaojiSettings()
        case .sendFeedback:
            presentFeedback()
        case .pickedUpRetention, .aboutTote:
            break
        }
    }
}

final class SettingsGroupHeaderView: UICollectionReusableView {
    private let titleLabel = UILabel()
    private let hairlineView = HairlineView()
    private var topConstraint: NSLayoutConstraint?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = TotePalette.paper

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = ParcelTypography.sectionHeaderTitleFont
        titleLabel.textColor = TotePalette.inkMuted
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.numberOfLines = 0

        addSubview(titleLabel)
        addSubview(hairlineView)

        let top = titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 26)
        topConstraint = top

        NSLayoutConstraint.activate([
            top,
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            titleLabel.bottomAnchor.constraint(equalTo: hairlineView.topAnchor, constant: -7),

            hairlineView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            hairlineView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            hairlineView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(title: String, isFirst: Bool) {
        titleLabel.text = title
        topConstraint?.constant = isFirst ? 12 : 26
    }
}

final class SettingsGroupFooterView: UICollectionReusableView {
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
            label.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(text: String) {
        label.text = text
    }
}

final class SettingsHairlineRowCell: UICollectionViewListCell {
    enum Accessory {
        case none
        case chevron
        case checkmark(Bool)
        case spinner
        case menu(UIMenu)
    }

    private let outerStack = UIStackView()
    private let titleStack = UIStackView()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let trailingStack = UIStackView()
    private let summaryLabel = UILabel()
    private let iconView = UIImageView()
    private let menuButton = UIButton(type: .system)
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let hairlineView = HairlineView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        configureLayout()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(
        title: String,
        subtitle: String? = nil,
        titleColor: UIColor = TotePalette.inkPrimary,
        summary: String? = nil,
        accessory: Accessory,
        isLast: Bool
    ) {
        titleLabel.text = title
        titleLabel.textColor = titleColor

        subtitleLabel.text = subtitle
        subtitleLabel.isHidden = subtitle == nil || subtitle?.isEmpty == true

        summaryLabel.text = summary
        summaryLabel.isHidden = true
        iconView.isHidden = true
        menuButton.isHidden = true
        spinner.stopAnimating()
        spinner.isHidden = true

        switch accessory {
        case .none:
            if let summary, !summary.isEmpty {
                summaryLabel.isHidden = false
            }
        case .chevron:
            if let summary, !summary.isEmpty {
                summaryLabel.isHidden = false
            }
            iconView.image = UIImage(
                systemName: "chevron.right",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
            )
            iconView.tintColor = TotePalette.inkMuted
            iconView.isHidden = false
        case let .checkmark(isSelected):
            iconView.image = UIImage(
                systemName: "checkmark",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
            )
            iconView.tintColor = TotePalette.inkPrimary
            iconView.isHidden = !isSelected
        case .spinner:
            spinner.isHidden = false
            spinner.startAnimating()
        case let .menu(menu):
            var config = UIButton.Configuration.plain()
            config.baseForegroundColor = TotePalette.inkSecondary
            config.title = summary
            config.image = UIImage(
                systemName: "chevron.up.chevron.down",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .medium)
            )
            config.imagePlacement = .trailing
            config.imagePadding = 5
            config.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 0)
            menuButton.configuration = config
            menuButton.menu = menu
            menuButton.isHidden = false
        }

        hairlineView.isHidden = isLast
        updateAdaptiveAxis()
    }

    private func configureLayout() {
        backgroundConfiguration = nil
        configurationUpdateHandler = { cell, state in
            var bg = UIBackgroundConfiguration.clear()
            bg.backgroundColor = state.isHighlighted ? TotePalette.surfaceMuted : TotePalette.paper
            cell.backgroundConfiguration = bg
        }

        titleLabel.font = .preferredFont(forTextStyle: .body)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.numberOfLines = 0

        subtitleLabel.font = ParcelTypography.rowMetaFont
        subtitleLabel.textColor = TotePalette.inkSecondary
        subtitleLabel.adjustsFontForContentSizeCategory = true
        subtitleLabel.numberOfLines = 0

        titleStack.axis = .vertical
        titleStack.spacing = 2
        titleStack.addArrangedSubview(titleLabel)
        titleStack.addArrangedSubview(subtitleLabel)

        summaryLabel.font = .preferredFont(forTextStyle: .subheadline)
        summaryLabel.textColor = TotePalette.inkSecondary
        summaryLabel.adjustsFontForContentSizeCategory = true
        summaryLabel.numberOfLines = 1
        summaryLabel.setContentHuggingPriority(.required, for: .horizontal)
        summaryLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)

        iconView.contentMode = .scaleAspectFit
        iconView.setContentHuggingPriority(.required, for: .horizontal)
        iconView.setContentCompressionResistancePriority(.required, for: .horizontal)

        menuButton.showsMenuAsPrimaryAction = true
        menuButton.setContentHuggingPriority(.required, for: .horizontal)
        menuButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        spinner.color = TotePalette.inkSecondary
        spinner.hidesWhenStopped = true

        trailingStack.axis = .horizontal
        trailingStack.alignment = .center
        trailingStack.spacing = 6
        trailingStack.setContentHuggingPriority(.required, for: .horizontal)
        trailingStack.setContentCompressionResistancePriority(.required, for: .horizontal)
        trailingStack.addArrangedSubview(summaryLabel)
        trailingStack.addArrangedSubview(iconView)
        trailingStack.addArrangedSubview(menuButton)
        trailingStack.addArrangedSubview(spinner)

        outerStack.translatesAutoresizingMaskIntoConstraints = false
        outerStack.axis = .horizontal
        outerStack.alignment = .center
        outerStack.spacing = 12
        outerStack.addArrangedSubview(titleStack)
        outerStack.addArrangedSubview(trailingStack)

        contentView.addSubview(outerStack)
        contentView.addSubview(hairlineView)

        let minHeight = contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: 48)
        minHeight.priority = UILayoutPriority(999)

        NSLayoutConstraint.activate([
            minHeight,
            outerStack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
            outerStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12),
            outerStack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            outerStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),

            hairlineView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            hairlineView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            hairlineView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
        ])

        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (cell: Self, _) in
            cell.updateAdaptiveAxis()
        }
    }

    private func updateAdaptiveAxis() {
        let isAX = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        outerStack.axis = isAX ? .vertical : .horizontal
        outerStack.alignment = isAX ? .leading : .center
    }
}
