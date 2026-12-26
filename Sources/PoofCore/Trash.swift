import Foundation

/// Moves things to the Trash and back. Nothing is ever deleted.
public enum Trash {
    public struct Moved: Sendable, Equatable {
        public let original: URL
        public let trashed: URL
    }

    public enum Failure: Error, Equatable {
        case notAllowed          // the user has not let Poof ask Finder for help
        case cancelled           // the user dismissed the password prompt
        case other(String)
    }

    /// Moves what this user may move. This needs no permission. Returns only what was moved.
    public static func move(_ urls: [URL]) -> [Moved] {
        urls.compactMap { url in
            var trashed: NSURL?
            guard (try? FileManager.default.trashItem(at: url, resultingItemURL: &trashed)) != nil,
                  let trashed else { return nil }
            return Moved(original: url, trashed: trashed as URL)
        }
    }

    /// For things installed for all users. Finder asks for the password; Poof never sees it.
    /// Everything goes in one request, so there is at most one password prompt.
    public static func moveWithFinder(_ urls: [URL]) throws -> [Moved] {
        guard !urls.isEmpty else { return [] }
        let output = try askFinder("""
        on run argv
          set theItems to {}
          repeat with p in argv
            set end of theItems to (POSIX file (contents of p)) as alias
          end repeat
          with timeout of 3600 seconds
            tell application "Finder" to set moved to (delete theItems)
          end timeout
          if class of moved is not list then set moved to {moved}
          set out to ""
          repeat with m in moved
            set out to out & POSIX path of ((contents of m) as alias) & (character id 1)
          end repeat
          return out
        end run
        """, urls.map(\.path))
        return zip(urls, output.components(separatedBy: "\u{1}")).compactMap { url, path in
            path.hasPrefix("/") ? Moved(original: url, trashed: URL(fileURLWithPath: path)) : nil
        }
    }

    /// Puts things back, never overwriting anything. Returns what could not be put back.
    public static func restore(_ items: [Moved]) throws -> [Moved] {
        var refused: [Moved] = []
        for item in items where !Files.exists(item.original) {
            do { try FileManager.default.moveItem(at: item.trashed, to: item.original) } catch { refused.append(item) }
        }
        // Whatever Finder had to move out, Finder has to move back.
        if !refused.isEmpty {
            _ = try askFinder("""
            on run argv
              with timeout of 3600 seconds
                tell application "Finder"
                  repeat with i from 1 to (count of argv) by 3
                    try
                      set theItem to (POSIX file (item i of argv)) as alias
                      set theFolder to (POSIX file (item (i + 1) of argv)) as alias
                      set restored to move theItem to theFolder
                      if name of restored is not (item (i + 2) of argv) then set name of restored to (item (i + 2) of argv)
                    on error message number code
                      if code is -1743 or code is -128 then error message number code
                    end try
                  end repeat
                end tell
              end timeout
            end run
            """, refused.flatMap {
                [$0.trashed.path, $0.original.deletingLastPathComponent().path, $0.original.lastPathComponent]
            })
        }
        return items.filter { !Files.exists($0.original) }
    }

    /// Paths are passed as arguments, never pasted into the script, so a file name cannot become a command.
    private static func askFinder(_ script: String, _ arguments: [String]) throws -> String {
        let result: Shell.Result
        do { result = try Shell.run("/usr/bin/osascript", ["-e", script] + arguments) } catch {
            throw Failure.other(error.localizedDescription)
        }
        guard result.status == 0 else {
            if result.errors.contains("-1743") { throw Failure.notAllowed }
            if result.errors.contains("-128") { throw Failure.cancelled }
            throw Failure.other(result.errors.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return result.output
    }
}

/// Runs one of macOS's own tools by its full path, without a shell.
enum Shell {
    struct Result { let status: Int32; let output: String; let errors: String }

    static func run(_ tool: String, _ arguments: [String]) throws -> Result {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        process.standardInput = FileHandle.nullDevice
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        try process.run()
        let output = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let errors = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return Result(status: process.terminationStatus, output: output, errors: errors)
    }
}
