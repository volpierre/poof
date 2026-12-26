import AppKit

public struct UninstallResult: Sendable {
    public let app: InstalledApp
    public let moved: [Trash.Moved]
    /// Folders macOS locks. The user can delete them in Finder.
    public let locked: [URL]
    /// Other files that are still there because macOS or the user said no.
    public let left: [URL]
    /// Another copy of the same app. While it exists, the data stays.
    public let otherCopy: URL?
}

public enum UninstallError: Error, Equatable {
    case stillRunning
    case controlsConnection
    case connectionBroken
    case protected
    case gone
    case trash(Trash.Failure)
}

public struct Uninstaller: Sendable {
    public let places: Locations
    public init(places: Locations = .real) { self.places = places }

    public func installedApps() -> [InstalledApp] {
        InstalledApp.scan(places.appFolders).filter { !isProtected($0) }
    }

    public func isProtected(_ app: InstalledApp) -> Bool {
        let path = app.url.path
        return path.hasPrefix("/System/") || path.hasPrefix("/Volumes/")
            || app.url.deletingLastPathComponent().path.contains(".app/") || app.url.deletingLastPathComponent().pathExtension == "app"
            || app.bundleID == Bundle.main.bundleIdentifier
    }

    public func leftovers(of app: InstalledApp) -> [URL] {
        LeftoverFinder(app: app, installed: everyApp(like: app), places: places).find()
    }

    /// Folders of sandboxed apps, which macOS protects from other apps.
    public static func isLocked(_ url: URL) -> Bool {
        ["Containers", "Group Containers", "Application Scripts"].contains(url.deletingLastPathComponent().lastPathComponent)
    }

    private func everyApp(like app: InstalledApp) -> [InstalledApp] {
        var installed = InstalledApp.scan(places.appFolders + places.otherAppFolders)
        // Copies kept elsewhere, such as on the Desktop, still use the same data.
        for url in NSWorkspace.shared.urlsForApplications(withBundleIdentifier: app.bundleID)
        where !url.path.contains("/.Trash/")
            // Some apps update themselves by keeping older copies among their own data.
            && !url.path.hasPrefix(places.home.path + "/Library/") && !url.path.hasPrefix(app.url.path + "/")
            && !url.path.hasPrefix("/Volumes/") && !installed.contains(where: { $0.url.path == url.path }) {
            if let copy = InstalledApp(url: url) { installed.append(copy) }
        }
        return installed
    }

    /// Quits the app, then moves it and everything it left behind to the Trash.
    public func uninstall(_ app: InstalledApp, force: Bool = false) async throws -> UninstallResult {
        guard !isProtected(app) else { throw UninstallError.protected }
        guard Files.exists(app.url) else { throw UninstallError.gone }

        let connection = ConnectionGuard.current()
        guard !connection.dependsOn(app, files: { [app.url] + leftovers(of: app) }, isRunning: !running(app).isEmpty) else {
            throw UninstallError.controlsConnection
        }
        let wasBroken = connection.isBroken
        guard await quit(app, force: force) else { throw UninstallError.stillRunning }
        // The app may have been in charge of the connection in a way we could not see.
        guard wasBroken || !ConnectionGuard.current().isBroken else { throw UninstallError.connectionBroken }

        // Look again after quitting: apps often write files on their way out.
        let installed = everyApp(like: app)
        let data = LeftoverFinder(app: app, installed: installed, places: places).find()
        let copy = installed.first { $0.url != app.url && $0.bundleID.lowercased() == app.bundleID.lowercased() }

        // The app goes first. If that is refused, nothing else has been touched.
        var moved: [Trash.Moved] = []
        // macOS removes an app's system extension only when Finder does the moving.
        if !app.hasSystemExtension { moved = Trash.move([app.url]) }
        if moved.isEmpty {
            do { moved = try Trash.moveWithFinder([app.url]) } catch let error as Trash.Failure { throw UninstallError.trash(error) }
        }
        guard !Files.exists(app.url) else { throw UninstallError.trash(.other("The app could not be moved.")) }

        stopBackgroundJobs(data)
        moved += Trash.move(data)
        // What is left in the shared /Library belongs to the system, so Finder has to ask for a password.
        let shared = data.filter { $0.path.hasPrefix(places.systemLibrary.path + "/") && Files.exists($0) }
        moved += (try? Trash.moveWithFinder(shared)) ?? []

        let remaining = data.filter(Files.exists)
        return UninstallResult(app: app, moved: moved, locked: remaining.filter(Self.isLocked),
                               left: remaining.filter { !Self.isLocked($0) }, otherCopy: copy?.url)
    }

    private func running(_ app: InstalledApp) -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter {
            guard let path = $0.bundleURL?.standardizedFileURL.path else { return false }
            return path == app.url.path || path.hasPrefix(app.url.path + "/")
        }
    }

    private func quit(_ app: InstalledApp, force: Bool) async -> Bool {
        // Ask politely, so the app can offer to save open work.
        running(app).forEach { _ = force ? $0.forceTerminate() : $0.terminate() }
        for _ in 0..<40 {
            if running(app).isEmpty { return true }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        return running(app).isEmpty
    }

    private func stopBackgroundJobs(_ files: [URL]) {
        let folder = places.home.appendingPathComponent("Library/LaunchAgents").path
        for file in files where file.deletingLastPathComponent().path == folder {
            guard let label = Files.plist(file)?["Label"] as? String,
                  !label.lowercased().hasPrefix("com.apple."), !label.contains("/") else { continue }
            _ = try? Shell.run("/bin/launchctl", ["bootout", "gui/\(getuid())/\(label)"])
        }
    }
}
