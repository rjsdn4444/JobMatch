import SwiftUI
import SwiftData

struct JobDetailView: View {
    @Bindable var job: JobPosting

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(job.title)
                        .font(.title2.bold())
                    Text(job.company)
                        .font(.headline)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }

            Section("공고 정보") {
                InfoRow(label: "지역", value: job.location)
                InfoRow(label: "고용 형태", value: job.employmentType)
                InfoRow(label: "경력", value: job.experienceLevel)
                InfoRow(label: "급여", value: job.salaryText)
                if let deadline = job.deadline {
                    InfoRow(label: "마감일", value: deadline.formatted(date: .abbreviated, time: .omitted))
                }
                InfoRow(label: "출처", value: job.source.displayName)
                if let url = job.url {
                    Link(destination: url) {
                        Label("원문 공고 열기", systemImage: "safari")
                    }
                }
            }

            if !job.summary.isEmpty {
                Section("요약") {
                    Text(job.summary)
                }
            }

            Section("이력서 적합도") {
                if job.sortedRecommendations.isEmpty {
                    Text("아직 분석되지 않았어요")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(job.sortedRecommendations) { rec in
                        RecommendationRow(recommendation: rec)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(job.company)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem {
                Button {
                    job.isBookmarked.toggle()
                } label: {
                    Label("북마크", systemImage: job.isBookmarked ? "bookmark.fill" : "bookmark")
                }
            }
        }
    }
}

private struct InfoRow: View {
    let label: String
    let value: String

    var body: some View {
        if !value.isEmpty {
            LabeledContent(label, value: value)
        }
    }
}

private struct RecommendationRow: View {
    let recommendation: Recommendation

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(recommendation.resume?.title ?? "삭제된 이력서")
                        .font(.headline)
                    Label(recommendation.method.displayName,
                          systemImage: recommendation.method == .ai ? "sparkles" : "text.magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                ScoreBadge(score: recommendation.score)
            }
            ForEach(lines(recommendation.reasons), id: \.self) { line in
                Label(line, systemImage: "checkmark.circle")
                    .foregroundStyle(.green)
            }
            ForEach(lines(recommendation.gaps), id: \.self) { line in
                Label(line, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
        }
        .font(.callout)
        .padding(.vertical, 4)
    }

    private func lines(_ text: String) -> [String] {
        text.components(separatedBy: .newlines).filter { !$0.isEmpty }
    }
}
