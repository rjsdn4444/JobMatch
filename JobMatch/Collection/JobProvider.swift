import Foundation

/// 공고 검색 조건. 설정 화면에서 정한 값으로 만들어진다.
nonisolated struct JobSearchQuery: Sendable, Equatable {
    /// 키워드마다 따로 검색해서 합친다. 비어 있으면 키워드 없이 검색.
    var keywords: [String]
    /// 사람인 지역 코드 (예: 101000 = 서울 전체). 비어 있으면 전 지역.
    var regionCodes: [String]
    /// 키워드 하나당 가져올 최대 공고 수
    var maxResultsPerKeyword: Int
    /// 이 시각 이후 등록된 공고만
    var postedSince: Date?
}

/// 출처와 상관없이 공통 형태로 변환한 공고. SwiftData에 넣기 전 단계.
nonisolated struct FetchedJob: Sendable, Equatable {
    var source: JobSource
    var externalID: String
    var title: String
    var company: String
    var location: String = ""
    var employmentType: String = ""
    var experienceLevel: String = ""
    var salaryText: String = ""
    var summary: String = ""
    var urlString: String = ""
    var postedAt: Date?
    var deadline: Date?
    /// false면 마감된 공고
    var isActive: Bool = true
}

/// 공고 출처(사람인, 고용24 등)마다 하나씩 구현한다.
nonisolated protocol JobProvider: Sendable {
    var source: JobSource { get }
    func fetch(_ query: JobSearchQuery) async throws -> [FetchedJob]
}

nonisolated enum JobProviderError: LocalizedError, Equatable {
    case missingAPIKey(JobSource)
    case invalidAPIKey(JobSource)
    case rateLimited(JobSource)
    case badRequest(String)
    case server(String)
    case network(String)

    var errorDescription: String? {
        switch self {
        case .missingAPIKey(let source):
            "\(source.displayName) API 키가 없어요. 설정에서 입력해 주세요."
        case .invalidAPIKey(let source):
            "\(source.displayName) API 키가 올바르지 않아요. 설정에서 확인해 주세요."
        case .rateLimited(let source):
            "\(source.displayName) API의 하루 호출 한도를 넘었어요. 내일 다시 시도해 주세요."
        case .badRequest(let message):
            "검색 조건이 올바르지 않아요: \(message)"
        case .server(let message):
            "서버 오류: \(message)"
        case .network(let message):
            "네트워크 오류: \(message)"
        }
    }
}
