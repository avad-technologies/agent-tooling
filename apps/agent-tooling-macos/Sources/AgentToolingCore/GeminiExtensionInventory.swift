import Foundation

/// Gemini has separate switches for an extension and the servers it supplies.
/// Only read installed manifests. Install metadata and substitution variables
/// can point outside the extension directory, so neither is needed here.
struct GeminiExtensionInventory {
    struct Package {
        let directory: URL
        let name: String
        let revision: String?
        let enabled: Bool
        let configuration: LocalToolConfiguration
        var id: String { directory.lastPathComponent }
    }

    private(set) var packages: [Package] = []
    private(set) var filesRead = 0
    private(set) var incomplete = false

    init(root: URL, home: URL, project: URL? = nil, policies: [LocalToolConfiguration]) {
        let manager = FileManager.default
        guard manager.fileExists(atPath: root.path) else { return }
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
        guard PathContainment.containsResolved(root, in: home),
            (try? root.resourceValues(forKeys: keys))?.isSymbolicLink == false,
            let entries = try? manager.contentsOfDirectory(
                at: root, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
        else {
            incomplete = true
            return
        }
        var remaining = 8 * BoundedFileAccess.maximumTextBytes
        let rulesURL = root.appending(path: "extension-enablement.json")
        var rules: [String: Switches] = [:]
        if manager.fileExists(atPath: rulesURL.path) {
            guard let data = try? BoundedFileAccess.readData(at: rulesURL, allowSymbolicLink: false),
                let settings = try? JSONDecoder().decode([String: Switches].self, from: data)
            else {
                incomplete = true
                return
            }
            filesRead += 1
            rules = settings
        }
        var names = Set<String>()
        if entries.count > 512 { incomplete = true }
        for directory in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }).prefix(512) {
            guard let values = try? directory.resourceValues(forKeys: keys), values.isSymbolicLink == false else {
                incomplete = true
                continue
            }
            guard values.isDirectory == true else { continue }
            let manifest = directory.appending(path: "gemini-extension.json")
            guard manager.fileExists(atPath: manifest.path) else { continue }
            guard let id = LocalToolConfiguration.identifier(directory.lastPathComponent),
                PathContainment.containsResolved(manifest, in: root),
                let data = try? BoundedFileAccess.readData(
                    at: manifest, maximumBytes: min(remaining, BoundedFileAccess.maximumTextBytes), allowSymbolicLink: false)
            else {
                incomplete = true
                continue
            }
            remaining -= data.count
            filesRead += 1
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                let rawName = json["name"] as? String, let name = LocalToolConfiguration.identifier(rawName),
                names.insert(name.lowercased()).inserted,
                let enabled = (rules[name] ?? Switches(overrides: [])).enabled(in: project)
            else {
                incomplete = true
                continue
            }
            var config = LocalToolConfiguration.readJSON(json, source: "\(id)@extension", client: .gemini)
            if config.incomplete { incomplete = true }
            for key in config.servers.keys where !enabled || policies.contains(where: { !$0.permits(key, extensionID: name) }) {
                config.servers[key]?.enabled = false
            }
            packages.append(
                Package(
                    directory: directory, name: name, revision: ClientVersionText.number(in: json["version"] as? String),
                    enabled: enabled, configuration: config))
        }
    }

    private struct Switches: Decodable {
        let overrides: [String]

        /// Last match wins. Without a selected project, only global switches
        /// apply. Match literal paths and directory suffix globs as strings,
        /// never as file locations or regular expressions from the manifest.
        func enabled(in project: URL?) -> Bool? {
            let folder = project.map { $0.standardizedFileURL.path + "/" }
            var enabled = true
            for rule in overrides {
                let disabled = rule.hasPrefix("!")
                let path = disabled ? rule.dropFirst() : rule[...]
                let recursive = path.hasSuffix("/*")
                let base = recursive ? path.dropLast() : path
                guard base.hasPrefix("/"), base.hasSuffix("/"), !base.contains("*") else { return nil }
                if path == "/*" || folder.map({ recursive ? $0.hasPrefix(base) : $0 == base }) == true {
                    enabled = !disabled
                }
            }
            return enabled
        }
    }
}
