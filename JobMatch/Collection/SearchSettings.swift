import Foundation

/// 수집 조건 설정. 수집은 Mac에서만 하므로 기기별 UserDefaults에 둔다.
nonisolated enum SearchSettings {
    static let keywordsKey = "search.keywords"
    static let regionCodesKey = "search.regionCodes"
    static let maxResultsKey = "search.maxResultsPerKeyword"
    static let lastCollectedAtKey = "collect.lastCollectedAt"
    /// 사람인·잡코리아 공개 검색 페이지에서도 가져올지 (개인용, 기본 꺼짐)
    static let webSourcesEnabledKey = "search.webSourcesEnabled"
    static let imageReadingEnabledKey = "search.readsDetailImages"

    /// 개인용 빌드에만 공개 페이지 수집 기능이 들어간다 (정식 출시 빌드에서는 PERSONAL_SOURCES를 뺀다).
    static var webSourcesAvailable: Bool {
        #if PERSONAL_SOURCES
        true
        #else
        false
        #endif
    }

    static func webSourcesEnabled(defaults: UserDefaults = .standard) -> Bool {
        // 개인용 빌드에서는 기본으로 켠다 (사람인 API 키를 기대하지 않는다)
        webSourcesAvailable && (defaults.object(forKey: webSourcesEnabledKey) as? Bool ?? true)
    }

    /// 이미지로 된 공고 본문도 기기 안에서 읽을지 (개인용, 직접 켤 때만)
    static func imageReadingEnabled(defaults: UserDefaults = .standard) -> Bool {
        webSourcesEnabled(defaults: defaults) && defaults.bool(forKey: imageReadingEnabledKey)
    }

    static let defaultMaxResults = 110
    /// 처음 수집하거나 조건이 바뀌었을 때 가져올 기간
    static let initialLookbackDays = 7

    /// "백엔드, Kotlin\nSpring" → ["백엔드", "Kotlin", "Spring"]
    static func parseList(_ text: String) -> [String] {
        var seen = Set<String>()
        return text
            .split(whereSeparator: { $0 == "," || $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    static func query(defaults: UserDefaults = .standard, now: Date = .now) -> JobSearchQuery {
        let maxResults = defaults.integer(forKey: maxResultsKey)
        return JobSearchQuery(
            keywords: parseList(defaults.string(forKey: keywordsKey) ?? ""),
            regionCodes: parseList(defaults.string(forKey: regionCodesKey) ?? ""),
            maxResultsPerKeyword: maxResults > 0 ? maxResults : defaultMaxResults,
            postedSince: postedSince(lastCollectedAt: lastCollectedAt(defaults: defaults), now: now)
        )
    }

    /// 지난 수집 하루 전부터 (늦게 반영되는 공고를 놓치지 않도록). 첫 수집이면 최근 7일.
    static func postedSince(lastCollectedAt: Date?, now: Date) -> Date {
        let calendar = Calendar.current
        let initial = calendar.date(byAdding: .day, value: -initialLookbackDays, to: now) ?? now
        guard let lastCollectedAt else { return initial }
        let overlap = calendar.date(byAdding: .day, value: -1, to: lastCollectedAt) ?? lastCollectedAt
        return max(overlap, initial)
    }

    static func lastCollectedAt(defaults: UserDefaults = .standard) -> Date? {
        defaults.object(forKey: lastCollectedAtKey) as? Date
    }

    static func setLastCollectedAt(_ date: Date?, defaults: UserDefaults = .standard) {
        defaults.set(date, forKey: lastCollectedAtKey)
    }
}

/// 사람인 1차 지역 코드 (https://oapi.saramin.co.kr/guide/code-table2)
nonisolated struct Region: Identifiable, Hashable, Sendable {
    let code: String
    let name: String
    var id: String { code }

    /// 선택한 지역 코드의 이름들 (전국은 조건 없음이라 뺀다)
    static func names(forCodes codes: [String]) -> Set<String> {
        Set(codes.compactMap { code in all.first { $0.code == code }?.name }).subtracting(["전국"])
    }

    /// 근무지가 선택한 지역에 속하는지. 지역을 고르지 않았거나 근무지를 모르면 통과시킨다.
    static func location(_ location: String, matches names: Set<String>) -> Bool {
        let trimmed = location.trimmingCharacters(in: .whitespaces)
        guard !names.isEmpty, !trimmed.isEmpty else { return true }
        return names.contains { trimmed.hasPrefix($0) }
    }

    static let all: [Region] = [
        Region(code: "101000", name: "서울"),
        Region(code: "102000", name: "경기"),
        Region(code: "108000", name: "인천"),
        Region(code: "106000", name: "부산"),
        Region(code: "104000", name: "대구"),
        Region(code: "103000", name: "광주"),
        Region(code: "105000", name: "대전"),
        Region(code: "107000", name: "울산"),
        Region(code: "118000", name: "세종"),
        Region(code: "109000", name: "강원"),
        Region(code: "114000", name: "충북"),
        Region(code: "115000", name: "충남"),
        Region(code: "113000", name: "전북"),
        Region(code: "112000", name: "전남"),
        Region(code: "111000", name: "경북"),
        Region(code: "110000", name: "경남"),
        Region(code: "116000", name: "제주"),
        Region(code: "117000", name: "전국"),
    ]
}
