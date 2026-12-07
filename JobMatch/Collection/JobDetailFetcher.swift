import Foundation

/// 공고 상세 페이지의 본문(담당업무, 자격요건 등)을 읽는다.
///
/// 검색 결과에는 직무 키워드 정도만 있어서, AI가 자세히 분석할 상위 공고만 본문을 읽어 둔다.
/// 본문이 이미지로만 된 공고가 많아서, 글이 거의 없으면 nil을 돌려준다.
nonisolated protocol JobDetailFetching: Sendable {
    func detailText(source: JobSource, externalID: String) async throws -> String?
}

nonisolated struct JobDetailFetcher: JobDetailFetching {
    /// 이보다 글이 짧으면 이미지 공고로 보고 버린다
    static let minimumCharacters = 80
    static let maximumCharacters = 4000

    var fetchPage: WebPage.Fetch = WebPage.defaultFetch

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

    func detailText(source: JobSource, externalID: String) async throws -> String? {
        guard let url = Self.bodyURL(source: source, externalID: externalID) else { return nil }
        let html = try await WebPage.html(at: url, fetch: fetchPage)
        return Self.extract(html)
    }

    static func extract(_ html: String) -> String? {
        let body = html
            .replacing(/(?s)<(script|style|noscript)[^>]*>.*?<\/\1>/.ignoresCase(), with: " ")
            .replacing(/(?s)<!--.*?-->/, with: " ")
        var text = WebPage.text(body)
        for noise in ["채용공고 상세", "홈페이지 입사 지원하기", "입사 지원하기"] {
            text = text.replacingOccurrences(of: noise, with: " ")
        }
        text = text.replacing(/\s+/, with: " ").trimmingCharacters(in: .whitespaces)
        guard text.count >= minimumCharacters else { return nil }
        return String(text.prefix(maximumCharacters))
    }
}
