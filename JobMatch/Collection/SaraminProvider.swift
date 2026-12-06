import Foundation

/// 사람인 오픈 API (https://oapi.saramin.co.kr/guide/job-search)
///
/// - `GET https://oapi.saramin.co.kr/job-search?access-key=...`
/// - `Accept: application/json` 헤더로 JSON 응답을 받는다.
/// - 한 번에 최대 110건, `start`는 0부터 시작하는 페이지 번호.
nonisolated struct SaraminProvider: JobProvider {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    static let endpoint = URL(string: "https://oapi.saramin.co.kr/job-search")!
    static let maxPageSize = 110

    let accessKey: String
    /// 테스트에서 네트워크 대신 가짜 응답을 넣을 수 있게 분리
    var transport: Transport = { request in
        try await URLSession.shared.data(for: request)
    }

    var source: JobSource { .saramin }

    func fetch(_ query: JobSearchQuery) async throws -> [FetchedJob] {
        guard !accessKey.isEmpty else { throw JobProviderError.missingAPIKey(.saramin) }

        let keywords = query.keywords.isEmpty ? [""] : query.keywords
        let limit = max(1, query.maxResultsPerKeyword)
        // 페이지 번호(start)로 넘기므로 모든 페이지의 크기가 같아야 한다.
        let pageSize = min(Self.maxPageSize, limit)

        var results: [FetchedJob] = []
        var seenIDs: Set<String> = []

        for keyword in keywords {
            var page = 0
            var collected = 0
            while collected < limit {
                let request = makeRequest(keyword: keyword, query: query, page: page, count: pageSize)
                let (jobs, total) = try await fetchPage(request)

                for job in jobs.prefix(limit - collected) where seenIDs.insert(job.externalID).inserted {
                    results.append(job)
                }
                collected += jobs.count
                page += 1

                if jobs.count < pageSize || collected >= total { break }
            }
        }
        return results
    }

    // MARK: - 요청

    func makeRequest(keyword: String, query: JobSearchQuery, page: Int, count: Int) -> URLRequest {
        var components = URLComponents(url: Self.endpoint, resolvingAgainstBaseURL: false)!
        var items = [
            URLQueryItem(name: "access-key", value: accessKey),
            URLQueryItem(name: "sort", value: "pd"),
            URLQueryItem(name: "start", value: String(page)),
            URLQueryItem(name: "count", value: String(count)),
        ]
        let trimmed = keyword.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty {
            items.append(URLQueryItem(name: "keywords", value: trimmed))
        }
        if !query.regionCodes.isEmpty {
            items.append(URLQueryItem(name: "loc_cd", value: query.regionCodes.joined(separator: ",")))
        }
        if let since = query.postedSince {
            items.append(URLQueryItem(name: "published_min", value: String(Int(since.timeIntervalSince1970))))
        }
        components.queryItems = items
        // URLComponents는 '+'를 인코딩하지 않는데, 서버는 이를 공백으로 해석한다 (예: "C++").
        components.percentEncodedQuery = components.percentEncodedQuery?
            .replacingOccurrences(of: "+", with: "%2B")

        var request = URLRequest(url: components.url!)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 30
        return request
    }

    private func fetchPage(_ request: URLRequest) async throws -> (jobs: [FetchedJob], total: Int) {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await transport(request)
        } catch let error as URLError {
            throw JobProviderError.network(error.localizedDescription)
        }
        return try Self.parse(data, response: response)
    }

    // MARK: - 응답 해석

    static func parse(_ data: Data, response: URLResponse?) throws -> (jobs: [FetchedJob], total: Int) {
        let decoded: SaraminResponse
        do {
            decoded = try JSONDecoder().decode(SaraminResponse.self, from: data)
        } catch {
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw JobProviderError.server("HTTP \(http.statusCode)")
            }
            throw JobProviderError.server("응답 형식을 읽을 수 없어요")
        }

        // 오류 응답: { "code": 2, "message": "..." }
        if decoded.jobs == nil, let code = decoded.code?.value {
            let message = decoded.message ?? "알 수 없는 오류"
            switch code {
            case "1", "2": throw JobProviderError.invalidAPIKey(.saramin)
            case "3": throw JobProviderError.badRequest(message)
            case "4": throw JobProviderError.rateLimited(.saramin)
            default: throw JobProviderError.server(message)
            }
        }

        let jobs = (decoded.jobs?.job ?? []).compactMap(makeFetchedJob)
        let total = Int(decoded.jobs?.total?.value ?? "") ?? jobs.count
        return (jobs, total)
    }

    static func makeFetchedJob(_ job: SaraminResponse.Job) -> FetchedJob? {
        guard let id = job.id?.value, !id.isEmpty,
              let title = job.position?.title, !title.isEmpty
        else { return nil }

        let position = job.position
        let closeCode = job.closeType?.code?.value

        var summary: [String] = []
        if let industry = position?.industry?.name?.htmlDecoded, !industry.isEmpty {
            summary.append("업종: \(industry)")
        }
        if let jobCode = position?.jobCode?.name?.htmlDecoded, !jobCode.isEmpty {
            summary.append("직무: \(jobCode)")
        }
        if let keyword = job.keyword?.htmlDecoded, !keyword.isEmpty {
            summary.append("키워드: \(keyword.replacingOccurrences(of: ",", with: ", "))")
        }
        if let education = position?.requiredEducationLevel?.name?.htmlDecoded, !education.isEmpty {
            summary.append("학력: \(education)")
        }
        // 1 = 접수마감일. 그 외(채용시·상시·수시)는 마감일이 의미 없다.
        if closeCode != "1", let closeName = job.closeType?.name?.htmlDecoded, !closeName.isEmpty {
            summary.append("마감: \(closeName)")
        }

        return FetchedJob(
            source: .saramin,
            externalID: id,
            title: title.htmlDecoded,
            company: job.company?.detail?.name?.htmlDecoded ?? "",
            location: formatLocation(position?.location?.name?.htmlDecoded ?? ""),
            employmentType: position?.jobType?.name?.htmlDecoded ?? "",
            experienceLevel: position?.experienceLevel?.name?.htmlDecoded ?? "",
            salaryText: job.salary?.name?.htmlDecoded ?? "",
            summary: summary.joined(separator: "\n"),
            urlString: (job.url ?? "").replacingOccurrences(of: "http://", with: "https://"),
            postedAt: date(fromTimestamp: job.postingTimestamp?.value),
            deadline: closeCode == "1" ? date(fromTimestamp: job.expirationTimestamp?.value) : nil,
            isActive: job.active?.value != "0"
        )
    }

    /// "서울 > 관악구,서울 > 광진구" → "서울 관악구, 서울 광진구"
    static func formatLocation(_ raw: String) -> String {
        raw.components(separatedBy: ",")
            .map { $0.replacingOccurrences(of: " > ", with: " ").trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
    }

    static func date(fromTimestamp value: String?) -> Date? {
        guard let value, let seconds = Double(value), seconds > 0 else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }
}

// MARK: - 응답 모델

/// 사람인 응답은 같은 필드가 문자열/숫자로 섞여 오므로 (`"code": 2` / `"code": "2"`)
/// 둘 다 문자열로 받는다.
nonisolated struct LossyString: Decodable, Sendable, Equatable {
    let value: String

    init(_ value: String) { self.value = value }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let string = try? container.decode(String.self) {
            value = string
        } else if let int = try? container.decode(Int.self) {
            value = String(int)
        } else if let double = try? container.decode(Double.self) {
            value = String(double)
        } else {
            value = ""
        }
    }
}

nonisolated struct SaraminResponse: Decodable, Sendable {
    let jobs: Jobs?
    let code: LossyString?
    let message: String?

    struct Jobs: Decodable, Sendable {
        let total: LossyString?
        let job: [Job]?
    }

    struct CodeName: Decodable, Sendable {
        let code: LossyString?
        let name: String?
    }

    struct Job: Decodable, Sendable {
        let id: LossyString?
        let url: String?
        let active: LossyString?
        let company: Company?
        let position: Position?
        let keyword: String?
        let salary: CodeName?
        let postingTimestamp: LossyString?
        let expirationTimestamp: LossyString?
        let closeType: CodeName?

        enum CodingKeys: String, CodingKey {
            case id, url, active, company, position, keyword, salary
            case postingTimestamp = "posting-timestamp"
            case expirationTimestamp = "expiration-timestamp"
            case closeType = "close-type"
        }
    }

    struct Company: Decodable, Sendable {
        let detail: Detail?

        struct Detail: Decodable, Sendable {
            let name: String?
            let href: String?
        }
    }

    struct Position: Decodable, Sendable {
        let title: String?
        let industry: CodeName?
        let location: CodeName?
        let jobType: CodeName?
        let jobCode: CodeName?
        let experienceLevel: CodeName?
        let requiredEducationLevel: CodeName?

        enum CodingKeys: String, CodingKey {
            case title, industry, location
            case jobType = "job-type"
            case jobCode = "job-code"
            case experienceLevel = "experience-level"
            case requiredEducationLevel = "required-education-level"
        }
    }
}

nonisolated extension String {
    /// API가 가끔 HTML 엔티티(&gt; 등)를 그대로 넘겨서 풀어준다.
    var htmlDecoded: String {
        guard contains("&") else { return self }
        // 숫자 엔티티(&#12345; &#x1F600;)
        let numeric = self.replacing(/&#(x?)([0-9A-Fa-f]+);/) { match -> String in
            let radix = match.output.1.isEmpty ? 10 : 16
            guard let code = UInt32(match.output.2, radix: radix), let scalar = Unicode.Scalar(code) else {
                return String(match.output.0)
            }
            return String(Character(scalar))
        }
        return numeric
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&#039;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
    }
}
