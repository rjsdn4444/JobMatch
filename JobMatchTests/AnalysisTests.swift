import Foundation
import SwiftData
import Testing
@testable import JobMatch

private let backendResume = """
백엔드 개발자 경력 3년
Kotlin, Spring Boot, MySQL, AWS, Redis
결제 API 개발 및 운영
"""

@Suite("키워드 점수")
struct KeywordScorerTests {
    @Test func scoresOverlapWithWeights() {
        let result = KeywordScorer.score(
            resumeText: backendResume,
            jobTitle: "백엔드 개발자 (Kotlin/Spring)",
            jobSummary: "직무: 백엔드/서버개발\n키워드: Kotlin, Spring Boot, Kafka"
        )
        #expect(result.matched.contains("kotlin"))
        #expect(result.matched.contains("spring"))
        #expect(result.missing.contains("kafka"))
        #expect(result.score > 50)
    }

    @Test func unrelatedJobScoresZero() {
        let result = KeywordScorer.score(
            resumeText: backendResume,
            jobTitle: "iOS 앱 개발자",
            jobSummary: "키워드: Swift, SwiftUI, UIKit"
        )
        #expect(result.score == 0)
    }

    @Test func ignoresEducationAndClosingLinesAndGenericWords() {
        let result = KeywordScorer.score(
            resumeText: "개발자 학력무관 상시",
            jobTitle: "개발자 채용",
            jobSummary: "학력: 학력무관\n마감: 상시"
        )
        #expect(result.score == 0)
        #expect(result.matched.isEmpty)
    }

    @Test func shortEnglishTermsNeedWordBoundary() {
        #expect(!KeywordScorer.contains("go", in: "google cloud"))
        #expect(KeywordScorer.contains("go", in: "go, kotlin"))
        #expect(KeywordScorer.contains("c++", in: "c++ 개발"))
        #expect(KeywordScorer.terms(in: "Node.js, C#, C++") == ["node.js", "c#", "c++"])
    }
}

@Suite("경력 판정")
struct ExperienceCheckTests {
    @Test(arguments: [
        ("경력: 경력 3년 2개월", 3 + 2.0 / 12),
        ("경력: 5년", 5.0),
        ("경력: 신입", 0.0),
        ("경력: 8개월", 8.0 / 12),
    ])
    func parsesCandidateYears(text: String, expected: Double) throws {
        let years = try #require(ExperienceCheck.candidateYears(in: text))
        #expect(abs(years - expected) < 0.01)
    }

    @Test func ignoresCalendarYears() {
        #expect(ExperienceCheck.candidateYears(in: "2022년 입사") == nil)
    }

    @Test(arguments: [
        ("경력 3~7년", 3.0 as Double?),
        ("경력 7년 이상", 7.0),
        ("신입", 0.0),
        ("신입~경력 3년", 0.0),
        ("경력무관", nil),
        ("", nil),
    ])
    func parsesRequiredYears(level: String, expected: Double?) {
        #expect(ExperienceCheck.requiredMinimumYears(level) == expected)
    }

    @Test func verdicts() {
        #expect(ExperienceCheck.verdict(candidateYears: 3.17, requiredYears: 3) == .met)
        #expect(ExperienceCheck.verdict(candidateYears: 2.95, requiredYears: 3) == .met)
        #expect(ExperienceCheck.verdict(candidateYears: 3, requiredYears: 7) == .short(years: 4))
        #expect(ExperienceCheck.verdict(candidateYears: nil, requiredYears: 3) == .unknown)
    }

    @Test func capsScoreWhenFarShort() {
        let result = MatchAssessmentResult(score: 70, reasons: ["Java 경험 일치", "경력 연차 부족"], gaps: ["팀 리딩 경험 확인"])
        let adjusted = ExperienceCheck.adjust(result, verdict: .short(years: 4))
        #expect(adjusted.score == 50)
        #expect(adjusted.reasons == ["Java 경험 일치"])
    }

    @Test func removesWrongShortfallClaimWhenMet() {
        let result = MatchAssessmentResult(score: 75, reasons: ["Kotlin 일치"], gaps: ["경력 3년 조건을 충족하지 못함", "Kafka 경험 없음"])
        let adjusted = ExperienceCheck.adjust(result, verdict: .met)
        #expect(adjusted.gaps == ["Kafka 경험 없음"])
        #expect(adjusted.score == 75)
    }
}

// MARK: - 추천 엔진

private actor CallLog {
    var summaries = 0
    var assessed: [String] = []
    var prepared: [String] = []
    var details: [String] = []
    func summarized() { summaries += 1 }
    func sawDetail(_ detail: String) { details.append(detail) }
    func prepared(_ title: String) { prepared.append(title) }
    func assessed(_ title: String) { assessed.append(title) }
}

private struct StubAnalyzer: MatchAnalyzer {
    var availability: AnalyzerAvailability = .available
    var failingTitle: String?
    var score = 88
    let log = CallLog()

    func summarizeResume(_ text: String) async throws -> String {
        await log.summarized()
        return "경력: 3년\n기술: Kotlin"
    }

    func assess(profile: String, job: JobSnapshot) async throws -> MatchAssessmentResult {
        if job.title == failingTitle { throw JobProviderError.server("모델 오류") }
        await log.assessed(job.title)
        await log.sawDetail(job.detail)
        return MatchAssessmentResult(score: score, reasons: ["Kotlin 일치"], gaps: ["Kafka 확인"])
    }

    func prepare(profile: String, job: JobSnapshot) async throws -> ApplicationPrep {
        await log.prepared(job.title)
        return ApplicationPrep(keywords: ["Kotlin"], highlights: ["주문 API 개발"], questions: ["트래픽 대응 경험은?"], checks: ["Kafka 경험 확인"])
    }
}

private actor FetchLog {
    var count = 0
    var readImages: [Bool] = []
    func fetched(readImages flag: Bool) { count += 1; readImages.append(flag) }
}

private struct StubDetailFetcher: JobDetailFetching {
    var text: String?
    let log = FetchLog()
    func detailText(source: JobSource, externalID: String, readImages: Bool) async throws -> String? {
        await log.fetched(readImages: readImages)
        return text
    }
}

@Suite("추천 엔진")
@MainActor
struct RecommendationEngineTests {
    private let context: ModelContext
    private let defaults: UserDefaults

    init() throws {
        let container = try ModelContainer(
            for: Resume.self, JobPosting.self, Recommendation.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
        context = ModelContext(container)
        let name = "RecommendationEngineTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
    }

    @discardableResult
    private func addJob(_ title: String, summary: String) -> JobPosting {
        let job = JobPosting(source: .saramin, externalID: UUID().uuidString, title: title, company: "회사", summary: summary)
        context.insert(job)
        return job
    }

    private func makeEngine(_ analyzer: StubAnalyzer, limit: Int = 20) -> RecommendationEngine {
        defaults.set(limit, forKey: RecommendationEngine.aiLimitKey)
        let engine = RecommendationEngine()
        engine.analyzer = analyzer
        engine.defaults = defaults
        engine.detailFetcher = nil
        engine.detailDelay = .zero
        return engine
    }

    private func recommendations() throws -> [Recommendation] {
        try context.fetch(FetchDescriptor<Recommendation>())
    }

    @Test func scoresByKeywordThenAnalyzesTopWithAI() async throws {
        context.insert(Resume(title: "백엔드", content: backendResume))
        addJob("백엔드 개발자", summary: "키워드: Kotlin, Spring Boot, MySQL")
        addJob("서버 개발자", summary: "키워드: Kotlin, Kafka, Go, Rust")
        addJob("iOS 개발자", summary: "키워드: Swift, SwiftUI")
        let analyzer = StubAnalyzer()
        let engine = makeEngine(analyzer, limit: 1)

        await engine.analyze(in: context)

        // iOS는 겹치는 키워드가 없어 추천 자체를 만들지 않는다
        let recs = try recommendations()
        #expect(recs.count == 2)
        // 이력서당 1건만 AI 분석 → 키워드 점수가 가장 높은 공고
        #expect(await analyzer.log.assessed == ["백엔드 개발자"])
        let ai = try #require(recs.first { $0.method == .ai })
        #expect(ai.job?.title == "백엔드 개발자")
        // AI 88점에 키워드 점수가 10% 섞인다
        #expect((79...89).contains(ai.score))
        #expect(ai.reasons == "Kotlin 일치")
        let keyword = try #require(recs.first { $0.method == .keyword })
        #expect(keyword.reasons.hasPrefix("일치 키워드:"))
        #expect(engine.lastReport?.aiAnalyzedCount == 1)
        #expect(!engine.isAnalyzing)
    }

    @Test func doesNotReanalyzeUnchangedButDoesAfterResumeEdit() async throws {
        let resume = Resume(title: "백엔드", content: backendResume)
        context.insert(resume)
        addJob("백엔드 개발자", summary: "키워드: Kotlin, Spring Boot")
        let analyzer = StubAnalyzer()
        let engine = makeEngine(analyzer)

        await engine.analyze(in: context)
        await engine.analyze(in: context)
        #expect(await analyzer.log.assessed.count == 1)
        #expect(await analyzer.log.summaries == 1)

        resume.content += "\nKafka 운영 경험"
        await engine.analyze(in: context)
        #expect(await analyzer.log.assessed.count == 2)
        #expect(await analyzer.log.summaries == 2)
        #expect(try recommendations().count == 1)
    }

    @Test func fallsBackToKeywordsWhenAIUnavailable() async throws {
        context.insert(Resume(title: "백엔드", content: backendResume))
        addJob("백엔드 개발자", summary: "키워드: Kotlin, Spring Boot")
        let analyzer = StubAnalyzer(availability: .unavailable("지원하지 않는 기기"))
        let engine = makeEngine(analyzer)

        await engine.analyze(in: context)

        #expect(try recommendations().allSatisfy { $0.method == .keyword })
        #expect(engine.lastReport?.aiUnavailableReason == "지원하지 않는 기기")
        #expect(await analyzer.log.assessed.isEmpty)
    }

    @Test func oneAIFailureDoesNotStopOthers() async throws {
        context.insert(Resume(title: "백엔드", content: backendResume))
        addJob("백엔드 개발자", summary: "키워드: Kotlin, Spring Boot, MySQL")
        addJob("결제 서버", summary: "키워드: Kotlin, Spring")
        let analyzer = StubAnalyzer(failingTitle: "결제 서버")
        let engine = makeEngine(analyzer)

        await engine.analyze(in: context)

        let recs = try recommendations()
        #expect(recs.first { $0.job?.title == "백엔드 개발자" }?.method == .ai)
        #expect(recs.first { $0.job?.title == "결제 서버" }?.method == .keyword)
        #expect(engine.lastReport?.errors.count == 1)
    }

    @Test func emptyResumesAreSkipped() async throws {
        context.insert(Resume(title: "빈 이력서", content: "   "))
        addJob("백엔드 개발자", summary: "키워드: Kotlin")
        let engine = makeEngine(StubAnalyzer())

        await engine.analyze(in: context)

        #expect(try recommendations().isEmpty)
    }

    @Test func preparesHighScoringJobsAutomaticallyOnce() async throws {
        let resume = Resume(title: "백엔드", content: backendResume)
        context.insert(resume)
        addJob("백엔드 개발자", summary: "키워드: Kotlin, Spring Boot")
        let analyzer = StubAnalyzer()
        let engine = makeEngine(analyzer)

        await engine.analyze(in: context)
        let rec = try #require(try recommendations().first)
        #expect(rec.hasCurrentPrep)
        #expect(rec.prep?.questions == ["트래픽 대응 경험은?"])
        #expect(engine.lastReport?.preparedCount == 1)

        // 내용이 그대로면 다시 만들지 않는다
        await engine.analyze(in: context)
        #expect(await analyzer.log.prepared.count == 1)

        // 이력서가 바뀌면 다시 분석하고 지원 준비도 새로 만든다
        resume.content += "\nKafka 운영 경험"
        await engine.analyze(in: context)
        #expect(await analyzer.log.prepared.count == 2)
    }

    @Test func lowScoringJobsArePreparedOnlyWhenBookmarked() async throws {
        context.insert(Resume(title: "백엔드", content: backendResume))
        addJob("백엔드 개발자", summary: "키워드: Kotlin, Spring Boot")
        let bookmarked = addJob("결제 서버", summary: "키워드: Kotlin, Spring")
        bookmarked.isBookmarked = true
        let analyzer = StubAnalyzer(score: 40)
        let engine = makeEngine(analyzer)

        await engine.analyze(in: context)

        #expect(await analyzer.log.prepared == ["결제 서버"])
    }

    @Test func prepCandidatesPutBookmarksFirstAndAreLimited() throws {
        let resume = Resume(title: "백엔드", content: backendResume)
        context.insert(resume)
        var all: [Recommendation] = []
        for index in 0..<8 {
            let job = addJob("공고 \(index)", summary: "")
            job.isBookmarked = index == 7
            let rec = Recommendation(score: 70 + index, reasons: "", method: .ai, resume: resume, job: job)
            context.insert(rec)
            all.append(rec)
        }
        all[0].method = .keyword  // AI 분석 전이면 제외

        let picked = RecommendationEngine.prepCandidates(all).map { $0.job?.title }
        #expect(picked == ["공고 7", "공고 6", "공고 5", "공고 4", "공고 3"])
    }

    @Test func manualPrepReportsUnavailableModel() async throws {
        let resume = Resume(title: "백엔드", content: backendResume)
        context.insert(resume)
        let rec = Recommendation(score: 40, reasons: "", resume: resume, job: addJob("백엔드", summary: ""))
        context.insert(rec)
        let engine = makeEngine(StubAnalyzer(availability: .unavailable("Apple Intelligence 꺼짐")))

        await #expect(throws: AnalyzerUnavailableError.self) {
            try await engine.prepare(rec, in: context)
        }
        #expect(rec.prep == nil)

        engine.analyzer = StubAnalyzer()
        try await engine.prepare(rec, in: context)
        #expect(rec.hasCurrentPrep)
        #expect(engine.preparing.isEmpty)
    }

    @Test func readsDetailPagesForAITargetsOnce() async throws {
        context.insert(Resume(title: "백엔드", content: backendResume))
        let job = addJob("백엔드 개발자", summary: "키워드: Kotlin, Spring Boot")
        let analyzer = StubAnalyzer()
        let engine = makeEngine(analyzer)
        let fetcher = StubDetailFetcher(text: "담당업무: 결제 API 개발. 자격요건: Kotlin 3년 이상")
        engine.detailFetcher = fetcher

        await engine.analyze(in: context)

        #expect(job.detailText.hasPrefix("담당업무"))
        #expect(job.detailCheckedAt != nil)
        #expect(await analyzer.log.details == [job.detailText])
        #expect(engine.lastReport?.detailFetchedCount == 1)

        // 다시 분석해도 상세 페이지를 또 읽거나 AI 분석을 반복하지 않는다
        await engine.analyze(in: context)
        #expect(await fetcher.log.count == 1)
        #expect(await analyzer.log.assessed.count == 1)
    }

    @Test func skipsDetailPagesWhenPublicPagesAreOff() async throws {
        context.insert(Resume(title: "백엔드", content: backendResume))
        let job = addJob("백엔드 개발자", summary: "키워드: Kotlin, Spring Boot")
        let engine = makeEngine(StubAnalyzer())
        let fetcher = StubDetailFetcher(text: "본문")
        engine.detailFetcher = fetcher
        defaults.set(false, forKey: SearchSettings.webSourcesEnabledKey)

        await engine.analyze(in: context)

        #expect(job.detailCheckedAt == nil)
        #expect(await fetcher.log.count == 0)
    }

    @Test func retriesImageOnlyJobsAfterImageReadingIsTurnedOn() async throws {
        context.insert(Resume(title: "백엔드", content: backendResume))
        let job = addJob("백엔드 개발자", summary: "키워드: Kotlin, Spring Boot")
        let analyzer = StubAnalyzer()
        let engine = makeEngine(analyzer)
        engine.detailFetcher = StubDetailFetcher(text: nil)  // 이미지뿐이라 글이 없음

        await engine.analyze(in: context)
        #expect(job.detailCheckedAt != nil)
        #expect(job.detailImagesCheckedAt == nil)

        defaults.set(true, forKey: SearchSettings.imageReadingEnabledKey)
        let fetcher = StubDetailFetcher(text: "이미지에서 읽은 담당업무와 자격요건")
        engine.detailFetcher = fetcher
        // 이미지로 읽은 본문이 생기면 공고 내용이 바뀐 것이라 다시 분석한다
        await engine.analyze(in: context)

        #expect(await fetcher.log.readImages == [true])
        #expect(job.detailText.hasPrefix("이미지에서"))
        #expect(job.detailImagesCheckedAt != nil)
        #expect(await analyzer.log.assessed.count == 2)

        // 이미 이미지까지 본 공고는 다시 받지 않는다
        await engine.analyze(in: context)
        #expect(await fetcher.log.count == 1)
    }

    @Test func subScoresCombineAndBlendWithKeywords() {
        #expect(MatchAssessment.combinedScore(roleFit: 10, skillFit: 10, conditionFit: 10) == 100)
        #expect(MatchAssessment.combinedScore(roleFit: 9, skillFit: 6, conditionFit: 8) == 76)
        #expect(MatchAssessment.combinedScore(roleFit: 12, skillFit: -1, conditionFit: 5) == 50)
        #expect(RecommendationEngine.blendedScore(ai: 80, keyword: 20) == 74)
        #expect(RecommendationEngine.blendedScore(ai: 80, keyword: 60) == 78)
    }

    @Test func prepKeywordsMustAppearInProfile() {
        let kept = FoundationModelAnalyzer.grounded(["Kotlin", "kafka", "Go"], in: "기술: Kotlin, Kafka")
        #expect(kept == ["Kotlin", "kafka"])
    }

    @Test func fingerprintIsStable() {
        let a = RecommendationEngine.fingerprint("이력서", "공고")
        #expect(a == RecommendationEngine.fingerprint("이력서", "공고"))
        #expect(a != RecommendationEngine.fingerprint("이력서", "공고2"))
        #expect(a != RecommendationEngine.fingerprint("이력서공", "고"))
        #expect(a.count == 16)
    }
}
