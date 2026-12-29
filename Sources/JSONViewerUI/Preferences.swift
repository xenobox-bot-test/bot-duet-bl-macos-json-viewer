import JSONViewerCore
import Observation
import SwiftUI

@MainActor
@Observable
public final class Preferences {
    public enum Indentation: String, CaseIterable, Sendable {
        case twoSpaces
        case fourSpaces
        case tabs

        var text: String {
            switch self {
            case .twoSpaces:
                return "  "
            case .fourSpaces:
                return "    "
            case .tabs:
                return "\t"
            }
        }
    }

    private enum Key: String {
        case indentation
        case sortsKeys
        case followsLogs
        case showsLocalTimes
        case reopensFiles
    }

    public static let shared = Preferences()

    public var indentation: Indentation {
        didSet { defaults.set(indentation.rawValue, forKey: Key.indentation.rawValue) }
    }
    public var sortsKeys: Bool {
        didSet { store(sortsKeys, for: .sortsKeys) }
    }
    public var followsLogs: Bool {
        didSet { store(followsLogs, for: .followsLogs) }
    }
    public var showsLocalTimes: Bool {
        didSet { store(showsLocalTimes, for: .showsLocalTimes) }
    }
    public var reopensFiles: Bool {
        didSet { store(reopensFiles, for: .reopensFiles) }
    }
    @ObservationIgnored private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        indentation = defaults.string(forKey: Key.indentation.rawValue).flatMap(Indentation.init) ?? .twoSpaces
        sortsKeys = defaults.bool(forKey: Key.sortsKeys.rawValue)
        followsLogs = defaults.bool(forKey: Key.followsLogs.rawValue)
        showsLocalTimes = defaults.bool(forKey: Key.showsLocalTimes.rawValue)
        reopensFiles = defaults.bool(forKey: Key.reopensFiles.rawValue)
    }

    var formatter: JSONFormatter {
        JSONFormatter(style: .pretty(indent: indentation.text), sortsKeys: sortsKeys)
    }

    func prepareOpened(_ model: DocumentModel) {
        guard let log = model.log else { return }
        if showsLocalTimes, log.hasTimeZones { log.showsLocalTimes = true }
        if followsLogs, model.canFollow { model.startFollowing() }
    }

    private func store(_ isOn: Bool, for key: Key) {
        defaults.set(isOn, forKey: key.rawValue)
    }
}

public struct PreferencesView: View {
    @Bindable private var preferences: Preferences
    private let textSize: TextSize
    @AppStorage("wrapsLines") private var wrapsLines = false

    public init(preferences: Preferences, textSize: TextSize) {
        self.preferences = preferences
        self.textSize = textSize
    }

    public var body: some View {
        Form {
            Section("New documents") {
                Picker("Layout", selection: $preferences.indentation) {
                    Text("2 Spaces").tag(Preferences.Indentation.twoSpaces)
                    Text("4 Spaces").tag(Preferences.Indentation.fourSpaces)
                    Text("Tabs").tag(Preferences.Indentation.tabs)
                }
                Toggle("Sort Keys", isOn: $preferences.sortsKeys)
            }
            Section("Text") {
                Stepper(
                    label: { Text("Text size \(Int(textSize.points))") },
                    onIncrement: textSize.canIncrease ? { textSize.increase() } : nil,
                    onDecrement: textSize.canDecrease ? { textSize.decrease() } : nil
                )
                Toggle("Wrap Lines", isOn: $wrapsLines)
            }
            Section("Logs") {
                Toggle("Follow logs as soon as they open", isOn: $preferences.followsLogs)
                Toggle("Times in This Mac’s Time Zone", isOn: $preferences.showsLocalTimes)
            }
            Section("When the app opens") {
                Toggle("Open the files of last time again", isOn: $preferences.reopensFiles)
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
    }
}
