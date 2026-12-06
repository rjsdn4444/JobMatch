import Foundation
import SwiftData

/// iCloud 동기화로 생긴 중복을 정리한다.
///
/// CloudKit은 unique 제약을 지원하지 않아서, 두 기기가 같은 공고를 각각 수집하거나
/// 같은 이력서×공고를 각각 분석하면 동기화 후 같은 데이터가 두 개 생길 수 있다.
/// - 공고: `dedupeKey`(출처+ID)가 같으면 하나만 남기고, 북마크·숨김·알림 기록은 합친다.
/// - 추천: 같은 이력서×공고 조합이면 AI 분석 > 최신 순으로 하나만 남긴다.
enum SyncDeduplicator {
    struct Result: Equatable {
        var removedJobs = 0
        var removedRecommendations = 0
        var isEmpty: Bool { removedJobs == 0 && removedRecommendations == 0 }
    }

    @discardableResult
    static func run(in context: ModelContext) throws -> Result {
        var result = Result()

        // 1. 공고
        let jobs = try context.fetch(FetchDescriptor<JobPosting>())
        for group in Dictionary(grouping: jobs, by: \.dedupeKey).values where group.count > 1 {
            // 먼저 수집된 것을 남긴다 (어느 기기에서 정리해도 같은 결과가 나오도록 기준을 고정)
            let sorted = group.sorted { ($0.collectedAt, $0.urlString) < ($1.collectedAt, $1.urlString) }
            let keeper = sorted[0]
            for duplicate in sorted.dropFirst() {
                keeper.isBookmarked = keeper.isBookmarked || duplicate.isBookmarked
                keeper.isHidden = keeper.isHidden || duplicate.isHidden
                if let notified = duplicate.notifiedAt {
                    keeper.notifiedAt = min(keeper.notifiedAt ?? notified, notified)
                }
                // 추천은 남길 공고로 옮긴 뒤 아래에서 중복 정리
                for recommendation in duplicate.recommendations ?? [] {
                    recommendation.job = keeper
                }
                duplicate.recommendations = []
                context.delete(duplicate)
                result.removedJobs += 1
            }
        }

        // 2. 추천 (이력서×공고)
        let recommendations = try context.fetch(FetchDescriptor<Recommendation>())
        let grouped = Dictionary(grouping: recommendations.filter { $0.resume != nil && $0.job != nil }) {
            RecommendationKey(resume: $0.resume!.persistentModelID, job: $0.job!.persistentModelID)
        }
        for group in grouped.values where group.count > 1 {
            let sorted = group.sorted(by: isPreferred)
            let keeper = sorted[0]
            for duplicate in sorted.dropFirst() {
                // 다른 기기에서 만든 지원 준비는 남기는 쪽으로 옮긴다
                if !keeper.hasCurrentPrep, duplicate.hasCurrentPrep, duplicate.inputFingerprint == keeper.inputFingerprint {
                    keeper.prepJSON = duplicate.prepJSON
                    keeper.prepFingerprint = duplicate.prepFingerprint
                }
                context.delete(duplicate)
                result.removedRecommendations += 1
            }
        }

        if !result.isEmpty {
            try context.save()
        }
        return result
    }

    private struct RecommendationKey: Hashable {
        var resume: PersistentIdentifier
        var job: PersistentIdentifier
    }

    /// 남길 추천이 앞에 오도록: AI 분석 → 최신 → 점수 높은 순
    nonisolated private static func isPreferred(_ a: Recommendation, _ b: Recommendation) -> Bool {
        if a.method != b.method { return a.method == .ai }
        if a.createdAt != b.createdAt { return a.createdAt > b.createdAt }
        return a.score > b.score
    }
}
