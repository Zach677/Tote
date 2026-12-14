import Foundation
import ImageIO
import UIKit
import Vision

protocol ImageTextRecognizing: Sendable {
    func recognizeText(from imageData: Data) async throws -> String
}

enum ImageTextRecognitionError: Error, Sendable {
    case invalidImageData
}

struct VisionImageTextRecognizer: ImageTextRecognizing {
    private nonisolated static let maxOCRPixelDimension = 2048

    func recognizeText(from imageData: Data) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            return try Self.performInMemoryRecognition(imageData: imageData)
        }.value
    }

    static func makePreviewThumbnail(from imageData: Data, maxPixelSize: Int = 160) -> UIImage? {
        autoreleasepool {
            guard let cgImage = decodeThumbnailCGImage(from: imageData, maxPixelSize: maxPixelSize) else {
                return nil
            }
            return UIImage(cgImage: cgImage)
        }
    }

    private nonisolated static func performInMemoryRecognition(imageData: Data) throws -> String {
        try autoreleasepool {
            guard let cgImage = decodeThumbnailCGImage(
                from: imageData,
                maxPixelSize: maxOCRPixelDimension
            ) else {
                throw ImageTextRecognitionError.invalidImageData
            }
            try Task.checkCancellation()

            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]

            let handler = VNImageRequestHandler(cgImage: cgImage, orientation: .up, options: [:])
            try handler.perform([request])
            try Task.checkCancellation()

            let lines = (request.results ?? []).compactMap { observation in
                observation.topCandidates(1).first?.string
            }
            return lines.joined(separator: "\n")
        }
    }

    private nonisolated static func decodeThumbnailCGImage(
        from imageData: Data,
        maxPixelSize: Int
    ) -> CGImage? {
        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false,
        ]
        guard let source = CGImageSourceCreateWithData(imageData as CFData, sourceOptions as CFDictionary) else {
            return nil
        }
        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: false,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary)
    }
}
