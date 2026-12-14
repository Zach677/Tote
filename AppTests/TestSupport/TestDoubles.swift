@testable import App
import Core
import Foundation
import UIKit

final class FakeClipboardService: ClipboardManaging {
    private(set) var copiedValues: [String] = []

    var lastCopied: String? {
        copiedValues.last
    }

    func copy(_ text: String) {
        copiedValues.append(text)
    }
}

final class FakeExternalLauncher: ExternalLaunching {
    var shouldSucceed = true
    private(set) var openedURLs: [URL] = []

    func open(_ url: URL, completion: @escaping @MainActor (Bool) -> Void) {
        openedURLs.append(url)
        completion(shouldSucceed)
    }
}

final class InMemoryYixiaojiSessionStore: YixiaojiSessionStoring {
    var session: YixiaojiSession?
    var lastSelectedCabinet: YixiaojiCabinet?
    var saveError: (any Error)?

    init(session: YixiaojiSession? = nil, lastSelectedCabinet: YixiaojiCabinet? = nil) {
        self.session = session
        self.lastSelectedCabinet = lastSelectedCabinet
    }

    func saveSession(_ session: YixiaojiSession) throws {
        if let saveError {
            throw saveError
        }
        self.session = session
    }

    func clearSession() {
        session = nil
        lastSelectedCabinet = nil
    }
}

final class FakeFeedbackService: FeedbackServicing {
    struct Submission {
        let message: String
        let images: [UIImage]
    }

    var sendDelay: Duration?
    var sendError: (any Error)?
    private(set) var submissions: [Submission] = []

    func sendFeedback(message: String, images: [UIImage]) async throws {
        if let sendDelay {
            try await Task.sleep(for: sendDelay)
        }
        if let sendError {
            throw sendError
        }
        submissions.append(Submission(message: message, images: images))
    }
}

final class FakeYixiaojiService: YixiaojiServicing {
    struct UnlockRequest: Equatable {
        let code: String
        let cabinetMAC: String?
        let siteID: String?
    }

    var currentSession: YixiaojiSession?
    var lastSelectedCabinet: YixiaojiCabinet?

    var loginResult: Result<YixiaojiSession, any Error> = .success(
        YixiaojiSession(uid: "1001", token: "demo-token", username: "demo", defaultSiteID: "42", defaultSiteName: "Sample Locker A1")
    )
    var pendingParcelsResult: Result<YixiaojiPendingSyncBatch, any Error> = .success(
        YixiaojiPendingSyncBatch(parcels: [], isTruncated: false)
    )
    var searchResultsByKeyword: [String: [YixiaojiRemoteParcel]] = [:]
    var searchDelay: Duration?
    var cabinetsDelay: Duration?
    var unlockDelay: Duration?
    var cabinetsResult: Result<[YixiaojiCabinet], any Error> = .success([])
    var unlockResult: Result<YixiaojiUnlockResult, any Error> = .success(
        .opened(compartment: "28", message: "Opened", orderSN: "ORD-001")
    )

    private(set) var loginAttempts: [(username: String, password: String)] = []
    private(set) var logoutCount = 0
    private(set) var fetchPendingCount = 0
    private(set) var searchedKeywords: [String] = []
    private(set) var unlockRequests: [UnlockRequest] = []

    init(session: YixiaojiSession? = nil) {
        currentSession = session
    }

    func login(username: String, password: String) async throws -> YixiaojiSession {
        loginAttempts.append((username, password))
        let session = try loginResult.get()
        currentSession = session
        return session
    }

    func logout() {
        logoutCount += 1
        currentSession = nil
        lastSelectedCabinet = nil
    }

    func fetchPendingParcels() async throws -> YixiaojiPendingSyncBatch {
        fetchPendingCount += 1
        guard currentSession != nil else {
            throw YixiaojiAPIError.notSignedIn
        }
        return try pendingParcelsResult.get()
    }

    func searchParcels(keyword: String) async throws -> [YixiaojiRemoteParcel] {
        searchedKeywords.append(keyword)
        guard currentSession != nil else {
            throw YixiaojiAPIError.notSignedIn
        }
        if let searchDelay {
            try await Task.sleep(for: searchDelay)
        }
        return searchResultsByKeyword[keyword] ?? []
    }

    func fetchCabinets(keyword _: String) async throws -> [YixiaojiCabinet] {
        guard currentSession != nil else {
            throw YixiaojiAPIError.notSignedIn
        }
        if let cabinetsDelay {
            try await Task.sleep(for: cabinetsDelay)
        }
        return try cabinetsResult.get()
    }

    func unlockParcel(code: String, cabinetMAC: String?, siteID: String?) async throws -> YixiaojiUnlockResult {
        unlockRequests.append(UnlockRequest(code: code, cabinetMAC: cabinetMAC, siteID: siteID))
        guard currentSession != nil else {
            throw YixiaojiAPIError.notSignedIn
        }
        if let unlockDelay {
            try await Task.sleep(for: unlockDelay)
        }
        return try unlockResult.get()
    }
}

final class FakeImageTextRecognizer: ImageTextRecognizing, @unchecked Sendable {
    var delay: Duration?
    var results: [String] = []
    private let lock = NSLock()
    private var callIndex = 0
    private(set) var callCount = 0

    func recognizeText(from _: Data) async throws -> String {
        if let delay {
            try await Task.sleep(for: delay)
        }
        try Task.checkCancellation()
        return nextResult()
    }

    private func nextResult() -> String {
        lock.withLock {
            callCount += 1
            let index = callIndex
            callIndex += 1
            guard results.indices.contains(index) else { return "" }
            return results[index]
        }
    }
}

struct TestEnvironment {
    let dependencies: AppDependencies
    let clipboard: FakeClipboardService
    let launcher: FakeExternalLauncher
    let yixiaoji: FakeYixiaojiService
    let feedback: FakeFeedbackService
    let preferences: InMemoryAppPreferences
    let imageRecognizer: FakeImageTextRecognizer
    let notificationCenter: NotificationCenter
    let store: ParcelStore
    let directoryURL: URL

    init(
        yixiaojiSession: YixiaojiSession? = nil,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        let directoryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ToteAppTests-\(UUID().uuidString)", isDirectory: true)
        let preferences = InMemoryAppPreferences()
        let store = ParcelStore(
            directoryURL: directoryURL,
            retentionDaysProvider: preferences.retentionDaysProvider,
            now: now
        )
        let clipboard = FakeClipboardService()
        let launcher = FakeExternalLauncher()
        let yixiaoji = FakeYixiaojiService(session: yixiaojiSession)
        let feedback = FakeFeedbackService()
        let imageRecognizer = FakeImageTextRecognizer()
        let notificationCenter = NotificationCenter()

        self.directoryURL = directoryURL
        self.store = store
        self.clipboard = clipboard
        self.launcher = launcher
        self.yixiaoji = yixiaoji
        self.feedback = feedback
        self.preferences = preferences
        self.imageRecognizer = imageRecognizer
        self.notificationCenter = notificationCenter
        dependencies = AppDependencies(
            parcelStore: store,
            clipboard: clipboard,
            launcher: launcher,
            yixiaoji: yixiaoji,
            feedback: feedback,
            preferences: preferences,
            imageRecognizer: imageRecognizer,
            notificationCenter: notificationCenter,
            now: now
        )
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: directoryURL)
    }
}

final nonisolated class TokenRoutedYixiaojiURLProtocol: URLProtocol {
    typealias Handler = @Sendable (URLRequest) throws -> (Int, Data)

    private nonisolated(unsafe) static var handlersByToken: [String: Handler] = [:]
    private static let lock = NSLock()

    static func register(token: String, handler: @escaping Handler) {
        lock.lock()
        handlersByToken[token] = handler
        lock.unlock()
    }

    static func unregister(token: String) {
        lock.lock()
        handlersByToken.removeValue(forKey: token)
        lock.unlock()
    }

    override class func canInit(with _: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let url = request.url,
              let token = request.value(forHTTPHeaderField: "token")
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }

        Self.lock.lock()
        let handler = Self.handlersByToken[token]
        Self.lock.unlock()

        guard let handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }

        do {
            let (statusCode, data) = try handler(request)
            let response = HTTPURLResponse(
                url: url,
                statusCode: statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
