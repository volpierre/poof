import Foundation
import Security

/// An application bundle found on disk.
public struct InstalledApp: Identifiable, Hashable, Sendable {
    public let url: URL
    public let bundleID: String
    /// The name shown in Finder.
    public let name: String
    /// Every name the app goes by, lowercased. Used to match folders such as "Application Support/Slack".
    public let names: Set<String>
    /// Labels of background helpers the app installs into /Library.
    public let helperLabels: Set<String>
    /// iPhone and iPad apps keep everything in a container, never in folders named after them.
    let isMobile: Bool

    public var id: String { url.path }
    public var isApple: Bool { bundleID.lowercased().hasPrefix("com.apple.") }

    public init?(url: URL) {
        let url = url.standardizedFileURL
        guard url.pathExtension == "app", !Files.isSymlink(url) else { return nil }
        guard let info = Self.infoPlist(of: url),
              let bundleID = info["CFBundleIdentifier"] as? String, !bundleID.isEmpty else { return nil }
        self.url = url
        self.bundleID = bundleID
        isMobile = Files.exists(url.appendingPathComponent("Wrapper"))
        name = url.deletingPathExtension().lastPathComponent
        names = Set([name, info["CFBundleName"] as? String, info["CFBundleDisplayName"] as? String]
            .compactMap { $0?.trimmingCharacters(in: .whitespaces).lowercased() }
            .filter { !$0.isEmpty })
        helperLabels = Set((info["SMPrivilegedExecutables"] as? [String: Any] ?? [:]).keys)
    }

    private static func infoPlist(of url: URL) -> [String: Any]? {
        var candidates = [url.appendingPathComponent("Contents/Info.plist")]
        // iPhone and iPad apps keep the real bundle inside "Wrapper".
        let wrapper = url.appendingPathComponent("Wrapper")
        candidates += Files.children(of: wrapper)
            .filter { $0.pathExtension == "app" }
            .map { $0.appendingPathComponent("Info.plist") }
        return candidates.lazy.compactMap(Files.plist).first
    }

    /// Whether a "com.apple." app really comes from Apple, so nothing can pose as part of macOS.
    var isSignedByApple: Bool {
        var code: SecStaticCode?
        var rule: SecRequirement?
        // Signed as part of macOS, or delivered by the Mac App Store.
        let text = "anchor apple or (anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.9])"
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(text as CFString, [], &rule) == errSecSuccess else { return false }
        return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSBasicValidateOnly), rule) == errSecSuccess
    }

    var hasSystemExtension: Bool {
        !Files.children(of: url.appendingPathComponent("Contents/Library/SystemExtensions")).isEmpty
    }

    /// VPNs, firewalls and blockers.
    public var controlsNetwork: Bool {
        if hasSystemExtension { return true }
        let extensions = ["Contents/PlugIns", "Contents/Extensions"].flatMap { Files.children(of: url.appendingPathComponent($0)) }
        if extensions.contains(where: {
            let info = Files.plist($0.appendingPathComponent("Contents/Info.plist"))
            let point = (info?["NSExtension"] as? [String: Any])?["NSExtensionPointIdentifier"] as? String
            return point?.hasPrefix("com.apple.networkextension.") == true
        }) { return true }
        return ["com.apple.developer.networking.networkextension", "com.apple.developer.networking.vpn.api"]
            .contains { entitlements()[$0] != nil }
    }

    /// App groups this app declares in its code signature. These name its shared "Group Containers".
    func appGroups() -> Set<String> {
        Set(entitlements()["com.apple.security.application-groups"] as? [String] ?? [])
    }

    private func entitlements() -> [String: Any] {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return [:] }
        var info: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation | kSecCSRequirementInformation)
        guard SecCodeCopySigningInformation(code, flags, &info) == errSecSuccess,
              let dict = info as? [String: Any],
              let entitlements = dict[kSecCodeInfoEntitlementsDict as String] as? [String: Any]
        else { return [:] }
        return entitlements
    }

    /// Finds apps in the given folders, looking a couple of folders deep
    /// (some vendors install to "/Applications/Vendor/App.app").
    public static func scan(_ folders: [URL], depth: Int = 2) -> [InstalledApp] {
        var found: [InstalledApp] = []
        func visit(_ folder: URL, _ depth: Int) {
            for item in Files.children(of: folder) where !Files.isSymlink(item) {
                if item.pathExtension == "app" {
                    if let app = InstalledApp(url: item) { found.append(app) }
                } else if depth > 0, Files.isDirectory(item) {
                    visit(item, depth - 1)
                }
            }
        }
        folders.forEach { visit($0, depth) }
        return found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// Small file helpers.
public enum Files {
    public static func exists(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0
    }

    static func isSymlink(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFLNK
    }

    static func isDirectory(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFDIR
    }

    static func children(of folder: URL) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.sorted().map { folder.appendingPathComponent($0) }
    }

    static func plist(_ url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
    }

    /// Size on disk of a file or folder.
    public static func size(of url: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        func one(_ u: URL) -> Int64 {
            guard let v = try? u.resourceValues(forKeys: keys), v.isRegularFile == true else { return 0 }
            return Int64(v.totalFileAllocatedSize ?? 0)
        }
        guard isDirectory(url) else { return one(url) }
        var total: Int64 = 0
        let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys))
        while let file = walker?.nextObject() as? URL {
            if Task.isCancelled { break }
            total += one(file)
        }
        return total
    }
}
