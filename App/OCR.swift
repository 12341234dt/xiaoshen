import Foundation
import UIKit
import Vision

enum OCRError: LocalizedError {
    case badImage

    var errorDescription: String? {
        switch self {
        case .badImage: return "这张图片读不出来。"
        }
    }
}

/// 端侧文字识别：用系统的 Vision 框架，不联网、不上传。
enum OCR {
    static func recognize(data: Data) async throws -> String {
        guard let image = UIImage(data: data), let cgImage = image.cgImage else {
            throw OCRError.badImage
        }
        return try await recognize(cgImage: cgImage)
    }

    static func recognize(cgImage: CGImage) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            let guardBox = ResumeGuard()

            let request = VNRecognizeTextRequest { request, error in
                guard guardBox.claim() else { return }
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                let observations = request.results as? [VNRecognizedTextObservation] ?? []
                let lines = observations.compactMap { $0.topCandidates(1).first?.string }
                continuation.resume(returning: lines.joined(separator: "\n"))
            }
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]

            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
                    try handler.perform([request])
                } catch {
                    if guardBox.claim() {
                        continuation.resume(throwing: error)
                    }
                }
            }
        }
    }
}

/// 防止 continuation 被 resume 两次（Vision 在出错时也可能回调）
final class ResumeGuard: @unchecked Sendable {
    private var done = false
    private let lock = NSLock()

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}
