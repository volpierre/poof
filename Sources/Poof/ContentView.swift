import SwiftUI
import PoofCore

struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @FocusState private var searching: Bool
    @State private var dropping = false

    var body: some View {
        VStack(spacing: 0) {
            search
            Divider()
            list
            Divider()
            if let banner = model.banner {
                BannerView(banner: banner)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else {
                Text("Everything goes to the Trash, and you can undo. Click an app to see what will be removed.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
                    .padding(12)
            }
        }
        .overlay { if dropping { dropHint } }
        .dropDestination(for: URL.self) { urls, _ in model.drop(urls) } isTargeted: { dropping = $0 }
        .onAppear { model.refresh(); searching = true }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if model.loaded && model.busy.isEmpty { model.refresh() }
        }
    }

    private var search: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search your apps", text: $model.query)
                .textFieldStyle(.plain)
                .font(.title3)
                .focused($searching)
            if !model.query.isEmpty {
                Button { model.query = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    @ViewBuilder private var list: some View {
        if model.visible.isEmpty {
            VStack(spacing: 6) {
                if model.loaded {
                    Text(model.query.isEmpty ? "No apps found" : "No app called “\(model.query)”").font(.headline)
                    Text("You can also drag an app here from Finder.").foregroundStyle(.secondary)
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(model.visible) { AppRow(app: $0) }
                }
                .padding(8)
            }
        }
    }

    private var dropHint: some View {
        RoundedRectangle(cornerRadius: 12)
            .fill(.regularMaterial)
            .overlay {
                RoundedRectangle(cornerRadius: 12).strokeBorder(.red, style: StrokeStyle(lineWidth: 2, dash: [8]))
            }
            .overlay { Text("Drop to uninstall").font(.title2.weight(.semibold)) }
            .padding(8)
            .allowsHitTesting(false)
    }
}

private struct AppRow: View {
    @EnvironmentObject private var model: AppModel
    let app: InstalledApp
    @State private var hovering = false

    private var isBusy: Bool { model.busy.contains(app.id) }
    private var isExpanded: Bool { model.expanded == app.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Button { model.toggleDetails(app) } label: {
                    HStack(spacing: 12) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                            .resizable()
                            .frame(width: 36, height: 36)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(app.name).fontWeight(.medium).lineLimit(1)
                            Text(model.sizes[app.id].map { $0.formatted(.byteCount(style: .file)) } ?? " ")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Spacer(minLength: 8)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Show what will be removed")
                .accessibilityLabel("\(app.name), show what will be removed")

                if isBusy {
                    ProgressView().controlSize(.small).padding(.trailing, 24)
                } else {
                    Button("Uninstall") { model.uninstall(app) }
                        .tint(.red)
                        .foregroundStyle(hovering ? Color.red : Color.primary)
                        .help("Move \(app.name) and all its data to the Trash")
                        .accessibilityLabel("Uninstall \(app.name)")
                }
            }
            .padding(8)

            if isExpanded { details }
        }
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(hovering || isExpanded ? 0.05 : 0)))
        .onHover { hovering = $0 }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let items = model.details[app.id] {
                Text(items.isEmpty ? "Only the app itself will be removed:" : "Moves to the Trash:")
                    .foregroundStyle(.secondary)
                ForEach([app.url] + items, id: \.path) { url in
                    Text((url.path as NSString).abbreviatingWithTildeInPath)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(url.path)
                        .contextMenu { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) } }
                }
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .font(.callout)
        .padding(.leading, 56)
        .padding(.trailing, 12)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct BannerView: View {
    @EnvironmentObject private var model: AppModel
    let banner: AppModel.Banner

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: icon.name).font(.title2).foregroundStyle(icon.color)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.semibold)
                if let detail { Text(detail).font(.callout).foregroundStyle(.secondary) }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            action
            Button { withAnimation { model.banner = nil } } label: { Image(systemName: "xmark") }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Dismiss")
        }
        .padding(14)
        .background(.bar)
    }

    private var icon: (name: String, color: Color) {
        switch banner {
        case .removed(_, _, let warning): return warning ? ("exclamationmark.circle.fill", .orange) : ("checkmark.circle.fill", .green)
        case .locked: return ("checkmark.circle.fill", .green)
        case .stillRunning, .notAllowed, .controlsConnection, .connectionBroken: return ("exclamationmark.circle.fill", .orange)
        case .message: return ("info.circle.fill", .secondary)
        }
    }

    private var title: String {
        switch banner {
        case .removed(let name, _, _): return "\(name) is gone"
        case .stillRunning(let app): return "\(app.name) is still open"
        case .locked(let name, _): return "\(name) is gone"
        case .controlsConnection(let app): return "\(app.name) may be handling your internet connection"
        case .connectionBroken(let app): return "Closing \(app.name) cut your internet connection"
        case .notAllowed: return "This one needs Finder's help"
        case .message(let text): return text
        }
    }

    private var detail: String? {
        switch banner {
        case .removed(_, let detail, _): return detail
        case .stillRunning: return "It may be asking you to save something. Nothing was removed."
        case .notAllowed: return "It was installed for all users of this Mac. Allow Finder under Poof in Automation settings and try again, or drag the app to the Trash yourself."
        case .locked(_, let folders): return "macOS keeps \(folders.count == 1 ? "one folder" : "\(folders.count) folders") of its data locked. To remove \(folders.count == 1 ? "it" : "them") too, delete \(folders.count == 1 ? "it" : "them") in Finder."
        case .controlsConnection: return "Removing it now could take you offline. Open it, turn off or disconnect, quit it, then uninstall. Nothing was removed."
        case .connectionBroken: return "Your Mac still sends web traffic through it. Reopen it, turn it off there, then uninstall. Nothing was removed."
        case .message: return nil
        }
    }

    @ViewBuilder private var action: some View {
        switch banner {
        case .removed where model.canUndo || model.isUndoing:
            Button("Undo") { model.undo() }.disabled(model.isUndoing)
        case .stillRunning(let app):
            Button("Force Quit & Uninstall") { model.uninstall(app, force: true) }
        case .locked(_, let folders):
            VStack(alignment: .trailing) {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(folders) }
                Button("Undo") { model.undo() }.disabled(!model.canUndo)
            }
        case .controlsConnection(let app):
            Button("Open \(app.name)") { NSWorkspace.shared.open(app.url) }
        case .connectionBroken(let app):
            Button("Reopen \(app.name)") { NSWorkspace.shared.open(app.url) }
        case .notAllowed(let app):
            VStack(alignment: .trailing) {
                Button("Open Settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
                }
                if let app {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([app.url]) }
                }
            }
        default: EmptyView()
        }
    }
}
