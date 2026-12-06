import SwiftUI
import SwiftData
import UserNotifications

@main
struct JobMatchApp: App {
    let modelContainer: ModelContainer
    @State private var collector: JobCollector
    @State private var engine: RecommendationEngine
    @State private var refresh: DailyRefresh

    init() {
        let schema = Schema([Resume.self, JobPosting.self, Recommendation.self])
        // iCloud 동기화는 6단계에서 켠다. 그 전까지는 기기 안에만 저장.
        let configuration = ModelConfiguration(schema: schema, cloudKitDatabase: .none)
        let container: ModelContainer
        do {
            container = try ModelContainer(for: schema, configurations: [configuration])
        } catch {
            fatalError("ModelContainer를 만들 수 없습니다: \(error)")
        }

        let collector = JobCollector()
        let engine = RecommendationEngine()
        let refresh = DailyRefresh(container: container, collector: collector, engine: engine)
        modelContainer = container
        _collector = State(initialValue: collector)
        _engine = State(initialValue: engine)
        _refresh = State(initialValue: refresh)

        UNUserNotificationCenter.current().delegate = ForegroundNotificationPresenter.shared

        #if os(macOS)
        // 자동 수집은 Mac에서만 (iOS는 백그라운드 실행 시각을 보장하지 않음).
        // 단위 테스트가 앱을 띄울 때는 실제 수집이 돌지 않게 한다.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
            refresh.start()
        }
        #endif
    }

    var body: some Scene {
        #if os(macOS)
        // 메뉴 막대에서 다시 열 수 있게 창은 하나만 둔다
        Window("JobMatch", id: "main") {
            rootView
        }
        .modelContainer(modelContainer)
        .defaultSize(width: 1000, height: 700)

        // ⌘, 로 여는 Mac 설정 창
        Settings {
            SettingsView()
                .environment(refresh)
        }

        // 창을 닫아도 메뉴 막대에 남아서 매일 자동 수집을 한다
        MenuBarExtra("JobMatch", systemImage: "briefcase") {
            MenuBarContent()
                .environment(refresh)
        }
        #else
        WindowGroup {
            rootView
        }
        .modelContainer(modelContainer)
        #endif
    }

    private var rootView: some View {
        ContentView()
            .environment(collector)
            .environment(engine)
            .environment(refresh)
    }
}
