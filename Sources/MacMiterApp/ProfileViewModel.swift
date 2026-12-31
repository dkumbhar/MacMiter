import MacMiterCore
import Observation

/// Main-actor bridge for the shortcut profile picker and the shortcut list (including conflicts).
@MainActor
@Observable
final class ProfileViewModel {
    struct Row: Identifiable, Equatable {
        let id: BindingID
        let feature: FeatureID
        let group: String
        let label: String
        let chord: String
        let keyChord: KeyChord
        let defaultChord: KeyChord
        let defaultChordDisplay: String
        let isCustom: Bool
        let status: String
        /// True when the chord could not be installed, so the UI can mark it beyond color alone.
        let isProblem: Bool
        let errorMessage: String?
    }

    struct GroupedRows: Identifiable, Equatable {
        let group: String
        let rows: [Row]
        var id: String { group }
    }

    private(set) var active: ProfileID = .nativeMacPlus
    private(set) var rows: [Row] = []
    private(set) var errorMessage: String?
    private(set) var rowErrors: [BindingID: String] = [:]

    var hasCustomOverrides: Bool {
        rows.contains(where: \.isCustom)
    }

    var groupedRows: [GroupedRows] {
        var orderedGroups: [String] = []
        var dict: [String: [Row]] = [:]
        for row in rows {
            if dict[row.group] == nil {
                orderedGroups.append(row.group)
                dict[row.group] = []
            }
            dict[row.group]?.append(row)
        }
        return orderedGroups.compactMap { group in
            guard let rows = dict[group] else { return nil }
            return GroupedRows(group: group, rows: rows)
        }
    }

    private let service: ProfileService
    private var updatesTask: Task<Void, Never>?

    init(service: ProfileService) { self.service = service }

    func start() async {
        let updates = await service.updates()
        updatesTask = Task { [weak self] in
            for await _ in updates { await self?.refresh() }
        }
        await refresh()
    }

    func select(_ profile: ProfileID) async {
        rowErrors.removeAll()
        do {
            try await service.setProfile(profile)
            errorMessage = nil
        } catch {
            errorMessage = "Your change is active, but it could not be saved."
        }
        await refresh()
    }

    @discardableResult
    func setOverride(_ chord: KeyChord, for id: BindingID) async -> ShortcutRegistrationResult {
        do {
            let result = try await service.setOverride(chord, for: id)
            if result == .registered {
                errorMessage = nil
                rowErrors.removeValue(forKey: id)
            } else {
                rowErrors[id] = Self.errorMessage(for: result)
            }
            await refresh()
            return result
        } catch {
            errorMessage = "Your shortcut is active, but it could not be saved."
            await refresh()
            return .registered
        }
    }

    func clearOverride(for id: BindingID) async {
        rowErrors.removeValue(forKey: id)
        do {
            try await service.clearOverride(for: id)
            errorMessage = nil
        } catch {
            errorMessage = "Your change is active, but it could not be saved."
        }
        await refresh()
    }

    func resetOverrides() async {
        rowErrors.removeAll()
        do {
            try await service.resetOverrides()
            errorMessage = nil
        } catch {
            errorMessage = "Your change is active, but it could not be saved."
        }
        await refresh()
    }

    func shutdown() async {
        updatesTask?.cancel()
        await service.shutdown()
    }

    private func refresh() async {
        active = await service.activeProfile
        let statuses = await service.statuses()
        rows = statuses.map { status in
            let groupName = Self.groupName(for: status.binding.feature)
            let err = rowErrors[status.binding.id]
            return Row(
                id: status.binding.id,
                feature: status.binding.feature,
                group: groupName,
                label: status.binding.label,
                chord: status.binding.chord.displayString,
                keyChord: status.binding.chord,
                defaultChord: status.defaultChord,
                defaultChordDisplay: status.defaultChord.displayString,
                isCustom: status.isCustom,
                status: Self.text(for: status.state),
                isProblem: Self.isProblem(status.state) || err != nil,
                errorMessage: err
            )
        }
    }

    private static func groupName(for feature: FeatureID) -> String {
        switch feature {
        case .windowSwitcher: "Window Switcher"
        case .snapping: "Window Snapping"
        case .clipboardHistory: "Clipboard History"
        default: feature.title
        }
    }

    private static func isProblem(_ state: ProfileService.BindingState) -> Bool {
        if case .failed = state { true } else { false }
    }

    private static func text(for state: ProfileService.BindingState) -> String {
        switch state {
        case .registered: "Active"
        case .featureOff: "Module is off"
        case .failed(.conflict): "Not active: duplicate shortcut"
        case .failed(.reserved): "Not active: reserved by macOS"
        case .failed(.invalid): "Not active: needs a modifier key"
        case .failed(.systemRejected): "Not active: in use by macOS or another app"
        case .failed(.registered): "Active"
        }
    }

    private static func errorMessage(for result: ShortcutRegistrationResult) -> String {
        switch result {
        case .registered: ""
        case .conflict(let with): "Already used by \(with.rawValue)"
        case .reserved: "Reserved by macOS or standard app shortcuts"
        case .invalid: "Must include ⌃, ⌥ or ⌘. Shift alone is not allowed."
        case .systemRejected: "In use by macOS or another app"
        }
    }
}
