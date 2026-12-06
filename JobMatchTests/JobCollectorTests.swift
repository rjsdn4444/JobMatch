import Foundation
import SwiftData
import Testing
@testable import JobMatch

@MainActor
private func makeContext() throws -> ModelContext {
    let container = try ModelContainer(
        for: Resume.self, JobPosting.self, Recommendation.self,
        configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    )
    return ModelContext(container)
}

private func job(_ id: String, title: String = "공고", active: Bool = true) -> FetchedJob {
    FetchedJob(source: .saramin, externalID: id, title: title, company: "회사", isActive: active)
}

private struct StubProvider: JobProvider {
    var source: JobSource = .saramin
    var result: Result<[FetchedJob], JobProviderError>
    func fetch(_ query: JobSearchQuery) async throws -> [FetchedJob] { try result.get() }
}

@Suite("공고 저장(중복 제거)")
@MainActor
struct JobMergeTests {
    @Test func insertsNewJobsOnce() throws {
        let context = try makeContext()
        let first = try JobCollector.merge([job("1"), job("2")], into: context)
        let second = try JobCollector.merge([job("1"), job("2")], into: context)

        #expect(first.inserted == 2)
        #expect(second.inserted == 0)
        #expect(second.updated == 0)
        #expect(try context.fetchCount(FetchDescriptor<JobPosting>()) == 2)
    }

    @Test func updatesChangedJobsAndKeepsUserState() throws {
        let context = try makeContext()
        try JobCollector.merge([job("1", title: "옛 제목")], into: context)
        let saved = try #require(try context.fetch(FetchDescriptor<JobPosting>()).first)
        saved.isBookmarked = true

        let result = try JobCollector.merge([job("1", title: "새 제목")], into: context)

        #expect(result.updated == 1)
        #expect(saved.title == "새 제목")
        #expect(saved.isBookmarked)
    }

    @Test func skipsClosedJobsThatAreNotSavedYet() throws {
        let context = try makeContext()
        let result = try JobCollector.merge([job("1", active: false)], into: context)
        #expect(result.inserted == 0)
        #expect(try context.fetchCount(FetchDescriptor<JobPosting>()) == 0)
    }

    @Test func sameIDFromDifferentSourcesAreDifferentJobs() throws {
        let context = try makeContext()
        var other = job("1")
        other.source = .work24
        let result = try JobCollector.merge([job("1"), other], into: context)
        #expect(result.inserted == 2)
    }
}

@Suite("수집 실행")
@MainActor
struct JobCollectorTests {
    private func makeDefaults() -> UserDefaults {
        let name = "JobCollectorTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func successfulRunReportsCountsAndMovesCursor() async throws {
        let context = try makeContext()
        let defaults = makeDefaults()
        let collector = JobCollector()
        collector.defaults = defaults
        collector.makeProviders = { ([StubProvider(result: .success([job("1"), job("2")]))], []) }
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        await collector.collect(into: context, now: now)

        let report = try #require(collector.lastReport)
        #expect(report.succeeded)
        #expect(report.fetchedCount == 2)
        #expect(report.insertedCount == 2)
        #expect(SearchSettings.lastCollectedAt(defaults: defaults) == now)
        #expect(!collector.isCollecting)
    }

    @Test func failureKeepsCursorSoNextRunRetries() async throws {
        let context = try makeContext()
        let defaults = makeDefaults()
        let collector = JobCollector()
        collector.defaults = defaults
        collector.makeProviders = { ([StubProvider(result: .failure(.rateLimited(.saramin)))], []) }

        await collector.collect(into: context)

        let report = try #require(collector.lastReport)
        #expect(!report.succeeded)
        #expect(report.errors.first?.contains("호출 한도") == true)
        #expect(SearchSettings.lastCollectedAt(defaults: defaults) == nil)
    }

    @Test func missingKeyIsReported() async throws {
        let context = try makeContext()
        let collector = JobCollector()
        collector.defaults = makeDefaults()
        collector.makeProviders = { ([], [.saramin]) }

        await collector.collect(into: context)

        #expect(collector.lastReport?.errors == [JobProviderError.missingAPIKey(.saramin).localizedDescription])
    }
}
