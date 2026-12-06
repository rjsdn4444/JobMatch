import SwiftUI
import SwiftData

/// 공고 링크를 붙여넣어 직접 추가하는 화면. 추가한 공고는 북마크되고 바로 분석된다.
struct AddJobLinkView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(JobCollector.self) private var collector
    @Environment(RecommendationEngine.self) private var engine

    @State private var link = ""
    @State private var isImporting = false
    @State private var errorMessage: String?

    var body: some View {
        Form {
            Section {
                TextField("공고 링크", text: $link, prompt: Text("https://www.saramin.co.kr/…"))
                    #if os(iOS)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    #endif
                    .autocorrectionDisabled()
                    .onSubmit(add)
                PasteButton(payloadType: String.self) { strings in
                    if let first = strings.first { link = first }
                }
            } footer: {
                Text("사람인·잡코리아·원티드 등 공고 페이지 링크를 넣으면 내용을 읽어 북마크에 추가하고 이력서와 비교해요.")
            }

            if let errorMessage {
                Section {
                    Label(errorMessage, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("링크로 공고 추가")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("취소") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                if isImporting {
                    ProgressView().controlSize(.small)
                } else {
                    Button("추가", action: add)
                        .disabled(link.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 220)
        #endif
    }

    private func add() {
        guard !isImporting else { return }
        isImporting = true
        errorMessage = nil
        Task {
            defer { isImporting = false }
            do {
                _ = try await collector.importLink(link, into: modelContext)
                dismiss()
                // 점수는 화면을 닫은 뒤 뒤에서 매긴다
                await engine.analyze(in: modelContext)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

#Preview {
    NavigationStack {
        AddJobLinkView()
    }
    .environment(SampleData.previewRefresh.collector)
    .environment(SampleData.previewRefresh.engine)
    .modelContainer(SampleData.previewContainer)
}
