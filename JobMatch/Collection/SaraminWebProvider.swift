import Foundation

/// 사람인 공개 검색 결과 페이지에서 공고 목록을 읽는다. (개인용, API 키가 없을 때)
///
/// - 로그인 없이 보이는 검색 페이지만, 키워드당 1페이지(최근 등록순 40건)만 읽는다.
/// - 공고 ID(rec_idx)가 사람인 API와 같아서, 나중에 API로 바꿔도 같은 공고로 합쳐진다.
/// - 사이트 화면이 바뀌면 깨질 수 있다. 그때는 0건이 나오고 오류로 알린다.
nonisolated struct SaraminWebProvider: JobProvider {
    static let searchURL = URL(string: "https://www.saramin.co.kr/zf_user/search/recruit")!
    static let pageSize = 40

    var fetchPage: WebPage.Fetch = WebPage.defaultFetch
    var now: @Sendable () -> Date = { .now }

    var source: JobSource { .saramin }

    func fetch(_ query: JobSearchQuery) async throws -> [FetchedJob] {
        guard !query.keywords.isEmpty else {
            throw JobProviderError.badRequest("공개 페이지 수집은 키워드가 하나 이상 있어야 해요.")
        }
        let regionNames = Region.names(forCodes: query.regionCodes)
        var results: [String: FetchedJob] = [:]
        for (index, keyword) in query.keywords.enumerated() {
            if index > 0 { try await Task.sleep(for: WebPage.politeDelay) }
            let html = try await WebPage.html(at: url(keyword: keyword, regionCodes: query.regionCodes), fetch: fetchPage)
            let jobs = Self.parse(html, now: now())
            if jobs.isEmpty, !html.contains("item_recruit"), !html.contains("검색결과가 없습니다") {
                throw JobProviderError.server("사람인 검색 페이지 형식이 바뀐 것 같아요.")
            }
            for job in jobs.prefix(query.maxResultsPerKeyword) where results[job.externalID] == nil {
                // 검색 조건에 지역을 넣어도 다른 지역 근무 공고가 섞여 나와서 한 번 더 거른다
                if !Region.location(job.location, matches: regionNames) { continue }
                results[job.externalID] = job
            }
        }
        return Array(results.values)
    }

    func url(keyword: String, regionCodes: [String]) -> URL {
        var components = URLComponents(url: Self.searchURL, resolvingAgainstBaseURL: false)!
        var items = [
            URLQueryItem(name: "searchword", value: keyword),
            URLQueryItem(name: "recruitPageCount", value: String(Self.pageSize)),
            URLQueryItem(name: "recruitSort", value: "reg_dt"),
        ]
        let regions = regionCodes.filter { $0 != "117000" }  // 전국은 조건 없음과 같다
        if !regions.isEmpty {
            items.append(URLQueryItem(name: "loc_mcd", value: regions.joined(separator: ",")))
        }
        components.queryItems = items
        return components.url!
    }

    // MARK: - 파싱

    static func parse(_ html: String, now: Date) -> [FetchedJob] {
        var cards = html.components(separatedBy: "class=\"item_recruit\"")
        guard cards.count > 1 else { return [] }
        cards.removeFirst()
        return cards.compactMap { parseCard($0, now: now) }
    }

    static func parseCard(_ card: String, now: Date) -> FetchedJob? {
        guard let id = WebPage.firstMatch(#"^\s*value="(\d+)""#, in: card),
              let rawTitle = WebPage.firstMatch(#"class="job_tit"[^>]*>\s*<a[^>]*title="([^"]*)""#, in: card)
        else { return nil }
        let title = rawTitle.htmlDecoded.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return nil }

        let company = WebPage.firstMatch(#"class="corp_name"[^>]*>\s*<a[^>]*>(.*?)</a>"#, in: card, options: [.caseInsensitive, .dotMatchesLineSeparators])
            .map(WebPage.text) ?? ""

        // 근무지, 경력, 학력, 고용형태
        var location = "", experience = "", education = "", employment = ""
        if let condition = WebPage.firstMatch(#"class="job_condition"[^>]*>(.*?)</div>"#, in: card, options: [.caseInsensitive, .dotMatchesLineSeparators]) {
            let parts = WebPage.allMatches(#"<span[^>]*>(.*?)</span>"#, in: condition).map(WebPage.text).filter { !$0.isEmpty }
            for (index, part) in parts.enumerated() {
                if index == 0, !isExperience(part), !isEmployment(part) {
                    location = part
                } else if isExperience(part), experience.isEmpty {
                    experience = part
                } else if isEmployment(part), employment.isEmpty {
                    employment = part
                } else if part.contains("학력") || part.contains("졸") || part.contains("↑"), education.isEmpty {
                    education = part
                }
            }
        }

        // 직무 키워드와 등록일
        var sector = "", postedAt: Date?
        if let block = WebPage.firstMatch(#"class="job_sector"[^>]*>(.*?)</div>"#, in: card, options: [.caseInsensitive, .dotMatchesLineSeparators]) {
            let dayText = WebPage.firstMatch(#"class="job_day"[^>]*>(.*?)</span>"#, in: block).map(WebPage.text) ?? ""
            if let ymd = WebPage.firstMatch(#"(\d{2}/\d{2}/\d{2})"#, in: dayText) {
                postedAt = WebPage.date(ymd, format: "yy/MM/dd")
            }
            let withoutDay = block.replacing(/<span class="job_day".*?<\/span>/.dotMatchesNewlines(), with: "")
            sector = WebPage.text(withoutDay)
                .replacing(/\s*외$/, with: "")
                .replacing(/\s*,\s*/, with: ", ")
                .trimmingCharacters(in: CharacterSet(charactersIn: ", "))
        }

        let deadlineText = WebPage.firstMatch(#"<span class="date">(.*?)</span>"#, in: card).map(WebPage.text) ?? ""
        let deadline = parseDeadline(deadlineText, now: now)

        var summary: [String] = []
        if !sector.isEmpty { summary.append("직무: \(sector)") }
        if !education.isEmpty { summary.append("학력: \(education)") }
        if deadline == nil, !deadlineText.isEmpty { summary.append("마감: \(deadlineText)") }

        return FetchedJob(
            source: .saramin,
            externalID: id,
            title: title,
            company: company,
            location: location,
            employmentType: employment,
            experienceLevel: experience,
            summary: summary.joined(separator: "\n"),
            urlString: "https://www.saramin.co.kr/zf_user/jobs/relay/view?rec_idx=\(id)",
            postedAt: postedAt,
            deadline: deadline,
            isActive: deadline.map { $0 >= Calendar.current.startOfDay(for: now) } ?? true
        )
    }

    private static func isExperience(_ text: String) -> Bool {
        text.contains("경력") || text.contains("신입")
    }

    private static func isEmployment(_ text: String) -> Bool {
        ["정규직", "계약직", "인턴", "파견", "아르바이트", "프리랜서", "위촉", "병역특례"].contains { text.contains($0) }
    }

    /// "~ 12/16(수)", "오늘마감", "내일마감", "상시채용", "채용시"
    static func parseDeadline(_ text: String, now: Date) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        let today = calendar.startOfDay(for: now)
        if text.contains("오늘마감") { return today }
        if text.contains("내일마감") { return calendar.date(byAdding: .day, value: 1, to: today) }
        guard let match = text.firstMatch(of: /(\d{1,2})\/(\d{1,2})/),
              let month = Int(match.output.1), let day = Int(match.output.2)
        else { return nil }
        let year = calendar.component(.year, from: today)
        // 연말에 보는 1월 마감 공고는 내년
        for candidateYear in [year, year + 1] {
            if let date = calendar.date(from: DateComponents(year: candidateYear, month: month, day: day)),
               date >= calendar.date(byAdding: .month, value: -1, to: today)! {
                return date
            }
        }
        return nil
    }
}
