#if os(macOS)
import SwiftUI

/// 메뉴 막대 아이콘을 눌렀을 때 나오는 메뉴
struct MenuBarContent: View {
    @Environment(DailyRefresh.self) private var refresh
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if refresh.isBusy {
            Text(busyText)
        } else if let report = refresh.collector.lastReport {
            Text("마지막 수집: \(report.finishedAt.formatted(date: .abbreviated, time: .shortened))")
        }

        if let next = refresh.nextRun {
            Text("다음 자동 수집: \(next.formatted(date: .abbreviated, time: .shortened))")
        } else {
            Text("자동 수집 꺼짐")
        }

        Divider()

        Button("지금 수집") {
            Task { await refresh.refresh(trigger: .manual) }
        }
        .disabled(refresh.isBusy)

        Button("JobMatch 열기") {
            openWindow(id: "main")
            NSApplication.shared.activate()
        }

        SettingsLink {
            Text("설정…")
        }

        Divider()

        Button("종료") {
            NSApplication.shared.terminate(nil)
        }
    }

    private var busyText: String {
        if let progress = refresh.engine.progress {
            return "AI 분석 중 \(progress.done)/\(progress.total)"
        }
        return refresh.collector.isCollecting ? "공고 수집 중…" : "분석 중…"
    }
}
#endif
