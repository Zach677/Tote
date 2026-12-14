@testable import App
import Core
import Foundation
import Testing
import UIKit

struct QuickAddViewControllerTests {
    @Test
    func emptyStateShowsManualEntryAndDisablesAdd() {
        let env = TestEnvironment()
        defer { env.cleanup() }

        let controller = QuickAddViewController(
            dependencies: env.dependencies,
            existingParcels: []
        ) { _ in }
        controller.loadViewIfNeeded()

        #expect(controller.currentSections() == [.input, .manualEntry])
        #expect(!controller.hasUnsavedDrafts)
        #expect(!controller.isModalInPresentation)
    }

    @Test
    func liveParsingExcludesDuplicatesAndPersistsOnlyNewParcels() throws {
        let env = TestEnvironment()
        defer { env.cleanup() }

        let existing = try env.store.add(
            [
                ParsedParcelDraft(pickupCode: "12-3-0000", channel: .station, stationLabel: "North Pickup Point"),
            ],
            source: .pasted
        ).added

        var completionResult: AddParcelsResult?
        let controller = QuickAddViewController(
            dependencies: env.dependencies,
            existingParcels: existing
        ) { result in
            completionResult = result
        }
        controller.loadViewIfNeeded()

        let input = """
        【多多驿站】您的快递已到North Pickup Point，凭取件码12-3-0000领取。
        【菜鸟驿站】您的包裹已到达North Pickup Point，取件码5-1-2207。
        """
        controller.updateInputText(input)

        #expect(controller.currentSections() == [.input, .results, .manualEntry])
        #expect(controller.classifiedDrafts.count == 2)
        #expect(controller.duplicateCount == 1)
        #expect(controller.addableDrafts.count == 1)
        #expect(controller.addableDrafts.first?.pickupCode == "5-1-2207")
        #expect(controller.hasUnsavedDrafts)
        #expect(controller.isModalInPresentation)

        let committed = try #require(controller.commitParsedDrafts())
        #expect(committed.added.count == 1)
        #expect(committed.added.first?.pickupCode == "5-1-2207")
        #expect(committed.added.first?.source == .pasted)
        #expect(completionResult == committed)

        let persisted = try env.store.load()
        #expect(persisted.count == 2)
    }

    @Test
    func unparsedInputShowsUnparsedStateAndManualEntryPersistsManualSource() throws {
        let env = TestEnvironment()
        defer { env.cleanup() }

        var completionResult: AddParcelsResult?
        let controller = QuickAddViewController(
            dependencies: env.dependencies,
            existingParcels: []
        ) { result in
            completionResult = result
        }
        controller.loadViewIfNeeded()

        controller.updateInputText("Hello from family chat without any code")
        #expect(controller.currentSections() == [.input, .unparsed])
        #expect(!controller.hasUnsavedDrafts)

        let editor = EditParcelViewController(mode: .new) { draft in
            controller.commitManualDraft(draft)
        }
        editor.loadViewIfNeeded()

        #expect(!editor.isSaveEnabled)
        editor.selectChannel(.sfExpress)
        editor.updateField(.trackingNumber, value: "SF0000000000000")
        editor.updateField(.note, value: "Demo Item")
        #expect(editor.isSaveEnabled)

        editor.commitSave()

        let result = try #require(completionResult)
        #expect(result.added.count == 1)
        #expect(result.added.first?.trackingNumber == "SF0000000000000")
        #expect(result.added.first?.channel == .sfExpress)
        #expect(result.added.first?.source == .manual)

        let persisted = try env.store.load()
        #expect(persisted.count == 1)
    }

    @Test
    func editingParsedDraftUpdatesClassificationInPlace() {
        let env = TestEnvironment()
        defer { env.cleanup() }

        let existing = [
            Parcel(pickupCode: "12-3-0000", channel: .station, stationLabel: "North Pickup Point"),
        ]
        let controller = QuickAddViewController(
            dependencies: env.dependencies,
            existingParcels: existing
        ) { _ in }
        controller.loadViewIfNeeded()

        controller.updateInputText("【多多驿站】取件码4-2-1048")
        guard var draft = controller.drafts.first else {
            Issue.record("Expected one parsed draft")
            return
        }
        #expect(controller.duplicateCount == 0)

        draft.pickupCode = "12-3-0000"
        controller.updateDraft(draft)

        #expect(controller.duplicateCount == 1)
        #expect(controller.addableDrafts.isEmpty)
        #expect(!controller.hasUnsavedDrafts)
    }

    @Test
    func pasteItemProvidersParsesPastedStringAsynchronously() async throws {
        let env = TestEnvironment()
        defer { env.cleanup() }

        let controller = QuickAddViewController(
            dependencies: env.dependencies,
            existingParcels: []
        ) { _ in }
        controller.loadViewIfNeeded()

        let provider = NSItemProvider(object: "【菜鸟驿站】您的包裹已到North Pickup Point，取件码4-2-1048。" as NSString)
        controller.paste(itemProviders: [provider])

        let deadline = ContinuousClock.now + .seconds(2)
        while controller.drafts.isEmpty, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }

        #expect(controller.drafts.count == 1)
        #expect(controller.drafts.first?.channel == .station)
        #expect(controller.drafts.first?.pickupCode == "4-2-1048")
    }

    @Test
    func duplicateManualEntryDoesNotCompleteOrPersistDuplicate() throws {
        let env = TestEnvironment()
        defer { env.cleanup() }

        let existing = try env.store.add(
            [ParsedParcelDraft(pickupCode: "12-3-0000", channel: .station)],
            source: .pasted
        ).added

        var completionCalled = false
        let controller = QuickAddViewController(
            dependencies: env.dependencies,
            existingParcels: existing
        ) { _ in
            completionCalled = true
        }
        controller.loadViewIfNeeded()

        let duplicateDraft = ParsedParcelDraft(pickupCode: "12-3-0000", channel: .station)
        let result = try #require(controller.commitManualDraft(duplicateDraft))
        #expect(result.added.isEmpty)
        #expect(result.updated.isEmpty)
        #expect(result.skippedDuplicateCount == 1)
        #expect(!completionCalled)
        #expect(try env.store.load().count == 1)
    }

    @Test
    func oneTapChannelSwitchReclassifiesDraftAndReevaluatesDuplicates() throws {
        let env = TestEnvironment()
        defer { env.cleanup() }

        let existing = [
            Parcel(pickupCode: "884210", channel: .locker),
        ]
        let controller = QuickAddViewController(
            dependencies: env.dependencies,
            existingParcels: existing
        ) { _ in }
        controller.loadViewIfNeeded()

        controller.updateInputText("884210")
        let draft = try #require(controller.drafts.first)
        #expect(draft.channel == .other)
        #expect(controller.duplicateCount == 0)

        controller.updateDraftChannel(id: draft.id, channel: .locker)
        #expect(controller.drafts.first?.channel == .locker)
        #expect(controller.duplicateCount == 1)
        #expect(controller.addableDrafts.isEmpty)

        controller.updateDraftChannel(id: draft.id, channel: .station)
        #expect(controller.drafts.first?.channel == .station)
        #expect(controller.duplicateCount == 0)
        #expect(controller.addableDrafts.count == 1)
    }

    @Test
    func pasteControlRecoversVisibleSizeInPresentedSheetWithEarlyInput() async throws {
        let env = TestEnvironment()
        defer { env.cleanup() }

        let savedPasteboardItems = UIPasteboard.general.items
        defer { UIPasteboard.general.items = savedPasteboardItems }
        UIPasteboard.general.items = []

        let scene = try #require(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        )
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 440, height: 956)
        let root = UIViewController()
        window.rootViewController = root
        window.makeKeyAndVisible()
        defer {
            root.dismiss(animated: false)
            window.isHidden = true
        }

        let controller = QuickAddViewController(
            dependencies: env.dependencies,
            existingParcels: []
        ) { _ in }
        let navigation = UINavigationController(rootViewController: controller)
        if let sheet = navigation.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = true
        }
        root.present(navigation, animated: true)

        try await Task.sleep(for: .milliseconds(50))
        controller.updateInputText("12-3-4567", syncInputCell: true)

        let deadline = ContinuousClock.now + .seconds(2)
        var resolvedControl: UIPasteControl?
        while ContinuousClock.now < deadline {
            if let pasteControl = findPasteControl(in: navigation.view),
               pasteControl.intrinsicContentSize.width > 0,
               pasteControl.intrinsicContentSize.height > 0,
               abs(pasteControl.frame.width - pasteControl.intrinsicContentSize.width) <= 0.5,
               abs(pasteControl.frame.height - pasteControl.intrinsicContentSize.height) <= 0.5,
               pasteControl.subviews.allSatisfy({ $0.bounds.width >= 1 && $0.bounds.height >= 1 })
            {
                resolvedControl = pasteControl
                break
            }
            try await Task.sleep(for: .milliseconds(50))
        }

        let pasteControl = try #require(resolvedControl ?? findPasteControl(in: navigation.view))
        let topBar = try #require(pasteControl.superview)

        #expect(pasteControl.target === controller)
        #expect(pasteControl.frame.width >= 44)
        #expect(pasteControl.frame.height >= 34)
        #expect(pasteControl.intrinsicContentSize.width > 0)
        #expect(abs(pasteControl.frame.width - pasteControl.intrinsicContentSize.width) <= 0.5)
        #expect(abs(pasteControl.frame.height - pasteControl.intrinsicContentSize.height) <= 0.5)
        #expect(topBar.frame.height >= pasteControl.frame.height - 0.5)
        #expect(pasteControl.subviews.allSatisfy { $0.bounds.width >= 1 && $0.bounds.height >= 1 })
    }

    @Test
    func pasteControlDoesNotCollapseOnNarrow375ptSheetWithPickPhotoPill() async throws {
        let env = TestEnvironment()
        defer { env.cleanup() }

        let scene = try #require(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        )
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 375, height: 812)
        let root = UIViewController()
        window.rootViewController = root
        window.makeKeyAndVisible()
        defer {
            root.dismiss(animated: false)
            window.isHidden = true
        }

        let controller = QuickAddViewController(
            dependencies: env.dependencies,
            existingParcels: []
        ) { _ in }
        let navigation = UINavigationController(rootViewController: controller)
        root.present(navigation, animated: false)
        navigation.view.layoutIfNeeded()

        let deadline = ContinuousClock.now + .seconds(2)
        var resolvedControl: UIPasteControl?
        while ContinuousClock.now < deadline {
            if let pasteControl = findPasteControl(in: navigation.view),
               pasteControl.frame.width >= 44,
               pasteControl.frame.height >= 34
            {
                resolvedControl = pasteControl
                break
            }
            try await Task.sleep(for: .milliseconds(50))
        }

        let pasteControl = try #require(resolvedControl ?? findPasteControl(in: navigation.view))
        #expect(pasteControl.frame.width >= 44)
        #expect(pasteControl.frame.height >= 34)
    }

    @Test
    func pasteControlExpandsToIntrinsicSizeWhenSheetOpensEmpty() async throws {
        let env = TestEnvironment()
        defer { env.cleanup() }

        let savedPasteboardItems = UIPasteboard.general.items
        defer { UIPasteboard.general.items = savedPasteboardItems }
        UIPasteboard.general.string = "12-3-4567"

        let scene = try #require(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        )
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 440, height: 956)
        let root = UIViewController()
        window.rootViewController = root
        window.makeKeyAndVisible()
        defer {
            root.dismiss(animated: false)
            window.isHidden = true
        }

        let controller = QuickAddViewController(
            dependencies: env.dependencies,
            existingParcels: []
        ) { _ in }
        let navigation = UINavigationController(rootViewController: controller)
        if let sheet = navigation.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = true
        }
        root.present(navigation, animated: true)

        let deadline = ContinuousClock.now + .seconds(2)
        var resolvedControl: UIPasteControl?
        while ContinuousClock.now < deadline {
            if let pasteControl = findPasteControl(in: navigation.view),
               pasteControl.intrinsicContentSize.width > 0,
               pasteControl.intrinsicContentSize.height > 0,
               abs(pasteControl.frame.width - pasteControl.intrinsicContentSize.width) <= 0.5,
               abs(pasteControl.frame.height - pasteControl.intrinsicContentSize.height) <= 0.5,
               pasteControl.subviews.allSatisfy({ $0.bounds.width >= 1 && $0.bounds.height >= 1 })
            {
                resolvedControl = pasteControl
                break
            }
            try await Task.sleep(for: .milliseconds(50))
        }

        let pasteControl = try #require(resolvedControl ?? findPasteControl(in: navigation.view))
        let topBar = try #require(pasteControl.superview)

        #expect(pasteControl.target === controller)
        #expect(pasteControl.frame.width >= 44)
        #expect(pasteControl.frame.height >= 34)
        #expect(abs(pasteControl.frame.width - pasteControl.intrinsicContentSize.width) <= 0.5)
        #expect(abs(pasteControl.frame.height - pasteControl.intrinsicContentSize.height) <= 0.5)
        #expect(topBar.frame.height >= pasteControl.frame.height - 0.5)
        #expect(pasteControl.subviews.allSatisfy { $0.bounds.width >= 1 && $0.bounds.height >= 1 })
    }

    @Test
    func mixedEmptyTextAndImagePasteFallsBackToInMemoryOCRAndCancelsOnManualEdit() async throws {
        let env = TestEnvironment()
        defer { env.cleanup() }

        env.imageRecognizer.results = ["【菜鸟驿站】您的包裹已到星河路菜鸟驿站，凭取件码 3-2-1048 领取。"]

        let controller = QuickAddViewController(
            dependencies: env.dependencies,
            existingParcels: []
        ) { _ in }
        controller.loadViewIfNeeded()

        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 24, height: 24))
        let image = renderer.image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 24, height: 24))
        }
        let pngData = try #require(image.pngData())

        let emptyTextProvider = NSItemProvider(object: "   " as NSString)
        let imageProvider = NSItemProvider()
        imageProvider.registerDataRepresentation(forTypeIdentifier: "public.png", visibility: .all) { completion in
            completion(pngData, nil)
            return nil
        }

        controller.paste(itemProviders: [emptyTextProvider, imageProvider])

        let deadline = ContinuousClock.now + .seconds(2)
        while controller.drafts.isEmpty, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(controller.drafts.count == 1)
        #expect(controller.drafts[0].pickupCode == "3-2-1048")
        #expect(controller.ocrThumbnails.count == 1)

        // Slow OCR task interrupted by manual typing must NOT overwrite user input.
        env.imageRecognizer.delay = .milliseconds(80)
        env.imageRecognizer.results = ["", "【菜鸟驿站】取件码 9-9-9999"]
        let slowTask = Task {
            await controller.recognizeImageDataList([pngData])
        }
        try await Task.sleep(for: .milliseconds(15))
        controller.updateInputText("【顺丰】取件码 5678")
        await slowTask.value

        #expect(controller.inputText == "【顺丰】取件码 5678")
        #expect(controller.drafts.first?.pickupCode == "5678")
    }

    @Test
    func editParcelControllerLaysOutCleanlyWhenPushedInPresentedSheet() async throws {
        let env = TestEnvironment()
        defer { env.cleanup() }

        let scene = try #require(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        )
        let host = UIViewController()
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        let quickAdd = QuickAddViewController(
            dependencies: env.dependencies,
            existingParcels: []
        ) { _ in }
        let nav = UINavigationController(rootViewController: quickAdd)
        nav.modalPresentationStyle = .pageSheet
        host.present(nav, animated: false)
        try await Task.sleep(for: .milliseconds(150))

        var savedDraft: ParsedParcelDraft?
        let editor = EditParcelViewController(
            mode: .new,
            dependencies: env.dependencies,
            onSave: { draft in
                savedDraft = draft
            }
        )
        nav.pushViewController(editor, animated: true)
        try await Task.sleep(for: .milliseconds(600))

        editor.selectDirection(.outbound)
        editor.selectChannel(.station)
        editor.updateField(.pickupCode, value: "TH-9048")
        editor.view.layoutIfNeeded()
        editor.commitSave()

        #expect(savedDraft?.direction == .outbound)
        #expect(savedDraft?.channel == .station)
        #expect(savedDraft?.pickupCode == "TH-9048")
    }

    @Test
    func ocrSuccessAndClearSynchronizeInputCellViews() async throws {
        let env = TestEnvironment()
        defer { env.cleanup() }
        env.imageRecognizer.results = [
            "【菜鸟驿站】您的包裹已到星河路菜鸟驿站，凭取件码 3-2-1048 领取。",
            "",
        ]

        let scene = try #require(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        )
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        let controller = QuickAddViewController(
            dependencies: env.dependencies,
            existingParcels: []
        ) { _ in }
        let nav = UINavigationController(rootViewController: controller)
        window.rootViewController = nav
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        nav.view.layoutIfNeeded()
        controller.view.layoutIfNeeded()

        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 24, height: 24))
        let image = renderer.image { ctx in
            UIColor.systemGray.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 24, height: 24))
        }
        let pngData = try #require(image.pngData())

        await controller.recognizeImageDataList([pngData])
        controller.view.layoutIfNeeded()

        let cell = try #require(allDescendants(of: nav.view).compactMap { $0 as? QuickAddInputCell }.first)
        let spinnersAfterSuccess = allDescendants(of: cell.contentView).compactMap { $0 as? UIActivityIndicatorView }
        let thumbScrollsAfterSuccess = allDescendants(of: cell.contentView)
            .compactMap { $0 as? UIScrollView }
            .filter { !($0 is UITextView) }
        let thumbImageViewsAfterSuccess = thumbScrollsAfterSuccess
            .flatMap { allDescendants(of: $0) }
            .compactMap { $0 as? UIImageView }
        let visibleLabelsAfterSuccess = allDescendants(of: cell.contentView)
            .compactMap { $0 as? UILabel }
            .filter { isEffectivelyVisible($0, within: cell.contentView) }
            .compactMap(\.text)

        #expect(!controller.isRecognizingImages)
        #expect(controller.ocrThumbnails.count == 1)
        #expect(spinnersAfterSuccess.allSatisfy { !$0.isAnimating && !isEffectivelyVisible($0, within: cell.contentView) })
        #expect(thumbScrollsAfterSuccess.contains { isEffectivelyVisible($0, within: cell.contentView) })
        #expect(thumbImageViewsAfterSuccess.count == 1)
        #expect(!visibleLabelsAfterSuccess.contains(String(localized: "Reading photo…")))

        // No-text OCR shows notice, then Clear removes notice and thumbnail image views.
        await controller.recognizeImageDataList([pngData])
        controller.view.layoutIfNeeded()
        let visibleLabelsAfterNoText = allDescendants(of: cell.contentView)
            .compactMap { $0 as? UILabel }
            .filter { isEffectivelyVisible($0, within: cell.contentView) }
            .compactMap(\.text)
        #expect(visibleLabelsAfterNoText.contains(String(localized: "No text found in photo")))

        controller.updateInputText("", syncInputCell: true)
        controller.view.layoutIfNeeded()
        let visibleLabelsAfterClear = allDescendants(of: cell.contentView)
            .compactMap { $0 as? UILabel }
            .filter { isEffectivelyVisible($0, within: cell.contentView) }
            .compactMap(\.text)
        let thumbImageViewsAfterClear = thumbScrollsAfterSuccess
            .flatMap { allDescendants(of: $0) }
            .compactMap { $0 as? UIImageView }

        #expect(controller.ocrThumbnails.isEmpty)
        #expect(controller.ocrNotice == nil)
        #expect(!visibleLabelsAfterClear.contains(String(localized: "No text found in photo")))
        #expect(thumbScrollsAfterSuccess.allSatisfy { !isEffectivelyVisible($0, within: cell.contentView) })
        #expect(thumbImageViewsAfterClear.isEmpty)
    }

    @Test
    func editParcelAutoExpandsMediumSheetToLarge() async throws {
        let env = TestEnvironment()
        defer { env.cleanup() }

        let scene = try #require(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        )
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        let host = UIViewController()
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            host.dismiss(animated: false)
            window.isHidden = true
        }

        let parcel = Parcel(pickupCode: "3-2-1048", channel: .station, stationLabel: "星河路菜鸟驿站")
        let detail = ParcelDetailSheetViewController(parcel: parcel, dependencies: env.dependencies)
        let nav = UINavigationController(rootViewController: detail)
        if let sheet = nav.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.selectedDetentIdentifier = .medium
        }
        host.present(nav, animated: false)
        try await Task.sleep(for: .milliseconds(100))

        #expect(nav.sheetPresentationController?.selectedDetentIdentifier == .medium)
        detail.pushEditParcel()
        let deadline = ContinuousClock.now + .seconds(2)
        while nav.sheetPresentationController?.selectedDetentIdentifier != .large,
              ContinuousClock.now < deadline
        {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(nav.sheetPresentationController?.selectedDetentIdentifier == .large)
    }

    private func allDescendants(of root: UIView) -> [UIView] {
        var views: [UIView] = [root]
        for subview in root.subviews {
            views.append(contentsOf: allDescendants(of: subview))
        }
        return views
    }

    private func isEffectivelyVisible(_ view: UIView, within root: UIView) -> Bool {
        var current: UIView? = view
        while let node = current {
            if node.isHidden || node.alpha <= 0.01 { return false }
            if node === root { return true }
            current = node.superview
        }
        return true
    }

    private func findPasteControl(in view: UIView) -> UIPasteControl? {
        if let control = view as? UIPasteControl {
            return control
        }
        for subview in view.subviews {
            if let control = findPasteControl(in: subview) {
                return control
            }
        }
        return nil
    }
}
