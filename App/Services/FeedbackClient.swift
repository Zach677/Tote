import Darwin
import Foundation
import UIKit

nonisolated enum FeedbackConfig {
    static let feedbackEndpoint = URL(string: "https://apps.air.build/v1/ingest/feedback")!
    static let crashEndpoint = "https://apps.air.build/v1/ingest/crashes"
    static let appKey = "ak_production_re5j5I9DWYI1-wDRMAf4CnNS0AFRybskplI8w8svlNo"
    /// Apple team ID (`DEVELOPMENT_TEAM`) for App Attest; kept `nil` while this public
    /// repository has no Apple signing team or App Attest entitlement configured, so
    /// feedback and crash reports are submitted as unverified until signing is enabled.
    static let teamID: String? = nil
    static let maximumMessageLength = 4000
    static let maximumImages = 4
    static let maximumEncodedImageBytes = 8 * 1024 * 1024
    static let maximumImagePixelDimension: CGFloat = 2048
}

enum FeedbackError: LocalizedError, Equatable {
    case emptySubmission
    case messageTooLong(limit: Int)
    case imageEncodingFailed
    case imageTooLarge
    case invalidResponse
    case serverError(String)
    case networkError(String)

    var errorDescription: String? {
        switch self {
        case .emptySubmission:
            String(localized: "Enter feedback text or attach at least one screenshot.")
        case let .messageTooLong(limit):
            String(localized: "Feedback must be \(limit) characters or fewer.")
        case .imageEncodingFailed:
            String(localized: "Couldn’t prepare one of the screenshots for upload.")
        case .imageTooLarge:
            String(localized: "A screenshot exceeds the 8 MB upload limit.")
        case .invalidResponse:
            String(localized: "No valid response from the feedback server.")
        case let .serverError(message):
            message.isEmpty
                ? String(localized: "Couldn’t send feedback. Please try again.")
                : message
        case .networkError:
            String(localized: "Couldn’t send feedback. Check your connection and try again.")
        }
    }
}

protocol FeedbackServicing: AnyObject {
    func sendFeedback(message: String, images: [UIImage]) async throws
}

final class LiveFeedbackClient: FeedbackServicing {
    private let endpoint: URL
    private let appKey: String
    private let teamID: String?
    private let urlSession: URLSession
    private let bundle: Bundle

    init(
        endpoint: URL = FeedbackConfig.feedbackEndpoint,
        appKey: String = FeedbackConfig.appKey,
        teamID: String? = FeedbackConfig.teamID,
        urlSession: URLSession = .shared,
        bundle: Bundle = .main
    ) {
        self.endpoint = endpoint
        self.appKey = appKey
        self.teamID = teamID
        self.urlSession = urlSession
        self.bundle = bundle
    }

    func sendFeedback(message: String, images: [UIImage]) async throws {
        let trimmedMessage = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedMessage.isEmpty || !images.isEmpty else {
            throw FeedbackError.emptySubmission
        }
        guard message.count <= FeedbackConfig.maximumMessageLength else {
            throw FeedbackError.messageTooLong(limit: FeedbackConfig.maximumMessageLength)
        }

        let selectedImages = Array(images.prefix(FeedbackConfig.maximumImages))
        var encodedImages: [[String: String]] = []
        encodedImages.reserveCapacity(selectedImages.count)
        for image in selectedImages {
            let jpegData = try Self.encodedJPEGData(for: image)
            encodedImages.append([
                "mediaType": "image/jpeg",
                "data": jpegData.base64EncodedString(),
            ])
        }

        let info = bundle.infoDictionary ?? [:]
        let body: [String: Any] = [
            "message": message,
            "appVersion": info["CFBundleShortVersionString"] as? String ?? "",
            "appBuild": info["CFBundleVersion"] as? String ?? "",
            "deviceModel": Self.deviceModel,
            "osVersion": "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)",
            "locale": Locale.current.identifier,
            "images": encodedImages,
        ]

        let bytes = try JSONSerialization.data(withJSONObject: body)
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("Bearer \(appKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = bytes

        let proofHeaders = await AirDeviceProof.headers(
            for: bytes,
            endpoint: endpoint,
            appKey: appKey,
            teamID: teamID
        )
        for (header, value) in proofHeaders {
            request.setValue(value, forHTTPHeaderField: header)
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await urlSession.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let urlError as URLError where urlError.code == .cancelled {
            throw CancellationError()
        } catch {
            throw FeedbackError.networkError(error.localizedDescription)
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw FeedbackError.invalidResponse
        }
        if !proofHeaders.isEmpty {
            await AirDeviceProof.handle(status: httpResponse.value(forHTTPHeaderField: "X-Attest-Status"))
        }
        guard (200 ..< 300).contains(httpResponse.statusCode) else {
            let reason = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["reason"] as? String
            throw FeedbackError.serverError(reason ?? "")
        }
    }

    /// Re-renders the image onto a fresh pixel canvas (stripping EXIF, GPS, and other photo metadata),
    /// caps the longest pixel edge at 2048 px, and encodes as JPEG under 8 MiB.
    nonisolated static func encodedJPEGData(for image: UIImage) throws -> Data {
        let pixelWidth = image.size.width * image.scale
        let pixelHeight = image.size.height * image.scale
        guard pixelWidth > 0, pixelHeight > 0 else {
            throw FeedbackError.imageEncodingFailed
        }

        let longest = max(pixelWidth, pixelHeight)
        let scale = min(1, FeedbackConfig.maximumImagePixelDimension / longest)
        let targetSize = CGSize(
            width: max(1, (pixelWidth * scale).rounded()),
            height: max(1, (pixelHeight * scale).rounded())
        )
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let rendered = UIGraphicsImageRenderer(size: targetSize, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: targetSize))
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }

        var producedData = false
        for quality in [CGFloat(0.8), 0.6, 0.4] {
            guard let data = rendered.jpegData(compressionQuality: quality) else { continue }
            producedData = true
            if data.count <= FeedbackConfig.maximumEncodedImageBytes {
                return data
            }
        }
        throw producedData ? FeedbackError.imageTooLarge : FeedbackError.imageEncodingFailed
    }

    private static var deviceModel: String {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"],
           !simulated.isEmpty
        {
            return simulated
        }
        var system = utsname()
        uname(&system)
        return withUnsafeBytes(of: &system.machine) { buffer in
            String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
        }
    }
}
