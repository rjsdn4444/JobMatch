import Foundation
import SwiftData
import Testing
@testable import JobMatch

private var seoul: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
    return calendar
}

private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
    seoul.date(from: DateComponents(year: year, month: month, day: day))!
}

private func response(_ url: URL, status: Int = 200) -> URLResponse {
    HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
}

// MARK: - 사람인 공개 검색 페이지

/// 실제 검색 결과 카드 구조를 줄인 것
private func saraminCard(id: String, title: String, company: String, conditions: [String],
                         sector: String, posted: String, deadline: String) -> String {
    let spans = conditions.enumerated().map { index, text in
        index == 0
            ? "<span><a href=\"/area\">\(text.split(separator: " ").first!)</a> <a href=\"/area2\">\(text.split(separator: " ").dropFirst().joined(separator: " "))</a></span>"
            : "<span>\(text)</span>"
    }.joined(separator: " ")
    return """
    <div class="item_recruit" value="\(id)" data-data_layer="x">
      <div class="area_job">
        <h2 class="job_tit"> <a target="_blank" title="\(title)" class="data_layer" href="/zf_user/jobs/relay/view?view_type=search&amp;rec_idx=\(id)&amp;location=ts"><span>\(title)</span></a> </h2>
        <div class="job_date"> <span class="date">\(deadline)</span> <button><span>입사지원</span></button> </div>
        <div class="job_condition"> \(spans) </div>
        <div class="job_sector"> <b><a href="#">\(sector)</a></b> 외 <span class="job_day">등록일 \(posted)</span> </div>
      </div>
      <div class="area_corp"> <strong class="corp_name"> <a href="/company"> \(company) </a> </strong> </div>
    </div>
    """
}

@Suite("사람인 공개 검색 페이지")
struct SaraminWebProviderTests {
    let now = day(2026, 12, 6)

    @Test func dropsJobsOutsideSelectedRegions() async throws {
        let html = saraminCard(id: "1", title: "홍보", company: "A", conditions: ["서울 강남구", "경력 3년↑", "대졸↑", "정규직"],
                               sector: "홍보", posted: "26/12/05", deadline: "~ 12/31(목)")
            + saraminCard(id: "2", title: "홍보", company: "B", conditions: ["경기 군포시", "경력 3년↑", "대졸↑", "정규직"],
                          sector: "홍보", posted: "26/12/05", deadline: "~ 12/31(목)")
        var provider = SaraminWebProvider()
        provider.now = { day(2026, 12, 6) }
        provider.fetchPage = { request in (Data(html.utf8), response(request.url!)) }
        let query = JobSearchQuery(keywords: ["홍보"], regionCodes: ["101000"], maxResultsPerKeyword: 110, postedSince: nil)

        let jobs = try await provider.fetch(query)

        #expect(jobs.map(\.externalID) == ["1"])
    }

    @Test func regionMatching() {
        let seoul: Set<String> = ["서울"]
        #expect(Region.location("서울 강남구", matches: seoul))
        #expect(Region.location("서울전체", matches: seoul))
        #expect(!Region.location("경기 군포시", matches: seoul))
        #expect(Region.location("", matches: seoul))
        #expect(Region.location("경기 군포시", matches: []))
        #expect(Region.names(forCodes: ["101000", "117000"]) == seoul)
    }

    @Test func parsesCards() throws {
        let html = "<html><body>" + saraminCard(
            id: "55765947", title: "백엔드 개발자 (Kotlin &amp; Spring)", company: "(주)핀테크랩",
            conditions: ["서울 강남구", "경력 3~10년", "대졸↑", "정규직"],
            sector: "백엔드/서버개발 , Kotlin , Spring", posted: "26/12/05", deadline: "~ 12/16(수)"
        ) + saraminCard(
            id: "55765948", title: "상시 채용", company: "회사",
            conditions: ["경기 성남시", "경력무관", "학력무관", "계약직"],
            sector: "웹개발", posted: "26/12/04", deadline: "상시채용"
        ) + "</body></html>"

        let jobs = SaraminWebProvider.parse(html, now: now)

        #expect(jobs.count == 2)
        let job = try #require(jobs.first)
        #expect(job.source == .saramin)
        #expect(job.externalID == "55765947")
        #expect(job.title == "백엔드 개발자 (Kotlin & Spring)")
        #expect(job.company == "(주)핀테크랩")
        #expect(job.location == "서울 강남구")
        #expect(job.experienceLevel == "경력 3~10년")
        #expect(job.employmentType == "정규직")
        #expect(job.summary.contains("직무: 백엔드/서버개발, Kotlin, Spring"))
        #expect(job.summary.contains("학력: 대졸↑"))
        #expect(job.postedAt == day(2026, 12, 5))
        #expect(job.deadline == day(2026, 12, 16))
        #expect(job.urlString == "https://www.saramin.co.kr/zf_user/jobs/relay/view?rec_idx=55765947")

        let always = jobs[1]
        #expect(always.deadline == nil)
        #expect(always.summary.contains("마감: 상시채용"))
        #expect(always.employmentType == "계약직")
    }

    @Test func deadlines() {
        #expect(SaraminWebProvider.parseDeadline("오늘마감", now: now) == day(2026, 12, 6))
        #expect(SaraminWebProvider.parseDeadline("내일마감", now: now) == day(2026, 12, 7))
        // 12월에 보는 1월 마감은 내년
        #expect(SaraminWebProvider.parseDeadline("~ 01/05(화)", now: now) == day(2027, 1, 5))
        #expect(SaraminWebProvider.parseDeadline("채용시", now: now) == nil)
    }

    @Test func searchURLIncludesRegionsButNotNationwide() throws {
        let url = SaraminWebProvider().url(keyword: "백엔드", regionCodes: ["101000", "117000"])
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(items.contains(URLQueryItem(name: "searchword", value: "백엔드")))
        #expect(items.contains(URLQueryItem(name: "loc_mcd", value: "101000")))
        #expect(items.contains(URLQueryItem(name: "recruitSort", value: "reg_dt")))
    }

    @Test func fetchSendsHonestUserAgentAndDedupes() async throws {
        let card = saraminCard(id: "1", title: "백엔드", company: "A", conditions: ["서울 강남구", "신입", "학력무관", "정규직"],
                               sector: "백엔드", posted: "26/12/05", deadline: "~ 12/31(목)")
        var provider = SaraminWebProvider()
        provider.now = { day(2026, 12, 6) }
        provider.fetchPage = { request in
            #expect(request.value(forHTTPHeaderField: "User-Agent") == WebPage.userAgent)
            return (Data(card.utf8), response(request.url!))
        }
        let query = JobSearchQuery(keywords: ["백엔드"], regionCodes: [], maxResultsPerKeyword: 110, postedSince: nil)
        let jobs = try await provider.fetch(query)
        #expect(jobs.map(\.externalID) == ["1"])
    }

    @Test func changedPageLayoutIsReported() async {
        var provider = SaraminWebProvider()
        provider.fetchPage = { request in (Data("<html>새 디자인</html>".utf8), response(request.url!)) }
        let query = JobSearchQuery(keywords: ["백엔드"], regionCodes: [], maxResultsPerKeyword: 110, postedSince: nil)
        await #expect(throws: JobProviderError.self) { try await provider.fetch(query) }
    }

    @Test func requiresKeyword() async {
        let query = JobSearchQuery(keywords: [], regionCodes: [], maxResultsPerKeyword: 110, postedSince: nil)
        await #expect(throws: JobProviderError.self) { try await SaraminWebProvider().fetch(query) }
    }
}

// MARK: - 잡코리아 공개 검색 페이지

/// Next.js 페이지처럼 공고 JSON을 `self.__next_f.push`로 싣고, 카드 글자를 함께 둔다.
private func jobKoreaPage(_ listings: [[String: Any]], cards: [(id: String, text: String)]) throws -> String {
    let state: [String: Any] = ["state": ["data": ["pageSize": 20, "totalElements": listings.count, "content": listings]]]
    let payload = "13:" + String(data: try JSONSerialization.data(withJSONObject: state), encoding: .utf8)!
    let escaped = String(data: try JSONEncoder().encode(payload), encoding: .utf8)!.dropFirst().dropLast()
    // 실제 페이지처럼 두 조각으로 나눠 싣는다 (이스케이프 중간이 아닌 쉼표 뒤에서)
    let half = escaped.index(escaped.startIndex, offsetBy: escaped.count / 2)
    let middle = escaped[half...].firstIndex(of: ",").map { escaped.index(after: $0) } ?? half
    let first = escaped[..<middle], second = escaped[middle...]
    let cardHTML = cards.map { card in
        "<div data-sentry-component=\"CardJob\"><a href=\"https://www.jobkorea.co.kr/Recruit/GI_Read/\(card.id)?logpath=1\"><span>\(card.text)</span></a></div>"
    }.joined()
    return """
    <html><body>\(cardHTML)
    <script>self.__next_f.push([1,"\(first)"])</script>
    <script>self.__next_f.push([1,"\(second)"])</script>
    </body></html>
    """
}

private let tvingListing: [String: Any] = [
    "id": "50442158", "title": "[티빙] 백엔드 경력채용", "companyName": "㈜티빙",
    "createdAt": "2026-12-01T00:03:07.91+09:00", "careerType": "2", "careerRange": 3,
    "employmentTypeCodeList": ["1/0"],
    "applicationPeriod": ["start": "2026-12-01T00:00:00+09:00", "end": "2070-01-01T00:00:00+09:00"],
    "jobClassificationOrIndustry": ",포털·컨텐츠·커뮤니티,백엔드개발자,",
    "_internal_keywordList": ["Kotlin", "Spring", "Kotlin"],
]

private let internListing: [String: Any] = [
    "id": "50000001", "title": "백엔드 인턴", "companyName": "부산회사",
    "createdAt": "2026-12-03T10:00:00+09:00", "careerType": "1", "careerRange": 0,
    "employmentTypeCodeList": ["3/1"],
    "applicationPeriod": ["start": "2026-12-03T00:00:00+09:00", "end": "2026-12-20T23:59:00+09:00"],
]

@Suite("잡코리아 공개 검색 페이지")
struct JobKoreaWebProviderTests {
    let now = day(2026, 12, 6)

    @Test func parsesEmbeddedData() throws {
        let html = try jobKoreaPage([tvingListing, internListing], cards: [
            ("50442158", "[티빙] 백엔드 경력채용 ㈜티빙 서울 강남구 외 2 포털 경력3년↑"),
            ("50000001", "백엔드 인턴 부산회사 부산 해운대구 신입"),
        ])
        let jobs = try #require(JobKoreaWebProvider.parse(html, now: now))
        #expect(jobs.count == 2)

        let tving = jobs[0]
        #expect(tving.source == .jobkorea)
        #expect(tving.externalID == "50442158")
        #expect(tving.company == "㈜티빙")
        #expect(tving.location == "서울 강남구 외 2")
        #expect(tving.experienceLevel == "경력 3년 이상")
        #expect(tving.employmentType == "정규직")
        #expect(tving.deadline == nil)  // 상시채용
        #expect(tving.postedAt == day(2026, 12, 1))
        #expect(tving.summary.contains("직무: 포털·컨텐츠·커뮤니티, 백엔드개발자"))
        #expect(tving.summary.contains("키워드: Kotlin, Spring"))
        #expect(tving.urlString == "https://www.jobkorea.co.kr/Recruit/GI_Read/50442158")

        let intern = jobs[1]
        #expect(intern.experienceLevel == "신입")
        #expect(intern.employmentType == "인턴")
        #expect(intern.location == "부산 해운대구")
        #expect(intern.deadline == day(2026, 12, 20))
    }

    @Test func unknownLayoutReturnsNil() {
        #expect(JobKoreaWebProvider.parse("<html>점검 중</html>", now: now) == nil)
    }

    @Test func experienceCodes() {
        #expect(JobKoreaWebProvider.experienceLevel(type: "2", range: 100) == "경력")
        #expect(JobKoreaWebProvider.experienceLevel(type: "3", range: 100) == "신입·경력")
        #expect(JobKoreaWebProvider.experienceLevel(type: "4", range: 0) == "경력무관")
    }

    @Test func filtersByRegionLocally() async throws {
        let html = try jobKoreaPage([tvingListing, internListing], cards: [
            ("50442158", "서울 강남구"), ("50000001", "부산 해운대구"),
        ])
        var provider = JobKoreaWebProvider()
        provider.now = { day(2026, 12, 6) }
        provider.fetchPage = { request in (Data(html.utf8), response(request.url!)) }
        let query = JobSearchQuery(keywords: ["백엔드"], regionCodes: ["101000"], maxResultsPerKeyword: 110, postedSince: nil)
        let jobs = try await provider.fetch(query)
        #expect(jobs.map(\.externalID) == ["50442158"])
    }
}

// MARK: - 출처 고르기

@Suite("수집 출처 선택")
struct ProviderSelectionTests {
    @Test func webSourcesAreOnByDefaultInPersonalBuilds() throws {
        let name = "ProviderSelectionTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(SearchSettings.webSourcesEnabled(defaults: defaults) == SearchSettings.webSourcesAvailable)
        defaults.set(false, forKey: SearchSettings.webSourcesEnabledKey)
        #expect(!SearchSettings.webSourcesEnabled(defaults: defaults))
    }

    @Test func apiKeyWinsForSaraminAndWebAddsJobKorea() {
        let result = JobCollector.providers(saraminKey: "key", webSourcesEnabled: true)
        #expect(result.providers.map { String(describing: type(of: $0)) } == ["SaraminProvider", "JobKoreaWebProvider"])
        #expect(result.missing.isEmpty)
    }

    @Test func withoutKeyUsesSaraminWebPage() {
        let result = JobCollector.providers(saraminKey: nil, webSourcesEnabled: true)
        #expect(result.providers.map { String(describing: type(of: $0)) } == ["SaraminWebProvider", "JobKoreaWebProvider"])
        #expect(result.missing.isEmpty)
    }

    @Test func webOffAndNoKeyReportsMissingKey() {
        let result = JobCollector.providers(saraminKey: "", webSourcesEnabled: false)
        #expect(result.providers.isEmpty)
        #expect(result.missing == [.saramin])
    }
}

// MARK: - 링크로 추가

@Suite("링크로 공고 추가")
struct LinkImporterTests {
    let now = day(2026, 12, 6)

    @Test func identifiesKnownSites() throws {
        let saramin = LinkImporter.identify(try #require(LinkImporter.normalizedURL(
            "https://www.saramin.co.kr/zf_user/jobs/relay/view?view_type=search&rec_idx=55765947&search_uuid=abc"
        )))
        #expect(saramin.source == .saramin)
        #expect(saramin.externalID == "55765947")
        #expect(saramin.canonicalURL == "https://www.saramin.co.kr/zf_user/jobs/relay/view?rec_idx=55765947")

        let jobkorea = LinkImporter.identify(try #require(LinkImporter.normalizedURL(
            " www.jobkorea.co.kr/Recruit/GI_Read/50442158?Oem_Code=C1&logpath=1 "
        )))
        #expect(jobkorea.source == .jobkorea)
        #expect(jobkorea.externalID == "50442158")

        let other = LinkImporter.identify(try #require(LinkImporter.normalizedURL(
            "https://careers.example.com/jobs/42?utm_source=x&team=backend#apply"
        )))
        #expect(other.source == .manual)
        #expect(other.externalID.hasPrefix("link-"))
        #expect(other.canonicalURL == "https://careers.example.com/jobs/42?team=backend")
    }

    @Test func rejectsNonLinks() {
        #expect(LinkImporter.normalizedURL("백엔드 개발자") == nil)
        #expect(LinkImporter.normalizedURL("ftp://example.com/a") == nil)
    }

    @Test func readsJSONLD() throws {
        let html = """
        <html><head>
        <meta property="og:description" content="경력 : 경력 3년이상, 학력 : 학력무관, 마감일 : 상시채용">
        <script type="application/ld+json">{"@context":"https://schema.org","@type":"JobPosting",
          "title":"[티빙] 백엔드 경력채용","description":"<p>Kotlin, Spring 기반 서버 개발</p>",
          "datePosted":"2026-12-01","validThrough":"2027-11-30T15:00","employmentType":"FULL_TIME",
          "experienceRequirements":"경력","hiringOrganization":{"@type":"Organization","name":"㈜티빙"},
          "jobLocation":{"@type":"Place","address":{"@type":"PostalAddress","streetAddress":"서울 강남구 선릉로 428"}}}</script>
        </head></html>
        """
        let identity = LinkImporter.identify(URL(string: "https://www.jobkorea.co.kr/Recruit/GI_Read/50442158")!)
        let job = try LinkImporter.parse(html, identity: identity, now: now)
        #expect(job.title == "[티빙] 백엔드 경력채용")
        #expect(job.company == "㈜티빙")
        #expect(job.location == "서울 강남구")
        #expect(job.employmentType == "정규직")
        #expect(job.experienceLevel == "경력 3년이상")  // 메타 태그의 더 자세한 값
        #expect(job.summary.contains("Kotlin, Spring 기반 서버 개발"))
        #expect(job.postedAt == day(2026, 12, 1))
        #expect(job.deadline == day(2027, 11, 30))
    }

    @Test func fallsBackToMetaTags() throws {
        let html = """
        <html><head>
        <meta property="og:title" content="[(주)스카우트플랜] 인프라/클라우드 취약점 점검(D-10) - 사람인">
        <meta property="og:description" content="(주)스카우트플랜, 인프라/클라우드 취약점 점검, 경력:경력무관, 학력:학력무관, 마감일:2026-12-16, 홈페이지:https://example.com">
        </head></html>
        """
        let identity = LinkImporter.identify(URL(string: "https://www.saramin.co.kr/zf_user/jobs/relay/view?rec_idx=55765947")!)
        let job = try LinkImporter.parse(html, identity: identity, now: now)
        #expect(job.company == "(주)스카우트플랜")
        #expect(job.title == "인프라/클라우드 취약점 점검")
        #expect(job.experienceLevel == "경력무관")
        #expect(job.deadline == day(2026, 12, 16))
        #expect(job.isActive)
    }

    @Test func pageWithoutJobFails() {
        let identity = LinkImporter.identify(URL(string: "https://example.com")!)
        #expect(throws: LinkImporter.ImportError.notAJobPage) {
            try LinkImporter.parse("<html><body>hello</body></html>", identity: identity, now: now)
        }
    }

    @MainActor
    @Test func importMergesWithCollectedJobAndBookmarks() async throws {
        let container = try ModelContainer(
            for: Resume.self, JobPosting.self, Recommendation.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
        let context = container.mainContext
        // 자동 수집으로 이미 들어와 있던 같은 공고
        context.insert(JobPosting(source: .saramin, externalID: "55765947", title: "예전 제목", company: "회사"))
        try context.save()

        let collector = JobCollector()
        collector.linkFetch = { request in
            #expect(request.url?.absoluteString == "https://www.saramin.co.kr/zf_user/jobs/relay/view?rec_idx=55765947")
            let html = #"<meta property="og:title" content="[회사] 새 제목 - 사람인">"#
            return (Data(html.utf8), response(request.url!))
        }

        let job = try await collector.importLink(
            "https://www.saramin.co.kr/zf_user/jobs/relay/view?rec_idx=55765947&location=ts", into: context
        )

        #expect(job.title == "새 제목")
        #expect(job.isBookmarked)
        #expect(try context.fetchCount(FetchDescriptor<JobPosting>()) == 1)
    }
}


// MARK: - 공고 상세 본문

@Suite("공고 상세 본문")
struct JobDetailFetcherTests {
    @Test func bodyURLs() {
        #expect(JobDetailFetcher.bodyURL(source: .saramin, externalID: "55777905")?.absoluteString
                == "https://www.saramin.co.kr/zf_user/jobs/relay/view-detail?rec_idx=55777905")
        #expect(JobDetailFetcher.bodyURL(source: .jobkorea, externalID: "50474171")?.absoluteString
                == "https://www.jobkorea.co.kr/Recruit/GI_Read_Comt_Ifrm?Gno=50474171")
        #expect(JobDetailFetcher.bodyURL(source: .manual, externalID: "1") == nil)
        #expect(JobDetailFetcher.bodyURL(source: .saramin, externalID: "link-abc") == nil)
    }

    @Test func findsBodyImages() {
        let html = """
        <img src="https://www.jobkorea.co.kr/img/logo.png">
        <!-- <img src="https://file1.jobkorea.co.kr/old.png"> -->
        <img alt="공고" src="http://file1.jobkorea.co.kr/Mng/2026/12/a_0001(1).jpg">
        <img src="https://file1.jobkorea.co.kr/Mng/2026/12/a_0001(1).jpg">
        <img src="/Mng/b.png"><img src="data:image/png;base64,AAAA">
        <img src="https://x/c.png"><img src="https://x/d.png"><img src="https://x/e.png">
        """
        let urls = JobDetailFetcher.imageURLs(in: html, base: URL(string: "https://www.jobkorea.co.kr/Recruit/GI_Read_Comt_Ifrm?Gno=1")!)
        #expect(urls.map(\.absoluteString) == [
            "https://file1.jobkorea.co.kr/Mng/2026/12/a_0001(1).jpg",
            "https://www.jobkorea.co.kr/Mng/b.png",
            "https://x/c.png",
            "https://x/d.png",
        ])
    }

    @Test func readsImagesOnlyWhenAskedAndTextIsMissing() async throws {
        let page = "<html><body><h1>채용공고 상세</h1><img src=\"https://pds.saramin.co.kr/recruit/a.png\"></body></html>"
        var fetcher = JobDetailFetcher()
        fetcher.imageDelay = .zero
        fetcher.fetchPage = { request in
            let url = request.url!
            #expect(request.value(forHTTPHeaderField: "User-Agent") == WebPage.userAgent)
            let body = url.host == "pds.saramin.co.kr" ? Data([0x89, 0x50]) : Data(page.utf8)
            return (body, response(url))
        }
        fetcher.recognizeText = { _ in String(repeating: "담당업무 디지털 광고 플래닝 ", count: 10) }

        #expect(try await fetcher.detailText(source: .saramin, externalID: "1", readImages: false) == nil)
        let text = try await fetcher.detailText(source: .saramin, externalID: "1", readImages: true)
        #expect(text?.hasPrefix("담당업무 디지털 광고") == true)
    }

    @Test func dropsRepeatedLinesFromOverlappingTiles() {
        #expect(ImageTextRecognizer.removingOverlapRepeats(["자격요건", "경력 3년", "경력 3년", " ", "우대사항", "자격요건"])
                == ["자격요건", "경력 3년", "우대사항"])
    }

    @Test func extractsTextAndDropsImageOnlyPages() {
        let imageOnly = "<html><body><h1>채용공고 상세</h1><img src=\"https://pds.saramin.co.kr/a.png\"></body></html>"
        #expect(JobDetailFetcher.extract(imageOnly) == nil)

        let body = String(repeating: "보도자료 작성과 언론 대응을 맡습니다. ", count: 5)
        let html = """
        <html><head><style>.a{color:red}</style><script>var x = 1;</script></head>
        <body><!-- <a class="devChargeEmail"> --><h1>채용공고 상세</h1><div>담당업무</div><p>\(body)</p>
        <a>홈페이지 입사 지원하기</a></body></html>
        """
        let text = JobDetailFetcher.extract(html)
        #expect(text?.hasPrefix("담당업무 보도자료 작성과") == true)
        #expect(text?.contains("color") == false)
        #expect(text?.contains("devChargeEmail") == false)
        #expect(text?.contains("입사 지원하기") == false)
    }
}
