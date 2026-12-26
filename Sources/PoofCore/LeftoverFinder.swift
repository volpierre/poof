import Foundation

/// Where to look. Tests point this at a throwaway folder.
public struct Locations: Sendable {
    public var home: URL
    public var systemLibrary: URL
    /// Folders whose apps are listed in the window.
    public var appFolders: [URL]
    /// Extra folders whose apps still count as "installed" when deciding who owns a file.
    public var otherAppFolders: [URL]
    public var userCache: URL?

    public init(home: URL, systemLibrary: URL, appFolders: [URL], otherAppFolders: [URL] = [], userCache: URL? = nil) {
        self.home = home
        self.systemLibrary = systemLibrary
        self.appFolders = appFolders
        self.otherAppFolders = otherAppFolders
        self.userCache = userCache
    }

    public static let real: Locations = {
        let home = FileManager.default.homeDirectoryForCurrentUser
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        let length = confstr(_CS_DARWIN_USER_CACHE_DIR, &buffer, buffer.count)
        return Locations(
            home: home,
            systemLibrary: URL(fileURLWithPath: "/Library"),
            appFolders: [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")],
            otherAppFolders: [URL(fileURLWithPath: "/System/Applications"),
                              URL(fileURLWithPath: "/System/Library/CoreServices")],
            userCache: length > 0 ? URL(fileURLWithPath: String(cString: buffer)) : nil
        )
    }()
}

/// Finds the files an app leaves around the system.
///
/// The rule throughout: when it is unclear whether a file belongs to this app alone, leave it.
public struct LeftoverFinder {
    let app: InstalledApp
    let others: [InstalledApp]
    let places: Locations

    /// `installed` is every app on the Mac; it is used to avoid touching anything another app uses.
    public init(app: InstalledApp, installed: [InstalledApp], places: Locations) {
        self.app = app
        self.others = installed.filter { $0.url != app.url }
        self.places = places
    }

    public func find() -> [URL] {
        // Another copy of the same app is still installed: its data is still in use.
        if others.contains(where: { $0.bundleID.lowercased() == appID }) { return [] }

        // Something that only claims to be from Apple gets nothing.
        if app.isApple && !app.isSignedByApple { return [] }

        let user = places.home.appendingPathComponent("Library")
        let system = places.systemLibrary
        var found: [URL] = []

        // 1. Files named after the app's identifier, e.g. "com.tinyspeck.slackmacgap.plist".
        let userFolders = [
            "Application Support", "Caches", "Preferences", "Preferences/ByHost", "Saved Application State",
            "HTTPStorages", "WebKit", "Cookies", "Containers", "Application Scripts", "LaunchAgents", "Logs",
            "Autosave Information", "SyncedPreferences",
            "Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments",
        ].map { user.appendingPathComponent($0) }
        let systemFolders = [
            "Application Support", "Caches", "Preferences", "Logs",
            "LaunchAgents", "LaunchDaemons", "PrivilegedHelperTools",
        ].map { system.appendingPathComponent($0) }
        for folder in userFolders + systemFolders + [places.userCache].compactMap({ $0 }) {
            found += Files.children(of: folder).filter { ownsIdentifier($0.lastPathComponent) }
        }

        // 2. Folders named after the app, e.g. "Application Support/Slack" or "Application Support/Google/Chrome".
        for folder in ["Application Support", "Caches", "Logs"]
            .flatMap({ [user.appendingPathComponent($0), system.appendingPathComponent($0)] }) {
            found += namedAfterApp(in: folder)
        }

        // 3. Group containers. Often shared between a vendor's apps, so only when nobody else claims them.
        found += groupContainers(in: user.appendingPathComponent("Group Containers"))

        // 4. Background jobs that start something inside this app, and helpers the app says it installs.
        found += backgroundJobs(user: user, system: system)

        // 5. Crash reports.
        for folder in ["Logs/DiagnosticReports", "Logs/DiagnosticReports/Retired", "Application Support/CrashReporter"] {
            found += Files.children(of: user.appendingPathComponent(folder)).filter(isCrashReport)
        }

        // 6. The few well-known apps that keep data somewhere unguessable.
        found += (Self.knownExtras[appID] ?? []).map { places.home.appendingPathComponent($0) }

        return clean(found)
    }

    // MARK: - Matching

    private var appID: String { app.bundleID.lowercased() }

    /// True for "com.vendor.app" and "com.vendor.app.anything", unless a more specific installed app
    /// owns it (Chrome must not take "com.google.Chrome.canary").
    private func ownsIdentifier(_ fileName: String) -> Bool {
        let name = fileName.lowercased()
        func belongs(_ id: String) -> Bool {
            if name == id { return true }
            // Short identifiers like "com.vendor" would swallow every app from that vendor.
            guard id.split(separator: ".").count >= 3 else {
                return ["plist", "savedstate", "binarycookies"].contains { name == "\(id).\($0)" }
            }
            return name.hasPrefix(id + ".")
        }
        guard belongs(appID) else { return false }
        return !others.contains { other in
            let id = other.bundleID.lowercased()
            return id.count > appID.count && id.hasPrefix(appID) && belongs(id)
        }
    }

    /// Too common to prove a folder belongs to one app.
    private static let genericNames: Set<String> = [
        "adobe", "amazon", "app", "apple", "application", "audio", "autodesk", "backup", "browser", "cache", "caches",
        "client", "com", "crashreporter", "data", "default", "desktop", "dock", "electron", "epic", "extensions",
        "finder", "google", "helper", "icloud", "installer", "java", "jetbrains", "launcher", "logs", "mac", "macos",
        "microsoft", "mozilla", "music", "oracle", "photos", "player", "plugins", "preferences", "python", "scripts",
        "service", "settings", "setup", "steelseries", "system", "temp", "tools", "uninstall", "uninstaller",
        "update", "updater", "user", "web",
    ]

    /// Folders macOS itself keeps in Application Support. "mobilesync" holds iPhone backups.
    private static let systemFolders: Set<String> = [
        "addressbook", "animoji", "app store", "books", "callhistorydb", "callhistorytransactions", "calendars",
        "clouddocs", "contacts", "controlcenter", "contextstoreagent", "coreparsec", "differentialprivacy",
        "diskimages", "facetime", "fileprovider", "gamekit", "garageband", "homeenergyd", "icdd", "icloudmailagent",
        "identityservicesd", "imovie", "itunes", "knowledge", "locationaccessstored", "logic", "mail", "messages",
        "mobilesync", "networkserviceproxy", "notes", "passwords", "podcasts", "privatecloudcomputed", "quick look",
        "reminders", "safari", "sesstorage", "stickersd", "stocks", "syncservices", "tipsd", "tv", "videosubscriptionsd",
        "weather", "xcode",
    ]

    private func isDistinctive(_ name: String) -> Bool {
        name.count >= 3 && !Self.genericNames.contains(name) && !others.contains { !$0.isMobile && $0.names.contains(name) }
    }

    private func namedAfterApp(in folder: URL) -> [URL] {
        guard !app.isApple else { return [] }
        let children = Files.children(of: folder)
        let names = app.names.filter { isDistinctive($0) && !Self.systemFolders.contains($0) }
        var found = children.filter { names.contains($0.lastPathComponent.lowercased()) }

        // Vendor/Product, from "Google Chrome" and from "com.google.Chrome".
        var pairs: [(vendor: String, product: String)] = app.names.compactMap {
            let words = $0.split(separator: " ", maxSplits: 1).map(String.init)
            return words.count == 2 ? (words[0], words[1]) : nil
        }
        let parts = appID.split(separator: ".").map(String.init)
        if parts.count >= 3 {
            pairs.append((parts[1], parts[2...].joined(separator: ".")))
            pairs += app.names.map { (parts[1], $0) }
        }
        for pair in pairs where isDistinctive(pair.product) && !Self.systemFolders.contains(pair.vendor) {
            for vendor in children where vendor.lastPathComponent.lowercased() == pair.vendor && Files.isDirectory(vendor)
                && !Files.isSymlink(vendor) {
                found += Files.children(of: vendor).filter {
                    // Allows a version suffix: "JetBrains/PyCharm2025.3".
                    let name = $0.lastPathComponent.lowercased()
                    return name.hasPrefix(pair.product)
                        && name.dropFirst(pair.product.count).allSatisfy { $0.isNumber || $0 == "." }
                }
            }
        }
        return found
    }

    private func groupContainers(in folder: URL) -> [URL] {
        let declared = app.appGroups()
        let candidates = Files.children(of: folder).filter { url in
            let name = url.lastPathComponent
            if declared.contains(name) { return true }
            // "group.com.vendor.app" or "TEAMID1234.com.vendor.app"
            guard let dot = name.firstIndex(of: ".") else { return false }
            let prefix = name[..<dot]
            let isPrefix = prefix == "group" || (prefix.count == 10 && prefix.allSatisfy { $0.isUppercase || $0.isNumber })
            return isPrefix && ownsIdentifier(String(name[name.index(after: dot)...]))
        }
        guard !candidates.isEmpty else { return [] }
        let claimed = others.reduce(into: Set<String>()) { $0.formUnion($1.appGroups()) }
        return candidates.filter { !claimed.contains($0.lastPathComponent) }
    }

    private func backgroundJobs(user: URL, system: URL) -> [URL] {
        var found: [URL] = []
        let folders = [user.appendingPathComponent("LaunchAgents"),
                       system.appendingPathComponent("LaunchAgents"),
                       system.appendingPathComponent("LaunchDaemons")]
        for file in folders.flatMap(Files.children) where file.pathExtension == "plist" {
            guard let job = Files.plist(file) else { continue }
            let program = job["Program"] as? String ?? (job["ProgramArguments"] as? [String])?.first
            if let program, program.hasPrefix(app.url.path + "/") { found.append(file) }
        }
        let shared = others.reduce(into: Set<String>()) { $0.formUnion($1.helperLabels) }
        // The app's word is not enough: the helper must carry the same vendor name, e.g. "com.docker.".
        let vendor = appID.split(separator: ".").prefix(2).joined(separator: ".") + "."
        for label in app.helperLabels.subtracting(shared)
        where !label.contains("/") && vendor.count > 4 && label.lowercased().hasPrefix(vendor) {
            found.append(system.appendingPathComponent("PrivilegedHelperTools/\(label)"))
            found.append(system.appendingPathComponent("LaunchDaemons/\(label).plist"))
        }
        return found
    }

    /// "Slack-2026-12-26-101010.ips", "Slack_2026-12-26-…crash", "Slack_<UUID>.plist"
    private func isCrashReport(_ url: URL) -> Bool {
        let file = url.lastPathComponent.lowercased()
        return app.names.filter(isDistinctive).contains { name in
            guard file.hasPrefix(name) else { return false }
            let rest = file.dropFirst(name.count)
            return rest.range(of: #"^[-_](20\d\d-|[0-9a-f]{8}-[0-9a-f]{4}-)"#, options: .regularExpression) != nil
        }
    }

    private static let knownExtras: [String: [String]] = [
        "com.microsoft.vscode": [".vscode"],
        "com.todesktop.230313mzl4w4u92": [".cursor"],
        "com.brave.browser": ["Library/Application Support/BraveSoftware/Brave-Browser",
                              "Library/Caches/BraveSoftware/Brave-Browser"],
        "ai.elementlabs.lmstudio": [".lmstudio", ".lmstudio-home-pointer", ".cache/lm-studio"],
        "com.obsproject.obs-studio": ["Library/Application Support/obs-studio"],
        "com.docker.docker": ["Library/Application Support/Docker Desktop"],
        "com.github.githubclient": ["Library/Application Support/GitHub Desktop"],
        "net.ankiweb.anki": ["Library/Application Support/Anki2"],
    ]

    // MARK: - Last line of defence

    /// Drops anything missing, linked elsewhere, belonging to macOS, or not strictly inside a known folder.
    private func clean(_ urls: [URL]) -> [URL] {
        let library = places.home.appendingPathComponent("Library").path + "/"
        let roots = [library, places.systemLibrary.path + "/"] + [places.userCache].compactMap { $0.map { $0.path + "/" } }
        let extras = Set((Self.knownExtras[appID] ?? []).map { places.home.appendingPathComponent($0).path })
        let safe = Set(urls.map(\.standardizedFileURL)).filter { url in
            let path = url.path
            let name = url.lastPathComponent.lowercased()
            let inside = roots.contains { path.hasPrefix($0) && (path.dropFirst($0.count).contains("/") || $0 != library) }
            guard inside || extras.contains(path) else { return false }
            if !app.isApple, name.hasPrefix("com.apple.") || name.hasPrefix("group.com.apple.") { return false }
            return Files.exists(url) && !Files.isSymlink(url)
        }.sorted { $0.path < $1.path }
        // A folder already covers what is inside it.
        return safe.filter { url in !safe.contains { url.path.hasPrefix($0.path + "/") } }
    }
}
