import Foundation
import CoreGraphics
import PDFKit
import UniformTypeIdentifiers
import Vision

/// 이력서 파일에서 텍스트를 추출한 결과
nonisolated struct ImportedResume: Sendable {
    let title: String
    let fileName: String
    let text: String
    let fileData: Data
    let pageCount: Int
    /// 글자 정보가 없어 이미지 인식(OCR)으로 읽은 페이지 수 (스캔본 PDF 등)
    let ocrPageCount: Int
}

nonisolated enum ResumeImportError: LocalizedError {
    case unreadableFile(String)
    case invalidPDF(String)
    case noTextFound(String)
    case unsupportedType(String)

    var errorDescription: String? {
        switch self {
        case .unreadableFile(let name):
            "\(name) 파일을 읽을 수 없어요."
        case .invalidPDF(let name):
            "\(name) 파일은 올바른 PDF가 아니에요."
        case .noTextFound(let name):
            "\(name)에서 글자를 찾지 못했어요. 비어 있거나 이미지 품질이 낮은 파일일 수 있어요."
        case .unsupportedType(let name):
            "\(name)은(는) 지원하지 않는 형식이에요. PDF나 텍스트 파일을 사용해 주세요."
        }
    }
}

/// PDF·텍스트 이력서에서 분석에 쓸 텍스트를 추출한다.
///
/// - 일반 PDF: PDFKit으로 글자를 그대로 추출
/// - 스캔본 PDF(글자 정보가 없는 페이지): Vision OCR로 한국어·영어 인식
/// - 텍스트 파일: UTF-8, 안 되면 CP949(EUC-KR)로 해석
nonisolated enum ResumeImporter {
    static let supportedTypes: [UTType] = [.pdf, .plainText]

    /// 이보다 글자가 적은 페이지는 스캔본으로 보고 OCR을 시도한다.
    static let minimumCharactersPerPage = 20

    /// 파일 선택기·드래그 앤 드롭으로 받은 URL에서 이력서를 읽는다.
    /// PDF 파싱과 OCR은 무거우므로 메인 스레드 밖에서 실행된다.
    @concurrent
    static func importFile(at url: URL) async throws -> ImportedResume {
        let fileName = url.lastPathComponent
        let title = url.deletingPathExtension().lastPathComponent
        let data = try readData(at: url)
        let type = UTType(filenameExtension: url.pathExtension) ?? .data

        if type.conforms(to: .pdf) {
            return try await importPDF(data: data, fileName: fileName, title: title)
        } else if type.conforms(to: .plainText) {
            guard let decoded = decodeText(data) else {
                throw ResumeImportError.unreadableFile(fileName)
            }
            let text = normalize(decoded)
            guard !text.isEmpty else { throw ResumeImportError.noTextFound(fileName) }
            return ImportedResume(
                title: title, fileName: fileName, text: text,
                fileData: data, pageCount: 1, ocrPageCount: 0
            )
        } else {
            throw ResumeImportError.unsupportedType(fileName)
        }
    }

    // MARK: - 파일 읽기

    /// 샌드박스 앱이라 파일 선택기로 받은 URL은 접근 권한을 열고 읽어야 한다.
    static func readData(at url: URL) throws -> Data {
        let isAccessing = url.startAccessingSecurityScopedResource()
        defer {
            if isAccessing { url.stopAccessingSecurityScopedResource() }
        }
        do {
            return try Data(contentsOf: url)
        } catch {
            throw ResumeImportError.unreadableFile(url.lastPathComponent)
        }
    }

    static func decodeText(_ data: Data) -> String? {
        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        let cp949 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.dosKorean.rawValue)
        ))
        return String(data: data, encoding: cp949) ?? String(data: data, encoding: .utf16)
    }

    // MARK: - PDF

    static func importPDF(data: Data, fileName: String, title: String) async throws -> ImportedResume {
        guard let document = PDFDocument(data: data), document.pageCount > 0 else {
            throw ResumeImportError.invalidPDF(fileName)
        }

        var pages: [String] = []
        var ocrPageCount = 0

        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            let extracted = (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

            if extracted.count >= minimumCharactersPerPage {
                pages.append(extracted)
            } else if let cgPage = page.pageRef,
                      let recognized = try? await recognizeText(in: cgPage),
                      recognized.count > extracted.count {
                pages.append(recognized)
                ocrPageCount += 1
            } else if !extracted.isEmpty {
                pages.append(extracted)
            }
        }

        let text = normalize(pages.joined(separator: "\n\n"))
        guard !text.isEmpty else { throw ResumeImportError.noTextFound(fileName) }

        return ImportedResume(
            title: title, fileName: fileName, text: text,
            fileData: data, pageCount: document.pageCount, ocrPageCount: ocrPageCount
        )
    }

    /// PDF 페이지를 이미지로 그린 뒤 Vision으로 글자를 인식한다.
    static func recognizeText(in page: CGPDFPage) async throws -> String {
        guard let image = render(page, scale: 2) else { return "" }

        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = [
            Locale.Language(identifier: "ko-KR"),
            Locale.Language(identifier: "en-US"),
        ]
        request.usesLanguageCorrection = true

        let observations = try await request.perform(on: image)
        return observations
            .compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: "\n")
    }

    /// CGPDFPage를 흰 배경 비트맵으로 렌더링 (iOS·macOS 공통 코드)
    static func render(_ page: CGPDFPage, scale: CGFloat) -> CGImage? {
        let box = page.getBoxRect(.mediaBox)
        let width = Int(box.width * scale)
        let height = Int(box.height * scale)
        guard width > 0, height > 0,
              let context = CGContext(
                data: nil, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else { return nil }

        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -box.minX, y: -box.minY)
        context.drawPDFPage(page)
        return context.makeImage()
    }

    // MARK: - 정리

    /// 줄 끝 공백, 연속 공백, 3줄 이상 빈 줄을 정리한다.
    /// 한글이 자모 분리(NFD) 상태로 추출되는 PDF가 있어 NFC로 합친다.
    static func normalize(_ text: String) -> String {
        let lines = text
            .precomposedStringWithCanonicalMapping
            .replacingOccurrences(of: "\u{FEFF}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
            .map {
                $0.replacingOccurrences(of: "[ \\t\\u00A0]+", with: " ", options: .regularExpression)
                    .trimmingCharacters(in: .whitespaces)
            }

        var result: [String] = []
        var previousWasBlank = false
        for line in lines {
            if line.isEmpty {
                if !previousWasBlank { result.append("") }
                previousWasBlank = true
            } else {
                result.append(line)
                previousWasBlank = false
            }
        }
        return result.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
