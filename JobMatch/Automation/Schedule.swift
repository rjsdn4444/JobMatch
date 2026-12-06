import Foundation

/// 매일 정해진 시각에 한 번 실행할지 판단하는 순수 로직 (테스트하기 쉽게 날짜만 다룬다).
nonisolated enum Schedule {
    /// 실패하면 이 간격으로 다시 시도한다.
    static let retryInterval: TimeInterval = 60 * 60

    static func scheduledTime(on date: Date, hour: Int, minute: Int, calendar: Calendar = .current) -> Date {
        calendar.date(bySettingHour: hour, minute: minute, second: 0, of: date) ?? date
    }

    /// 오늘 예정 시각이 지났고, 오늘 아직 성공하지 않았고, 최근에 시도하지 않았으면 실행한다.
    /// Mac이 꺼져 있거나 잠자기 중이라 놓친 경우에도 다음 확인 때 실행된다.
    static func isDue(
        now: Date,
        lastSuccess: Date?,
        lastAttempt: Date?,
        hour: Int,
        minute: Int,
        calendar: Calendar = .current
    ) -> Bool {
        let today = scheduledTime(on: now, hour: hour, minute: minute, calendar: calendar)
        guard now >= today else { return false }
        if let lastSuccess, lastSuccess >= today { return false }
        if let lastAttempt, lastAttempt >= today, now.timeIntervalSince(lastAttempt) < retryInterval {
            return false
        }
        return true
    }

    /// 화면에 보여줄 다음 실행 예정 시각
    static func nextRun(
        now: Date,
        lastSuccess: Date?,
        lastAttempt: Date?,
        hour: Int,
        minute: Int,
        calendar: Calendar = .current
    ) -> Date {
        let today = scheduledTime(on: now, hour: hour, minute: minute, calendar: calendar)
        if now < today { return today }
        if let lastSuccess, lastSuccess >= today {
            let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now
            return scheduledTime(on: tomorrow, hour: hour, minute: minute, calendar: calendar)
        }
        // 오늘 아직 성공 못 함: 재시도 대기 중이면 재시도 시각, 아니면 지금
        if let lastAttempt, lastAttempt >= today {
            return max(now, lastAttempt.addingTimeInterval(retryInterval))
        }
        return now
    }
}
