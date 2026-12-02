@testable import App
import Foundation
import ImageIO
import Testing
import UIKit
import UniformTypeIdentifiers

@Suite(.serialized)
struct FeedbackClientTests {
    @Test
    func serializesExactExpectedFieldsStripsEXIFAndCapsPixelDimensionsAndSize() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubFeedbackURLProtocol.self]
        let urlSession = URLSession(configuration: config)

        let captured = CapturedFeedbackRequests()
        StubFeedbackURLProtocol.setHandler { request in
            captured.record(request)
            return (201, Data(#"{"id":"fb-test-1"}"#.utf8))
        }
        defer { StubFeedbackURLProtocol.setHandler(nil) }

        // Synthesize a 3000x1500 image embedded with GPS + EXIF metadata (never real user photos).
        let imageWithGPS = try Self.makeSyntheticJPEGWithGPS(width: 3000, height: 1500)

        let endpoint = try #require(URL(string: "https://example.invalid/v1/ingest/feedback"))
        let client = LiveFeedbackClient(
            endpoint: endpoint,
            appKey: "ak_test_synthetic",
            teamID: nil,
            urlSession: urlSession
        )

        try await client.sendFeedback(message: "Synthetic test report", images: [imageWithGPS])

        let request = try #require(captured.snapshot().first)
        #expect(request.httpMethod == "POST")
        #expect(request.authorization == "Bearer ak_test_synthetic")
        #expect(request.contentType == "application/json")

        let jsonObject = try #require(
            JSONSerialization.jsonObject(with: request.bodyData) as? [String: Any]
        )
        // Only the exact documented feedback fields may leave the device.
        #expect(
            Set(jsonObject.keys) == [
                "message",
                "appVersion",
                "appBuild",
                "deviceModel",
                "osVersion",
                "locale",
                "images",
            ]
        )
        #expect(jsonObject["message"] as? String == "Synthetic test report")
        #expect((jsonObject["deviceModel"] as? String)?.isEmpty == false)
        #expect((jsonObject["osVersion"] as? String)?.isEmpty == false)
        #expect((jsonObject["locale"] as? String)?.isEmpty == false)

        let images = try #require(jsonObject["images"] as? [[String: String]])
        #expect(images.count == 1)
        #expect(images[0]["mediaType"] == "image/jpeg")

        let decodedData = try #require(Data(base64Encoded: images[0]["data"] ?? ""))
        #expect(!decodedData.isEmpty)
        #expect(decodedData.count <= FeedbackConfig.maximumEncodedImageBytes)

        let source = try #require(CGImageSourceCreateWithData(decodedData as CFData, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let pixelWidth = try #require(properties[kCGImagePropertyPixelWidth] as? Int)
        let pixelHeight = try #require(properties[kCGImagePropertyPixelHeight] as? Int)
        #expect(max(pixelWidth, pixelHeight) <= Int(FeedbackConfig.maximumImagePixelDimension))
        #expect(pixelWidth == 2048)
        #expect(pixelHeight == 1024)

        // GPS and camera/user EXIF tags must be stripped on re-encoding.
        #expect(properties[kCGImagePropertyGPSDictionary] == nil)
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
        #expect(exif?[kCGImagePropertyExifUserComment] == nil)
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        #expect(tiff?[kCGImagePropertyTIFFSoftware] == nil)
    }

    @Test
    func validatesEmptySubmissionLengthLimitAndServerErrorWithoutNetworkLeak() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubFeedbackURLProtocol.self]
        let urlSession = URLSession(configuration: config)

        let captured = CapturedFeedbackRequests()
        StubFeedbackURLProtocol.setHandler { request in
            captured.record(request)
            return (422, Data(#"{"reason":"Payload rejected"}"#.utf8))
        }
        defer { StubFeedbackURLProtocol.setHandler(nil) }

        let endpoint = try #require(URL(string: "https://example.invalid/v1/ingest/feedback"))
        let client = LiveFeedbackClient(
            endpoint: endpoint,
            appKey: "ak_test_synthetic",
            teamID: nil,
            urlSession: urlSession
        )

        await #expect(throws: FeedbackError.emptySubmission) {
            try await client.sendFeedback(message: "   \n  ", images: [])
        }
        let oversized = String(repeating: "a", count: FeedbackConfig.maximumMessageLength + 1)
        await #expect(throws: FeedbackError.messageTooLong(limit: FeedbackConfig.maximumMessageLength)) {
            try await client.sendFeedback(message: oversized, images: [])
        }
        #expect(captured.snapshot().isEmpty)

        await #expect(throws: FeedbackError.serverError("Payload rejected")) {
            try await client.sendFeedback(message: "Valid text", images: [])
        }
        #expect(captured.snapshot().count == 1)
    }

    private static func makeSyntheticJPEGWithGPS(width: Int, height: Int) throws -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let baseImage = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        let cgImage = try #require(baseImage.cgImage)

        let destinationData = NSMutableData()
        let destination = try #require(
            CGImageDestinationCreateWithData(destinationData, UTType.jpeg.identifier as CFString, 1, nil)
        )
        let metadata: [CFString: Any] = [
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: 37.3346,
                kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLongitude: 122.0090,
                kCGImagePropertyGPSLongitudeRef: "W",
            ],
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifUserComment: "Synthetic EXIF comment",
            ],
            kCGImagePropertyTIFFDictionary: [
                kCGImagePropertyTIFFSoftware: "Synthetic Camera",
            ],
        ]
        CGImageDestinationAddImage(destination, cgImage, metadata as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))

        // Confirm metadata really existed before re-encoding.
        let beforeSource = try #require(CGImageSourceCreateWithData(destinationData as CFData, nil))
        let beforeProps = try #require(CGImageSourceCopyPropertiesAtIndex(beforeSource, 0, nil) as? [CFString: Any])
        #expect(beforeProps[kCGImagePropertyGPSDictionary] != nil)

        return try #require(UIImage(data: destinationData as Data))
    }
}

private final nonisolated class CapturedFeedbackRequests: @unchecked Sendable {
    struct Entry {
        let httpMethod: String?
        let authorization: String?
        let contentType: String?
        let bodyData: Data
    }

    private let lock = NSLock()
    private var entries: [Entry] = []

    func record(_ request: URLRequest) {
        let body = Self.readBody(from: request)
        lock.lock()
        entries.append(
            Entry(
                httpMethod: request.httpMethod,
                authorization: request.value(forHTTPHeaderField: "Authorization"),
                contentType: request.value(forHTTPHeaderField: "Content-Type"),
                bodyData: body
            )
        )
        lock.unlock()
    }

    func snapshot() -> [Entry] {
        lock.lock()
        defer { lock.unlock() }
        return entries
    }

    private static func readBody(from request: URLRequest) -> Data {
        if let body = request.httpBody {
            return body
        }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count > 0 {
                data.append(buffer, count: count)
            } else {
                break
            }
        }
        return data
    }
}

private final nonisolated class StubFeedbackURLProtocol: URLProtocol {
    typealias Handler = @Sendable (URLRequest) throws -> (Int, Data)

    private nonisolated(unsafe) static var handler: Handler?
    private static let lock = NSLock()

    static func setHandler(_ newHandler: Handler?) {
        lock.lock()
        handler = newHandler
        lock.unlock()
    }

    private static func currentHandler() -> Handler? {
        lock.lock()
        defer { lock.unlock() }
        return handler
    }

    override class func canInit(with _: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let handler = Self.currentHandler(), let url = request.url else {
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
