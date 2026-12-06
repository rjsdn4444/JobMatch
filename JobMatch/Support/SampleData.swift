import Foundation
import SwiftData

/// 화면 확인용 샘플 데이터. 실제 수집·분석 기능이 붙기 전까지 사용한다.
enum SampleData {
    static func insert(into context: ModelContext) {
        // 이미 샘플이 들어가 있으면 다시 넣지 않음
        let existing = (try? context.fetchCount(FetchDescriptor<JobPosting>(
            predicate: #Predicate { $0.externalID.starts(with: "sample-") }
        ))) ?? 0
        guard existing == 0 else { return }

        let resume = Resume(
            title: "백엔드 개발자 이력서",
            content: """
            경력 3년 백엔드 개발자
            - Kotlin, Spring Boot 기반 결제 API 개발 및 운영
            - MySQL 쿼리 튜닝으로 주요 API 응답 시간 40% 단축
            - AWS(ECS, RDS) 인프라 운영, GitHub Actions CI/CD 구축
            """,
            isPrimary: true
        )
        context.insert(resume)

        let calendar = Calendar.current
        func days(_ n: Int) -> Date { calendar.date(byAdding: .day, value: n, to: .now) ?? .now }

        let samples: [(JobPosting, Int, String, String)] = [
            (
                JobPosting(
                    source: .saramin, externalID: "sample-1",
                    title: "백엔드 개발자 (Kotlin/Spring)", company: "핀테크랩",
                    location: "서울 강남구", employmentType: "정규직", experienceLevel: "경력 2~5년",
                    salaryText: "회사 내규", summary: "결제·정산 시스템을 개발할 백엔드 개발자를 찾습니다.",
                    urlString: "https://example.com/jobs/1", postedAt: days(-1), deadline: days(14)
                ),
                92, "Kotlin·Spring 결제 API 경력이 직무와 정확히 일치", "Kafka 경험 언급 없음"
            ),
            (
                JobPosting(
                    source: .wanted, externalID: "sample-2",
                    title: "Server Engineer", company: "커머스플러스",
                    location: "서울 성동구", employmentType: "정규직", experienceLevel: "경력 3년 이상",
                    salaryText: "5,000만원 이상", summary: "대규모 트래픽 커머스 서버 개발",
                    urlString: "https://example.com/jobs/2", postedAt: days(-2), deadline: days(7)
                ),
                78, "AWS 운영·쿼리 튜닝 경험이 우대사항과 일치", "대규모 트래픽 처리 수치 부족"
            ),
            (
                JobPosting(
                    source: .work24, externalID: "sample-3",
                    title: "Java 웹 개발자", company: "공공IT솔루션",
                    location: "대전 유성구", employmentType: "정규직", experienceLevel: "경력 1년 이상",
                    summary: "공공기관 웹 시스템 유지보수", urlString: "https://example.com/jobs/3",
                    postedAt: days(-3), deadline: days(3)
                ),
                61, "Spring 기반 웹 개발 경험", "전자정부 프레임워크 경험 없음, 근무지 거리"
            ),
            (
                JobPosting(
                    source: .saramin, externalID: "sample-4",
                    title: "iOS 개발자", company: "모바일스튜디오",
                    location: "서울 마포구", employmentType: "정규직", experienceLevel: "신입~경력 3년",
                    summary: "Swift/SwiftUI 앱 개발", urlString: "https://example.com/jobs/4",
                    postedAt: days(0), deadline: days(21)
                ),
                0, "", ""
            ),
        ]

        for (job, score, reasons, gaps) in samples {
            context.insert(job)
            if score > 0 {
                context.insert(Recommendation(score: score, reasons: reasons, gaps: gaps, method: .ai, resume: resume, job: job))
            }
        }
    }

    /// SwiftUI 프리뷰용 메모리 저장소
    @MainActor
    static let previewContainer: ModelContainer = {
        let container = try! ModelContainer(
            for: Resume.self, JobPosting.self, Recommendation.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
        insert(into: container.mainContext)
        return container
    }()

    /// SwiftUI 프리뷰용 수집·분석 객체 (실제로 수집하지 않음)
    @MainActor
    static let previewRefresh = DailyRefresh(
        container: previewContainer,
        collector: JobCollector(),
        engine: RecommendationEngine()
    )
}
