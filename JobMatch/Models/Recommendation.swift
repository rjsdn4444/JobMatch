import Foundation
import SwiftData

/// 이력서 하나와 공고 하나를 비교한 분석 결과.
@Model
final class Recommendation {
    /// 0–100 적합도 점수
    var score: Int = 0
    /// 추천 이유 (일치하는 경험·기술)
    var reasons: String = ""
    /// 부족하거나 보완이 필요한 부분
    var gaps: String = ""
    var createdAt: Date = Date.now

    var resume: Resume?
    var job: JobPosting?

    init(score: Int, reasons: String, gaps: String = "", resume: Resume, job: JobPosting) {
        self.score = score
        self.reasons = reasons
        self.gaps = gaps
        self.resume = resume
        self.job = job
    }
}
