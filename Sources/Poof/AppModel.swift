import SwiftUI
import PoofCore

@MainActor
final class AppModel: ObservableObject {
    enum Banner: Equatable {
        case removed(name: String, detail: String, warning: Bool)
        case locked(name: String, folders: [URL])
        case stillRunning(InstalledApp)
        case controlsConnection(InstalledApp)
        case connectionBroken(InstalledApp)
        case notAllowed(InstalledApp?)
        case message(String)
    }

    @Published private(set) var apps: [InstalledApp] = []
    @Published private(set) var loaded = false
    @Published private(set) var sizes: [String: Int64] = [:]
    @Published private(set) var details: [String: [URL]] = [:]
    @Published private(set) var busy: Set<String> = []
    @Published private(set) var isUndoing = false
    @Published private(set) var lastRemoved: [Trash.Moved] = []
    @Published var expanded: String?
    @Published var query = ""
    @Published var banner: Banner?

    private let uninstaller = Uninstaller()
    private var sizing: Task<Void, Never>?
    /// When rows last moved. A click right after that was probably meant for another app.
    private var listMoved = Date.distantPast

    var canUndo: Bool { !lastRemoved.isEmpty && !isUndoing }

    var visible: [InstalledApp] {
        let text = query.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? apps : apps.filter { $0.name.localizedCaseInsensitiveContains(text) }
    }

    func refresh() {
        let uninstaller = uninstaller
        Task {
            let found = await Task.detached { uninstaller.installedApps() }.value
            if found != apps {
                if loaded { listMoved = .now }
                apps = found
            }
            loaded = true
            details = [:]
            if let expanded, let app = found.first(where: { $0.id == expanded }) { loadDetails(app) }
            measure()
        }
    }

    private func measure() {
        sizing?.cancel()
        let missing = apps.filter { sizes[$0.id] == nil }
        sizing = Task {
            for app in missing {
                if Task.isCancelled { return }
                let size = await Task.detached(priority: .utility) { Files.size(of: app.url) }.value
                sizes[app.id] = size
            }
        }
    }

    func toggleDetails(_ app: InstalledApp) {
        withAnimation(.easeInOut(duration: 0.15)) { expanded = expanded == app.id ? nil : app.id }
        if expanded == app.id { loadDetails(app) }
    }

    private func loadDetails(_ app: InstalledApp) {
        let uninstaller = uninstaller
        Task {
            details[app.id] = await Task.detached { uninstaller.leftovers(of: app) }.value
        }
    }

    func uninstall(_ app: InstalledApp, force: Bool = false) {
        guard Date.now.timeIntervalSince(listMoved) > 0.8, busy.insert(app.id).inserted else { return }
        banner = nil
        let uninstaller = uninstaller
        let knownSize = sizes[app.id]
        Task {
            defer { busy.remove(app.id) }
            do {
                let result = try await Task.detached { () -> (UninstallResult, Int64) in
                    let size = knownSize ?? Files.size(of: app.url)
                    return (try await uninstaller.uninstall(app, force: force), size)
                }.value
                withAnimation {
                    listMoved = .now
                    apps.removeAll { $0.id == app.id }
                    lastRemoved = result.0.moved
                    if visible.isEmpty { query = "" }
                    banner = Self.summary(result.0, size: result.1)
                }
                sizes[app.id] = nil
            } catch let error as UninstallError {
                withAnimation { banner = Self.explain(error, app) }
                if error == .gone { refresh() }
            } catch {
                withAnimation { banner = .message(error.localizedDescription) }
            }
        }
    }

    func undo() {
        guard canUndo else { return }
        isUndoing = true
        let items = lastRemoved
        Task {
            let outcome = await Task.detached { Result { try Trash.restore(items) } }.value
            isUndoing = false
            switch outcome {
            case .success(let missing):
                lastRemoved = missing
                withAnimation {
                    banner = missing.isEmpty
                        ? .message("Everything is back where it was.")
                        : .message("\(missing.count) of \(items.count) items could not be put back. Look for them in the Trash.")
                }
            case .failure(Trash.Failure.notAllowed):
                withAnimation { banner = .notAllowed(nil) }
            case .failure:
                withAnimation { banner = .message("Undo did not finish. Your files are in the Trash, so you can drag them back.") }
            }
            refresh()
        }
    }

    /// An app dragged onto the window.
    func drop(_ urls: [URL]) -> Bool {
        guard let url = urls.first(where: { $0.pathExtension == "app" }) else { return false }
        guard let app = InstalledApp(url: url), !uninstaller.isProtected(app) else {
            withAnimation { banner = .message("That app can't be uninstalled. It is part of macOS or on another disk.") }
            return true
        }
        uninstall(app)
        return true
    }

    private static func summary(_ result: UninstallResult, size: Int64) -> Banner {
        if !result.locked.isEmpty && result.left.isEmpty { return .locked(name: result.app.name, folders: result.locked) }
        var parts = ["App (\(size.formatted(.byteCount(style: .file)))) and \(result.moved.count - 1) leftover\(result.moved.count == 2 ? "" : "s") moved to Trash."]
        if result.moved.count <= 1 { parts = ["App (\(size.formatted(.byteCount(style: .file)))) moved to Trash."] }
        if let copy = result.otherCopy {
            parts.append("Its data stayed because another copy is at \(copy.deletingLastPathComponent().path).")
        }
        if !result.left.isEmpty {
            parts.append("Could not move: " + (result.left + result.locked).map { ($0.path as NSString).abbreviatingWithTildeInPath }.joined(separator: ", "))
        }
        return .removed(name: result.app.name, detail: parts.joined(separator: " "), warning: !result.left.isEmpty)
    }

    private static func explain(_ error: UninstallError, _ app: InstalledApp) -> Banner {
        switch error {
        case .stillRunning: return .stillRunning(app)
        case .protected: return .message("\(app.name) is part of macOS or on another disk, so it can't be uninstalled.")
        case .gone: return .message("\(app.name) is no longer there.")
        case .controlsConnection: return .controlsConnection(app)
        case .connectionBroken: return .connectionBroken(app)
        case .trash(.notAllowed): return .notAllowed(app)
        case .trash(.cancelled): return .message("Cancelled. Nothing was removed.")
        case .trash(.other(let text)): return .message("\(app.name) was not removed. \(text)")
        }
    }
}
