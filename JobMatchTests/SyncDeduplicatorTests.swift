import Foundation
import SwiftData
import Testing
@testable import JobMatch

@Suite("동기화 중복 정리")
@MainActor
struct SyncDeduplicatorTests {
    let container: ModelContainer
    var context: ModelContext { container.mainContext }

    init() throws {
        container = try ModelContainer(
            for: Resume.self, JobPosting.self, Recommendation.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
    }

    private func job(_ id: String, collectedAt: Date) -> JobPosting {
        let job = JobPosting(source: .saramin, externalID: id, title: "백엔드 \(id)", company: "회사")
        job.collectedAt = collectedAt
        context.insert(job)
        return job
    }

    @Test func mergesDuplicateJobsKeepingUserState() throws {
        let resume = Resume(title: "이력서", content: "Kotlin")
        context.insert(resume)
        let mac = job("1", collectedAt: Date(timeIntervalSince1970: 100))
        let phone = job("1", collectedAt: Date(timeIntervalSince1970: 200))
        _ = job("2", collectedAt: .now)
        phone.isBookmarked = true
        phone.notifiedAt = Date(timeIntervalSince1970: 300)
        context.insert(Recommendation(score: 80, reasons: "", method: .ai, resume: resume, job: phone))
        try context.save()

        let result = try SyncDeduplicator.run(in: context)

        #expect(result == .init(removedJobs: 1, removedRecommendations: 0))
        let jobs = try context.fetch(FetchDescriptor<JobPosting>())
        #expect(jobs.count == 2)
        let kept = try #require(jobs.first { $0.externalID == "1" })
        #expect(kept === mac)
        #expect(kept.isBookmarked)
        #expect(kept.notifiedAt == Date(timeIntervalSince1970: 300))
        #expect(kept.bestScore == 80)
    }

    @Test func keepsOneRecommendationPerResumeAndJob() throws {
        let resume = Resume(title: "이력서", content: "Kotlin")
        context.insert(resume)
        let posting = job("1", collectedAt: .now)
        let keyword = Recommendation(score: 40, reasons: "", method: .keyword, resume: resume, job: posting)
        keyword.createdAt = Date(timeIntervalSince1970: 500)
        let oldAI = Recommendation(score: 70, reasons: "", method: .ai, resume: resume, job: posting)
        oldAI.createdAt = Date(timeIntervalSince1970: 100)
        let newAI = Recommendation(score: 85, reasons: "", method: .ai, resume: resume, job: posting)
        newAI.createdAt = Date(timeIntervalSince1970: 200)
        [keyword, oldAI, newAI].forEach(context.insert)
        try context.save()

        let result = try SyncDeduplicator.run(in: context)

        #expect(result.removedRecommendations == 2)
        #expect(posting.recommendations?.count == 1)
        #expect(posting.bestScore == 85)
    }

    @Test func noDuplicatesChangesNothing() throws {
        _ = job("1", collectedAt: .now)
        _ = job("2", collectedAt: .now)
        try context.save()
        #expect(try SyncDeduplicator.run(in: context).isEmpty)
    }
}
