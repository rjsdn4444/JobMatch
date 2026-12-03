import Foundation
import SwiftData

/// 사용자가 등록한 이력서. 분석에는 `content`(추출된 텍스트)를 사용한다.
@Model
final class Resume {
    var title: String = ""
    /// 원본 파일 이름 (PDF 등에서 가져온 경우)
    var fileName: String = ""
    var content: String = ""
    /// 원본 파일(PDF 등). 용량이 커서 DB 밖 별도 파일로 저장된다.
    @Attribute(.externalStorage) var originalFileData: Data?
    /// 추천 화면에서 기본으로 사용할 이력서
    var isPrimary: Bool = false
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now

    @Relationship(deleteRule: .cascade, inverse: \Recommendation.resume)
    var recommendations: [Recommendation]? = []

    init(title: String, content: String = "", fileName: String = "", isPrimary: Bool = false) {
        self.title = title
        self.content = content
        self.fileName = fileName
        self.isPrimary = isPrimary
    }

    var isPDF: Bool {
        fileName.lowercased().hasSuffix(".pdf") && originalFileData != nil
    }
}
