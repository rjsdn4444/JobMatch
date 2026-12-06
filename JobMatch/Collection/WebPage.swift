import Foundation

/// 공개 웹 페이지를 읽을 때 쓰는 공통 도구.
///
/// 원칙: 로그인 없이 누구나 보는 페이지만, 앱 이름을 밝힌 User-Agent로, 요청 사이에 쉬면서 적게 읽는다.
nonisolated enum WebPage {
    static let userAgent = "JobMatch/1.0 (personal use; macOS/iOS)"
    /// 같은 사이트에 연달아 요청할 때 사이 간격
    static let politeDelay: Duration = .seconds(1.5)

    typealias Fetch = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    static let defaultFetch: Fetch = { request in
        try await URLSession.shared.data(for: request)
    }

    static func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("ko-KR,ko;q=0.9", forHTTPHeaderField: "Accept-Language")
        return request
    }

    /// 페이지를 받아 문자열로 돌려준다. 200이 아니면 오류.
    static func html(at url: URL, fetch: Fetch = defaultFetch) async throws -> String {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await fetch(request(url))
        } catch {
            throw JobProviderError.network(error.localizedDescription)
        }
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw JobProviderError.server("HTTP \(http.statusCode)")
        }
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw JobProviderError.server("페이지를 읽을 수 없어요.")
        }
        return text
    }

    // MARK: - HTML 조각 다루기

    /// 태그를 지우고 공백을 하나로 모은 글자만 남긴다.
    static func text(_ html: some StringProtocol) -> String {
        String(html)
            .replacing(/<[^>]+>/, with: " ")
            .htmlDecoded
            .replacing(/\s+/, with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// `<meta property="og:title" content="...">` 같은 메타 태그 값
    static func meta(_ name: String, in html: String) -> String? {
        let escaped = NSRegularExpression.escapedPattern(for: name)
        let patterns = [
            "<meta[^>]+(?:property|name)=\"\(escaped)\"[^>]+content=\"([^\"]*)\"",
            "<meta[^>]+content=\"([^\"]*)\"[^>]+(?:property|name)=\"\(escaped)\"",
        ]
        for pattern in patterns {
            if let value = firstMatch(pattern, in: html), !value.isEmpty {
                return value.htmlDecoded.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return nil
    }

    /// 첫 번째 캡처 그룹
    static func firstMatch(_ pattern: String, in text: String, options: NSRegularExpression.Options = [.caseInsensitive]) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1,
              let range = Range(match.range(at: 1), in: text)
        else { return nil }
        return String(text[range])
    }

    /// 모든 매치의 첫 번째 캡처 그룹
    static func allMatches(_ pattern: String, in text: String, options: NSRegularExpression.Options = [.caseInsensitive, .dotMatchesLineSeparators]) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard match.numberOfRanges > 1, let range = Range(match.range(at: 1), in: text) else { return nil }
            return String(text[range])
        }
    }

    /// 한국 시간 기준 날짜 (yyyy-MM-dd 등)
    static func date(_ text: String, format: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Seoul")
        formatter.dateFormat = format
        return formatter.date(from: text)
    }
}
