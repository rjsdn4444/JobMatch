import Foundation

/// 잡코리아 공개 검색 결과 페이지에서 공고 목록을 읽는다. (개인용)
///
/// 잡코리아 검색 페이지는 화면을 그리기 위한 공고 데이터(JSON)를 페이지 안에 함께 싣는다.
/// 그 데이터를 읽고, 근무지는 화면의 카드 글자에서 찾는다. 키워드당 1페이지(20건)만 읽는다.
nonisolated struct JobKoreaWebProvider: JobProvider {
    static let searchURL = URL(string: "https://www.jobkorea.co.kr/Search/")!

    var fetchPage: WebPage.Fetch = WebPage.defaultFetch
    var now: @Sendable () -> Date = { .now }

    var source: JobSource { .jobkorea }

    func fetch(_ query: JobSearchQuery) async throws -> [FetchedJob] {
        guard !query.keywords.isEmpty else {
            throw JobProviderError.badRequest("공개 페이지 수집은 키워드가 하나 이상 있어야 해요.")
        }
        let regionNames = Set(query.regionCodes.compactMap { code in Region.all.first { $0.code == code }?.name })
            .subtracting(["전국"])

        var results: [String: FetchedJob] = [:]
        for (index, keyword) in query.keywords.enumerated() {
            if index > 0 { try await Task.sleep(for: WebPage.politeDelay) }
            let html = try await WebPage.html(at: url(keyword: keyword), fetch: fetchPage)
            guard let jobs = Self.parse(html, now: now()) else {
                throw JobProviderError.server("잡코리아 검색 페이지 형식이 바뀐 것 같아요.")
            }
            for job in jobs.prefix(query.maxResultsPerKeyword) where results[job.externalID] == nil {
                // 잡코리아 검색 주소에는 지역 조건을 넣지 않으므로 근무지 글자로 거른다
                if !regionNames.isEmpty, !regionNames.contains(where: { job.location.hasPrefix($0) }) { continue }
                results[job.externalID] = job
            }
        }
        return Array(results.values)
    }

    func url(keyword: String) -> URL {
        var components = URLComponents(url: Self.searchURL, resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "stext", value: keyword),
            URLQueryItem(name: "tabType", value: "recruit"),
        ]
        return components.url!
    }

    // MARK: - 파싱

    struct Listing: Decodable {
        var id: String
        var title: String?
        var companyName: String?
        var postingCompanyName: String?
        var createdAt: String?
        var careerType: String?
        var careerRange: Int?
        var employmentTypeCodeList: [String]?
        var applicationPeriod: Period?
        var jobClassificationOrIndustry: String?
        var _internal_keywordList: [String]?

        struct Period: Decodable {
            var start: String?
            var end: String?
        }
    }

    /// 형식을 알아볼 수 없으면 nil, 검색 결과가 없으면 빈 배열
    static func parse(_ html: String, now: Date) -> [FetchedJob]? {
        let payload = flightPayload(html)
        guard !payload.isEmpty else { return nil }
        guard let listings = listings(in: payload) else {
            return payload.contains("\"totalElements\":0") ? [] : nil
        }
        return listings.compactMap { makeFetchedJob($0, html: html, now: now) }
    }

    /// Next.js가 `self.__next_f.push([1,"..."])`로 나눠 실은 문자열을 이어 붙인다.
    static func flightPayload(_ html: String) -> String {
        WebPage.allMatches(#"self\.__next_f\.push\(\[1,"(.*?)"\]\)"#, in: html)
            .compactMap { chunk in
                try? JSONDecoder().decode(String.self, from: Data("\"\(chunk)\"".utf8))
            }
            .joined()
    }

    /// `"content":[{"id":"…","title":…}]` 배열을 찾아 디코드한다. 키 순서에 기대지 않는다.
    static func listings(in payload: String) -> [Listing]? {
        var searchStart = payload.startIndex
        while let range = payload.range(of: "\"content\":[{", range: searchStart..<payload.endIndex) {
            let arrayStart = payload.index(range.lowerBound, offsetBy: "\"content\":".count)
            if let arrayText = balancedJSON(in: payload, from: arrayStart),
               let decoded = try? JSONDecoder().decode([Listing].self, from: Data(arrayText.utf8)),
               decoded.contains(where: { $0.title != nil && ($0.companyName ?? $0.postingCompanyName) != nil }) {
                return decoded
            }
            searchStart = range.upperBound
        }
        return nil
    }

    /// `[` 또는 `{`에서 시작해 짝이 맞는 곳까지 자른다. 문자열 안의 괄호는 무시한다.
    static func balancedJSON(in text: String, from start: String.Index) -> String? {
        var depth = 0
        var inString = false
        var escaped = false
        var index = start
        while index < text.endIndex {
            let character = text[index]
            if inString {
                if escaped { escaped = false }
                else if character == "\\" { escaped = true }
                else if character == "\"" { inString = false }
            } else {
                switch character {
                case "\"": inString = true
                case "[", "{": depth += 1
                case "]", "}":
                    depth -= 1
                    if depth == 0 { return String(text[start...index]) }
                default: break
                }
            }
            index = text.index(after: index)
        }
        return nil
    }

    static func makeFetchedJob(_ listing: Listing, html: String, now: Date) -> FetchedJob? {
        guard let title = listing.title?.trimmingCharacters(in: .whitespaces), !title.isEmpty else { return nil }

        let deadline: Date? = listing.applicationPeriod?.end.flatMap { end in
            // 상시채용은 먼 미래(2070년 등)로 들어온다
            guard let date = WebPage.date(String(end.prefix(10)), format: "yyyy-MM-dd"),
                  Calendar.current.component(.year, from: date) < 2060 else { return nil }
            return date
        }

        var summary: [String] = []
        let classification = (listing.jobClassificationOrIndustry ?? "")
            .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if !classification.isEmpty { summary.append("직무: \(classification.joined(separator: ", "))") }
        var seen = Set<String>()
        let keywords = (listing._internal_keywordList ?? []).filter { seen.insert($0).inserted }.prefix(15)
        if !keywords.isEmpty { summary.append("키워드: \(keywords.joined(separator: ", "))") }
        if deadline == nil { summary.append("마감: 상시채용") }

        return FetchedJob(
            source: .jobkorea,
            externalID: listing.id,
            title: title,
            company: listing.companyName ?? listing.postingCompanyName ?? "",
            location: location(forJobID: listing.id, in: html),
            employmentType: employmentType(listing.employmentTypeCodeList),
            experienceLevel: experienceLevel(type: listing.careerType, range: listing.careerRange),
            summary: summary.joined(separator: "\n"),
            urlString: "https://www.jobkorea.co.kr/Recruit/GI_Read/\(listing.id)",
            postedAt: listing.createdAt.flatMap { WebPage.date(String($0.prefix(10)), format: "yyyy-MM-dd") },
            deadline: deadline,
            isActive: deadline.map { $0 >= Calendar.current.startOfDay(for: now) } ?? true
        )
    }

    /// careerType: 1 신입, 2 경력, 3 신입·경력, 4 경력무관. careerRange는 최소 경력 연수(0·100은 조건 없음).
    static func experienceLevel(type: String?, range: Int?) -> String {
        switch type {
        case "1": return "신입"
        case "2":
            if let range, (1..<100).contains(range) { return "경력 \(range)년 이상" }
            return "경력"
        case "3": return "신입·경력"
        case "4": return "경력무관"
        default: return ""
        }
    }

    static func employmentType(_ codes: [String]?) -> String {
        let names = (codes ?? []).compactMap { code -> String? in
            switch code.split(separator: "/").first {
            case "1": "정규직"
            case "2": "계약직"
            case "3": "인턴"
            default: nil
            }
        }
        var seen = Set<String>()
        return names.filter { seen.insert($0).inserted }.joined(separator: ", ")
    }

    static let provinces = "서울|경기|인천|부산|대구|광주|대전|울산|세종|강원|충북|충남|전북|전남|경북|경남|제주"

    /// 공고 카드의 글자에서 "서울 강남구 외 2" 같은 근무지를 찾는다.
    static func location(forJobID id: String, in html: String) -> String {
        guard let start = html.range(of: "GI_Read/\(id)") else { return "" }
        let card = html[start.lowerBound...].prefix(6000)
        let text = WebPage.text(card)
        return WebPage.firstMatch("((?:\(provinces))(?: [가-힣]+(?:시|군|구))?(?: 외 \\d+)?)(?= |$)", in: text) ?? ""
    }
}
