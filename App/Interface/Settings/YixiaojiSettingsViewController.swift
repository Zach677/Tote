import Core
import UIKit

nonisolated enum YixiaojiSettingsSection: Hashable {
    case main
}

nonisolated enum YixiaojiSettingsItem: Hashable {
    case accountInfo
    case signIn
    case syncNow
    case openOnWeb
    case signOut
}

final class YixiaojiSettingsViewController: UIViewController {
    let dependencies: AppDependencies
    var onParcelsChanged: () -> Void = {}
    var onSessionChanged: () -> Void = {}

    private(set) var isSyncing = false
    private(set) var syncMessage: String?

    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<YixiaojiSettingsSection, YixiaojiSettingsItem>!
    private var syncTask: Task<Void, Never>?

    private var isSignedIn: Bool {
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

    deinit {
        syncTask?.cancel()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "Yixiaoji Locker")
        navigationItem.largeTitleDisplayMode = .never
        view.backgroundColor = TotePalette.paper

        let layout = UICollectionViewCompositionalLayout { _, layoutEnvironment in
            var config = UICollectionLayoutListConfiguration(appearance: .plain)
            config.backgroundColor = TotePalette.paper
            config.showsSeparators = false
            config.footerMode = .supplementary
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

        let rowRegistration = UICollectionView.CellRegistration<SettingsHairlineRowCell, YixiaojiSettingsItem> { [weak self] cell, indexPath, item in
            guard let self else { return }
            let count = dataSource.snapshot().itemIdentifiers(inSection: .main).count
            let isLast = indexPath.item >= count - 1
            configureCell(cell, for: item, isLast: isLast)
        }

        let footerRegistration = UICollectionView.SupplementaryRegistration<SettingsGroupFooterView>(
            elementKind: UICollectionView.elementKindSectionFooter
        ) { [weak self] footerView, _, _ in
            guard let self else { return }
            footerView.configure(text: currentFooterText())
        }

        dataSource = UICollectionViewDiffableDataSource<YixiaojiSettingsSection, YixiaojiSettingsItem>(
            collectionView: collectionView
        ) { collectionView, indexPath, item in
            collectionView.dequeueConfiguredReusableCell(using: rowRegistration, for: indexPath, item: item)
        }
        dataSource.supplementaryViewProvider = { collectionView, elementKind, indexPath in
            guard elementKind == UICollectionView.elementKindSectionFooter else { return nil }
            return collectionView.dequeueConfiguredReusableSupplementary(using: footerRegistration, for: indexPath)
        }

        applySnapshot(animatingDifferences: false)
    }

    @discardableResult
    func syncNow() async -> AddParcelsResult? {
        guard isSignedIn, !isSyncing else { return nil }
        isSyncing = true
        applySnapshot(animatingDifferences: false)

        defer {
            isSyncing = false
            applySnapshot(animatingDifferences: false)
        }

        do {
            let baseline = try dependencies.parcelStore.load()
            let batch = try await dependencies.yixiaoji.fetchPendingParcels()
            let result = try dependencies.parcelStore.syncSyncedParcels(
                batch.parcels.map { $0.makeDraft() },
                markMissingSyncedLockerParcelsPickedUp: !batch.isTruncated,
                baselineParcels: baseline
            )
            let changed = result.added.count + result.updated.count + result.markedPickedUpCount
            if changed > 0 {
                syncMessage = String(localized: "Updated \(changed) parcels")
                onParcelsChanged()
            } else {
                syncMessage = String(localized: "Up to date")
            }
            return result
        } catch is CancellationError {
            return nil
        } catch let apiError as YixiaojiAPIError {
            switch apiError {
            case .sessionExpired, .notSignedIn:
                syncMessage = String(localized: "Yixiaoji session expired")
            case let .serverError(message), let .invalidCredentials(message), let .storageError(message):
                syncMessage = message.isEmpty ? String(localized: "Couldn’t Sync Yixiaoji") : message
            case .missingCabinetSelection, .unlockUnconfirmed, .invalidResponse, .networkError:
                syncMessage = String(localized: "Check your connection, then try again.")
            }
            return nil
        } catch {
            syncMessage = String(localized: "Couldn’t Sync Yixiaoji")
            return nil
        }
    }

    func presentSignOutConfirmation() {
        let alert = UIAlertController(
            title: String(localized: "Sign Out of Yixiaoji?"),
            message: String(localized: "Locker parcels will stop syncing automatically. Local parcels stay on this iPhone."),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(
            UIAlertAction(title: String(localized: "Sign Out"), style: .destructive) { [weak self] _ in
                guard let self else { return }
                dependencies.yixiaoji.logout()
                syncMessage = nil
                applySnapshot(animatingDifferences: true)
                onSessionChanged()
            }
        )
        present(alert, animated: true)
    }

    private func pushLogin() {
        let existingUsername = dependencies.yixiaoji.currentSession?.username ?? ""
        let loginController = YixiaojiLoginViewController(
            dependencies: dependencies,
            initialUsername: existingUsername
        ) { [weak self] _ in
            guard let self else { return }
            syncMessage = nil
            navigationController?.popViewController(animated: true)
            applySnapshot(animatingDifferences: true)
            onSessionChanged()
        }
        navigationController?.pushViewController(loginController, animated: true)
    }

    private func configureCell(_ cell: SettingsHairlineRowCell, for item: YixiaojiSettingsItem, isLast: Bool) {
        switch item {
        case .accountInfo:
            let session = dependencies.yixiaoji.currentSession
            let name = session?.displayAccountName ?? String(localized: "Yixiaoji Account")
            let site = session?.defaultSiteName.isEmpty == false ? session?.defaultSiteName : String(localized: "Signed In")
            cell.configure(title: name, subtitle: site, accessory: .none, isLast: isLast)
        case .signIn:
            cell.configure(title: String(localized: "Sign In to Yixiaoji"), accessory: .chevron, isLast: isLast)
        case .syncNow:
            cell.configure(
                title: isSyncing ? String(localized: "Syncing…") : String(localized: "Sync Now"),
                titleColor: isSyncing ? TotePalette.inkSecondary : TotePalette.inkPrimary,
                accessory: isSyncing ? .spinner : .none,
                isLast: isLast
            )
        case .openOnWeb:
            cell.configure(title: String(localized: "Open Yixiaoji on Web"), accessory: .chevron, isLast: isLast)
        case .signOut:
            cell.configure(
                title: String(localized: "Sign Out"),
                titleColor: TotePalette.semanticDanger,
                accessory: .none,
                isLast: isLast
            )
        }
    }

    private func currentFooterText() -> String {
        if let syncMessage, !syncMessage.isEmpty {
            return syncMessage
        }
        if isSignedIn {
            return String(localized: "Pull down on the Pending list to sync Yixiaoji locker parcels.")
        }
        return String(localized: "Sign in to open lockers directly")
    }

    private func applySnapshot(animatingDifferences: Bool) {
        let existing = Set(dataSource.snapshot().itemIdentifiers)
        var snapshot = NSDiffableDataSourceSnapshot<YixiaojiSettingsSection, YixiaojiSettingsItem>()
        snapshot.appendSections([.main])
        let items: [YixiaojiSettingsItem] = isSignedIn
            ? [.accountInfo, .syncNow, .openOnWeb, .signOut]
            : [.signIn, .openOnWeb]
        snapshot.appendItems(items, toSection: .main)
        let toReconfigure = items.filter { existing.contains($0) }
        if !toReconfigure.isEmpty {
            snapshot.reconfigureItems(toReconfigure)
        }
        dataSource.apply(snapshot, animatingDifferences: animatingDifferences)

        if let footer = collectionView.supplementaryView(
            forElementKind: UICollectionView.elementKindSectionFooter,
            at: IndexPath(item: 0, section: 0)
        ) as? SettingsGroupFooterView {
            footer.configure(text: currentFooterText())
        }
    }
}

extension YixiaojiSettingsViewController: UICollectionViewDelegate {
    func collectionView(_: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return false }
        return item != .accountInfo && !(item == .syncNow && isSyncing)
    }

    func collectionView(_: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return false }
        return item != .accountInfo && !(item == .syncNow && isSyncing)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        switch item {
        case .signIn:
            pushLogin()
        case .syncNow:
            syncTask?.cancel()
            syncTask = Task { [weak self] in
                _ = await self?.syncNow()
            }
        case .openOnWeb:
            dependencies.launcher.open(AppDependencies.yixiaojiWebFallbackURL) { _ in }
        case .signOut:
            presentSignOutConfirmation()
        case .accountInfo:
            break
        }
    }
}
