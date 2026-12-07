import Foundation
import FoundationModels

/// AI에 넘기는 공고 정보 (SwiftData 객체를 다른 스레드로 넘기지 않기 위한 복사본)
nonisolated struct JobSnapshot: Sendable, Equatable {
    var title: String
    var company: String
    var location: String = ""
    var employmentType: String = ""
    var experienceLevel: String = ""
    var summary: String = ""
    /// 상세 페이지 본문 (있을 때만)
    var detail: String = ""
}

nonisolated struct MatchAssessmentResult: Sendable, Equatable {
    var score: Int
    var reasons: [String]
    var gaps: [String]
}

/// 공고 하나에 지원하기 전에 할 일. 이력서·자기소개서·면접 준비용 체크리스트.
nonisolated struct ApplicationPrep: Codable, Sendable, Equatable {
    /// 이력서 앞부분에 드러낼 키워드 (지원자가 실제로 가진 것만)
    var keywords: [String] = []
    /// 이 공고에 맞춰 강조할 경험
    var highlights: [String] = []
    /// 예상 면접 질문
    var questions: [String] = []
    /// 지원 전에 확인하거나 보완할 점
    var checks: [String] = []

    var isEmpty: Bool { keywords.isEmpty && highlights.isEmpty && questions.isEmpty && checks.isEmpty }
}

nonisolated enum AnalyzerAvailability: Equatable, Sendable {
    case available
    case unavailable(String)

    var isAvailable: Bool { self == .available }
}

/// 이력서–공고 상세 분석기. 지금은 Apple 온디바이스 모델, 나중에 Claude 등을 추가할 수 있다.
nonisolated protocol MatchAnalyzer: Sendable {
    var availability: AnalyzerAvailability { get }
    /// 긴 이력서를 짧은 프로필로 줄인다. 공고마다 이력서 전문을 넣지 않기 위해 한 번만 만든다.
    func summarizeResume(_ text: String) async throws -> String
    func assess(profile: String, job: JobSnapshot) async throws -> MatchAssessmentResult
    /// 지원 준비 체크리스트를 만든다.
    func prepare(profile: String, job: JobSnapshot) async throws -> ApplicationPrep
}

// MARK: - Apple 온디바이스 모델

@Generable
nonisolated struct ResumeProfile {
    @Guide(description: "총 경력 연차. 예: '경력 3년', '신입'. 알 수 없으면 '불명'")
    var experience: String

    @Guide(description: "맡아 온 직무나 역할", .maximumCount(4))
    var roles: [String]

    @Guide(description: "다룰 줄 아는 기술, 도구, 언어. 이력서에 적힌 그대로", .maximumCount(15))
    var skills: [String]

    @Guide(description: "대표 성과나 경험을 한 문장씩", .maximumCount(4))
    var highlights: [String]

    var text: String {
        """
        경력: \(experience)
        직무: \(roles.joined(separator: ", "))
        기술: \(skills.joined(separator: ", "))
        주요 경험:
        \(highlights.map { "- \($0)" }.joined(separator: "\n"))
        """
    }
}

@Generable
nonisolated struct MatchAssessment {
    @Guide(description: "직무 일치도 0~10. 공고 직무와 지원자가 해 온 직무가 같으면 9~10, 가까우면 5~8, 다르면 0~3", .range(0...10))
    var roleFit: Int

    @Guide(description: "업무·역량 일치도 0~10. 공고의 담당업무와 자격요건 중 지원자 경험으로 증명되는 비율. 대부분이면 8~10, 절반이면 5, 거의 없으면 0~2", .range(0...10))
    var skillFit: Int

    @Guide(description: "조건 충족도 0~10. 경력 연차·고용 형태·학력·우대사항 등. 이미 계산된 경력 판정을 그대로 따른다", .range(0...10))
    var conditionFit: Int

    @Guide(description: "지원자에게 유리한 근거만. 지원자 경험과 공고 요구가 겹치는 부분을 한 문장씩", .maximumCount(3))
    var reasons: [String]

    @Guide(description: "부족한 점, 조건 미달, 지원 전에 확인할 점을 한 문장씩. 서로 다른 내용만", .maximumCount(2))
    var gaps: [String]

    /// 세 항목을 0~100점으로 합친다 (직무 40%, 업무·역량 40%, 조건 20%)
    var score: Int { Self.combinedScore(roleFit: roleFit, skillFit: skillFit, conditionFit: conditionFit) }

    static func combinedScore(roleFit: Int, skillFit: Int, conditionFit: Int) -> Int {
        let clamp = { (value: Int) in min(10, max(0, value)) }
        return clamp(roleFit) * 4 + clamp(skillFit) * 4 + clamp(conditionFit) * 2
    }
}

@Generable
nonisolated struct ApplicationPrepDraft {
    @Guide(description: "공고가 요구하는 것 중 지원자 프로필에도 실제로 있는 기술이나 경험. 이력서 앞부분에 드러내면 좋은 단어", .maximumCount(6))
    var keywords: [String]

    @Guide(description: "이 공고에 맞춰 이력서와 자기소개서에서 강조할 지원자의 경험을 한 문장씩. 프로필에 있는 경험만", .maximumCount(3))
    var highlights: [String]

    @Guide(description: "이 공고 면접에서 나올 만한 질문. 지원자의 경험과 공고 요구를 연결한 질문을 한 문장씩", .maximumCount(3))
    var questions: [String]

    @Guide(description: "지원 전에 확인하거나 보완할 점. 경력 조건, 부족한 기술 등을 한 문장씩", .maximumCount(2))
    var checks: [String]
}

nonisolated struct FoundationModelAnalyzer: MatchAnalyzer {
    /// 온디바이스 모델은 한 번에 넣을 수 있는 글 길이가 짧아서 이력서를 잘라서 넣는다.
    static let maxResumeCharacters = 3000
    /// 공고 상세 본문은 앞부분만 넣는다 (담당업무·자격요건이 대개 앞에 있다)
    static let maxDetailCharacters = 1500

    var availability: AnalyzerAvailability {
        switch SystemLanguageModel.default.availability {
        case .available:
            return .available
        case .unavailable(.deviceNotEligible):
            return .unavailable("이 기기는 Apple Intelligence를 지원하지 않아요.")
        case .unavailable(.appleIntelligenceNotEnabled):
            return .unavailable("설정에서 Apple Intelligence를 켜야 해요.")
        case .unavailable(.modelNotReady):
            return .unavailable("AI 모델을 내려받는 중이에요. 잠시 후 다시 시도해 주세요.")
        case .unavailable:
            return .unavailable("AI 모델을 사용할 수 없어요.")
        }
    }

    func summarizeResume(_ text: String) async throws -> String {
        let limit = Self.maxResumeCharacters
        do {
            return try await summarize(String(text.prefix(limit)))
        } catch where text.count > limit / 2 {
            // 대부분 글이 길어서 생기는 실패라 절반으로 줄여 한 번 더 시도한다.
            // (전용 오류 타입은 OS 버전마다 달라서 오류 종류로 구분하지 않는다)
            return try await summarize(String(text.prefix(limit / 2)))
        }
    }

    private func summarize(_ text: String) async throws -> String {
        let session = LanguageModelSession(instructions: """
            너는 이력서를 요약하는 커리어 코치다. 이력서에 실제로 적힌 내용만 사용하고, \
            없는 경력이나 기술을 지어내지 않는다. 한국어로 짧게 쓴다.
            """)
        let response = try await session.respond(
            to: "다음 이력서를 요약해 줘.\n\n\(text)",
            generating: ResumeProfile.self,
            options: GenerationOptions(samplingMode: .greedy)
        )
        return response.content.text
    }

    func assess(profile: String, job: JobSnapshot) async throws -> MatchAssessmentResult {
        let verdict = ExperienceCheck.verdict(
            candidateYears: ExperienceCheck.candidateYears(in: Self.experienceLine(in: profile)),
            requiredYears: ExperienceCheck.requiredMinimumYears(job.experienceLevel)
        )
        let result = try await generateAssessment(profile: profile, job: job, verdict: verdict)
        return ExperienceCheck.adjust(result, verdict: verdict)
    }

    /// 프로필의 "경력: ..." 줄 (다른 줄의 연도·숫자를 경력으로 오인하지 않도록)
    static func experienceLine(in profile: String) -> String {
        profile.components(separatedBy: .newlines).first { $0.hasPrefix("경력:") } ?? ""
    }

    private func generateAssessment(profile: String, job: JobSnapshot, verdict: ExperienceCheck.Verdict) async throws -> MatchAssessmentResult {
        let session = LanguageModelSession(instructions: """
            너는 채용 적합도를 평가하는 커리어 코치다. 지원자 프로필과 채용공고를 비교해 세 항목을 각각 0~10점으로 매긴다.
            - roleFit: 직무 일치도
            - skillFit: 공고의 담당업무·자격요건 중 지원자 경험으로 증명되는 정도
            - conditionFit: 경력 연차·고용 형태·학력 등 조건 충족도
            공고마다 다르게 판단한다. 상세 본문에 적힌 담당업무와 자격요건을 하나씩 지원자 경험과 대조하고, \
            확인되지 않는 요구가 많을수록 skillFit을 낮춘다. 모든 공고에 같은 점수를 주지 않는다.
            reasons에는 지원자에게 유리한 근거만 쓴다. 유리한 근거가 없으면 빈 배열로 둔다.
            부족한 점, 조건 미달, 확인할 점은 gaps에만 쓰고, 같은 내용을 두 번 쓰지 않는다.
            공고 정보가 짧으면 직무명과 키워드를 중심으로 판단하고, 근거 없는 내용은 만들지 않는다.
            모든 문장은 한국어로 짧게 쓴다.
            """)

        let prompt = Self.jobPrompt(profile: profile, job: job, verdict: verdict)

        let response = try await session.respond(
            to: prompt,
            generating: MatchAssessment.self,
            options: GenerationOptions(samplingMode: .greedy)
        )
        let result = response.content
        return MatchAssessmentResult(
            score: min(100, max(0, result.score)),
            reasons: Self.cleaned(result.reasons),
            gaps: Self.cleaned(result.gaps)
        )
    }

    func prepare(profile: String, job: JobSnapshot) async throws -> ApplicationPrep {
        let verdict = ExperienceCheck.verdict(
            candidateYears: ExperienceCheck.candidateYears(in: Self.experienceLine(in: profile)),
            requiredYears: ExperienceCheck.requiredMinimumYears(job.experienceLevel)
        )
        let session = LanguageModelSession(instructions: """
            너는 지원 준비를 돕는 커리어 코치다. 지원자 프로필과 채용공고를 보고 지원 전에 할 일을 정리한다.
            지원자 프로필에 실제로 적힌 경험과 기술만 사용하고, 없는 경험이나 성과를 지어내지 않는다.
            공고 정보가 짧으면 직무명과 키워드를 중심으로 쓴다. 모든 문장은 한국어로 짧게 쓴다.
            """)
        let response = try await session.respond(
            to: Self.jobPrompt(profile: profile, job: job, verdict: verdict),
            generating: ApplicationPrepDraft.self,
            options: GenerationOptions(samplingMode: .greedy)
        )
        let draft = response.content
        return ApplicationPrep(
            keywords: Self.grounded(Self.cleaned(draft.keywords), in: profile),
            highlights: Self.cleaned(draft.highlights),
            questions: Self.cleaned(draft.questions),
            checks: Self.cleaned(draft.checks)
        )
    }

    static func jobPrompt(profile: String, job: JobSnapshot, verdict: ExperienceCheck.Verdict) -> String {
        """
        [지원자 프로필]
        \(profile)

        [채용공고]
        제목: \(job.title)
        회사: \(job.company)
        경력 조건: \(job.experienceLevel.isEmpty ? "정보 없음" : job.experienceLevel)
        경력 조건 판정(이미 계산된 결과이니 그대로 따를 것): \(verdict.promptText)
        고용 형태: \(job.employmentType.isEmpty ? "정보 없음" : job.employmentType)
        지역: \(job.location.isEmpty ? "정보 없음" : job.location)
        요약:
        \(job.summary.isEmpty ? "정보 없음" : String(job.summary.prefix(600)))
        \(job.detail.isEmpty ? "" : "상세 본문:\n" + String(job.detail.prefix(Self.maxDetailCharacters)))
        """
    }

    /// 프로필에 실제로 나오는 키워드만 남긴다. (모델이 공고 키워드를 지원자 것처럼 쓰는 것을 막는다)
    static func grounded(_ keywords: [String], in profile: String) -> [String] {
        let haystack = profile.lowercased()
        return keywords.filter { haystack.contains($0.lowercased()) }
    }

    /// 빈 문장과 같은 문장 반복을 제거
    static func cleaned(_ sentences: [String]) -> [String] {
        var seen = Set<String>()
        return sentences
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}
