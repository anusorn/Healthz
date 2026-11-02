// NATIVE UI REQUIREMENT: PDFKit PDFView (native pinch + autoScales), toolbar zoom buttons with SF Symbols,
// MagnificationGesture (iOS 16 compatible) for the image preview, Cmd +/- on macOS (see OmronBPApp commands).
import PDFKit
import SwiftUI

struct ReportView: View {
    @EnvironmentObject var model: BPViewModel
    @State private var pdf: PDFDocument?
    @State private var showImage = false
    @GestureState private var pinch = 1.0

    var body: some View {
        Group {
            if showImage {
                ScrollView([.horizontal, .vertical]) {
                    BPChartView(readings: model.chronological)
                        .frame(width: 1100 * model.zoom.zoom * pinch, height: 600 * model.zoom.zoom * pinch)
                }
                .gesture(MagnificationGesture().updating($pinch) { v, s, _ in s = Double(v) }   // MagnifyGesture needs iOS 17
                    .onEnded { v in model.zoom = ZoomState(model.zoom.zoom * Double(v)) })
            } else if let pdf {
                PDFKitView(document: pdf, zoom: model.zoom.zoom)
            } else {
                ProgressView().task { pdf = makePDF() }
            }
        }
        .toolbar {
            ToolbarItemGroup {
                Button { model.zoom.zoomOut() } label: { Label("Zoom Out", systemImage: "minus.magnifyingglass") }
                Text("\(model.zoom.percent)%").monospacedDigit()
                Button { model.zoom.zoomIn() } label: { Label("Zoom In", systemImage: "plus.magnifyingglass") }
                Button { model.zoom.reset() } label: { Label("100%", systemImage: "1.magnifyingglass") }
                Toggle(isOn: $showImage) { Label("Image", systemImage: "photo") }
            }
        }
    }

    @MainActor private func makePDF() -> PDFDocument? {
        let renderer = ImageRenderer(content: BPChartView(readings: model.chronological).frame(width: 842, height: 595).padding())
        let data = NSMutableData()
        renderer.render { size, draw in
            var box = CGRect(origin: .zero, size: size)
            guard let consumer = CGDataConsumer(data: data as CFMutableData),
                  let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else { return }
            ctx.beginPDFPage(nil); draw(ctx); ctx.endPDFPage(); ctx.closePDF()
        }
        return PDFDocument(data: data as Data)
    }
}

#if os(macOS)
struct PDFKitView: NSViewRepresentable {
    let document: PDFDocument; let zoom: Double
    func makeNSView(context: Context) -> PDFView { let v = PDFView(); v.autoScales = true; v.document = document; return v }
    func updateNSView(_ v: PDFView, context: Context) { if zoom != 1 { v.autoScales = false; v.scaleFactor = zoom } else { v.autoScales = true } }
}
#else
struct PDFKitView: UIViewRepresentable {
    let document: PDFDocument; let zoom: Double
    func makeUIView(context: Context) -> PDFView { let v = PDFView(); v.autoScales = true; v.document = document; return v }
    func updateUIView(_ v: PDFView, context: Context) { if zoom != 1 { v.autoScales = false; v.scaleFactor = zoom } else { v.autoScales = true } }
}
#endif
