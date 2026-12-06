import Foundation

enum SetupDirectories {
    static func downloads(home: URL, environment: [String: String]) -> URL {
        let fallback = home.appendingPathComponent("Downloads", isDirectory: true)
        let config = absoluteDirectory(environment["XDG_CONFIG_HOME"]) ?? home.appendingPathComponent(".config")
        guard let contents = try? String(contentsOf: config.appendingPathComponent("user-dirs.dirs"), encoding: .utf8)
        else { return fallback }
        for line in contents.split(whereSeparator: \.isNewline).reversed() {
            let assignment = line.trimmingCharacters(in: .whitespaces)
            guard assignment.hasPrefix("XDG_DOWNLOAD_DIR=") else { continue }
            let value = assignment.dropFirst("XDG_DOWNLOAD_DIR=".count).trimmingCharacters(in: .whitespaces)
            // XDG user directories are double-quoted absolute paths or paths relative to $HOME.
            guard value.first == "\"" else { continue }
            var path = ""
            var escaped = false
            let quoted = value.dropFirst()
            let homeRelative = quoted.hasPrefix("$HOME/") || quoted.hasPrefix("$HOME\"")
            let contents = homeRelative ? quoted.dropFirst("$HOME".count) : quoted
            for character in contents {
                if escaped {
                    if !["\\", "\"", "$", "`"].contains(character) { path.append("\\") }
                    path.append(character)
                    escaped = false
                } else if character == "\\" {
                    escaped = true
                } else if character == "\"" {
                    if homeRelative { return URL(fileURLWithPath: home.path + path, isDirectory: true) }
                    return absoluteDirectory(path) ?? fallback
                } else {
                    path.append(character)
                }
            }
        }
        return fallback
    }

    static func absoluteDirectory(_ value: String?) -> URL? {
        guard let value, value.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: value, isDirectory: true)
    }
}
