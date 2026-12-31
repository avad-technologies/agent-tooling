import Foundation

extension ToolAccessReport {
    /// A purpose string describes a request a bundle can make. Only macOS
    /// and the running app know if the user has granted it.
    public struct PrivacyDeclaration: Encodable, Hashable, Sendable {
        public let component: String
        public let categories: [String]
    }
}

extension ToolAccessReview {
    func initialFinding(_ app: ToolAccessApp) -> Finding {
        if app == .agentTooling { return Finding(app: app, presence: .bundled) }
        if let client = app.client {
            let found = ClientExecutableLocator.locate(client, homeURL: home) != nil
            return Finding(app: app, presence: found ? .command : .missing)
        }
        for directory in applications {
            for name in app.applicationNames {
                let bundle = directory.appending(path: "\(name).app", directoryHint: .isDirectory)
                guard (try? bundle.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
                var finding = Finding(app: app, presence: app == .dot ? .host : .application)
                guard PathContainment.containsResolved(bundle, in: directory),
                    PathContainment.containsResolved(directory, in: home) || directory.path == "/Applications"
                else {
                    finding.incomplete = true
                    return finding
                }
                readDeclaration(name, in: bundle, into: &finding)
                if app == .dot {
                    let component = bundle.appending(path: "Contents/Resources/Spot.app", directoryHint: .isDirectory)
                    let executable = component.appending(path: "Contents/MacOS/ChatGPT Dot")
                    if PathContainment.containsResolved(component, in: bundle),
                        PathContainment.containsResolved(executable, in: component),
                        FileManager.default.isExecutableFile(atPath: executable.path)
                    {
                        finding.presence = .dotComponent
                        readDeclaration("Dot", in: component, into: &finding)
                    }
                }
                return finding
            }
        }
        return Finding(app: app, presence: .unconfirmed)
    }

    /// Whitelist the categories, never the vendor's text or other bundle
    /// metadata. Read the plist as data, without loading any bundle code.
    private func readDeclaration(_ name: String, in bundle: URL, into finding: inout Finding) {
        let file = bundle.appending(path: "Contents/Info.plist")
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        guard PathContainment.containsResolved(file, in: bundle),
            let data = try? BoundedFileAccess.readData(at: file, allowSymbolicLink: false),
            let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else {
            finding.incomplete = true
            return
        }
        var categories = Set<String>()
        for (key, label) in Self.requestCategories {
            if let text = info["NS\(key)UsageDescription"] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                categories.insert(label)
            }
        }
        if !categories.isEmpty {
            finding.privacyDeclarations.append(.init(component: name, categories: categories.sorted()))
        }
    }

    private static let requestCategories = [
        "AlarmKit": "Alarms", "FaceID": "Face ID", "FileProviderDomain": "File provider domains",
        "AppleEvents": "Automation", "AudioCapture": "System audio", "BluetoothAlways": "Bluetooth",
        "BluetoothPeripheral": "Bluetooth", "Calendars": "Calendars", "CalendarsFullAccess": "Calendars",
        "CalendarsWriteOnlyAccess": "Add calendar events", "Camera": "Camera", "Contacts": "Contacts",
        "DesktopFolder": "Desktop folder", "DocumentsFolder": "Documents folder", "DownloadsFolder": "Downloads folder",
        "LocalNetwork": "Local network", "Location": "Location", "LocationWhenInUse": "Location",
        "LocationAlwaysAndWhenInUse": "Location", "Microphone": "Microphone", "NetworkVolumes": "Network volumes",
        "PhotoLibrary": "Photos", "PhotoLibraryAdd": "Add photos", "Reminders": "Reminders",
        "RemindersFullAccess": "Reminders", "RemovableVolumes": "Removable volumes",
        "ScreenCapture": "Screen recording", "SpeechRecognition": "Speech recognition",
    ]
}
