import Foundation

/// 공고 상세 페이지의 본문(담당업무, 자격요건 등)을 읽는다.
///
/// 검색 결과에는 직무 키워드 정도만 있어서, AI가 자세히 분석할 상위 공고만 본문을 읽어 둔다.
/// 본문이 이미지로만 된 공고가 많아서, `readImages`가 켜져 있으면 본문 이미지를 받아 기기 안에서 글자를 읽는다.
nonisolated protocol JobDetailFetching: Sendable {
    func detailText(source: JobSource, externalID: String, readImages: Bool) async throws -> String?
}

nonisolated struct JobDetailFetcher: JobDetailFetching {
    /// 이보다 글이 짧으면 본문이 없는 것으로 본다 (이미지 공고)
    static let minimumCharacters = 80
    static let maximumCharacters = 4000
    /// 공고 하나에서 읽는 이미지 수와 크기 제한
    static let maxImages = 4
    static let maxImageBytes = 8_000_000

    var fetchPage: WebPage.Fetch = WebPage.defaultFetch
    var recognizeText: @Sendable (Data) async throws -> String = ImageTextRecognizer.recognize
    var imageDelay: Duration = WebPage.politeDelay

    /// 공고 본문만 담긴 페이지 주소 (두 사이트 모두 robots.txt가 허용한다)
    static func bodyURL(source: JobSource, externalID: String) -> URL? {
        guard !externalID.isEmpty, externalID.allSatisfy(\.isNumber) else { return nil }
        switch source {
        case .saramin:
            return URL(string: "https://www.saramin.co.kr/zf_user/jobs/relay/view-detail?rec_idx=\(externalID)")
        case .jobkorea:
            return URL(string: "https://www.jobkorea.co.kr/Recruit/GI_Read_Comt_Ifrm?Gno=\(externalID)")
        default:
            return nil
        }
    }

    func detailText(source: JobSource, externalID: String, readImages: Bool) async throws -> String? {
        guard let url = Self.bodyURL(source: source, externalID: externalID) else { return nil }
        let html = try await WebPage.html(at: url, fetch: fetchPage)
        if let text = Self.extract(html) { return text }
        guard readImages else { return nil }
        return try await textFromImages(Self.imageURLs(in: html, base: url))
    }

    // MARK: - 글자 본문

    static func extract(_ html: String) -> String? {
        let text = cleanedText(html)
        guard text.count >= minimumCharacters else { return nil }
        return String(text.prefix(maximumCharacters))
    }

    private static func cleanedText(_ html: String) -> String {
        let body = html
            .replacing(/(?s)<(script|style|noscript)[^>]*>.*?<\/\1>/.ignoresCase(), with: " ")
            .replacing(/(?s)<!--.*?-->/, with: " ")
        var text = WebPage.text(body)
        for noise in ["채용공고 상세", "홈페이지 입사 지원하기", "입사 지원하기"] {
            text = text.replacingOccurrences(of: noise, with: " ")
        }
        return text.replacing(/\s+/, with: " ").trimmingCharacters(in: .whitespaces)
    }

    // MARK: - 이미지 본문

    /// 본문 이미지 주소. 로고·아이콘·버튼 같은 작은 장식은 뺀다.
    static func imageURLs(in html: String, base: URL) -> [URL] {
        let body = html.replacing(/(?s)<!--.*?-->/, with: " ")
        var seen = Set<String>()
        var urls: [URL] = []
        for src in WebPage.allMatches(#"<img[^>]+src="([^"]+)""#, in: body) {
            let decoded = src.htmlDecoded
            let lowered = decoded.lowercased()
            guard !["logo", "icon", "btn", "button", "bullet", "blank", "spacer"].contains(where: lowered.contains),
                  !lowered.hasPrefix("data:"),
                  var url = URL(string: decoded, relativeTo: base)?.absoluteURL,
                  let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https"
            else { continue }
            // 같은 이미지를 https로 받는다
            if scheme == "http", var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                components.scheme = "https"
                url = components.url ?? url
            }
            if seen.insert(url.absoluteString).inserted { urls.append(url) }
        }
        return Array(urls.prefix(maxImages))
    }

    private func textFromImages(_ urls: [URL]) async throws -> String? {
        var parts: [String] = []
        for (index, url) in urls.enumerated() {
            if index > 0 { try await Task.sleep(for: imageDelay) }
            let (data, response) = try await fetchPage(WebPage.request(url))
            guard (response as? HTTPURLResponse)?.statusCode ?? 200 == 200,
                  data.count <= Self.maxImageBytes
            else { continue }
            let text = try await recognizeText(data).trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { parts.append(text) }
        }
        let text = parts.joined(separator: "\n")
            .replacing(/[ \t]+/, with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= Self.minimumCharacters else { return nil }
        return String(text.prefix(Self.maximumCharacters))
    }
}
