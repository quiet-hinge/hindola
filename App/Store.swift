import AppKit
import Combine
import CryptoKit
import HindolaCore
import HindolaEngine
import ServiceManagement

/// Settings, projects and licence, saved as JSON in Application Support.
/// Changes apply as they're made; there is no Save button.
final class Store: ObservableObject, EngineHost {
    static let shared = Store()

    @Published var settings: Preferences { didSet { save(settings, "settings.json") } }
    @Published var projects: [Project] { didSet { save(projects, "projects.json") } }
    @Published private(set) var license: License?

    private let folder: URL

    private init() {
        folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Hindola", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        settings = Self.load(Preferences.self, folder.appendingPathComponent("settings.json")) ?? Preferences()
        projects = Self.load([Project].self, folder.appendingPathComponent("projects.json")) ?? []
        if let key = UserDefaults.standard.string(forKey: "licenseKey") {
            license = Licensing.verify(key)
        }
    }

    // MARK: Session

    /// Where each window was before Hindola moved it: written while Hindola
    /// runs and removed after a clean quit, so after a crash the next launch
    /// can still put windows back.
    /// Signed with the local key: a record Hindola didn't write is ignored.
    func saveOriginals(_ frames: [OriginalFrame]) {
        guard let data = LocalKey.seal(frames) else { return }
        write(data, "originals.json")
    }
    func loadOriginals() -> [OriginalFrame] { Self.loadOriginals(at: folder.appendingPathComponent("originals.json")) }

    static func loadOriginals(at url: URL = Store.originalsURL) -> [OriginalFrame] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        guard let frames = LocalKey.open(data) else {
            NSLog("Hindola: ignoring a crash record it didn't sign")
            return []
        }
        return frames
    }

    /// Titles are kept as fingerprints in Hindola's files.
    func titleKey(_ title: String) -> String { LocalKey.fingerprint(title) }
    func clearOriginals() { try? FileManager.default.removeItem(at: folder.appendingPathComponent("originals.json")) }

    func saveSession(_ session: Session) { save(session, "session.json") }

    // MARK: Engine host

    var overviewOpen: Bool { Panels.shared.overviewOpen }
    func toggleOverview() { Panels.shared.toggleOverview() }
    func toggleCheatSheet() { Panels.shared.toggleCheatSheet() }
    /// Set by the app delegate: refreshes the border and menu bar icon.
    var onEngineChange: (() -> Void)?
    func engineChanged() { onEngineChange?() }
    func log(_ message: String) { swipeLog.debug(message) }
    var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Where the crash record lives; the guard process checks it too.
    static var originalsURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Hindola/originals.json")
    }
    func loadSession() -> Session? { Self.load(Session.self, folder.appendingPathComponent("session.json")) }

    // MARK: Licence

    var trial: Trial {
        let defaults = UserDefaults.standard
        if let started = defaults.object(forKey: "trialStarted") as? Date { return Trial(started: started) }
        let now = Date()
        defaults.set(now, forKey: "trialStarted")
        return Trial(started: now)
    }

    /// Hindola 1.1.0+ is free with no trial or licence check.
    var mayRun: Bool { true }

    @discardableResult
    func activate(key: String) -> Bool {
        guard let verified = Licensing.verify(key) else { return false }
        UserDefaults.standard.set(key.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "licenseKey")
        license = verified
        Engine.shared.layoutAll(reveal: true)
        return true
    }

    func deactivate() {
        UserDefaults.standard.removeObject(forKey: "licenseKey")
        license = nil
    }

    /// A Settings option changed by shortcut: saved like a change made in
    /// Settings, then a brief note of what it is now.
    func change(_ setting: SettingAction, context: SettingContext) {
        var context = context
        if let id = context.bundleID {
            context.appName = NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.localizedName
        }
        if setting == .launchAtLogin {
            launchAtLogin.toggle()
            Hud.shared.show("Launch at login: \(launchAtLogin ? "on" : "off")")
            return
        }
        var next = settings
        let message = next.apply(setting, context: context)
        settings = next
        if setting == .windowPreviews, next.windowPreviews, !CGPreflightScreenCaptureAccess() { CGRequestScreenCaptureAccess() }
        if let message { Hud.shared.show(message) }
    }

    // MARK: Launch at login

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            objectWillChange.send()
            try? newValue ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
        }
    }

    // MARK: Files

    private func save<T: Encodable>(_ value: T, _ name: String) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(value) else { return }
        write(data, name)
    }

    /// Readable by the owner only.
    private func write(_ data: Data, _ name: String) {
        let url = folder.appendingPathComponent(name)
        do {
            // The folder may have been deleted while Hindola runs.
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            NSLog("Hindola: could not save \(name): \(error)")
        }
    }

    private static func load<T: Decodable>(_ type: T.Type, _ url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            NSLog("Hindola: ignoring unreadable \(url.lastPathComponent): \(error)")
            return nil
        }
    }
}

enum Licensing {
    /// Ed25519 public key for licence keys (base64 raw). Generate the pair
    /// with `scripts/license keygen`; the private half lives in 1Password.
    /// Empty means a development build: no trial limit.
    static let publicKeyBase64 = "KTkvm1XhvuYn2nQ2I8Y1PoDtOVfDVmgkQDl4rWHMxG0="

    static var publicKey: Curve25519.Signing.PublicKey? {
        guard let data = Data(base64Encoded: publicKeyBase64), !data.isEmpty else { return nil }
        return try? Curve25519.Signing.PublicKey(rawRepresentation: data)
    }

    static func verify(_ key: String) -> License? {
        guard let publicKey else { return nil }
        return LicenseCodec.verify(key, publicKey: publicKey)
    }

}
