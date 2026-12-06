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
    /// 어떤 방식으로 매긴 점수인지 (AnalysisMethod.rawValue)
    var methodRaw: String = AnalysisMethod.keyword.rawValue
    /// 분석에 쓴 이력서·공고 내용의 지문. 내용이 바뀌면 다시 분석한다.
    var inputFingerprint: String = ""
    /// 지원 준비 체크리스트 (ApplicationPrep JSON). 비어 있으면 아직 만들지 않은 것.
    var prepJSON: String = ""
    /// 지원 준비를 만들 때의 inputFingerprint. 다르면 이력서나 공고가 그 뒤에 바뀐 것.
    var prepFingerprint: String = ""

    var resume: Resume?
    var job: JobPosting?

    init(
        score: Int,
        reasons: String,
        gaps: String = "",
        method: AnalysisMethod = .keyword,
        inputFingerprint: String = "",
        resume: Resume,
        job: JobPosting
    ) {
        self.score = score
        self.reasons = reasons
        self.gaps = gaps
        self.methodRaw = method.rawValue
        self.inputFingerprint = inputFingerprint
        self.resume = resume
        self.job = job
    }

    var method: AnalysisMethod {
        get { AnalysisMethod(rawValue: methodRaw) ?? .keyword }
        set { methodRaw = newValue.rawValue }
    }

    var prep: ApplicationPrep? {
        get {
            guard !prepJSON.isEmpty else { return nil }
            return try? JSONDecoder().decode(ApplicationPrep.self, from: Data(prepJSON.utf8))
        }
        set {
            prepJSON = newValue.flatMap { try? JSONEncoder().encode($0) }.map { String(decoding: $0, as: UTF8.self) } ?? ""
            prepFingerprint = newValue == nil ? "" : inputFingerprint
        }
    }

    /// 지금 이력서·공고 내용으로 만든 지원 준비가 있는지
    var hasCurrentPrep: Bool { !prepJSON.isEmpty && prepFingerprint == inputFingerprint }
}

nonisolated enum AnalysisMethod: String, Codable, Sendable {
    /// 키워드 겹침으로 매긴 1차 점수
    case keyword
    /// AI가 이력서와 공고를 읽고 매긴 점수
    case ai

    var displayName: String {
        switch self {
        case .keyword: "키워드 비교"
        case .ai: "AI 분석"
        }
    }
}
