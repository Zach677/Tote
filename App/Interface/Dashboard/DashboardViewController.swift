import Core
import UIKit

final class DashboardViewController: UIViewController {
    enum Segment: Int {
        case pending = 0
        case pickedUp = 1
    }

    let dependencies: AppDependencies
    var onOpenLocker: ((Parcel) -> Void)?
    var onOpenDetailSheet: ((Parcel) -> Void)?

    var selectedSegment: Segment = .pending
    private(set) var parcels: [Parcel] = []
    private(set) var groups = DashboardGroups()
    var parcelsByID: [Parcel.ID: Parcel] = [:]
    var lastPresentedLockerParcel: Parcel?
    var lastPresentedDetailParcel: Parcel?
    private(set) var pendingLoadErrorTitle: String?
    var syncTask: Task<Void, Never>?

    let headerTitleLabel = UILabel()
    let headerCountLabel = UILabel()
    let titleCountView = UIStackView()
    let segmentedControl = UISegmentedControl(items: [
        String(localized: "Pending"),
        String(localized: "Picked Up"),
    ])
    var settingsBarButtonItem: UIBarButtonItem!
    var segmentBarButtonItem: UIBarButtonItem!
    let inlineSegmentContainer = UIView()
    var inlineSegmentHeightConstraint: NSLayoutConstraint!
    var isUsingInlineSegment = false

    let floatingDock = PassThroughView()
    let pastePhotoPillButton = UIButton(type: .system)
    let pastePhotoGlassView = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    let addFloatingButton = UIButton(type: .system)
    var toastBottomToDockConstraint: NSLayoutConstraint!
    var toastBottomToSafeAreaConstraint: NSLayoutConstraint!

    let copyToastView = CopyToastView()
    let refreshControl = UIRefreshControl()
    private(set) var collectionView: UICollectionView!
    var dataSource: UICollectionViewDiffableDataSource<DashboardSection, DashboardItem>!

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
        view.backgroundColor = TotePalette.paper
        configureNavigationBar()
        configureCollectionView()
        configureFloatingDock()
        configureHierarchy()
        configureDataSource()
        observeExternalParcelUpdates()
        updateHeaderTitleAndCount()
        updateDockAndInsetState()
        updateAdaptiveNavigationLayout()
        reloadParcels(animatingDifferences: false)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateAdaptiveNavigationLayout()
        updateDockPillTitleForWidth()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard viewIfLoaded?.window != nil, let title = pendingLoadErrorTitle else { return }
        pendingLoadErrorTitle = nil
        presentStoreErrorAlert(title: title)
    }

    func reloadParcels(animatingDifferences: Bool, scrollToParcelID: Parcel.ID? = nil) {
        do {
            let loaded = try dependencies.parcelStore.load()
            pendingLoadErrorTitle = nil
            applyLoadedParcels(
                loaded,
                animatingDifferences: animatingDifferences,
                scrollToParcelID: scrollToParcelID
            )
        } catch {
            let title = String(localized: "Couldn’t Load Parcels")
            if viewIfLoaded?.window != nil {
                pendingLoadErrorTitle = nil
                presentStoreErrorAlert(title: title)
            } else {
                pendingLoadErrorTitle = title
            }
        }
    }

    func applyLoadedParcels(
        _ loaded: [Parcel],
        animatingDifferences: Bool,
        scrollToParcelID: Parcel.ID? = nil
    ) {
        parcels = loaded
        groups = DashboardGroups(parcels: loaded)
        parcelsByID = Dictionary(loaded.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        updateHeaderTitleAndCount()
        applySnapshot(
            animatingDifferences: animatingDifferences,
            scrollToParcelID: scrollToParcelID
        )
    }

    func setCollectionView(_ collectionView: UICollectionView) {
        self.collectionView = collectionView
    }
}

final class PassThroughView: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }
}
