import SwiftUI
import SwiftData

struct ResumeListView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Resume.updatedAt, order: .reverse) private var resumes: [Resume]

    @State private var isShowingFileImporter = false
    @State private var isImporting = false
    @State private var isDropTargeted = false
    @State private var importMessage: ImportMessage?
    @State private var resumeToDelete: Resume?

    var body: some View {
        List {
            ForEach(resumes) { resume in
                NavigationLink(value: resume) {
                    ResumeRow(resume: resume)
                }
                .contextMenu {
                    Button("삭제", systemImage: "trash", role: .destructive) {
                        resumeToDelete = resume
                    }
                }
            }
            .onDelete(perform: delete)
        }
        .confirmationDialog(
            "‘\(resumeToDelete?.title ?? "")’ 이력서를 지울까요?",
            isPresented: Binding(get: { resumeToDelete != nil }, set: { if !$0 { resumeToDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("삭제", role: .destructive) {
                if let resumeToDelete { modelContext.delete(resumeToDelete) }
                resumeToDelete = nil
            }
        } message: {
            Text("이 이력서로 매긴 추천 점수와 지원 준비도 함께 지워지고, iCloud로 연결된 다른 기기에서도 지워져요.")
        }
        .navigationDestination(for: Resume.self) { resume in
            ResumeEditorView(resume: resume)
        }
        .overlay {
            if isImporting {
                ProgressView("이력서를 읽는 중…")
                    .padding()
                    .background(.regularMaterial, in: .rect(cornerRadius: 12))
            } else if resumes.isEmpty {
                ContentUnavailableView {
                    Label("등록된 이력서가 없어요", systemImage: "doc.text")
                } description: {
                    #if os(macOS)
                    Text("PDF 파일을 여기로 끌어다 놓거나 가져오기 버튼을 누르세요.")
                    #else
                    Text("PDF 파일을 가져오거나 직접 작성하세요.")
                    #endif
                } actions: {
                    Button("PDF 가져오기") { isShowingFileImporter = true }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(.tint, style: StrokeStyle(lineWidth: 3, dash: [8]))
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            importFiles(files)
            return !files.isEmpty
        } isTargeted: { isDropTargeted = $0 }
        .fileImporter(
            isPresented: $isShowingFileImporter,
            allowedContentTypes: ResumeImporter.supportedTypes,
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                importFiles(urls)
            case .failure(let error):
                importMessage = ImportMessage(title: "파일을 열 수 없어요", message: error.localizedDescription)
            }
        }
        .alert(
            importMessage?.title ?? "",
            isPresented: Binding(
                get: { importMessage != nil },
                set: { if !$0 { importMessage = nil } }
            ),
            presenting: importMessage
        ) { _ in
            Button("확인") {}
        } message: { message in
            Text(message.message)
        }
        .navigationTitle("이력서")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("파일에서 가져오기 (PDF·텍스트)", systemImage: "doc.badge.plus") {
                        isShowingFileImporter = true
                    }
                    Button("직접 작성", systemImage: "square.and.pencil", action: addBlankResume)
                } label: {
                    Label("이력서 추가", systemImage: "plus")
                }
                .disabled(isImporting)
            }
        }
    }

    private func addBlankResume() {
        let resume = Resume(title: "새 이력서", isPrimary: resumes.isEmpty)
        modelContext.insert(resume)
    }

    private func importFiles(_ urls: [URL]) {
        guard !urls.isEmpty, !isImporting else { return }
        isImporting = true
        let hadNoResumes = resumes.isEmpty

        Task {
            var failures: [String] = []
            var notes: [String] = []
            var importedCount = 0

            for url in urls {
                do {
                    let result = try await ResumeImporter.importFile(at: url)
                    let resume = Resume(
                        title: result.title,
                        content: result.text,
                        fileName: result.fileName,
                        isPrimary: hadNoResumes && importedCount == 0
                    )
                    resume.originalFileData = result.fileData
                    modelContext.insert(resume)
                    importedCount += 1

                    if result.ocrPageCount > 0 {
                        notes.append("\(result.fileName): \(result.ocrPageCount)쪽을 이미지 인식(OCR)으로 읽었어요. 잘못 읽힌 글자가 없는지 확인해 주세요.")
                    }
                } catch {
                    failures.append(error.localizedDescription)
                }
            }

            isImporting = false

            if !failures.isEmpty {
                importMessage = ImportMessage(
                    title: importedCount > 0 ? "일부 파일을 가져오지 못했어요" : "가져오지 못했어요",
                    message: (failures + notes).joined(separator: "\n\n")
                )
            } else if !notes.isEmpty {
                importMessage = ImportMessage(title: "가져오기 완료", message: notes.joined(separator: "\n\n"))
            }
        }
    }

    private func delete(at offsets: IndexSet) {
        for index in offsets {
            modelContext.delete(resumes[index])
        }
    }
}

private struct ImportMessage: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

private struct ResumeRow: View {
    let resume: Resume

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: resume.isPDF ? "doc.richtext" : "doc.text")
                .font(.title2)
                .foregroundStyle(.secondary)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(resume.title.isEmpty ? "제목 없음" : resume.title)
                        .font(.headline)
                    if resume.isPrimary {
                        Text("기본")
                            .font(.caption.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.tint.opacity(0.15), in: .capsule)
                    }
                }
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private var subtitle: String {
        let updated = "수정 \(resume.updatedAt.formatted(date: .abbreviated, time: .shortened))"
        return resume.fileName.isEmpty ? updated : "\(resume.fileName) · \(updated)"
    }
}

struct ResumeEditorView: View {
    @Bindable var resume: Resume
    @Query private var allResumes: [Resume]

    var body: some View {
        Form {
            Section {
                TextField("이력서 이름", text: $resume.title)
                Toggle("기본 이력서로 사용", isOn: Binding(
                    get: { resume.isPrimary },
                    set: { setPrimary($0) }
                ))
            }

            if !resume.fileName.isEmpty {
                Section("원본 파일") {
                    LabeledContent("파일", value: resume.fileName)
                    if resume.isPDF, let data = resume.originalFileData {
                        NavigationLink {
                            PDFPreview(data: data)
                                .navigationTitle(resume.fileName)
                        } label: {
                            Label("원본 PDF 보기", systemImage: "doc.richtext")
                        }
                    }
                }
            }

            Section {
                TextEditor(text: $resume.content)
                    .frame(minHeight: 300)
                    .font(.body)
            } header: {
                HStack {
                    Text("내용")
                    Spacer()
                    Text("\(resume.content.count)자")
                        .monospacedDigit()
                }
            } footer: {
                Text(resume.fileName.isEmpty
                     ? "이력서 내용을 붙여넣거나 직접 작성하세요."
                     : "원본 파일에서 추출한 내용이에요. 잘못 읽힌 부분은 여기서 고치면 분석에 반영돼요.")
            }
        }
        .formStyle(.grouped)
        .navigationTitle(resume.title.isEmpty ? "이력서" : resume.title)
        .onChange(of: resume.content) { resume.updatedAt = .now }
        .onChange(of: resume.title) { resume.updatedAt = .now }
    }

    /// 기본 이력서는 하나만 유지
    private func setPrimary(_ isOn: Bool) {
        if isOn {
            for other in allResumes where other != resume {
                other.isPrimary = false
            }
        }
        resume.isPrimary = isOn
    }
}
