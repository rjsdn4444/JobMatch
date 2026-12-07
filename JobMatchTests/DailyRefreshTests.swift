import Foundation
import SwiftData
import Testing
@testable import JobMatch

private var seoul: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
    return calendar
}

/// 2026-12-07 (월) 서울 시각
private func date(_ hour: Int, _ minute: Int = 0, day: Int = 7) -> Date {
    seoul.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
}

@Suite("자동 수집 시각 판단")
struct ScheduleTests {
    private func isDue(_ now: Date, success: Date? = nil, attempt: Date? = nil) -> Bool {
        Schedule.isDue(now: now, lastSuccess: success, lastAttempt: attempt, hour: 8, minute: 0, calendar: seoul)
    }

    @Test func notBeforeScheduledTime() {
        #expect(!isDue(date(7, 59), success: date(8, day: 6)))
    }

    @Test func dueAfterScheduledTimeIfNotYetRunToday() {
        #expect(isDue(date(8, 0), success: date(8, day: 6)))
        // Mac이 꺼져 있다가 오후에 켜져도 실행
        #expect(isDue(date(15, 30), success: date(8, day: 6)))
    }

    @Test func onlyOncePerDayAfterSuccess() {
        #expect(!isDue(date(9), success: date(8, 1)))
        #expect(isDue(date(8, day: 8), success: date(8, 1)))
    }

    @Test func retriesHourlyAfterFailure() {
        #expect(!isDue(date(8, 30), success: date(8, day: 6), attempt: date(8, 0)))
        #expect(isDue(date(9, 0), success: date(8, day: 6), attempt: date(8, 0)))
    }

    @Test func nextRunTimes() {
        func next(_ now: Date, success: Date? = nil, attempt: Date? = nil) -> Date {
            Schedule.nextRun(now: now, lastSuccess: success, lastAttempt: attempt, hour: 8, minute: 0, calendar: seoul)
        }
        #expect(next(date(7), success: date(8, day: 6)) == date(8))
        #expect(next(date(10), success: date(8, 5)) == date(8, day: 8))
        #expect(next(date(8, 20), success: date(8, day: 6), attempt: date(8)) == date(9))
    }
}

// MARK: - 수집·분석·알림

private actor PostedNotifications {
    var items: [(title: String, body: String)] = []
    func add(_ title: String, _ body: String) { items.append((title, body)) }
}

private struct StubNotifier: RecommendationNotifier {
    let posted = PostedNotifications()
    func requestAuthorization() async -> Bool { true }
    func post(title: String, body: String) async { await posted.add(title, body) }
}

private struct StubProvider: JobProvider {
    var source: JobSource = .saramin
    var result: Result<[FetchedJob], JobProviderError>
    func fetch(_ query: JobSearchQuery) async throws -> [FetchedJob] { try result.get() }
}

private struct FixedAnalyzer: MatchAnalyzer {
    var availability: AnalyzerAvailability = .available
    func summarizeResume(_ text: String) async throws -> String { "경력: 3년" }
    func assess(profile: String, job: JobSnapshot) async throws -> MatchAssessmentResult {
        MatchAssessmentResult(score: job.title.contains("백엔드") ? 85 : 40, reasons: ["일치"], gaps: [])
    }
    func prepare(profile: String, job: JobSnapshot) async throws -> ApplicationPrep {
        ApplicationPrep(questions: ["질문"])
    }
}

@Suite("매일 자동 실행")
@MainActor
struct DailyRefreshTests {
    let container: ModelContainer
    let defaults: UserDefaults
    fileprivate let notifier = StubNotifier()

    init() throws {
        container = try ModelContainer(
            for: Resume.self, JobPosting.self, Recommendation.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
        let name = "DailyRefreshTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        container.mainContext.insert(Resume(title: "백엔드", content: "백엔드 Kotlin Spring MySQL 경력 3년"))
    }

    private func fetched(_ id: String, _ title: String) -> FetchedJob {
        FetchedJob(source: .saramin, externalID: id, title: title, company: "회사\(id)", summary: "키워드: Kotlin, Spring")
    }

    private func makeRefresh(_ result: Result<[FetchedJob], JobProviderError>) -> DailyRefresh {
        let collector = JobCollector()
        collector.defaults = defaults
        collector.makeProviders = { ([StubProvider(result: result)], []) }
        let engine = RecommendationEngine()
        engine.defaults = defaults
        engine.analyzer = FixedAnalyzer()
        engine.detailFetcher = nil
        let refresh = DailyRefresh(container: container, collector: collector, engine: engine)
        refresh.defaults = defaults
        refresh.notifier = notifier
        defaults.set(true, forKey: DailyRefresh.enabledKey)
        defaults.set(8, forKey: DailyRefresh.hourKey)
        defaults.set(0, forKey: DailyRefresh.minuteKey)
        return refresh
    }

    @Test func scheduledRunNotifiesNewRecommendationsOnce() async throws {
        let refresh = makeRefresh(.success([fetched("1", "백엔드 개발자"), fetched("2", "Kotlin 서버")]))
        let morning = Calendar.current.date(bySettingHour: 8, minute: 5, second: 0, of: .now)!

        await refresh.runIfDue(now: morning)

        let posted = await notifier.posted.items
        #expect(posted.count == 1)
        #expect(posted.first?.title == "새 추천 공고 1건")
        // AI 85점에 키워드 점수가 10% 섞인다
        #expect(posted.first?.body.contains("백엔드 개발자 (") == true)
        #expect(refresh.lastSuccess == morning)

        // 같은 날 다시 확인해도 실행하지 않음
        await refresh.runIfDue(now: morning.addingTimeInterval(3 * 3600))
        #expect(await notifier.posted.items.count == 1)
    }

    @Test func manualRunMarksJobsSoScheduledRunDoesNotRepeatThem() async throws {
        let refresh = makeRefresh(.success([fetched("1", "백엔드 개발자")]))
        let new = await refresh.refresh(trigger: .manual)
        #expect(new.map(\.title) == ["백엔드 개발자"])
        #expect(await notifier.posted.items.isEmpty)

        let morning = Calendar.current.date(bySettingHour: 8, minute: 5, second: 0, of: .now)!
        await refresh.runIfDue(now: morning)
        #expect(await notifier.posted.items.isEmpty)
    }

    @Test func failureNotifiesOnceAndRetriesLater() async throws {
        let refresh = makeRefresh(.failure(.rateLimited(.saramin)))
        let morning = Calendar.current.date(bySettingHour: 8, minute: 5, second: 0, of: .now)!

        await refresh.runIfDue(now: morning)
        await refresh.runIfDue(now: morning.addingTimeInterval(30 * 60))   // 재시도 대기 중
        await refresh.runIfDue(now: morning.addingTimeInterval(61 * 60))   // 재시도 (알림 없음)

        let posted = await notifier.posted.items
        #expect(posted.count == 1)
        #expect(posted.first?.title == "오늘 공고 수집에 실패했어요")
        #expect(refresh.lastSuccess == nil)
        #expect(refresh.lastAttempt == morning.addingTimeInterval(61 * 60))
    }

    @Test func disabledDoesNothing() async throws {
        let refresh = makeRefresh(.success([fetched("1", "백엔드 개발자")]))
        defaults.set(false, forKey: DailyRefresh.enabledKey)
        await refresh.runIfDue(now: Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: .now)!)
        #expect(refresh.collector.lastReport == nil)
    }

    @Test func notificationBodyListsTopThree() {
        let jobs = (1...5).map { NewRecommendation(company: "회사\($0)", title: "공고\($0)", score: 90 - $0) }
        let body = DailyRefresh.notificationBody(jobs)
        #expect(body.components(separatedBy: "\n").count == 4)
        #expect(body.hasSuffix("외 2건"))
    }
}
