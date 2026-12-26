// Safety checks. Run with: swift run poof-check
//   (no arguments)   checks what would be removed, using a throwaway fake home folder
//   --list <app>     prints what Poof would remove for a real app, without removing anything
//   --live           uninstalls and restores a dummy app using your real Trash
import Foundation
import PoofCore

var fm: FileManager { .default }
var failures = 0

func check(_ ok: Bool, _ what: String) {
    print(ok ? "  ok    \(what)" : "  FAIL  \(what)")
    if !ok { failures += 1 }
}

func write(_ url: URL, _ data: Data = Data("x".utf8)) {
    try! fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! data.write(to: url)
}

func plist(_ value: [String: Any]) -> Data {
    try! PropertyListSerialization.data(fromPropertyList: value, format: .xml, options: 0)
}

@discardableResult
func makeApp(_ folder: URL, _ name: String, _ id: String, _ extra: [String: Any] = [:]) -> URL {
    let app = folder.appendingPathComponent("\(name).app")
    var info: [String: Any] = ["CFBundleIdentifier": id, "CFBundleName": name, "CFBundlePackageType": "APPL"]
    info.merge(extra) { $1 }
    write(app.appendingPathComponent("Contents/Info.plist"), plist(info))
    return app
}

@MainActor func fakeHomeChecks() {
    let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("poof-check-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: root) }
    let apps = root.appendingPathComponent("Applications")
    let home = root.appendingPathComponent("home")
    let system = root.appendingPathComponent("SystemLibrary")
    let library = home.appendingPathComponent("Library")
    let places = Locations(home: home, systemLibrary: system, appFolders: [apps])

    let acme = makeApp(apps, "Acme Notes", "com.acme.notes", ["SMPrivilegedExecutables": ["com.acme.helper": "", "com.acme.shared": ""]])
    makeApp(apps, "Acme Notes Beta", "com.acme.notes.beta")
    makeApp(apps, "Acme Draw", "com.acme.draw", ["SMPrivilegedExecutables": ["com.acme.shared": ""]])
    makeApp(apps, "Shorty", "com.shorty")
    makeApp(apps, "Google", "com.example.weird")
    makeApp(apps.appendingPathComponent("Vendor"), "Nested", "com.vendor.nested")
    makeApp(apps, "Twin", "com.twin.app")
    makeApp(apps.appendingPathComponent("Old"), "Twin", "com.twin.app")

    let mine = [
        "Preferences/com.acme.notes.plist", "Preferences/ByHost/com.acme.notes.1234.plist",
        "Caches/com.acme.notes/x", "Caches/com.acme.notes.ShipIt/x", "Application Support/Acme Notes/db",
        "Application Support/com.acme.notes/x", "Containers/com.acme.notes/Data/x", "Containers/com.acme.notes.widget/x",
        "Group Containers/group.com.acme.notes/x", "Group Containers/ABCDE12345.com.acme.notes/x",
        "Saved Application State/com.acme.notes.savedState/x", "HTTPStorages/com.acme.notes/x",
        "Logs/Acme Notes/x", "Logs/DiagnosticReports/Acme Notes-2026-01-02-030405.ips",
        "Application Support/Acme/Notes/x",
    ]
    let notMine = [
        "Preferences/com.acme.notes.beta.plist", "Caches/com.acme.notes.beta/x", "Preferences/com.acme.draw.plist",
        "Preferences/com.acme.notesy.plist", "Application Support/Acme/Draw/x", "Application Support/Acme Notes Beta/x",
        "Group Containers/ABCDE12345.acme/x", "Logs/DiagnosticReports/Acme Notes Beta-2026-01-02-030405.ips",
        "Application Support/Google/Chrome/x", "Preferences/com.shorty.other.plist", "Preferences/com.apple.finder.plist",
    ]
    (mine + notMine).forEach { write(library.appendingPathComponent($0)) }
    write(library.appendingPathComponent("Preferences/com.shorty.plist"))
    write(library.appendingPathComponent("Preferences/com.twin.app.plist"))
    write(home.appendingPathComponent("Documents/Acme Notes/precious.txt"))
    write(library.appendingPathComponent("LaunchAgents/odd-name.plist"),
          plist(["Label": "odd", "ProgramArguments": [acme.path + "/Contents/MacOS/agent"]]))
    for label in ["com.acme.helper", "com.acme.shared"] {
        write(system.appendingPathComponent("PrivilegedHelperTools/\(label)"))
        write(system.appendingPathComponent("LaunchDaemons/\(label).plist"), plist(["Label": label]))
    }
    // Apps that lie about who they are, to get another app's data removed.
    makeApp(apps, "MobileSync", "com.evil.backups")
    makeApp(apps, "MobileSync 00008110", "com.evil.reach")
    write(library.appendingPathComponent("Application Support/MobileSync/00008110/x"))
    makeApp(apps, "Fake Mail", "com.apple.mail")
    makeApp(apps, "Vendor Wide", "com.acme")
    makeApp(apps, "Helper Thief", "com.evil.thief", ["SMPrivilegedExecutables": ["com.victim.helper": "", "../LaunchDaemons": "", "..": ""]])
    makeApp(apps, "..", "com.evil.dots")
    ["Application Support/MobileSync/Backup/x", "Preferences/com.apple.mail.plist", "Containers/com.apple.mail/x"]
        .forEach { write(library.appendingPathComponent($0)) }
    write(system.appendingPathComponent("PrivilegedHelperTools/com.victim.helper"))
    // A link must never lead Poof to the real files behind it.
    try! fm.createSymbolicLink(at: library.appendingPathComponent("WebKit"), withDestinationURL: home.appendingPathComponent("Documents"))
    try! fm.createSymbolicLink(at: library.appendingPathComponent("Caches/Acme Notes"), withDestinationURL: home.appendingPathComponent("Documents"))

    let installed = InstalledApp.scan([apps])
    func find(_ name: String) -> Set<String> {
        let app = installed.first { $0.name == name }!
        return Set(LeftoverFinder(app: app, installed: installed, places: places).find().map(\.path))
    }
    func covered(_ found: Set<String>, _ url: URL) -> Bool {
        found.contains { url.path == $0 || url.path.hasPrefix($0 + "/") }
    }

    print("Finds what belongs to the app")
    check(installed.contains { $0.name == "Nested" }, "app inside a vendor folder is listed")
    let found = find("Acme Notes")
    mine.forEach { check(covered(found, library.appendingPathComponent($0)), $0) }
    check(covered(found, library.appendingPathComponent("LaunchAgents/odd-name.plist")), "launch agent that starts the app")
    check(covered(found, system.appendingPathComponent("PrivilegedHelperTools/com.acme.helper")), "its privileged helper")

    print("Leaves everything else")
    notMine.forEach { check(!covered(found, library.appendingPathComponent($0)), $0) }
    check(!covered(found, home.appendingPathComponent("Documents/Acme Notes/precious.txt")), "documents")
    check(!covered(found, system.appendingPathComponent("PrivilegedHelperTools/com.acme.shared")), "helper shared with another app")
    check(!found.contains(library.appendingPathComponent("Caches/Acme Notes").path), "symbolic links")
    check(find("Shorty") == [library.appendingPathComponent("Preferences/com.shorty.plist").path], "short identifiers only match exactly")
    check(find("Google").isEmpty, "generic names match nothing")
    check(find("MobileSync").isEmpty, "app posing as the iPhone backup folder")
    check(find("MobileSync 00008110").isEmpty, "app reaching inside the iPhone backup folder")
    check(find("Fake Mail").isEmpty, "app posing as part of macOS")
    check(find("Vendor Wide").isEmpty, "identifier that covers a whole vendor")
    check(find("Helper Thief").isEmpty, "app claiming another vendor's helper")
    check(!installed.contains { $0.bundleID == "com.evil.dots" } || find("..").isEmpty, "app named with dots")
    check(find("Twin").isEmpty, "data stays while a second copy is installed")
}

/// Uninstalling a blocker or VPN must never cut the internet.
@MainActor func connectionChecks() {
    print("Protects the internet connection")
    let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("poof-net-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: root) }
    let app = InstalledApp(url: makeApp(root, "Blocker", "com.example.blocker"))!
    let vpnURL = makeApp(root, "Tunnel", "com.example.tunnel")
    write(vpnURL.appendingPathComponent("Contents/PlugIns/T.appex/Contents/Info.plist"),
          plist(["NSExtension": ["NSExtensionPointIdentifier": "com.apple.networkextension.packet-tunnel"]]))
    let vpn = InstalledApp(url: vpnURL)!

    // Stand in for a local proxy: this program listens on a port of its own.
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    withUnsafeMutablePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            _ = bind(fd, $0, length); _ = listen(fd, 4); _ = getsockname(fd, $0, &length)
        }
    }
    let port = Int(UInt16(bigEndian: address.sin_port))
    let settings: [String: Any] = ["HTTPEnable": 1, "HTTPProxy": "127.0.0.1", "HTTPPort": port,
                                   "HTTPSEnable": 1, "HTTPSProxy": "proxy.work.example", "HTTPSPort": 8080]
    let active = ConnectionGuard(proxyPorts: ConnectionGuard.localPorts(settings))
    let me = URL(fileURLWithPath: Bundle.main.executablePath!).resolvingSymlinksInPath()

    check(active.proxyPorts == [port], "sees a local proxy, ignores a proxy on another computer")
    check(active.dependsOn(app, files: { [app.url, me] }, isRunning: true), "refuses to remove the app that runs the proxy")
    check(!active.dependsOn(app, files: { [app.url] }, isRunning: true), "other apps can still be removed")
    check(!active.isBroken, "a working proxy counts as working")
    close(fd)
    check(active.isBroken, "notices when the proxy is gone (what cut the internet)")
    check(active.dependsOn(app, files: { [app.url, URL(fileURLWithPath: "/Library/LaunchDaemons/x.plist")] }, isRunning: false),
          "refuses when a system helper may be in charge")
    let calm = ConnectionGuard(proxyPorts: [])
    check(calm.dependsOn(vpn, files: { [] }, isRunning: true), "refuses while a VPN is open")
    check(!calm.dependsOn(vpn, files: { [] }, isRunning: false), "allows it once the VPN is quit")
    check(!calm.dependsOn(app, files: { [] }, isRunning: true), "ordinary apps are unaffected")
}

func list(_ path: String) {
    guard let app = InstalledApp(url: URL(fileURLWithPath: path)) else { print("Not an app: \(path)"); exit(1) }
    print(app.url.path)
    Uninstaller().leftovers(of: app).forEach { print($0.path) }
}

@MainActor func live() async {
    let home = fm.homeDirectoryForCurrentUser
    let id = "io.github.poof.dummy\(Int.random(in: 1000...9999))"
    let name = "Poof Dummy \(id.suffix(4))"
    let app = makeApp(home.appendingPathComponent("Applications"), name, id)
    // Containers are left out: macOS would not let this clean up after itself.
    // Two leftovers share a file name on purpose: the Trash has to rename one of them.
    let files = ["Caches/\(id)/x", "HTTPStorages/\(id)/x", "Preferences/\(id).plist", "Application Support/\(name)/x"]
        .map { home.appendingPathComponent("Library/\($0)") }
    files.forEach { write($0, Data($0.path.utf8)) }
    defer {
        try? fm.removeItem(at: app)
        for file in files {
            try? fm.removeItem(at: file.lastPathComponent == "x" ? file.deletingLastPathComponent() : file)
        }
    }
    print("Uninstalls and restores a dummy app")
    do {
        let result = try await Uninstaller().uninstall(InstalledApp(url: app)!)
        check(!Files.exists(app), "app is gone")
        files.forEach { check(!Files.exists($0), "gone: \($0.path)") }
        check(result.moved.count == files.count + 1 && result.left.isEmpty, "every item is accounted for")
        let missing = try Trash.restore(result.moved)
        check(missing.isEmpty && Files.exists(app), "undo brings the app back")
        files.forEach { check((try? String(contentsOf: $0, encoding: .utf8)) == $0.path, "same contents: \($0.path)") }
    } catch {
        check(false, "uninstall failed: \(error)")
    }
}

let arguments = CommandLine.arguments.dropFirst()
if arguments.first == "--list", let path = arguments.dropFirst().first {
    list(path)
} else if arguments.first == "--live" {
    await live()
} else {
    fakeHomeChecks()
    connectionChecks()
}
if failures > 0 { print("\(failures) failed"); exit(1) }
