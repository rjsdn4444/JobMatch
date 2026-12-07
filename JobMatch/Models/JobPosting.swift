import Foundation
import SwiftData

/// 수집한 채용 공고 한 건.
///
/// CloudKit 동기화 호환을 위해 모든 속성에 기본값을 두고, 관계는 옵셔널로 둔다.
/// CloudKit은 unique 제약을 지원하지 않으므로 중복 제거는 `dedupeKey`로 코드에서 처리한다.
@Model
final class JobPosting {
    var sourceRaw: String = JobSource.manual.rawValue
    /// 출처 사이트에서의 공고 ID
    var externalID: String = ""

    var title: String = ""
    var company: String = ""
    var location: String = ""
    var employmentType: String = ""
    var experienceLevel: String = ""
    var salaryText: String = ""
    var summary: String = ""
    var urlString: String = ""
    /// 공고 상세 페이지 본문 (분석에 쓰려고 상위 공고만 읽어 둔다. 이미지로만 된 공고는 비어 있다)
    var detailText: String = ""
    /// 상세 페이지를 읽어 본 시각 (본문이 없어도 다시 읽지 않기 위해)
    var detailCheckedAt: Date?
    /// 본문 이미지까지 읽어 본 시각 (이미지 읽기를 나중에 켜면 그때 다시 읽기 위해)
    var detailImagesCheckedAt: Date?

    var postedAt: Date?
    var deadline: Date?
    var collectedAt: Date = Date.now

    var isBookmarked: Bool = false
    var isHidden: Bool = false
    /// 새 추천 알림을 보낸 시각 (같은 공고를 두 번 알리지 않기 위해)
    var notifiedAt: Date?

    @Relationship(deleteRule: .cascade, inverse: \Recommendation.job)
    var recommendations: [Recommendation]? = []

    init(
        source: JobSource,
        externalID: String,
        title: String,
        company: String,
        location: String = "",
        employmentType: String = "",
        experienceLevel: String = "",
        salaryText: String = "",
        summary: String = "",
        urlString: String = "",
        postedAt: Date? = nil,
        deadline: Date? = nil
    ) {
        self.sourceRaw = source.rawValue
        self.externalID = externalID
        self.title = title
        self.company = company
        self.location = location
        self.employmentType = employmentType
        self.experienceLevel = experienceLevel
        self.salaryText = salaryText
        self.summary = summary
        self.urlString = urlString
        self.postedAt = postedAt
        self.deadline = deadline
    }

    var source: JobSource {
        get { JobSource(rawValue: sourceRaw) ?? .manual }
        set { sourceRaw = newValue.rawValue }
    }

    /// 같은 공고를 두 번 저장하지 않기 위한 키
    var dedupeKey: String { "\(sourceRaw):\(externalID)" }

    var url: URL? { URL(string: urlString) }

    /// 등록된 이력서들 중 가장 높은 적합도 점수
    var bestScore: Int? {
        recommendations?.map(\.score).max()
    }

    var sortedRecommendations: [Recommendation] {
        (recommendations ?? []).sorted { $0.score > $1.score }
    }

    /// 분석 입력으로 쓰는 공고 내용 (바뀌면 다시 분석)
    var analysisText: String {
        [title, company, experienceLevel, employmentType, location, summary, detailText].joined(separator: "\n")
    }

    /// 키워드 점수에 쓰는 공고 글 (요약 + 상세 본문)
    var keywordText: String {
        detailText.isEmpty ? summary : summary + "\n" + detailText
    }

    var snapshot: JobSnapshot {
        JobSnapshot(
            title: title,
            company: company,
            location: location,
            employmentType: employmentType,
            experienceLevel: experienceLevel,
            summary: summary,
            detail: detailText
        )
    }
}
