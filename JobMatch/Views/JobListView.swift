import SwiftUI
import SwiftData

enum JobFilter {
    case recommended, all, bookmarked

    var title: String {
        switch self {
        case .recommended: "추천 공고"
        case .all: "전체 공고"
        case .bookmarked: "북마크"
        }
    }

    var emptyMessage: String {
        switch self {
        case .recommended: "아직 추천할 공고가 없어요"
        case .all: "아직 수집된 공고가 없어요"
        case .bookmarked: "북마크한 공고가 없어요"
        }
    }
}

struct JobListView: View {
    let filter: JobFilter

    @Environment(\.modelContext) private var modelContext
    @Environment(JobCollector.self) private var collector
    @Environment(RecommendationEngine.self) private var engine
    @Environment(DailyRefresh.self) private var refresh
    @Query(
        filter: #Predicate<JobPosting> { !$0.isHidden },
        sort: \JobPosting.collectedAt,
        order: .reverse
    )
    private var jobs: [JobPosting]
    @State private var isAddingLink = false

    private var visibleJobs: [JobPosting] {
        switch filter {
        case .all:
            jobs
        case .bookmarked:
            jobs.filter(\.isBookmarked)
        case .recommended:
            jobs
                .filter { ($0.bestScore ?? 0) >= RecommendationEngine.minimumRecommendedScore }
                .sorted { ($0.bestScore ?? 0) > ($1.bestScore ?? 0) }
        }
    }

    var body: some View {
        List(visibleJobs) { job in
            NavigationLink(value: job) {
                JobRow(job: job)
            }
            .swipeActions(edge: .trailing) {
                Button {
                    job.isHidden = true
                } label: {
                    Label("숨기기", systemImage: "eye.slash")
                }
                .tint(.gray)
            }
            .swipeActions(edge: .leading) {
                Button {
                    job.isBookmarked.toggle()
                } label: {
                    Label("북마크", systemImage: job.isBookmarked ? "bookmark.slash" : "bookmark")
                }
                .tint(.orange)
            }
            .contextMenu {
                Button(job.isBookmarked ? "북마크 해제" : "북마크") { job.isBookmarked.toggle() }
                Button("숨기기") { job.isHidden = true }
            }
        }
        .navigationDestination(for: JobPosting.self) { job in
            JobDetailView(job: job)
        }
        .overlay {
            if visibleJobs.isEmpty {
                if filter == .recommended {
                    ContentUnavailableView {
                        Label(filter.emptyMessage, systemImage: "sparkles")
                    } description: {
                        Text("이력서를 등록하고 공고를 수집하면 \(RecommendationEngine.minimumRecommendedScore)점 이상인 공고가 여기에 나와요.")
                    }
                } else {
                    ContentUnavailableView(filter.emptyMessage, systemImage: "tray")
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            StatusBar()
        }
        .navigationTitle(filter.title)
        .sheet(isPresented: $isAddingLink) {
            NavigationStack {
                AddJobLinkView()
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if isBusy {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Button("지금 수집", systemImage: "arrow.clockwise") {
                        Task { await refresh.refresh(trigger: .manual) }
                    }
                    .keyboardShortcut("r", modifiers: .command)
                }
            }
            ToolbarItem {
                Button("링크로 추가", systemImage: "link.badge.plus") {
                    isAddingLink = true
                }
            }
            ToolbarItem {
                Button("다시 분석", systemImage: "sparkles") {
                    Task { await engine.analyze(in: modelContext) }
                }
                .disabled(isBusy)
            }
            #if DEBUG
            ToolbarItem {
                Button("샘플 데이터 넣기", systemImage: "wand.and.stars") {
                    SampleData.insert(into: modelContext)
                }
            }
            #endif
        }
    }

    private var isBusy: Bool {
        refresh.isBusy
    }
}

/// 목록 아래에 수집·분석 진행 상황과 마지막 결과를 보여준다.
struct StatusBar: View {
    @Environment(JobCollector.self) private var collector
    @Environment(RecommendationEngine.self) private var engine

    var body: some View {
        let lines = statusLines
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(lines.indices, id: \.self) { index in
                    let line = lines[index]
                    Label(line.text, systemImage: line.icon)
                        .foregroundStyle(line.isWarning ? Color.orange : Color.secondary)
                    ForEach(line.details, id: \.self) { detail in
                        Text(detail).foregroundStyle(.secondary)
                    }
                }
                if let progress = engine.progress, progress.total > 0 {
                    ProgressView(value: Double(progress.done), total: Double(progress.total))
                }
            }
            .font(.caption)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.bar)
        }
    }

    private struct Line {
        var text: String
        var icon: String
        var isWarning = false
        var details: [String] = []
    }

    private var statusLines: [Line] {
        var lines: [Line] = []

        if collector.isCollecting {
            lines.append(Line(text: "공고 수집 중…", icon: "arrow.down.circle"))
        } else if let report = collector.lastReport {
            lines.append(Line(
                text: summary(report),
                icon: report.succeeded ? "checkmark.circle" : "exclamationmark.triangle",
                isWarning: !report.succeeded,
                details: report.errors
            ))
        }

        if engine.isAnalyzing {
            if let progress = engine.progress {
                lines.append(Line(text: "AI 분석 중 \(progress.done)/\(progress.total)", icon: "sparkles"))
            } else {
                lines.append(Line(text: "키워드 비교 중…", icon: "sparkles"))
            }
        } else if let report = engine.lastReport {
            let time = report.finishedAt.formatted(date: .omitted, time: .shortened)
            var details = report.errors
            if let reason = report.aiUnavailableReason {
                details.insert("AI 분석을 건너뛰고 키워드 점수만 매겼어요. \(reason)", at: 0)
            }
            lines.append(Line(
                text: "\(time) 분석 · 키워드 비교 \(report.keywordScoredCount)건 · AI 분석 \(report.aiAnalyzedCount)건"
                    + (report.detailFetchedCount > 0 ? " · 상세 \(report.detailFetchedCount)건" : "")
                    + (report.preparedCount > 0 ? " · 지원 준비 \(report.preparedCount)건" : ""),
                icon: report.errors.isEmpty ? "sparkles" : "exclamationmark.triangle",
                isWarning: !report.errors.isEmpty,
                details: details
            ))
        }
        return lines
    }

    private func summary(_ report: CollectionReport) -> String {
        let time = report.finishedAt.formatted(date: .omitted, time: .shortened)
        if report.fetchedCount == 0 && !report.succeeded {
            return "\(time) 수집 실패"
        }
        return "\(time) 수집 · 받은 공고 \(report.fetchedCount)건 · 새 공고 \(report.insertedCount)건 · 변경 \(report.updatedCount)건"
    }
}

struct JobRow: View {
    let job: JobPosting

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(job.title)
                    .font(.headline)
                    .lineLimit(2)
                Text([job.company, job.location].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    Text(job.source.displayName)
                    if let deadline = job.deadline {
                        Text("마감 \(deadline.formatted(.dateTime.month().day()))")
                    }
                }
                .font(.caption)
                .foregroundStyle(.tertiary)
            }
            Spacer(minLength: 0)
            if job.isBookmarked {
                Image(systemName: "bookmark.fill")
                    .foregroundStyle(.orange)
            }
            if let score = job.bestScore {
                ScoreBadge(score: score)
            }
        }
        .padding(.vertical, 4)
    }
}

struct ScoreBadge: View {
    let score: Int

    private var color: Color {
        switch score {
        case 80...: .green
        case 60..<80: .orange
        default: .gray
        }
    }

    var body: some View {
        Text("\(score)")
            .font(.callout.bold().monospacedDigit())
            .foregroundStyle(color)
            .frame(minWidth: 36)
            .padding(.vertical, 4)
            .background(color.opacity(0.15), in: .capsule)
            .accessibilityLabel("적합도 \(score)점")
    }
}

#Preview {
    NavigationStack {
        JobListView(filter: .recommended)
    }
    .environment(SampleData.previewRefresh.collector)
    .environment(SampleData.previewRefresh.engine)
    .environment(SampleData.previewRefresh)
    .modelContainer(SampleData.previewContainer)
}
