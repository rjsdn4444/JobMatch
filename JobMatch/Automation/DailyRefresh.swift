import Foundation
import Observation
import SwiftData
#if os(macOS)
import AppKit
#endif

enum RefreshTrigger {
    /// 사용자가 "지금 수집"을 누름
    case manual
    /// 매일 정해진 시각 자동 실행
    case scheduled
}

/// 새로 추천 목록에 들어온 공고 (알림용)
struct NewRecommendation: Equatable {
    var company: String
    var title: String
    var score: Int
}

/// 수집 → 분석 → 알림을 한 번에 실행하고, Mac에서는 매일 정해진 시각에 자동으로 돌린다.
@Observable
final class DailyRefresh {
    static let enabledKey = "auto.enabled"
    static let hourKey = "auto.hour"
    static let minuteKey = "auto.minute"
    static let lastSuccessKey = "auto.lastSuccessAt"
    static let lastAttemptKey = "auto.lastAttemptAt"
    static let defaultHour = 8
    static let defaultMinute = 0

    let collector: JobCollector
    let engine: RecommendationEngine
    var notifier: any RecommendationNotifier = SystemNotifier()
    var defaults: UserDefaults = .standard

    private let container: ModelContainer
    private(set) var isRunning = false
    /// 화면의 "다음 실행" 표시를 갱신하기 위한 값
    private(set) var lastCheckedAt = Date.now

    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var wakeObserver: NSObjectProtocol?

    init(container: ModelContainer, collector: JobCollector, engine: RecommendationEngine) {
        self.container = container
        self.collector = collector
        self.engine = engine
    }

    var isBusy: Bool {
        isRunning || collector.isCollecting || engine.isAnalyzing
    }

    // MARK: - 설정

    var isEnabled: Bool { defaults.bool(forKey: Self.enabledKey) }

    var hour: Int {
        defaults.object(forKey: Self.hourKey) as? Int ?? Self.defaultHour
    }

    var minute: Int {
        defaults.object(forKey: Self.minuteKey) as? Int ?? Self.defaultMinute
    }

    var lastSuccess: Date? { defaults.object(forKey: Self.lastSuccessKey) as? Date }
    var lastAttempt: Date? { defaults.object(forKey: Self.lastAttemptKey) as? Date }

    var nextRun: Date? {
        guard isEnabled else { return nil }
        _ = lastCheckedAt // 관찰 대상에 넣어서 주기적으로 다시 계산되게 함
        return Schedule.nextRun(now: .now, lastSuccess: lastSuccess, lastAttempt: lastAttempt, hour: hour, minute: minute)
    }

    /// 자동 수집을 켜거나 끈다. 켤 때는 알림 권한을 묻고, 이미 있는 추천은 알림 대상에서 뺀다.
    func setEnabled(_ enabled: Bool) async {
        defaults.set(enabled, forKey: Self.enabledKey)
        if enabled {
            _ = await notifier.requestAuthorization()
            // 켠 직후 바로 돌지 않도록 오늘은 이미 실행한 것으로 본다 (바로 받으려면 "지금 수집")
            defaults.set(Date.now, forKey: Self.lastSuccessKey)
            _ = try? Self.markNewRecommendations(in: container.mainContext, now: .now)
        }
        lastCheckedAt = .now
    }

    func setTime(hour: Int, minute: Int) {
        defaults.set(hour, forKey: Self.hourKey)
        defaults.set(minute, forKey: Self.minuteKey)
        lastCheckedAt = .now
    }

    // MARK: - 실행

    /// 수집과 분석을 하고, 새로 추천 목록에 들어온 공고를 돌려준다.
    @discardableResult
    func refresh(trigger: RefreshTrigger, now: Date = .now) async -> [NewRecommendation] {
        guard !isRunning else { return [] }
        isRunning = true
        defer { isRunning = false }

        let context = container.mainContext
        // 다른 기기에서 동기화된 중복을 먼저 정리해야 같은 공고를 두 번 분석·알림하지 않는다
        _ = try? SyncDeduplicator.run(in: context)
        await collector.collect(into: context, now: now)
        await engine.analyze(in: context, now: now)
        // 수동 실행에서도 표시해 둬야 나중에 자동 실행 때 같은 공고를 또 알리지 않는다
        return (try? Self.markNewRecommendations(in: context, now: now)) ?? []
    }

    /// 예정 시각이 지났으면 실행한다. 타이머·잠자기 해제·앱 시작 때 호출된다.
    func runIfDue(now: Date = .now) async {
        lastCheckedAt = now
        guard isEnabled, !isBusy else { return }
        guard Schedule.isDue(now: now, lastSuccess: lastSuccess, lastAttempt: lastAttempt, hour: hour, minute: minute) else {
            return
        }

        let today = Schedule.scheduledTime(on: now, hour: hour, minute: minute)
        let isFirstAttemptToday = (lastAttempt ?? .distantPast) < today
        defaults.set(now, forKey: Self.lastAttemptKey)

        let newJobs = await refresh(trigger: .scheduled, now: now)
        let report = collector.lastReport

        if report?.succeeded == true {
            defaults.set(now, forKey: Self.lastSuccessKey)
            if !newJobs.isEmpty {
                await notifier.post(title: "새 추천 공고 \(newJobs.count)건", body: Self.notificationBody(newJobs))
            }
        } else if isFirstAttemptToday {
            // 재시도는 1시간마다 하지만 실패 알림은 하루 한 번만
            let reason = report?.errors.first ?? "알 수 없는 오류"
            await notifier.post(title: "오늘 공고 수집에 실패했어요", body: "\(reason)\n1시간마다 다시 시도해요.")
        }
        lastCheckedAt = .now
    }

    /// 1분마다, 그리고 Mac이 잠자기에서 깨어날 때 예정 시각을 확인한다.
    func start() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.runIfDue() }
        }
        timer.tolerance = 30
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer

        #if os(macOS)
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in await self?.runIfDue() }
        }
        #endif

        Task { await runIfDue() }
    }

    // MARK: - 새 추천 표시

    /// 아직 알리지 않은 추천 공고(최소 점수 이상)를 찾아 알림 완료로 표시한다. 점수 높은 순.
    static func markNewRecommendations(in context: ModelContext, now: Date) throws -> [NewRecommendation] {
        let descriptor = FetchDescriptor<JobPosting>(predicate: #Predicate { $0.notifiedAt == nil && !$0.isHidden })
        var result: [NewRecommendation] = []
        for job in try context.fetch(descriptor) {
            guard let score = job.bestScore, score >= RecommendationEngine.minimumRecommendedScore else { continue }
            job.notifiedAt = now
            result.append(NewRecommendation(company: job.company, title: job.title, score: score))
        }
        try context.save()
        return result.sorted { $0.score > $1.score }
    }

    static func notificationBody(_ jobs: [NewRecommendation], limit: Int = 3) -> String {
        var lines = jobs.prefix(limit).map { "\($0.company) · \($0.title) (\($0.score)점)" }
        if jobs.count > limit {
            lines.append("외 \(jobs.count - limit)건")
        }
        return lines.joined(separator: "\n")
    }
}
