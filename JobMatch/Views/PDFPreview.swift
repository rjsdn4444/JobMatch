import SwiftUI
import PDFKit

/// 원본 PDF를 보여주는 뷰. PDFKit의 PDFView를 SwiftUI로 감싼다.
struct PDFPreview: View {
    let data: Data

    var body: some View {
        PDFKitView(document: PDFDocument(data: data))
            .ignoresSafeArea(edges: .bottom)
    }
}

#if os(macOS)
private struct PDFKitView: NSViewRepresentable {
    let document: PDFDocument?

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.document = document
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {}
}
#else
private struct PDFKitView: UIViewRepresentable {
    let document: PDFDocument?

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.document = document
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {}
}
#endif
