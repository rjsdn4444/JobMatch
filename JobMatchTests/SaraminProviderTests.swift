import Foundation
import Testing
@testable import JobMatch

/// 사람인 공식 문서의 응답 예시를 기반으로 한 픽스처.
/// 문서 예시처럼 같은 필드가 숫자/문자열로 섞여 있다 (experience-level.code 등).
private let sampleResponse = """
{ "jobs": { "count": 2, "start": 0, "total": "2", "job": [
  {
    "url": "http://www.saramin.co.kr/zf_user/jobs/relay/view?rec_idx=27614114",
    "active": 1,
    "company": { "detail": { "href": "http://www.saramin.co.kr/company", "name": "(주)핀테크&amp;랩" } },
    "position": {
      "title": "백엔드 개발자 (Kotlin/Spring) 채용",
      "industry": { "code": "301", "name": "솔루션·SI·ERP·CRM" },
      "location": { "code": "101050,101060", "name": "서울 &gt; 관악구,서울 &gt; 광진구" },
      "job-type": { "code": "1", "name": "정규직" },
      "job-mid-code": { "code": "2", "name": "IT개발·데이터" },
      "job-code": { "code": "84", "name": "백엔드/서버개발" },
      "experience-level": { "code": 2, "min": 2, "max": 5, "name": "경력 2~5년" },
      "required-education-level": { "code": "0", "name": "학력무관" }
    },
    "keyword": "Kotlin,Spring,MySQL",
    "salary": { "code": "0", "name": "회사내규에 따름" },
    "id": "27614114",
    "posting-timestamp": "1559191564",
    "modification-timestamp": "1559191564",
    "opening-timestamp": "1559188800",
    "expiration-timestamp": "1561820399",
    "close-type": { "code": "1", "name": "접수마감일" }
  },
  {
    "url": "http://www.saramin.co.kr/zf_user/jobs/relay/view?rec_idx=27614112",
    "active": "1",
    "company": { "detail": { "name": "커머스플러스" } },
    "position": {
      "title": "Server Engineer",
      "location": { "code": "101000", "name": "서울 &gt; 서울전체" },
      "job-type": { "code": "1", "name": "정규직" },
      "experience-level": { "code": "1", "min": 0, "max": 0, "name": "신입" }
    },
    "salary": { "code": 6, "name": "1,800~2,000만원" },
    "id": 27614112,
    "posting-timestamp": 1559191000,
    "expiration-timestamp": "1561820399",
    "close-type": { "code": "3", "name": "상시" }
  }
] } }
"""

private func http(_ status: Int) -> HTTPURLResponse {
    HTTPURLResponse(url: SaraminProvider.endpoint, statusCode: status, httpVersion: nil, headerFields: nil)!
}

@Suite("사람인 응답 해석")
struct SaraminParsingTests {
    @Test func parsesDocumentedResponse() throws {
        let (jobs, total) = try SaraminProvider.parse(Data(sampleResponse.utf8), response: http(200))
        #expect(total == 2)
        #expect(jobs.count == 2)

        let first = try #require(jobs.first)
        #expect(first.externalID == "27614114")
        #expect(first.title == "백엔드 개발자 (Kotlin/Spring) 채용")
        #expect(first.company == "(주)핀테크&랩")
        #expect(first.location == "서울 관악구, 서울 광진구")
        #expect(first.employmentType == "정규직")
        #expect(first.experienceLevel == "경력 2~5년")
        #expect(first.urlString.hasPrefix("https://"))
        #expect(first.postedAt == Date(timeIntervalSince1970: 1559191564))
        #expect(first.deadline == Date(timeIntervalSince1970: 1561820399))
        #expect(first.summary.contains("직무: 백엔드/서버개발"))
        #expect(first.summary.contains("키워드: Kotlin, Spring, MySQL"))
        #expect(first.isActive)
    }

    @Test func handlesNumbersWhereStringsAreExpected() throws {
        let (jobs, _) = try SaraminProvider.parse(Data(sampleResponse.utf8), response: http(200))
        let second = try #require(jobs.last)
        #expect(second.externalID == "27614112")
        #expect(second.postedAt == Date(timeIntervalSince1970: 1559191000))
    }

    @Test func rollingRecruitmentHasNoDeadline() throws {
        let (jobs, _) = try SaraminProvider.parse(Data(sampleResponse.utf8), response: http(200))
        let second = try #require(jobs.last)
        #expect(second.deadline == nil)
        #expect(second.summary.contains("마감: 상시"))
    }

    @Test(arguments: [
        ("1", JobProviderError.invalidAPIKey(.saramin)),
        ("2", JobProviderError.invalidAPIKey(.saramin)),
        ("4", JobProviderError.rateLimited(.saramin)),
    ])
    func mapsErrorCodes(code: String, expected: JobProviderError) {
        let body = #"{ "code": \#(code), "message": "오류" }"#
        #expect(throws: expected) {
            try SaraminProvider.parse(Data(body.utf8), response: http(200))
        }
    }

    @Test func nonJSONErrorReportsHTTPStatus() {
        #expect(throws: JobProviderError.server("HTTP 503")) {
            try SaraminProvider.parse(Data("<html>down</html>".utf8), response: http(503))
        }
    }

    @Test func emptyResultIsNotAnError() throws {
        let body = #"{ "jobs": { "count": 0, "start": 0, "total": "0", "job": [] } }"#
        let (jobs, total) = try SaraminProvider.parse(Data(body.utf8), response: http(200))
        #expect(jobs.isEmpty)
        #expect(total == 0)
    }
}

@Suite("사람인 요청")
struct SaraminRequestTests {
    @Test func buildsDocumentedQuery() throws {
        let provider = SaraminProvider(accessKey: "KEY")
        let since = Date(timeIntervalSince1970: 1_700_000_000)
        let query = JobSearchQuery(keywords: [], regionCodes: ["101000", "102000"], maxResultsPerKeyword: 110, postedSince: since)
        let request = provider.makeRequest(keyword: "C++", query: query, page: 1, count: 110)

        let url = try #require(request.url)
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }

        #expect(url.host() == "oapi.saramin.co.kr")
        #expect(url.path() == "/job-search")
        #expect(value("access-key") == "KEY")
        #expect(value("keywords") == "C++")
        #expect(url.absoluteString.contains("keywords=C%2B%2B"))
        #expect(value("loc_cd") == "101000,102000")
        #expect(value("published_min") == "1700000000")
        #expect(value("sort") == "pd")
        #expect(value("start") == "1")
        #expect(value("count") == "110")
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/json")
    }

    @Test func pagesUntilTotalAndDedupesAcrossKeywords() async throws {
        let recorder = RequestRecorder()
        var provider = SaraminProvider(accessKey: "KEY")
        provider.transport = { request in
            await recorder.record(request)
            let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!
            func value(_ name: String) -> Int { Int(items.first { $0.name == name }!.value!)! }
            // 서버에 공고가 150건 있고, 두 키워드 모두 같은 공고를 돌려준다고 가정
            let total = 150
            let page = value("start"), count = value("count")
            let ids = (page * count + 1)...min(total, (page + 1) * count)
            let jobs = ids.map { #"{ "id": "\#($0)", "active": 1, "position": { "title": "공고 \#($0)" } }"# }
            let body = #"{ "jobs": { "total": "\#(total)", "job": [\#(jobs.joined(separator: ","))] } }"#
            return (Data(body.utf8), http(200))
        }

        let query = JobSearchQuery(keywords: ["백엔드", "서버"], regionCodes: [], maxResultsPerKeyword: 330, postedSince: nil)
        let jobs = try await provider.fetch(query)

        // 키워드마다 110건 + 40건 두 페이지 → 요청 4번, 겹치는 공고는 한 번만
        #expect(jobs.count == 150)
        #expect(Set(jobs.map(\.externalID)).count == 150)
        #expect(await recorder.count == 4)
    }

    @Test func stopsAtMaxResultsPerKeyword() async throws {
        var provider = SaraminProvider(accessKey: "KEY")
        provider.transport = { request in
            let jobs = (1...50).map { #"{ "id": "\#($0)", "position": { "title": "공고" } }"# }
            let body = #"{ "jobs": { "total": "9999", "job": [\#(jobs.joined(separator: ","))] } }"#
            return (Data(body.utf8), http(200))
        }
        let query = JobSearchQuery(keywords: ["백엔드"], regionCodes: [], maxResultsPerKeyword: 50, postedSince: nil)
        #expect(try await provider.fetch(query).count == 50)
    }

    @Test func missingKeyFailsWithoutNetwork() async {
        let provider = SaraminProvider(accessKey: "")
        await #expect(throws: JobProviderError.missingAPIKey(.saramin)) {
            try await provider.fetch(JobSearchQuery(keywords: [], regionCodes: [], maxResultsPerKeyword: 10))
        }
    }
}

private actor RequestRecorder {
    private(set) var requests: [URLRequest] = []
    var count: Int { requests.count }
    func record(_ request: URLRequest) { requests.append(request) }
}

@Suite("검색 설정")
struct SearchSettingsTests {
    @Test func parsesCommaAndNewlineSeparatedList() {
        #expect(SearchSettings.parseList(" 백엔드, Kotlin\nSpring,, kotlin ") == ["백엔드", "Kotlin", "Spring"])
    }

    @Test func firstCollectionLooksBackSevenDays() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let since = SearchSettings.postedSince(lastCollectedAt: nil, now: now)
        #expect(now.timeIntervalSince(since) == 7 * 86_400)
    }

    @Test func laterCollectionsOverlapOneDay() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let last = now.addingTimeInterval(-3_600)
        let since = SearchSettings.postedSince(lastCollectedAt: last, now: now)
        #expect(last.timeIntervalSince(since) == 86_400)
    }
}
