import Foundation

/// 이력서와 공고의 키워드 겹침으로 빠르게 점수를 매긴다.
/// 모든 공고에 대해 돌리는 1차 필터라 가볍고 결정적이어야 한다.
nonisolated enum KeywordScorer {
    struct Result: Equatable, Sendable {
        /// 0–100
        var score: Int
        /// 이력서에도 있는 공고 키워드 (가중치 높은 순)
        var matched: [String]
        /// 공고에만 있는 키워드
        var missing: [String]
    }

    /// 공고 요약에서 점수에 쓰지 않는 줄 (학력, 마감 방식)
    private static let ignoredSummaryLabels: Set<String> = ["학력", "마감"]
    /// 요약에서 가중치를 높게 줄 줄 (직무, 키워드)
    private static let strongSummaryLabels: Set<String> = ["직무", "키워드"]

    /// 어느 공고에나 흔해서 적합도를 구분하지 못하는 단어
    private static let stopwords: Set<String> = [
        "채용", "모집", "신입", "경력", "경력직", "정규직", "계약직", "인턴", "전환형",
        "담당", "담당자", "및", "등", "외", "우대", "가능", "직원", "사원", "주임", "대리",
        "과장", "팀장", "전문", "업무", "관련", "분야", "회사", "기업", "주식회사", "주",
        "급구", "년", "이상", "이하", "무관", "공고", "구인", "인재", "명", "합니다",
        "모십니다", "찾습니다", "구합니다", "the", "and", "for", "with", "of", "in", "to",
        // 직군 전반에 흔한 단어 (기술·직무를 구분하지 못함)
        "개발자", "개발", "엔지니어", "engineer", "developer", "시니어", "주니어", "senior", "junior",
    ]

    static func score(resumeText: String, jobTitle: String, jobSummary: String) -> Result {
        let resume = resumeText.lowercased()

        // (키워드, 가중치) — 같은 단어가 여러 곳에 나오면 가장 높은 가중치만
        var weights: [String: Double] = [:]
        var order: [String] = []
        func add(_ text: String, weight: Double) {
            for term in terms(in: text) {
                if let existing = weights[term] {
                    weights[term] = max(existing, weight)
                } else {
                    weights[term] = weight
                    order.append(term)
                }
            }
        }

        add(jobTitle, weight: 1.5)
        for line in jobSummary.components(separatedBy: .newlines) {
            let (label, body) = splitLabel(line)
            if let label, ignoredSummaryLabels.contains(label) { continue }
            let isStrong = label.map(strongSummaryLabels.contains) ?? false
            add(body, weight: isStrong ? 2 : 1)
        }

        guard !order.isEmpty else { return Result(score: 0, matched: [], missing: []) }

        var matchedWeight = 0.0
        var totalWeight = 0.0
        var matched: [String] = []
        var missing: [String] = []
        for term in order {
            let weight = weights[term] ?? 1
            totalWeight += weight
            if contains(term, in: resume) {
                matchedWeight += weight
                matched.append(term)
            } else {
                missing.append(term)
            }
        }

        let byWeight: (String, String) -> Bool = { (weights[$0] ?? 0) > (weights[$1] ?? 0) }
        return Result(
            score: Int((matchedWeight / totalWeight * 100).rounded()),
            matched: matched.sorted(by: byWeight),
            missing: missing.sorted(by: byWeight)
        )
    }

    /// 비교용 단어 목록. C++, C#, Node.js 같은 기술명이 쪼개지지 않게 +#. 는 남긴다.
    static func terms(in text: String) -> [String] {
        var seen = Set<String>()
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "+#."))
        return text
            .lowercased()
            .components(separatedBy: allowed.inverted)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".")) }
            .filter { term in
                term.count >= 2
                    && !stopwords.contains(term)
                    && !term.allSatisfy(\.isNumber)
                    && seen.insert(term).inserted
            }
    }

    /// "키워드: Kotlin, Spring" → ("키워드", "Kotlin, Spring")
    private static func splitLabel(_ line: String) -> (label: String?, body: String) {
        guard let colon = line.firstIndex(of: ":") else { return (nil, line) }
        let label = line[..<colon].trimmingCharacters(in: .whitespaces)
        guard !label.isEmpty, label.count <= 4 else { return (nil, line) }
        return (label, String(line[line.index(after: colon)...]))
    }

    /// 짧은 영문 키워드(go, aws, c++)는 단어 경계로 찾는다. "go"가 "google"에 걸리지 않도록.
    static func contains(_ term: String, in text: String) -> Bool {
        let isShortASCII = term.count <= 3 && term.unicodeScalars.allSatisfy(\.isASCII)
        guard isShortASCII else { return text.contains(term) }
        let escaped = NSRegularExpression.escapedPattern(for: term)
        return text.range(of: "(?<![a-z0-9])\(escaped)(?![a-z0-9])", options: .regularExpression) != nil
    }
}
