import AppKit
import Combine
import HindolaCore
import HindolaEngine
import SwiftUI

/// Mac setup check: things that would make Hindola misbehave, found before
/// the user hits them.
enum SetupCheck {
    struct Problem: Identifiable {
        let id: String
        let text: String
    }

    private static let otherManagers: [String: String] = [
        "com.knollsoft.Rectangle": "Rectangle",
        "com.knollsoft.Hookshot": "Hookshot",
        "com.crowdcafe.windowmagnet": "Magnet",
        "bobko.aerospace": "AeroSpace",
        "com.amethyst.Amethyst": "Amethyst",
        "com.hegenberg.BetterSnapTool": "BetterSnapTool",
        "com.manytricks.Moom": "Moom",
        "com.mizage.Divvy": "Divvy",
        "com.MrKai77.Loop": "Loop",
        "co.highlyopinionated.swish": "Swish",
        "com.lightpillar.Spectacle": "Spectacle",
    ]

    /// Read fresh each time: another app's preferences are cached otherwise.
    static var stageManagerOn: Bool {
        let domain = "com.apple.WindowManager" as CFString
        CFPreferencesAppSynchronize(domain)
        return CFPreferencesCopyAppValue("GloballyEnabled" as CFString, domain) as? Bool ?? false
    }

    static func problems() -> [Problem] {
        var result: [Problem] = []
        for app in NSWorkspace.shared.runningApplications {
            if let id = app.bundleIdentifier, let name = otherManagers[id] {
                result.append(Problem(id: id, text: "\(name) is running. Two window managers will fight over the same windows: quit it or turn off its tiling."))
            }
        }
        if NSWorkspace.shared.runningApplications.contains(where: { $0.executableURL?.lastPathComponent == "yabai" }) {
            result.append(Problem(id: "yabai", text: "yabai is running. Stop it before using Hindola."))
        }
        if stageManagerOn {
            result.append(Problem(id: "stage", text: "Stage Manager is on, so Hindola is paused: it hides windows Hindola lays out. Turn it off in Control Centre and Hindola carries on."))
        }
        let key = Store.shared.settings.hindolaKey
        if NSWorkspace.shared.isVoiceOverEnabled, key.contains(.control), key.contains(.option) {
            result.append(Problem(id: "voiceover", text: "VoiceOver is on and uses Control-Option for its own commands, like Hindola's shortcuts (the Hindola key is \(key.words)). Pick another Hindola key in Settings > Shortcuts."))
        }
        if NSScreen.screens.count > 1, UserDefaults(suiteName: "com.apple.spaces")?.bool(forKey: "spans-displays") == true {
            result.append(Problem(id: "spaces", text: "\"Displays have separate Spaces\" is off. Turn it on in Desktop & Dock so each display keeps its own strip."))
        }
        return result
    }
}

struct WelcomeView: View {
    let done: () -> Void
    @State private var trusted = Permissions.accessibility
    @State private var problems = SetupCheck.problems()
    /// The focused column when the Try it step first showed; it ticks once this changes.
    @State private var startFocus: Int?
    @State private var focusMoved = false
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Hindola").font(.largeTitle.bold())
            Text("Your windows sit side by side on one strip that runs past the edges of the screen. Opening a window never shrinks the others; you scroll to it instead.")
                .fixedSize(horizontal: false, vertical: true)

            GroupBox {
                HStack(alignment: .top) {
                    Image(systemName: trusted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .foregroundStyle(trusted ? .green : .orange).font(.title2)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Accessibility access").font(.headline)
                        Text(trusted
                             ? "Granted. Hindola is arranging your windows."
                             : "Hindola moves windows through macOS Accessibility. It reads each window's position, size, app and title (titles help it put windows back after a restart, and stay on your Mac). It sends nothing anywhere, and it only looks at window contents if you turn on overview previews.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        if !trusted {
                            Button("Open Accessibility Settings") {
                                Permissions.requestAccessibility()
                                Permissions.openAccessibilitySettings()
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(4)
            }

            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Mac setup check").font(.headline)
                    if problems.isEmpty {
                        Label("Nothing in the way.", systemImage: "checkmark.circle").foregroundStyle(.green)
                    }
                    ForEach(problems) { p in
                        Label(p.text, systemImage: "exclamationmark.triangle").font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(4)
            }

            if trusted {
                tryIt
            } else {
                Text("Swipe sideways with two fingers on any title bar to slide the strip. \(KeyNames.shortcut(.cheatSheet, in: Store.shared.settings)) shows every shortcut, \(KeyNames.shortcut(.overview, in: Store.shared.settings)) the overview.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            HStack {
                Spacer()
                Button("Done", action: done).keyboardShortcut(.defaultAction).disabled(!trusted)
            }
        }
        .padding(24)
        .frame(width: 520, height: 520)
        .onReceive(timer) { _ in
            trusted = Permissions.accessibility
            problems = SetupCheck.problems()
            watchFocus()
        }
    }

    /// Three things to try, with the user's own shortcuts.
    private var tryIt: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                Text("Try it").font(.headline)
                HStack(spacing: 6) {
                    Text("1.  Move focus right: \(shortcut(.focusRight))")
                    Image(systemName: focusMoved ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(focusMoved ? .green : .secondary)
                        .accessibilityLabel(focusMoved ? "Done" : "Not done yet")
                }
                Text("2.  Swipe sideways with two fingers on a window's title bar")
                Text("3.  Open the overview: \(shortcut(.overview))")
            }
            .font(.callout)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)
        }
    }

    private func shortcut(_ action: Action) -> String {
        Store.shared.settings.combos(for: action).first.map(KeyNames.name) ?? "set one in Settings"
    }

    /// Ticks the check once the engine's focused column changes.
    private func watchFocus() {
        guard trusted, !focusMoved else { return }
        let focus = Engine.shared.overviewColumns().focus
        if let startFocus { focusMoved = focus != startFocus } else { startFocus = focus }
    }
}
