import SwiftUI
import SwiftData

@main
struct JobMatchApp: App {
    let modelContainer: ModelContainer = {
        let schema = Schema([Resume.self, JobPosting.self, Recommendation.self])
        // iCloud 동기화는 6단계에서 켠다. 그 전까지는 기기 안에만 저장.
        let configuration = ModelConfiguration(schema: schema, cloudKitDatabase: .none)
        do {
            return try ModelContainer(for: schema, configurations: [configuration])
        } catch {
            fatalError("ModelContainer를 만들 수 없습니다: \(error)")
        }
    }()

    @State private var collector = JobCollector()
    @State private var engine = RecommendationEngine()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(collector)
                .environment(engine)
        }
        .modelContainer(modelContainer)
        #if os(macOS)
        .defaultSize(width: 1000, height: 700)
        #endif

        #if os(macOS)
        // ⌘, 로 여는 Mac 설정 창
        Settings {
            SettingsView()
        }
        #endif
    }
}
