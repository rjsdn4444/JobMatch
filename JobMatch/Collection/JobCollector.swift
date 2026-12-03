import Foundation
import Observation
import SwiftData

struct CollectionReport: Equatable {
    var finishedAt: Date
    var fetchedCount: Int
    var insertedCount: Int
    var updatedCount: Int
    var errors: [String]

    var succeeded: Bool { errors.isEmpty }
}

/// 등록된 출처들에서 공고를 받아와 SwiftData에 저장한다.
/// 앱 전체에서 하나만 쓰고, 화면들은 `isCollecting`·`lastReport`를 보고 상태를 표시한다.
@Observable
final class JobCollector {
    private(set) var isCollecting = false
    private(set) var lastReport: CollectionReport?

    /// 테스트에서 가짜 출처를 넣을 수 있게 분리. 기본값은 키체인에 키가 있는 출처들.
    var makeProviders: () -> (providers: [any JobProvider], missing: [JobSource]) = JobCollector.configuredProviders
    var defaults: UserDefaults = .standard

    func collect(into context: ModelContext, now: Date = .now) async {
        guard !isCollecting else { return }
        isCollecting = true
        defer { isCollecting = false }

        let (providers, missing) = makeProviders()
        var errors = missing.map { JobProviderError.missingAPIKey($0).localizedDescription }
        let query = SearchSettings.query(defaults: defaults, now: now)

        var fetchedCount = 0
        var insertedCount = 0
        var updatedCount = 0

        for provider in providers {
            do {
                let jobs = try await provider.fetch(query)
                let result = try Self.merge(jobs, into: context, now: now)
                fetchedCount += jobs.count
                insertedCount += result.inserted
                updatedCount += result.updated
            } catch {
                errors.append("\(provider.source.displayName): \(error.localizedDescription)")
            }
        }

        // 모두 성공했을 때만 기준 시각을 옮긴다. 실패하면 다음 수집 때 같은 기간을 다시 가져온다.
        if errors.isEmpty, !providers.isEmpty {
            SearchSettings.setLastCollectedAt(now, defaults: defaults)
        }

        lastReport = CollectionReport(
            finishedAt: now,
            fetchedCount: fetchedCount,
            insertedCount: insertedCount,
            updatedCount: updatedCount,
            errors: errors
        )
    }

    nonisolated static func configuredProviders() -> (providers: [any JobProvider], missing: [JobSource]) {
        if let key = Keychain.string(for: Keychain.Account.saraminAccessKey), !key.isEmpty {
            return ([SaraminProvider(accessKey: key)], [])
        }
        return ([], [.saramin])
    }

    /// 받아온 공고를 저장한다. 이미 있는 공고(같은 출처+ID)는 내용만 갱신하고,
    /// 새 공고 중 마감된 것은 저장하지 않는다.
    @discardableResult
    static func merge(_ fetched: [FetchedJob], into context: ModelContext, now: Date = .now) throws -> (inserted: Int, updated: Int) {
        guard !fetched.isEmpty else { return (0, 0) }

        var existing: [String: JobPosting] = [:]
        for sourceRaw in Set(fetched.map(\.source.rawValue)) {
            let descriptor = FetchDescriptor<JobPosting>(predicate: #Predicate { $0.sourceRaw == sourceRaw })
            for job in try context.fetch(descriptor) {
                existing[job.dedupeKey] = job
            }
        }

        var inserted = 0
        var updated = 0
        for item in fetched {
            let key = "\(item.source.rawValue):\(item.externalID)"
            if let job = existing[key] {
                if job.apply(item) { updated += 1 }
            } else if item.isActive {
                let job = JobPosting(
                    source: item.source,
                    externalID: item.externalID,
                    title: item.title,
                    company: item.company,
                    location: item.location,
                    employmentType: item.employmentType,
                    experienceLevel: item.experienceLevel,
                    salaryText: item.salaryText,
                    summary: item.summary,
                    urlString: item.urlString,
                    postedAt: item.postedAt,
                    deadline: item.deadline
                )
                job.collectedAt = now
                context.insert(job)
                existing[key] = job
                inserted += 1
            }
        }

        try context.save()
        return (inserted, updated)
    }
}

extension JobPosting {
    /// 공고 내용이 바뀌었으면 갱신하고 true를 돌려준다.
    /// 사용자가 정한 값(북마크, 숨김)과 분석 결과는 건드리지 않는다.
    func apply(_ item: FetchedJob) -> Bool {
        var changed = false
        func update<T: Equatable>(_ keyPath: ReferenceWritableKeyPath<JobPosting, T>, _ value: T) {
            if self[keyPath: keyPath] != value {
                self[keyPath: keyPath] = value
                changed = true
            }
        }
        update(\.title, item.title)
        update(\.company, item.company)
        update(\.location, item.location)
        update(\.employmentType, item.employmentType)
        update(\.experienceLevel, item.experienceLevel)
        update(\.salaryText, item.salaryText)
        update(\.summary, item.summary)
        update(\.urlString, item.urlString)
        update(\.postedAt, item.postedAt)
        update(\.deadline, item.deadline)
        return changed
    }
}
