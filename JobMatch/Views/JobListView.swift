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
        case .recommended: "아직 분석된 공고가 없어요"
        case .all: "아직 수집된 공고가 없어요"
        case .bookmarked: "북마크한 공고가 없어요"
        }
    }
}

struct JobListView: View {
    let filter: JobFilter

    @Environment(\.modelContext) private var modelContext
    @Environment(JobCollector.self) private var collector
    @Query(
        filter: #Predicate<JobPosting> { !$0.isHidden },
        sort: \JobPosting.collectedAt,
        order: .reverse
    )
    private var jobs: [JobPosting]

    private var visibleJobs: [JobPosting] {
        switch filter {
        case .all:
            jobs
        case .bookmarked:
            jobs.filter(\.isBookmarked)
        case .recommended:
            jobs
                .filter { $0.bestScore != nil }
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
                ContentUnavailableView(filter.emptyMessage, systemImage: "tray")
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            CollectionStatusBar()
        }
        .navigationTitle(filter.title)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if collector.isCollecting {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Button("지금 수집", systemImage: "arrow.clockwise") {
                        Task { await collector.collect(into: modelContext) }
                    }
                    .keyboardShortcut("r", modifiers: .command)
                }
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
}

/// 목록 아래에 마지막 수집 결과를 보여준다.
struct CollectionStatusBar: View {
    @Environment(JobCollector.self) private var collector

    var body: some View {
        if let report = collector.lastReport {
            VStack(alignment: .leading, spacing: 4) {
                Label(summary(report), systemImage: report.succeeded ? "checkmark.circle" : "exclamationmark.triangle")
                    .foregroundStyle(report.succeeded ? Color.secondary : Color.orange)
                ForEach(report.errors, id: \.self) { error in
                    Text(error)
                        .foregroundStyle(.secondary)
                }
            }
            .font(.caption)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.bar)
        }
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
    .environment(JobCollector())
    .modelContainer(SampleData.previewContainer)
}
