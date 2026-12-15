import CoreGraphics
import Foundation
import Vision

/// One text line recognized by macOS Vision on the current window screenshot.
struct OCRTextTarget: Sendable, Equatable {
    let text: String
    /// Frame in global Quartz screen coordinates (top-left origin), matching
    /// AX node frames.
    let frame: CGRect
    let confidence: Float
}

enum VisionOCRService {
    /// Recognizes Simplified Chinese + English text in a window screenshot.
    /// The returned frames are mapped back to global screen points so OCR
    /// targets and AX nodes share one coordinate space.
    static func recognize(
        image: CGImage,
        windowFrame: CGRect,
        maximumTargets: Int = 48
    ) -> [OCRTextTarget] {
        guard windowFrame.width > 0, windowFrame.height > 0 else { return [] }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.minimumTextHeight = 0.008

        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []
        }
        guard let observations = request.results else { return [] }

        var targets: [OCRTextTarget] = []
        var seen = Set<String>()
        for observation in observations {
            guard let candidate = observation.topCandidates(1).first else { continue }
            let text = candidate.string
                .replacingOccurrences(of: "\n", with: " ")
                .replacingOccurrences(of: "\t", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let box = observation.boundingBox
            guard box.width > 0, box.height > 0 else { continue }

            // Vision uses normalized coordinates with origin at bottom-left.
            let globalFrame = CGRect(
                x: windowFrame.minX + box.minX * windowFrame.width,
                y: windowFrame.minY + (1 - box.maxY) * windowFrame.height,
                width: box.width * windowFrame.width,
                height: box.height * windowFrame.height
            )
            guard globalFrame.width >= 3, globalFrame.height >= 3 else { continue }
            let textKey = text.lowercased()
            guard seen.insert(textKey + "|\(Int(globalFrame.minX / 12))|\(Int(globalFrame.minY / 12))").inserted else {
                continue
            }
            targets.append(
                OCRTextTarget(
                    text: String(text.prefix(90)),
                    frame: globalFrame,
                    confidence: candidate.confidence
                )
            )
        }

        // Stable reading order: top-to-bottom, left-to-right.
        targets.sort {
            if abs($0.frame.minY - $1.frame.minY) > 6 {
                return $0.frame.minY < $1.frame.minY
            }
            return $0.frame.minX < $1.frame.minX
        }
        return Array(targets.prefix(maximumTargets))
    }
}
