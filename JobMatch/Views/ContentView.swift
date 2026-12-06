import SwiftUI
import SwiftData

enum SidebarItem: String, CaseIterable, Identifiable, Hashable {
    case recommended
    case allJobs
    case bookmarked
    case resumes

    var id: Self { self }

    var title: String {
        switch self {
        case .recommended: "추천 공고"
        case .allJobs: "전체 공고"
        case .bookmarked: "북마크"
        case .resumes: "이력서"
        }
    }

    var systemImage: String {
        switch self {
        case .recommended: "sparkles"
        case .allJobs: "tray.full"
        case .bookmarked: "bookmark"
        case .resumes: "doc.text"
        }
    }
}

struct ContentView: View {
    @State private var selection: SidebarItem? = .recommended
    @State private var isShowingSettings = false

    var body: some View {
        NavigationSplitView {
            List(SidebarItem.allCases, selection: $selection) { item in
                NavigationLink(value: item) {
                    Label(item.title, systemImage: item.systemImage)
                }
            }
            .navigationTitle("JobMatch")
            #if os(macOS)
            .navigationSplitViewColumnWidth(min: 180, ideal: 200)
            .toolbar {
                ToolbarItem {
                    SettingsLink {
                        Label("설정", systemImage: "gearshape")
                    }
                }
            }
            #else
            .toolbar {
                ToolbarItem {
                    Button("설정", systemImage: "gearshape") { isShowingSettings = true }
                }
            }
            .sheet(isPresented: $isShowingSettings) {
                NavigationStack {
                    SettingsView()
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("완료") { isShowingSettings = false }
                            }
                        }
                }
            }
            #endif
        } detail: {
            NavigationStack {
                switch selection {
                case .recommended:
                    JobListView(filter: .recommended)
                case .allJobs:
                    JobListView(filter: .all)
                case .bookmarked:
                    JobListView(filter: .bookmarked)
                case .resumes:
                    ResumeListView()
                case nil:
                    ContentUnavailableView("메뉴를 선택하세요", systemImage: "sidebar.left")
                }
            }
            // 메뉴를 바꿀 때 이전 화면의 내비게이션 스택이 남지 않도록
            .id(selection)
        }
    }
}

#Preview {
    ContentView()
        .environment(SampleData.previewRefresh.collector)
        .environment(SampleData.previewRefresh.engine)
        .environment(SampleData.previewRefresh)
        .modelContainer(SampleData.previewContainer)
}
