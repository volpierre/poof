import SwiftUI
import PoofCore

@main
struct PoofApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window("Poof", id: "main") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 420, minHeight: 420)
        }
        .defaultSize(width: 480, height: 640)
        .commands {
            CommandGroup(replacing: .undoRedo) {
                Button("Undo Uninstall") { model.undo() }
                    .keyboardShortcut("z")
                    .disabled(!model.canUndo)
            }
            CommandGroup(after: .toolbar) {
                Button("Refresh") { model.refresh() }.keyboardShortcut("r")
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
