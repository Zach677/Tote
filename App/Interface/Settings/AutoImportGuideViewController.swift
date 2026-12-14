import Core
import UIKit

final class AutoImportGuideViewController: UIViewController {
    enum KeywordTier: Int {
        case focused = 0
        case broad = 1

        var keywords: [String] {
            switch self {
            case .focused:
                ["取件", "快递柜", "自提"]
            case .broad:
                ["取件", "快递柜", "自提", "包裹", "快递"]
            }
        }
    }

    struct SampleRunOutcome: Equatable {
        let sample1MatchedCode: String?
        let sample1MatchedStation: String?
        let sample2Ignored: Bool
    }

    private static let samplePickupSMS = "【菜鸟驿站】您的包裹已到星河路菜鸟驿站，凭取件码 3-2-1048 领取。"
    private static let sampleBankSMS = "【示例银行】您尾号 0000 账户支取 100.00 元，余额 1,000.00 元。"

    let dependencies: AppDependencies
    var onImportStateChanged: () -> Void = {}

    private(set) var selectedTier: KeywordTier = .focused
    private(set) var isAppNotificationExpanded = false
    private(set) var lastSampleRun: SampleRunOutcome?

    private let scrollView = UIScrollView()
    private let contentStack = UIStackView()

    private let tierSegment = UISegmentedControl(items: [
        String(localized: "Focused"),
        String(localized: "Broad"),
    ])
    private let keywordsLabel = UILabel()
    private let importButton = UIButton(type: .system)
    private let stepsLabel = UILabel()

    private let appNotificationChevron = UIImageView()
    private let appNotificationBodyLabel = UILabel()

    private let tryButton = UIButton(type: .system)
    private let tryResultsStack = UIStackView()
    private let sample1StatusDot = UIView()
    private let sample1StatusLabel = UILabel()
    private let sample2StatusLabel = UILabel()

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
        title = String(localized: "Auto-Import")
        navigationItem.largeTitleDisplayMode = .never
        view.backgroundColor = TotePalette.paper
        configureLayout()
        renderTier()
        renderSampleResults()
    }

    func selectTier(_ tier: KeywordTier) {
        selectedTier = tier
        tierSegment.selectedSegmentIndex = tier.rawValue
        renderTier()
    }

    func openImportSMSShortcut() {
        dependencies.launcher.open(PresetShortcut.importSMS.iCloudURL) { [weak self] success in
            guard let self else { return }
            if success {
                dependencies.preferences.hasOpenedShortcutImport = true
                onImportStateChanged()
            } else {
                presentShortcutOpenFailureAlert()
            }
        }
    }

    func openSecondaryShortcut(_ shortcut: PresetShortcut) {
        dependencies.launcher.open(shortcut.iCloudURL) { [weak self] success in
            guard let self, !success else { return }
            presentShortcutOpenFailureAlert()
        }
    }

    /// Runs the local parser strictly in memory on two synthetic sanitized SMS samples.
    /// Never writes to `ParcelStore`.
    @discardableResult
    func runSampleSMSInMemory() -> SampleRunOutcome {
        let pickupDrafts = dependencies.parser.parse(Self.samplePickupSMS)
        let bankDrafts = dependencies.parser.parse(Self.sampleBankSMS)
        let first = pickupDrafts.first
        let outcome = SampleRunOutcome(
            sample1MatchedCode: first?.pickupCode,
            sample1MatchedStation: first?.stationLabel,
            sample2Ignored: bankDrafts.isEmpty
        )
        lastSampleRun = outcome
        renderSampleResults()
        return outcome
    }

    func toggleAppNotificationDisclosure() {
        isAppNotificationExpanded.toggle()
        let updates = {
            self.appNotificationBodyLabel.isHidden = !self.isAppNotificationExpanded
            self.appNotificationChevron.transform = self.isAppNotificationExpanded
                ? CGAffineTransform(rotationAngle: .pi)
                : .identity
        }
        if UIAccessibility.isReduceMotionEnabled {
            updates()
        } else {
            UIView.animate(withDuration: 0.20, animations: updates)
        }
    }
}

private extension AutoImportGuideViewController {
    func configureLayout() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.alwaysBounceVertical = true
        scrollView.backgroundColor = TotePalette.paper
        view.addSubview(scrollView)

        contentStack.translatesAutoresizingMaskIntoConstraints = false
        contentStack.axis = .vertical
        contentStack.spacing = 0
        scrollView.addSubview(contentStack)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            contentStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 12),
            contentStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -32),
            contentStack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: 20),
            contentStack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -20),
        ])

        buildSMSSection()
        buildOtherShortcutsSection()
        buildTryRecognitionSection()

        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) { (controller: Self, _) in
            controller.tryButton.layer.borderColor = TotePalette.hairlineStrong.resolvedColor(with: controller.traitCollection).cgColor
        }
    }

    func buildSMSSection() {
        let headerRow = UIStackView()
        headerRow.axis = .horizontal
        headerRow.alignment = .center
        headerRow.spacing = 12

        let headerTitle = UILabel()
        headerTitle.text = String(localized: "SMS Auto-Import")
        headerTitle.font = ParcelTypography.sectionHeaderTitleFont
        headerTitle.textColor = TotePalette.inkMuted
        headerTitle.adjustsFontForContentSizeCategory = true

        tierSegment.selectedSegmentIndex = selectedTier.rawValue
        tierSegment.backgroundColor = TotePalette.surfaceSubtle
        tierSegment.selectedSegmentTintColor = TotePalette.paper
        tierSegment.setTitleTextAttributes([.foregroundColor: TotePalette.inkSecondary], for: .normal)
        tierSegment.setTitleTextAttributes([.foregroundColor: TotePalette.inkPrimary], for: .selected)
        tierSegment.addAction(
            UIAction { [weak self] _ in
                guard let self, let tier = KeywordTier(rawValue: tierSegment.selectedSegmentIndex) else { return }
                selectTier(tier)
            },
            for: .valueChanged
        )
        tierSegment.setContentHuggingPriority(.required, for: .horizontal)

        headerRow.addArrangedSubview(headerTitle)
        headerRow.addArrangedSubview(tierSegment)

        contentStack.addArrangedSubview(headerRow)
        contentStack.setCustomSpacing(8, after: headerRow)
        contentStack.addArrangedSubview(HairlineView())
        contentStack.setCustomSpacing(12, after: contentStack.arrangedSubviews.last!)

        keywordsLabel.numberOfLines = 0
        keywordsLabel.adjustsFontForContentSizeCategory = true
        contentStack.addArrangedSubview(keywordsLabel)
        contentStack.setCustomSpacing(14, after: keywordsLabel)

        var importConfig = UIButton.Configuration.filled()
        importConfig.cornerStyle = .capsule
        importConfig.baseBackgroundColor = TotePalette.primaryFill
        importConfig.baseForegroundColor = TotePalette.primaryForeground
        var importTitle = AttributedString(String(localized: "Import SMS Shortcut"))
        importTitle.font = UIFontMetrics(forTextStyle: .body).scaledFont(
            for: .systemFont(ofSize: 15.5, weight: .semibold),
            maximumPointSize: 22
        )
        importConfig.attributedTitle = importTitle
        importConfig.contentInsets = NSDirectionalEdgeInsets(top: 13, leading: 20, bottom: 13, trailing: 20)
        importButton.configuration = importConfig
        importButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 48).isActive = true
        importButton.addAction(
            UIAction { [weak self] _ in
                self?.openImportSMSShortcut()
            },
            for: .touchUpInside
        )
        contentStack.addArrangedSubview(importButton)
        contentStack.setCustomSpacing(14, after: importButton)

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        let stepsText = [
            String(localized: "1. Import the “Import from SMS” shortcut"),
            String(localized: "2. In Shortcuts → Automation, add a Message automation set to Run Immediately and turn off Notify When Run"),
            String(localized: "3. Fill “Message Contains” from the keywords above, run this shortcut, and pass Shortcut Input"),
        ].joined(separator: "\n")
        stepsLabel.attributedText = NSAttributedString(
            string: stepsText,
            attributes: [
                .font: ParcelTypography.rowMetaFont,
                .foregroundColor: TotePalette.inkSecondary,
                .paragraphStyle: paragraph,
            ]
        )
        stepsLabel.numberOfLines = 0
        stepsLabel.adjustsFontForContentSizeCategory = true
        contentStack.addArrangedSubview(stepsLabel)
        contentStack.setCustomSpacing(14, after: stepsLabel)

        // Collapsible App Notification Trigger row
        let disclosureControl = UIControl()
        disclosureControl.addAction(
            UIAction { [weak self] _ in
                self?.toggleAppNotificationDisclosure()
            },
            for: .touchUpInside
        )

        let disclosureTitle = UILabel()
        disclosureTitle.text = String(localized: "App Notification Trigger (iOS 27)")
        disclosureTitle.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(
            for: .systemFont(ofSize: 14, weight: .medium),
            maximumPointSize: 20
        )
        disclosureTitle.textColor = TotePalette.inkPrimary
        disclosureTitle.numberOfLines = 0
        disclosureTitle.adjustsFontForContentSizeCategory = true
        disclosureTitle.isUserInteractionEnabled = false

        appNotificationChevron.image = UIImage(
            systemName: "chevron.down",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        )
        appNotificationChevron.tintColor = TotePalette.inkMuted
        appNotificationChevron.setContentHuggingPriority(.required, for: .horizontal)
        appNotificationChevron.isUserInteractionEnabled = false

        let disclosureStack = UIStackView(arrangedSubviews: [disclosureTitle, appNotificationChevron])
        disclosureStack.translatesAutoresizingMaskIntoConstraints = false
        disclosureStack.axis = .horizontal
        disclosureStack.alignment = .center
        disclosureStack.spacing = 8
        disclosureStack.isUserInteractionEnabled = false

        let topLine = HairlineView()
        let bottomLine = HairlineView()
        disclosureControl.addSubview(topLine)
        disclosureControl.addSubview(disclosureStack)
        disclosureControl.addSubview(bottomLine)

        NSLayoutConstraint.activate([
            topLine.topAnchor.constraint(equalTo: disclosureControl.topAnchor),
            topLine.leadingAnchor.constraint(equalTo: disclosureControl.leadingAnchor),
            topLine.trailingAnchor.constraint(equalTo: disclosureControl.trailingAnchor),

            disclosureStack.topAnchor.constraint(equalTo: topLine.bottomAnchor, constant: 12),
            disclosureStack.leadingAnchor.constraint(equalTo: disclosureControl.leadingAnchor),
            disclosureStack.trailingAnchor.constraint(equalTo: disclosureControl.trailingAnchor),
            disclosureStack.bottomAnchor.constraint(equalTo: bottomLine.topAnchor, constant: -12),

            bottomLine.leadingAnchor.constraint(equalTo: disclosureControl.leadingAnchor),
            bottomLine.trailingAnchor.constraint(equalTo: disclosureControl.trailingAnchor),
            bottomLine.bottomAnchor.constraint(equalTo: disclosureControl.bottomAnchor),
        ])

        appNotificationBodyLabel.text = String(
            localized: "Captures arrival alerts from Taobao, Pinduoduo, Cainiao, and JD the same way."
        )
        appNotificationBodyLabel.font = ParcelTypography.rowMetaFont
        appNotificationBodyLabel.textColor = TotePalette.inkSecondary
        appNotificationBodyLabel.numberOfLines = 0
        appNotificationBodyLabel.adjustsFontForContentSizeCategory = true
        appNotificationBodyLabel.isHidden = true

        contentStack.addArrangedSubview(disclosureControl)
        contentStack.setCustomSpacing(8, after: disclosureControl)
        contentStack.addArrangedSubview(appNotificationBodyLabel)
        contentStack.setCustomSpacing(28, after: appNotificationBodyLabel)
    }

    func buildOtherShortcutsSection() {
        let headerTitle = UILabel()
        headerTitle.text = String(localized: "Other Shortcuts")
        headerTitle.font = ParcelTypography.sectionHeaderTitleFont
        headerTitle.textColor = TotePalette.inkMuted
        headerTitle.adjustsFontForContentSizeCategory = true
        contentStack.addArrangedSubview(headerTitle)
        contentStack.setCustomSpacing(7, after: headerTitle)
        contentStack.addArrangedSubview(HairlineView())

        let shortcuts = PresetShortcut.secondaryShortcuts
        for (index, shortcut) in shortcuts.enumerated() {
            let isLast = index == shortcuts.count - 1
            let row = makeShortcutRow(shortcut, isLast: isLast)
            contentStack.addArrangedSubview(row)
        }
        contentStack.setCustomSpacing(28, after: contentStack.arrangedSubviews.last!)
    }

    func makeShortcutRow(_ shortcut: PresetShortcut, isLast: Bool) -> UIView {
        let control = UIControl()
        control.addAction(
            UIAction { [weak self] _ in
                self?.openSecondaryShortcut(shortcut)
            },
            for: .touchUpInside
        )

        let titleLabel = UILabel()
        titleLabel.text = shortcut.title
        titleLabel.font = .preferredFont(forTextStyle: .body)
        titleLabel.textColor = TotePalette.inkPrimary
        titleLabel.numberOfLines = 0
        titleLabel.adjustsFontForContentSizeCategory = true

        let subtitleLabel = UILabel()
        subtitleLabel.text = shortcut.subtitle
        subtitleLabel.font = ParcelTypography.rowMetaFont
        subtitleLabel.textColor = TotePalette.inkSecondary
        subtitleLabel.numberOfLines = 0
        subtitleLabel.adjustsFontForContentSizeCategory = true

        let textStack = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
        textStack.axis = .vertical
        textStack.spacing = 2
        textStack.isUserInteractionEnabled = false

        let chevron = UIImageView(
            image: UIImage(
                systemName: "chevron.right",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
            )
        )
        chevron.tintColor = TotePalette.inkMuted
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        chevron.isUserInteractionEnabled = false

        let rowStack = UIStackView(arrangedSubviews: [textStack, chevron])
        rowStack.translatesAutoresizingMaskIntoConstraints = false
        rowStack.axis = .horizontal
        rowStack.alignment = .center
        rowStack.spacing = 12
        rowStack.isUserInteractionEnabled = false

        let hairline = HairlineView()
        hairline.isHidden = isLast

        control.addSubview(rowStack)
        control.addSubview(hairline)

        NSLayoutConstraint.activate([
            rowStack.topAnchor.constraint(equalTo: control.topAnchor, constant: 12),
            rowStack.leadingAnchor.constraint(equalTo: control.leadingAnchor),
            rowStack.trailingAnchor.constraint(equalTo: control.trailingAnchor),
            rowStack.bottomAnchor.constraint(equalTo: hairline.topAnchor, constant: -12),

            hairline.leadingAnchor.constraint(equalTo: control.leadingAnchor),
            hairline.trailingAnchor.constraint(equalTo: control.trailingAnchor),
            hairline.bottomAnchor.constraint(equalTo: control.bottomAnchor),
        ])

        return control
    }

    func buildTryRecognitionSection() {
        let headerRow = UIStackView()
        headerRow.axis = .horizontal
        headerRow.alignment = .center
        headerRow.spacing = 12

        let headerTitle = UILabel()
        headerTitle.text = String(localized: "Try Recognition")
        headerTitle.font = ParcelTypography.sectionHeaderTitleFont
        headerTitle.textColor = TotePalette.inkMuted
        headerTitle.adjustsFontForContentSizeCategory = true

        tryButton.backgroundColor = .clear
        tryButton.layer.cornerRadius = 14
        tryButton.layer.cornerCurve = .continuous
        tryButton.layer.borderWidth = 0.5
        tryButton.layer.borderColor = TotePalette.hairlineStrong.resolvedColor(with: traitCollection).cgColor
        tryButton.setContentHuggingPriority(.required, for: .horizontal)
        tryButton.addAction(
            UIAction { [weak self] _ in
                self?.runSampleSMSInMemory()
            },
            for: .touchUpInside
        )

        headerRow.addArrangedSubview(headerTitle)
        headerRow.addArrangedSubview(tryButton)

        contentStack.addArrangedSubview(headerRow)
        contentStack.setCustomSpacing(8, after: headerRow)
        contentStack.addArrangedSubview(HairlineView())

        tryResultsStack.axis = .vertical
        tryResultsStack.spacing = 0
        tryResultsStack.isHidden = true

        sample1StatusDot.translatesAutoresizingMaskIntoConstraints = false
        sample1StatusDot.backgroundColor = TotePalette.semanticSuccess
        sample1StatusDot.layer.cornerRadius = 3
        NSLayoutConstraint.activate([
            sample1StatusDot.widthAnchor.constraint(equalToConstant: 6),
            sample1StatusDot.heightAnchor.constraint(equalToConstant: 6),
        ])

        sample1StatusLabel.font = ParcelTypography.rowMetaMediumFont
        sample1StatusLabel.textColor = TotePalette.inkPrimary
        sample1StatusLabel.numberOfLines = 0
        sample1StatusLabel.adjustsFontForContentSizeCategory = true

        let sample1StatusRow = UIStackView(arrangedSubviews: [sample1StatusDot, sample1StatusLabel])
        sample1StatusRow.axis = .horizontal
        sample1StatusRow.alignment = .center
        sample1StatusRow.spacing = 7

        let sample1Block = makeSampleResultBlock(
            smsText: Self.samplePickupSMS,
            statusView: sample1StatusRow,
            showBottomHairline: true
        )

        sample2StatusLabel.font = ParcelTypography.rowMetaFont
        sample2StatusLabel.textColor = TotePalette.inkMuted
        sample2StatusLabel.numberOfLines = 0
        sample2StatusLabel.adjustsFontForContentSizeCategory = true

        let sample2Block = makeSampleResultBlock(
            smsText: Self.sampleBankSMS,
            statusView: sample2StatusLabel,
            showBottomHairline: false
        )

        tryResultsStack.addArrangedSubview(sample1Block)
        tryResultsStack.addArrangedSubview(sample2Block)
        contentStack.addArrangedSubview(tryResultsStack)
    }

    func makeSampleResultBlock(smsText: String, statusView: UIView, showBottomHairline: Bool) -> UIView {
        let container = UIView()

        let smsLabel = UILabel()
        smsLabel.text = smsText
        smsLabel.font = ParcelTypography.rowMetaFont
        smsLabel.textColor = TotePalette.inkSecondary
        smsLabel.numberOfLines = 0
        smsLabel.adjustsFontForContentSizeCategory = true

        let stack = UIStackView(arrangedSubviews: [smsLabel, statusView])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.spacing = 6

        let hairline = HairlineView()
        hairline.isHidden = !showBottomHairline

        container.addSubview(stack)
        container.addSubview(hairline)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: hairline.topAnchor, constant: -12),

            hairline.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            hairline.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            hairline.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        return container
    }

    func renderTier() {
        let font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(
            for: .systemFont(ofSize: 13.5, weight: .medium),
            maximumPointSize: 20
        )
        let attributed = NSMutableAttributedString()
        for (index, word) in selectedTier.keywords.enumerated() {
            if index > 0 {
                attributed.append(
                    NSAttributedString(
                        string: " · ",
                        attributes: [.font: font, .foregroundColor: TotePalette.inkMuted]
                    )
                )
            }
            attributed.append(
                NSAttributedString(
                    string: word,
                    attributes: [.font: font, .foregroundColor: TotePalette.inkPrimary]
                )
            )
        }
        keywordsLabel.attributedText = attributed
    }

    func renderSampleResults() {
        let buttonTitle = lastSampleRun == nil
            ? String(localized: "Run Sample SMS")
            : String(localized: "Run Again")
        var config = UIButton.Configuration.plain()
        config.baseForegroundColor = TotePalette.inkPrimary
        var attr = AttributedString(buttonTitle)
        attr.font = ParcelTypography.pillFont
        config.attributedTitle = attr
        config.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 11, bottom: 5, trailing: 11)
        tryButton.configuration = config

        guard let outcome = lastSampleRun else {
            tryResultsStack.isHidden = true
            return
        }

        tryResultsStack.isHidden = false
        let code = outcome.sample1MatchedCode ?? ""
        let station = outcome.sample1MatchedStation ?? ""
        sample1StatusLabel.text = String(localized: "Matched · \(code) · \(station)")
        sample2StatusLabel.text = outcome.sample2Ignored
            ? String(localized: "Ignored · No pickup keyword")
            : String(localized: "Matched")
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
