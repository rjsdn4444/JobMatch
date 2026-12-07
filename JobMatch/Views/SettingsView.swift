import SwiftUI

struct SettingsView: View {
    @AppStorage(SearchSettings.keywordsKey) private var keywords = ""
    @AppStorage(SearchSettings.regionCodesKey) private var regionCodes = ""
    @AppStorage(SearchSettings.maxResultsKey) private var maxResults = SearchSettings.defaultMaxResults
    @AppStorage(RecommendationEngine.aiLimitKey) private var aiLimit = RecommendationEngine.defaultAILimit
    @AppStorage(SearchSettings.webSourcesEnabledKey) private var webSourcesEnabled = true
    @AppStorage(SearchSettings.imageReadingEnabledKey) private var imageReadingEnabled = false

    @State private var saraminKey = ""
    @State private var connectionStatus: ConnectionStatus = .idle
    @State private var cloudStatus = "확인 중…"

    private enum ConnectionStatus: Equatable {
        case idle, testing, success(Int), failure(String)
    }

    var body: some View {
        Form {
            Section {
                TextField("키워드", text: $keywords, prompt: Text("예: 백엔드, Kotlin, Spring"), axis: .vertical)
                    .lineLimit(1...4)
                DisclosureGroup("지역 (\(regionSummary))") {
                    ForEach(Region.all) { region in
                        Toggle(region.name, isOn: regionBinding(region.code))
                    }
                }
                Picker("키워드당 최대 공고 수", selection: $maxResults) {
                    ForEach([50, 110, 220, 330], id: \.self) { count in
                        Text("\(count)건").tag(count)
                    }
                }
            } header: {
                Text("검색 조건")
            } footer: {
                Text("키워드는 쉼표로 구분하고, 키워드마다 따로 검색해요. 조건을 바꾸면 다음 수집 때 최근 \(SearchSettings.initialLookbackDays)일치를 다시 가져와요.")
            }

            #if PERSONAL_SOURCES
            Section {
                Toggle("사람인·잡코리아 공개 검색 페이지에서 가져오기", isOn: $webSourcesEnabled)
                Toggle("이미지로 된 공고 본문도 읽기", isOn: $imageReadingEnabled)
                    .disabled(!webSourcesEnabled)
            } header: {
                Text("공개 페이지 수집 (개인용)")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("로그인 없이 누구나 보는 검색 결과만 키워드당 1페이지씩(사람인 40건, 잡코리아 20건) 천천히 읽어요. 사이트 약관상 자동 수집이 제한될 수 있어 개인 조회 용도로만 쓰고, 정식 출시 빌드에는 넣지 않아요.")
                    Text("이미지 본문 읽기: AI가 분석할 상위 공고 중 본문이 이미지뿐인 공고만, 공고당 이미지 4장까지 받아 기기 안에서 글자를 읽어요. 두 사이트의 이미지 서버는 robots.txt로 자동 접근을 막고 있어서, 켜면 그 규칙을 따르지 않게 돼요. 접속이 막힐 수 있다는 점을 알고 켜 주세요.")
                }
            }
            #endif

            Section {
                // 암호 자동 완성이 뜨지 않도록 textContentType은 지정하지 않는다.
                SecureField("Access Key", text: $saraminKey)
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .autocorrectionDisabled()
                HStack {
                    Button("연결 테스트", action: testConnection)
                        .disabled(saraminKey.isEmpty || connectionStatus == .testing)
                    Spacer()
                    connectionStatusView
                }
            } header: {
                Text("사람인 API (선택)")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("키가 있으면 사람인은 API로 가져와요. 키는 이 기기의 키체인에만 저장돼요.")
                    Link("사람인 오픈 API에서 키 발급받기", destination: URL(string: "https://oapi.saramin.co.kr/")!)
                }
            }

            Section {
                LabeledContent("Apple 온디바이스 AI") {
                    switch FoundationModelAnalyzer().availability {
                    case .available:
                        Label("사용 가능", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    case .unavailable(let reason):
                        Text(reason)
                            .foregroundStyle(.orange)
                            .multilineTextAlignment(.trailing)
                    }
                }
                Picker("이력서당 AI 분석 공고 수", selection: $aiLimit) {
                    ForEach([10, 20, 50], id: \.self) { count in
                        Text("\(count)건").tag(count)
                    }
                }
            } header: {
                Text("분석")
            } footer: {
                Text("모든 공고는 키워드로 먼저 점수를 매기고, 그중 상위 공고만 AI가 자세히 분석해요. 공고 1건에 2~3초 걸리고, 이력서는 기기 밖으로 나가지 않아요.")
            }

            #if os(macOS)
            AutoRefreshSection()
            #endif

            Section("iCloud 동기화") {
                Text(cloudStatus)
                    .foregroundStyle(.secondary)
                    .task { cloudStatus = await CloudSync.statusDescription() }
            }

            Section("수집 기록") {
                LabeledContent("마지막 성공") {
                    if let date = SearchSettings.lastCollectedAt() {
                        Text(date.formatted(date: .abbreviated, time: .shortened))
                    } else {
                        Text("없음")
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("설정")
        .onAppear {
            saraminKey = Keychain.string(for: Keychain.Account.saraminAccessKey) ?? ""
        }
        .onChange(of: saraminKey) { _, newValue in
            Keychain.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines),
                         for: Keychain.Account.saraminAccessKey)
            connectionStatus = .idle
        }
        // 조건이 바뀌면 새 조건으로 최근 공고를 다시 받아오도록 기준 시각 초기화
        .onChange(of: keywords) { SearchSettings.setLastCollectedAt(nil) }
        .onChange(of: regionCodes) { SearchSettings.setLastCollectedAt(nil) }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 520)
        #endif
    }

    @ViewBuilder
    private var connectionStatusView: some View {
        switch connectionStatus {
        case .idle:
            EmptyView()
        case .testing:
            ProgressView().controlSize(.small)
        case .success(let count):
            Label("연결됨 (공고 \(count)건 확인)", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .failure(let message):
            Label(message, systemImage: "xmark.octagon.fill")
                .foregroundStyle(.red)
                .lineLimit(2)
        }
    }

    private var selectedRegionCodes: [String] {
        SearchSettings.parseList(regionCodes)
    }

    private var regionSummary: String {
        let names = Region.all.filter { selectedRegionCodes.contains($0.code) }.map(\.name)
        return names.isEmpty ? "전체" : names.joined(separator: ", ")
    }

    private func regionBinding(_ code: String) -> Binding<Bool> {
        Binding(
            get: { selectedRegionCodes.contains(code) },
            set: { isOn in
                var codes = selectedRegionCodes.filter { $0 != code }
                if isOn { codes.append(code) }
                regionCodes = codes.joined(separator: ",")
            }
        )
    }

    private func testConnection() {
        connectionStatus = .testing
        let provider = SaraminProvider(accessKey: saraminKey.trimmingCharacters(in: .whitespacesAndNewlines))
        let query = JobSearchQuery(keywords: [], regionCodes: [], maxResultsPerKeyword: 1, postedSince: nil)
        Task {
            do {
                let jobs = try await provider.fetch(query)
                connectionStatus = .success(jobs.count)
            } catch {
                connectionStatus = .failure(error.localizedDescription)
            }
        }
    }
}

#Preview {
    NavigationStack { SettingsView() }
}
