// NATIVE UI REQUIREMENT: SwiftUI system components only (NavigationStack/SplitView, List, Form, toolbar,
// Picker(.segmented)), SF Symbols, Dynamic Type, semantic colours, dark mode. Sidebar on macOS and iPad.
import SwiftUI

@main
struct OmronBPApp: App {
    @StateObject private var model = BPViewModel()
    var body: some Scene {
        WindowGroup {
            ContentView().environmentObject(model)
        }
        #if os(macOS)
        .commands {
            CommandGroup(after: .toolbar) {
                Button("Zoom In") { model.zoom.zoomIn() }.keyboardShortcut("+", modifiers: .command)
                Button("Zoom Out") { model.zoom.zoomOut() }.keyboardShortcut("-", modifiers: .command)
                Button("Actual Size") { model.zoom.reset() }.keyboardShortcut("0", modifiers: .command)
            }
        }
        #endif
    }
}
