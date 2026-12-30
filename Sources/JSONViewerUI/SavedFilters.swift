import Foundation
import JSONViewerCore
import Observation

public struct SavedFilter: Codable, Hashable, Identifiable, Sendable {
    public let name: String
    public let keyword: String
    public let conditionText: String
    private let levelNames: [String]

    public var id: String {
        name
    }

    public var levels: Set<LogLevel> {
        Set(levelNames.compactMap(LogLevel.init(rawValue:)))
    }

    public init(name: String, levels: Set<LogLevel>, keyword: String, conditionText: String) {
        self.name = name
        self.keyword = keyword
        self.conditionText = conditionText
        levelNames = LogLevel.allCases.filter(levels.contains).map(\.rawValue)
    }

    static func suggestedName(levels: Set<LogLevel>, keyword: String, conditionText: String) -> String {
        let levelNames = LogLevel.allCases.filter(levels.contains).map(\.rawValue.capitalized)
        return [levelNames.joined(separator: ", "), keyword, conditionText]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }
}

@MainActor
@Observable
public final class SavedFilters {
    public static let shared = SavedFilters()
    private static let key = "savedFilters"

    public private(set) var filters: [SavedFilter]
    @ObservationIgnored private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let data = defaults.data(forKey: Self.key) ?? Data()
        filters = (try? JSONDecoder().decode([SavedFilter].self, from: data)) ?? []
    }

    public func save(_ filter: SavedFilter) {
        var filters = filters
        if let index = filters.firstIndex(where: { $0.name == filter.name }) {
            filters[index] = filter
        } else {
            filters.append(filter)
        }
        store(filters)
    }

    public func remove(_ filter: SavedFilter) {
        store(filters.filter { $0.name != filter.name })
    }

    private func store(_ newFilters: [SavedFilter]) {
        filters = newFilters
        defaults.set(try? JSONEncoder().encode(newFilters), forKey: Self.key)
    }
}

extension LogModel {
    public var canSaveFilter: Bool {
        conditionError == nil && !suggestedFilterName.isEmpty
    }

    public var suggestedFilterName: String {
        SavedFilter.suggestedName(levels: levels, keyword: keyword, conditionText: conditionText)
    }

    public func filterToSave(named name: String) -> SavedFilter {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return SavedFilter(
            name: name.isEmpty ? suggestedFilterName : name,
            levels: levels,
            keyword: keyword,
            conditionText: conditionText
        )
    }

    public func isApplying(_ filter: SavedFilter) -> Bool {
        levels == filter.levels && keyword == filter.keyword && conditionText == filter.conditionText
    }

    public func apply(_ filter: SavedFilter) {
        levels = filter.levels
        keyword = filter.keyword
        conditionText = filter.conditionText
    }

    public func clearFilter() {
        levels = []
        keyword = ""
        conditionText = ""
        pattern = nil
        hiddenPatterns = []
        hiddenSources = []
        baseline = nil
    }
}
