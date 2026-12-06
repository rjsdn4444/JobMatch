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

            if !job.sortedRecommendations.isEmpty {
                ForEach(job.sortedRecommendations) { rec in
                    PrepSection(
                        recommendation: rec,
                        showsResumeTitle: job.sortedRecommendations.count > 1
                    )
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

/// 지원 준비 체크리스트: 드러낼 키워드, 강조할 경험, 예상 질문, 확인할 점
private struct PrepSection: View {
    let recommendation: Recommendation
    let showsResumeTitle: Bool

    @Environment(\.modelContext) private var modelContext
    @Environment(RecommendationEngine.self) private var engine
    @State private var errorMessage: String?

    private var isPreparing: Bool { engine.preparing.contains(recommendation.persistentModelID) }

    var body: some View {
        Section {
            if let prep = recommendation.prep, !prep.isEmpty {
                if !prep.keywords.isEmpty {
                    PrepGroup(title: "이력서에 드러낼 키워드", icon: "tag", lines: [prep.keywords.joined(separator: ", ")])
                }
                PrepGroup(title: "강조할 경험", icon: "star", lines: prep.highlights)
                PrepGroup(title: "예상 면접 질문", icon: "questionmark.bubble", lines: prep.questions)
                PrepGroup(title: "지원 전에 확인할 점", icon: "checklist", lines: prep.checks)
                if !recommendation.hasCurrentPrep {
                    Label("이력서나 공고가 바뀌었어요. 다시 만들면 새 내용으로 정리해요.", systemImage: "arrow.triangle.2.circlepath")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else if recommendation.prep != nil {
                Text("정리할 내용을 찾지 못했어요.")
                    .foregroundStyle(.secondary)
            }

            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }

            if isPreparing {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("기기 안 AI로 정리하는 중…").foregroundStyle(.secondary)
                }
            } else if !recommendation.hasCurrentPrep || recommendation.prep?.isEmpty == true {
                Button(recommendation.prep == nil ? "지원 준비 만들기" : "다시 만들기", systemImage: "sparkles", action: prepare)
            }
        } header: {
            Text(showsResumeTitle ? "지원 준비 · \(recommendation.resume?.title ?? "삭제된 이력서")" : "지원 준비")
        } footer: {
            if recommendation.prep == nil, !isPreparing {
                Text("이력서와 이 공고를 비교해 강조할 경험과 예상 질문을 기기 안에서 정리해요. 외부로 보내지 않아요.")
            }
        }
    }

    private func prepare() {
        errorMessage = nil
        Task {
            do {
                try await engine.prepare(recommendation, in: modelContext)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

private struct PrepGroup: View {
    let title: String
    let icon: String
    let lines: [String]

    var body: some View {
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Label(title, systemImage: icon)
                    .font(.subheadline.bold())
                ForEach(lines, id: \.self) { line in
                    Text("• \(line)")
                        .font(.callout)
                        .textSelection(.enabled)
                }
            }
            .padding(.vertical, 2)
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
