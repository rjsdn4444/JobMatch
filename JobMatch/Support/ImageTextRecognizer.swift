import CoreGraphics
import Foundation
import ImageIO
import Vision

/// 이미지 속 글자를 기기 안에서 읽는다 (Apple Vision).
///
/// 채용공고 이미지는 폭이 좁고 세로로 아주 긴 경우가 많아서(860×7700 등),
/// 한 번에 넣으면 글자가 작게 줄어 인식률이 떨어진다. 위에서부터 조금씩 겹치게 잘라서 읽는다.
nonisolated enum ImageTextRecognizer {
    static let tileHeight = 1600
    static let tileOverlap = 100
    /// 너무 큰 이미지는 읽지 않는다 (메모리 보호)
    static let maxPixels = 40_000_000

    static func recognize(_ data: Data) async throws -> String {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              image.width > 0, image.height > 0,
              image.width * image.height <= maxPixels
        else { return "" }

        var lines: [String] = []
        var top = 0
        while top < image.height {
            let height = min(tileHeight + tileOverlap, image.height - top)
            if let tile = image.cropping(to: CGRect(x: 0, y: top, width: image.width, height: height)) {
                lines += try await recognize(tile)
            }
            top += tileHeight
        }
        return removingOverlapRepeats(lines).joined(separator: "\n")
    }

    private static func recognize(_ image: CGImage) async throws -> [String] {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = [
            Locale.Language(identifier: "ko-KR"),
            Locale.Language(identifier: "en-US"),
        ]
        request.usesLanguageCorrection = true
        let observations = try await request.perform(on: image)
        return observations.compactMap { $0.topCandidates(1).first?.string }
    }

    /// 겹쳐 자른 부분에서 같은 줄이 바로 이어 두 번 나오면 하나만 남긴다.
    static func removingOverlapRepeats(_ lines: [String]) -> [String] {
        var result: [String] = []
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            if result.suffix(3).contains(trimmed) { continue }
            result.append(trimmed)
        }
        return result
    }
}
