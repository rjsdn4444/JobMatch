import Foundation
import Testing
@testable import JobMatch

@Suite("이력서 텍스트 정리")
struct ResumeImporterTests {
    @Test func normalizesWhitespaceAndBlankLines() {
        let raw = "\u{FEFF}이름  홍길동 \r\n\r\n\r\n\t경력\u{00A0}\u{00A0}3년\r\n"
        #expect(ResumeImporter.normalize(raw) == "이름 홍길동\n\n경력 3년")
    }

    @Test func composesDecomposedHangul() {
        let decomposed = "개발자".decomposedStringWithCanonicalMapping
        #expect(decomposed.unicodeScalars.count != "개발자".unicodeScalars.count)
        #expect(ResumeImporter.normalize(decomposed) == "개발자")
    }

    @Test func decodesCP949Text() throws {
        let cp949 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.dosKorean.rawValue)
        ))
        let data = try #require("백엔드 개발자".data(using: cp949))
        #expect(ResumeImporter.decodeText(data) == "백엔드 개발자")
    }
}
