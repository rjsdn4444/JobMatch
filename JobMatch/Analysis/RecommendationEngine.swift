import CryptoKit
import Foundation
import Observation
import SwiftData

struct AnalysisReport: Equatable {
    var finishedAt: Date
    var keywordScoredCount: Int
    var aiAnalyzedCount: Int
    /// AI를 쓸 수 없을 때 이유 (기기 미지원 등)
    var aiUnavailableReason: String?
    var errors: [String]
    /// 지원 준비를 미리 만든 공고 수
    var preparedCount: Int = 0
    /// 상세 본문을 새로 읽은 공고 수
    var detailFetchedCount: Int = 0
}

struct AnalyzerUnavailableError: LocalizedError {
    var reason: String
    var errorDescription: String? { reason }
}

/// 이력서와 공고를 비교해 추천(Recommendation)을 만든다.
///
/// 1. 모든 공고 × 모든 이력서를 키워드로 빠르게 점수 매김
/// 2. 이력서마다 키워드 점수 상위 N개만 AI가 자세히 분석
/// 3. 이력서·공고 내용이 그대로면 이미 끝난 AI 분석은 다시 하지 않음
/// 4. 점수 상위 공고와 북마크한 공고는 지원 준비 체크리스트까지 미리 만듦
@Observable
final class RecommendationEngine {
    /// 추천 목록에 보여줄 최소 점수
    static let minimumRecommendedScore = 50
    /// 키워드 점수가 이보다 낮으면 AI 분석을 하지 않는다 (직무가 아예 다른 공고)
    static let minimumKeywordScoreForAI = 15
    static let aiLimitKey = "analysis.aiLimitPerResume"
    static let defaultAILimit = 20
    /// 지원 준비는 추천 목록에 드는 공고(이 점수 이상) 중 상위 몇 건만 미리 만든다 (북마크한 공고는 점수와 상관없이)
    static let autoPrepMinimumScore = minimumRecommendedScore
    /// 한 번 분석할 때 미리 만드는 지원 준비 수 (온디바이스 모델이 느려서 제한)
    static let autoPrepLimit = 5
    /// 한 번 분석할 때 상세 페이지를 새로 읽는 공고 수
    static let detailFetchLimit = 40
    /// 점수 계산 방식이 바뀌면 올린다. 지문에 들어가서 기존 AI 분석을 한 번 다시 하게 한다.
    static let analysisVersion = "2"

    private(set) var isAnalyzing = false
    /// AI 분석 진행 상황 (완료, 전체)
    private(set) var progress: (done: Int, total: Int)?
    private(set) var lastReport: AnalysisReport?
    /// 지금 지원 준비를 만드는 중인 추천
    private(set) var preparing: Set<PersistentIdentifier> = []

    var analyzer: any MatchAnalyzer = FoundationModelAnalyzer()
    /// 상위 공고의 상세 본문을 읽는다. 개인용 공개 페이지 수집이 켜져 있을 때만 쓴다.
    var detailFetcher: (any JobDetailFetching)? = JobDetailFetcher()
    var detailDelay: Duration = WebPage.politeDelay
    var defaults: UserDefaults = .standard

    var aiLimitPerResume: Int {
        let value = defaults.integer(forKey: Self.aiLimitKey)
        return value > 0 ? value : Self.defaultAILimit
    }

    func analyze(in context: ModelContext, now: Date = .now) async {
        guard !isAnalyzing else { return }
        isAnalyzing = true
        progress = nil
        defer {
            isAnalyzing = false
            progress = nil
        }

        var errors: [String] = []
        let resumes: [Resume]
        let jobs: [JobPosting]
        do {
            resumes = try context.fetch(FetchDescriptor<Resume>())
                .filter { !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            jobs = try context.fetch(FetchDescriptor<JobPosting>(predicate: #Predicate { !$0.isHidden }))
        } catch {
            lastReport = AnalysisReport(finishedAt: now, keywordScoredCount: 0, aiAnalyzedCount: 0,
                                        aiUnavailableReason: nil, errors: [error.localizedDescription])
            return
        }

        // 0단계: 이미지 읽기를 새로 켰으면, 이미 AI 분석이 끝난 이미지 공고도 본문을 읽는다.
        // 본문이 생기면 공고 내용이 바뀐 것이라 1단계에서 자연히 다시 분석 대상이 된다.
        let detailsEnabled = analyzer.availability.isAvailable && detailFetcher != nil
            && SearchSettings.webSourcesEnabled(defaults: defaults)
        let readImages = SearchSettings.imageReadingEnabled(defaults: defaults)
        var detailFetched = 0
        if detailsEnabled, readImages {
            let analyzed = jobs.filter { job in
                (job.recommendations ?? []).contains { $0.method == .ai } && job.detailCheckedAt != nil
            }
            detailFetched += await fetchDetails(for: analyzed, readImages: true, now: now)
        }

        // 1단계: 키워드 점수
        var keywordScored = 0
        var aiQueue: [(resume: Resume, recommendation: Recommendation, keywordScore: Int)] = []

        for resume in resumes {
            var existing: [PersistentIdentifier: Recommendation] = [:]
            for recommendation in resume.recommendations ?? [] {
                guard let job = recommendation.job else { continue }
                existing[job.persistentModelID] = recommendation
            }

            var candidates: [(recommendation: Recommendation, keywordScore: Int)] = []
            for job in jobs {
                let fingerprint = Self.fingerprint(for: resume, job: job)
                let current = existing[job.persistentModelID]

                // 내용이 그대로인 AI 분석은 유지
                if let current, current.method == .ai, current.inputFingerprint == fingerprint {
                    continue
                }

                let result = KeywordScorer.score(resumeText: resume.content, jobTitle: job.title, jobSummary: job.keywordText)
                keywordScored += 1

                guard result.score > 0 || current != nil else { continue }
                let recommendation = current ?? {
                    let new = Recommendation(score: 0, reasons: "", resume: resume, job: job)
                    context.insert(new)
                    return new
                }()
                recommendation.score = result.score
                recommendation.reasons = result.matched.isEmpty ? "" : "일치 키워드: " + result.matched.prefix(8).joined(separator: ", ")
                recommendation.gaps = result.missing.isEmpty ? "" : "공고에만 있는 키워드: " + result.missing.prefix(6).joined(separator: ", ")
                recommendation.method = .keyword
                recommendation.inputFingerprint = fingerprint
                recommendation.createdAt = now

                if result.score >= Self.minimumKeywordScoreForAI {
                    candidates.append((recommendation, result.score))
                }
            }

            let top = candidates
                .sorted { $0.keywordScore > $1.keywordScore }
                .prefix(aiLimitPerResume)
            aiQueue += top.map { (resume, $0.recommendation, $0.keywordScore) }
        }
        try? context.save()

        // 1.5단계: AI가 볼 공고는 상세 본문을 읽어 둔다
        if detailsEnabled {
            let queued = aiQueue.compactMap(\.recommendation.job)
            detailFetched += await fetchDetails(for: queued, readImages: readImages, now: now)
            try? context.save()
        }

        // 2단계: AI 상세 분석
        var aiAnalyzed = 0
        let availability = analyzer.availability
        var unavailableReason: String?
        if case .unavailable(let reason) = availability {
            unavailableReason = reason
        } else if !aiQueue.isEmpty {
            progress = (0, aiQueue.count)
            var profiles: [PersistentIdentifier: String] = [:]

            for (index, item) in aiQueue.enumerated() {
                guard let job = item.recommendation.job else { continue }
                do {
                    let profile: String
                    if let cached = profiles[item.resume.persistentModelID] {
                        profile = cached
                    } else {
                        profile = try await resumeProfile(for: item.resume)
                        profiles[item.resume.persistentModelID] = profile
                    }

                    let result = try await analyzer.assess(profile: profile, job: job.snapshot)
                    item.recommendation.score = Self.blendedScore(ai: result.score, keyword: item.keywordScore)
                    item.recommendation.reasons = result.reasons.joined(separator: "\n")
                    item.recommendation.gaps = result.gaps.joined(separator: "\n")
                    item.recommendation.method = .ai
                    item.recommendation.createdAt = now
                    aiAnalyzed += 1
                } catch {
                    // 하나가 실패해도 나머지는 계속. 실패한 공고는 키워드 점수로 남는다.
                    let message = "\(job.company) \(job.title): \(error.localizedDescription)"
                    if errors.count < 5 { errors.append(message) }
                }
                progress = (index + 1, aiQueue.count)
                // 오래 걸리므로 중간중간 저장해서 화면에 결과가 바로 보이게 한다
                if (index + 1) % 5 == 0 { try? context.save() }
            }
        }

        // 3단계: 지원 준비
        var prepared = 0
        if availability.isAvailable {
            try? context.save()
            for recommendation in Self.prepCandidates((try? context.fetch(FetchDescriptor<Recommendation>())) ?? []) {
                do {
                    try await makePrep(for: recommendation)
                    prepared += 1
                } catch {
                    if errors.count < 5 { errors.append("지원 준비: \(error.localizedDescription)") }
                }
            }
        }

        do {
            try context.save()
        } catch {
            errors.append(error.localizedDescription)
        }

        lastReport = AnalysisReport(
            finishedAt: now,
            keywordScoredCount: keywordScored,
            aiAnalyzedCount: aiAnalyzed,
            aiUnavailableReason: unavailableReason,
            errors: errors,
            preparedCount: prepared,
            detailFetchedCount: detailFetched
        )
    }

    /// 상세 본문을 아직 안 읽었거나, 글이 없던 공고를 이미지 읽기를 켠 뒤 다시 보지 않은 공고만 읽는다.
    /// 새로 본문을 얻은 공고 수를 돌려준다.
    private func fetchDetails(for jobs: [JobPosting], readImages: Bool, now: Date) async -> Int {
        guard let detailFetcher else { return 0 }
        var seen = Set<PersistentIdentifier>()
        let targets = jobs.filter { job in
            let needsText = job.detailCheckedAt == nil
            let needsImages = readImages && job.detailText.isEmpty && job.detailImagesCheckedAt == nil
            return (needsText || needsImages) && seen.insert(job.persistentModelID).inserted
        }
        .prefix(Self.detailFetchLimit)

        var fetched = 0
        for (index, job) in targets.enumerated() {
            if index > 0 { try? await Task.sleep(for: detailDelay) }
            do {
                if let text = try await detailFetcher.detailText(source: job.source, externalID: job.externalID, readImages: readImages) {
                    job.detailText = text
                    fetched += 1
                }
                job.detailCheckedAt = now
                if readImages { job.detailImagesCheckedAt = now }
                // 본문이 바뀌었으니 곧 분석할 추천의 지문을 새로 맞춘다.
                // 이미 끝난 AI 분석은 그대로 두어 다음에 본문을 보고 다시 분석하게 한다.
                for recommendation in job.recommendations ?? [] where recommendation.method == .keyword {
                    guard let resume = recommendation.resume else { continue }
                    recommendation.inputFingerprint = Self.fingerprint(for: resume, job: job)
                }
            } catch {
                // 읽지 못하면 검색 결과 정보만으로 분석한다. 다음 분석 때 다시 시도한다.
                continue
            }
        }
        return fetched
    }

    /// 지원 준비를 미리 만들 추천: AI 분석을 마친 것 중 북마크했거나 점수가 높은 것, 북마크 먼저
    static func prepCandidates(_ recommendations: [Recommendation]) -> [Recommendation] {
        let eligible = recommendations.filter { recommendation in
            guard let job = recommendation.job, !job.isHidden, recommendation.resume != nil,
                  recommendation.method == .ai, !recommendation.hasCurrentPrep
            else { return false }
            return job.isBookmarked || recommendation.score >= autoPrepMinimumScore
        }
        let sorted = eligible.sorted { a, b in
            let aBookmarked = a.job?.isBookmarked == true, bBookmarked = b.job?.isBookmarked == true
            if aBookmarked != bBookmarked { return aBookmarked }
            return a.score > b.score
        }
        return Array(sorted.prefix(autoPrepLimit))
    }

    /// 공고 화면에서 직접 지원 준비를 만든다(다시 만든다).
    func prepare(_ recommendation: Recommendation, in context: ModelContext) async throws {
        let id = recommendation.persistentModelID
        guard !preparing.contains(id) else { return }
        if case .unavailable(let reason) = analyzer.availability {
            throw AnalyzerUnavailableError(reason: reason)
        }
        preparing.insert(id)
        defer { preparing.remove(id) }
        try await makePrep(for: recommendation)
        try context.save()
    }

    private func makePrep(for recommendation: Recommendation) async throws {
        guard let resume = recommendation.resume, let job = recommendation.job else { return }
        let profile = try await resumeProfile(for: resume)
        recommendation.prep = try await analyzer.prepare(profile: profile, job: job.snapshot)
    }

    /// 이력서 프로필은 내용이 바뀔 때만 새로 만든다.
    private func resumeProfile(for resume: Resume) async throws -> String {
        let fingerprint = Self.fingerprint(resume.content)
        if resume.profileFingerprint == fingerprint, !resume.profileSummary.isEmpty {
            return resume.profileSummary
        }
        let profile = try await analyzer.summarizeResume(resume.content)
        resume.profileSummary = profile
        resume.profileFingerprint = fingerprint
        return profile
    }

    static func fingerprint(for resume: Resume, job: JobPosting) -> String {
        fingerprint(resume.content, job.analysisText, analysisVersion)
    }

    /// AI 점수에 키워드 점수를 조금 섞는다. AI 점수가 같은 공고끼리도 순위가 갈리게 한다.
    nonisolated static func blendedScore(ai: Int, keyword: Int) -> Int {
        let value = Double(min(100, max(0, ai))) * 0.9 + Double(min(100, max(0, keyword))) * 0.1
        return Int(value.rounded())
    }

    /// 실행할 때마다 같은 값이 나오는 내용 지문 (Swift의 hashValue는 실행마다 달라서 쓰지 않는다)
    nonisolated static func fingerprint(_ parts: String...) -> String {
        let digest = SHA256.hash(data: Data(parts.joined(separator: "\u{1F}").utf8))
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}
