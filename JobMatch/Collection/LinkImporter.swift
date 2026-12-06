import CryptoKit
import Foundation

/// 사용자가 붙여넣은 공고 링크 하나를 읽어 공고로 만든다.
///
/// 1. 페이지에 검색엔진용 구조화 데이터(JSON-LD `JobPosting`)가 있으면 그것을 쓴다. (잡코리아, 원티드 등)
/// 2. 없으면 공유용 메타 태그(og:title, og:description)에서 읽는다. (사람인 등)
/// 사람인·잡코리아 링크는 공고 ID로 저장해서, 자동 수집된 같은 공고와 합쳐진다.
nonisolated enum LinkImporter {
    enum ImportError: LocalizedError, Equatable {
        case invalidURL
        case notAJobPage

        var errorDescription: String? {
            switch self {
            case .invalidURL: "올바른 공고 링크가 아니에요. https://로 시작하는 주소를 넣어 주세요."
            case .notAJobPage: "이 페이지에서 공고 정보를 찾지 못했어요."
            }
        }
    }

    static func importJob(from text: String, fetch: WebPage.Fetch = WebPage.defaultFetch, now: Date = .now) async throws -> FetchedJob {
        guard let url = normalizedURL(text) else { throw ImportError.invalidURL }
        let identity = identify(url)
        let html = try await WebPage.html(at: identity.fetchURL, fetch: fetch)
        return try parse(html, identity: identity, now: now)
    }

    /// 앞뒤 공백·따옴표를 지우고, 스킴이 없으면 https를 붙인다.
    static func normalizedURL(_ text: String) -> URL? {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'<>")))
        if !trimmed.contains("://") { trimmed = "https://" + trimmed }
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http", let host = url.host, host.contains(".")
        else { return nil }
        return url
    }

    struct Identity: Equatable {
        var source: JobSource
        var externalID: String
        /// 읽을 주소
        var fetchURL: URL
        /// 저장할 주소 (추적용 파라미터를 뺀 것)
        var canonicalURL: String
    }

    static func identify(_ url: URL) -> Identity {
        let host = url.host?.lowercased() ?? ""
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []

        if host.hasSuffix("saramin.co.kr"),
           let id = items.first(where: { $0.name == "rec_idx" })?.value, id.allSatisfy(\.isNumber) {
            let canonical = "https://www.saramin.co.kr/zf_user/jobs/relay/view?rec_idx=\(id)"
            return Identity(source: .saramin, externalID: id, fetchURL: URL(string: canonical)!, canonicalURL: canonical)
        }
        if host.hasSuffix("jobkorea.co.kr"),
           let id = WebPage.firstMatch(#"/GI_Read/(\d+)"#, in: url.path) {
            let canonical = "https://www.jobkorea.co.kr/Recruit/GI_Read/\(id)"
            return Identity(source: .jobkorea, externalID: id, fetchURL: URL(string: canonical)!, canonicalURL: canonical)
        }

        // 그 밖의 사이트: 추적용 파라미터를 빼고, 주소로 ID를 만든다
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        components?.fragment = nil
        let kept = items.filter { item in
            let name = item.name.lowercased()
            return !name.hasPrefix("utm_") && !["ref", "referrer", "source", "fbclid", "gclid"].contains(name)
        }
        components?.queryItems = kept.isEmpty ? nil : kept
        let canonical = components?.url?.absoluteString ?? url.absoluteString
        let digest = SHA256.hash(data: Data(canonical.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        return Identity(source: .manual, externalID: "link-\(digest)", fetchURL: url, canonicalURL: canonical)
    }

    // MARK: - 파싱

    static func parse(_ html: String, identity: Identity, now: Date) throws -> FetchedJob {
        var job = FetchedJob(
            source: identity.source,
            externalID: identity.externalID,
            title: "",
            company: "",
            urlString: identity.canonicalURL
        )
        if let posting = jobPosting(in: html) {
            apply(posting, to: &job)
        }
        applyMetaTags(html, to: &job)

        guard !job.title.isEmpty else { throw ImportError.notAJobPage }
        // 직접 고른 공고는 마감이 지났어도 저장한다
        job.isActive = true
        return job
    }

    /// JSON-LD 중 @type이 JobPosting인 객체
    static func jobPosting(in html: String) -> [String: Any]? {
        let scripts = WebPage.allMatches(#"<script[^>]*type="application/ld\+json"[^>]*>(.*?)</script>"#, in: html)
        for script in scripts {
            guard let data = script.trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data)
            else { continue }
            if let found = findJobPosting(json) { return found }
        }
        return nil
    }

    private static func findJobPosting(_ json: Any) -> [String: Any]? {
        if let dict = json as? [String: Any] {
            let type = dict["@type"]
            if (type as? String) == "JobPosting" || (type as? [String])?.contains("JobPosting") == true {
                return dict
            }
            if let graph = dict["@graph"] { return findJobPosting(graph) }
        } else if let array = json as? [Any] {
            for element in array {
                if let found = findJobPosting(element) { return found }
            }
        }
        return nil
    }

    static func apply(_ posting: [String: Any], to job: inout FetchedJob) {
        job.title = string(posting["title"]).map(WebPage.text) ?? ""
        if let organization = posting["hiringOrganization"] as? [String: Any] {
            job.company = string(organization["name"]).map(WebPage.text) ?? ""
        } else if let name = string(posting["hiringOrganization"]) {
            job.company = WebPage.text(name)
        }
        job.location = location(posting["jobLocation"])
        job.employmentType = employmentType(posting["employmentType"])
        job.experienceLevel = experience(posting["experienceRequirements"])
        job.postedAt = string(posting["datePosted"]).flatMap(date)
        job.deadline = string(posting["validThrough"]).flatMap(date).flatMap { date in
            Calendar.current.component(.year, from: date) < 2060 ? date : nil
        }

        var summary: [String] = []
        if let description = string(posting["description"]).map(WebPage.text), !description.isEmpty {
            summary.append(String(description.prefix(1500)))
        }
        if let education = string(posting["educationRequirements"]).map(WebPage.text), !education.isEmpty {
            summary.append("학력: \(education)")
        }
        if let skills = string(posting["skills"]).map(WebPage.text), !skills.isEmpty {
            summary.append("기술: \(skills)")
        }
        job.summary = summary.joined(separator: "\n")
    }

    /// og:title·og:description으로 비어 있는 칸을 채운다.
    static func applyMetaTags(_ html: String, to job: inout FetchedJob) {
        let rawTitle = WebPage.meta("og:title", in: html)
            ?? WebPage.firstMatch(#"<title[^>]*>(.*?)</title>"#, in: html, options: [.caseInsensitive, .dotMatchesLineSeparators]).map(WebPage.text)
            ?? ""
        let description = WebPage.meta("og:description", in: html) ?? WebPage.meta("description", in: html) ?? ""

        if job.title.isEmpty, !rawTitle.isEmpty {
            var title = rawTitle
                .replacing(/\s*[-|]\s*(사람인|잡코리아|원티드|Wanted|JobKorea|Saramin)\s*$/.ignoresCase(), with: "")
                .replacing(/\s*\(D-\d+\)\s*$/, with: "")
            // 사람인: "[회사] 제목"
            if job.company.isEmpty, let match = title.firstMatch(of: /^\[(.+?)\]\s*(.+)$/) {
                job.company = String(match.output.1)
                title = String(match.output.2).replacing(/\s*\(D-\d+\)\s*$/, with: "")
            }
            job.title = title.trimmingCharacters(in: .whitespaces)
        }

        // "경력:경력무관, 학력:학력무관, 마감일:2026-12-16" 같은 항목
        let fields = keyValues(description)
        // 구조화 데이터가 "경력"뿐이고 메타 태그에 연수가 있으면 더 자세한 쪽을 쓴다
        if let value = fields["경력"],
           job.experienceLevel.isEmpty || (!job.experienceLevel.contains(where: \.isNumber) && value.contains(where: \.isNumber)) {
            job.experienceLevel = value
        }
        if job.location.isEmpty, let value = fields["근무지역"] ?? fields["지역"] ?? fields["근무지"] { job.location = value }
        if job.salaryText.isEmpty, let value = fields["급여"] { job.salaryText = value }
        if job.deadline == nil, let value = fields["마감일"] {
            job.deadline = WebPage.date(String(value.prefix(10)), format: "yyyy-MM-dd")
        }
        if job.summary.isEmpty, !description.isEmpty {
            job.summary = description
        }
    }

    static func keyValues(_ text: String) -> [String: String] {
        var result: [String: String] = [:]
        for part in text.split(separator: ",") {
            let pieces = part.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if pieces.count == 2, !pieces[0].isEmpty, !pieces[1].isEmpty, result[pieces[0]] == nil {
                result[pieces[0]] = pieces[1]
            }
        }
        return result
    }

    // MARK: - JSON-LD 값 다루기

    private static func string(_ value: Any?) -> String? {
        if let text = value as? String { return text }
        if let number = value as? NSNumber { return number.stringValue }
        return nil
    }

    private static func date(_ text: String) -> Date? {
        let day = String(text.prefix(10))
        return WebPage.date(day, format: "yyyy-MM-dd")
    }

    private static func location(_ value: Any?) -> String {
        let places: [Any] = (value as? [Any]) ?? (value.map { [$0] } ?? [])
        let names = places.compactMap { place -> String? in
            guard let place = place as? [String: Any] else { return string(place) }
            if let address = place["address"] as? [String: Any] {
                let parts = [address["addressRegion"], address["addressLocality"]].compactMap(string).filter { !$0.isEmpty }
                if !parts.isEmpty { return parts.joined(separator: " ") }
                if let street = string(address["streetAddress"]) {
                    // "서울 강남구 선릉로 428" → "서울 강남구"
                    return street.split(separator: " ").prefix(2).joined(separator: " ")
                }
            }
            return string(place["name"])
        }
        return names.first.map { names.count > 1 ? "\($0) 외 \(names.count - 1)" : $0 } ?? ""
    }

    private static func employmentType(_ value: Any?) -> String {
        let codes = (value as? [Any])?.compactMap(string) ?? [string(value)].compactMap { $0 }
        let names = codes.map { code in
            switch code.uppercased() {
            case "FULL_TIME": "정규직"
            case "PART_TIME": "파트타임"
            case "CONTRACTOR": "계약직"
            case "TEMPORARY": "임시직"
            case "INTERN": "인턴"
            case "VOLUNTEER": "자원봉사"
            case "PER_DIEM": "일용직"
            default: code
            }
        }
        return names.joined(separator: ", ")
    }

    private static func experience(_ value: Any?) -> String {
        if let text = string(value) { return WebPage.text(text) }
        if let dict = value as? [String: Any], let months = dict["monthsOfExperience"] as? NSNumber {
            let years = months.intValue / 12
            return years > 0 ? "경력 \(years)년 이상" : "신입"
        }
        return ""
    }
}
