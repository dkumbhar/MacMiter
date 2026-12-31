import CoreGraphics
import Foundation

package struct WorkspaceDisplaySlot: Codable, Equatable, Identifiable, Sendable {
    package let id: UUID
    package let label: String
    let identity: String?
}

package enum WorkspaceDisplayChoice: Hashable, Sendable {
    case automatic, skip, display(DisplayID)
}

package struct WorkspaceRestoreRow: Identifiable, Sendable {
    package let id: Int
    package let name: String
    package let candidates: [WindowDescriptor]
    package let selected: WindowID?
    package let status: String
    let move: PlannedWindowFrame?
}

package struct WorkspaceRestorePreview: Sendable {
    package let layout: WorkspaceLayout
    package let displays: [DisplayDescriptor]
    package let rows: [WorkspaceRestoreRow]
    package let displayChoices: [UUID: WorkspaceDisplayChoice]
    package let windowChoices: [Int: WindowID]
    package var moves: [PlannedWindowFrame] { rows.compactMap(\.move) }
}

package enum AdaptiveWorkspacePlan {
    package static func capture(name: String, windows: [WindowDescriptor], displays: [DisplayDescriptor],
                                identities: [DisplayID: String], includeTitles: Bool = false) -> WorkspaceLayout {
        let eligible = windows.filter(isEligible)
        let used = Set(eligible.compactMap(\.displayID))
        let screens = displays.filter { used.contains($0.id) && !$0.visibleFrame.isEmpty }
        let slots = screens.enumerated().map { offset, screen in
            WorkspaceDisplaySlot(id: UUID(), label: "Saved display \(offset + 1) · \(Int(screen.visibleFrame.width))×\(Int(screen.visibleFrame.height))",
                                 identity: identities[screen.id])
        }
        let byDisplay = Dictionary(zip(screens.map(\.id), slots), uniquingKeysWith: { first, _ in first })
        let frames: [SavedWindowFrame] = eligible.prefix(128).compactMap { window in
            guard let id = window.displayID, let screen = screens.first(where: { $0.id == id }),
                  let slot = byDisplay[id], !window.frame.isEmpty else { return nil }
            let area = screen.visibleFrame
            let frame = SnapGeometry.clamped(window.frame, to: area)
            var saved = SavedWindowFrame(bundleID: window.bundleID, title: includeTitles ? window.title : nil,
                                         frame: .zero, displayID: nil)
            saved.slotID = slot.id
            saved.normalizedFrame = CGRect(x: (frame.minX - area.minX) / area.width, y: (frame.minY - area.minY) / area.height,
                                           width: frame.width / area.width, height: frame.height / area.height)
            return saved
        }
        var layout = WorkspaceLayout(name: name, frames: frames)
        layout.displaySlots = slots
        return layout
    }

    package static func preview(_ layout: WorkspaceLayout, windows: [WindowDescriptor], displays: [DisplayDescriptor],
                                identities: [DisplayID: String], displayChoices: [UUID: WorkspaceDisplayChoice] = [:],
                                windowChoices: [Int: WindowID] = [:]) -> WorkspaceRestorePreview {
        let slots = layout.displaySlots ?? []
        let destinations = mapDisplays(slots, displays: displays, identities: identities, choices: displayChoices)
        let entries = Array(layout.frames.prefix(128))
        let supported = windows.filter(isEligible)
        let options = entries.map { entry in supported.filter { window in
            if let bundle = entry.bundleID { return window.bundleID == bundle }
            if let title = entry.title { return window.title == title && window.bundleID == nil }
            return false
        } }
        let assignments = match(entries: entries, options: options, explicit: windowChoices)
        let rows = entries.enumerated().map { index, frame -> WorkspaceRestoreRow in
            let destination: DisplayDescriptor?
            let target: CGRect?
            if layout.displaySlots != nil {
                destination = frame.slotID.flatMap { destinations[$0] }
                target = destination.flatMap { screen in frame.normalizedFrame.flatMap { denormalize($0, on: screen) } }
            } else {
                // Legacy records retain absolute geometry. Preview the bounded destination, never invent a normalized source.
                destination = !isUsable(frame.frame) ? nil : DisplayTopology.bestDisplay(for: frame.frame, in: displays)
                target = destination.map { SnapGeometry.clamped(frame.frame, to: $0.visibleFrame) }
            }
            let choice = assignments[index]
            let move: PlannedWindowFrame?
            let status: String
            if let choice, let target, let destination,
               DisplayTopology.bestDisplay(for: target, in: displays)?.id == destination.id {
                move = PlannedWindowFrame(id: choice.id, original: choice.frame, target: target, display: destination)
                status = "Ready · display \((displays.firstIndex(where: { $0.id == destination.id }) ?? 0) + 1)"
            } else {
                move = nil
                if destination == nil { status = "No destination display" }
                else if target == nil || (choice != nil && move == nil) { status = "Unsupported destination frame" }
                else if options[index].isEmpty { status = "No matching open window" }
                else { status = "Choose a unique window" }
            }
            return WorkspaceRestoreRow(id: index, name: frame.title ?? frame.bundleID ?? "Saved window",
                                       candidates: options[index], selected: choice?.id, status: status, move: move)
        }
        return WorkspaceRestorePreview(layout: layout, displays: displays, rows: rows,
                                       displayChoices: displayChoices, windowChoices: windowChoices)
    }

    private static func mapDisplays(_ slots: [WorkspaceDisplaySlot], displays: [DisplayDescriptor], identities: [DisplayID: String],
                                    choices: [UUID: WorkspaceDisplayChoice]) -> [UUID: DisplayDescriptor] {
        var mapped: [UUID: DisplayDescriptor] = [:]
        let requested: [DisplayID] = slots.compactMap { slot in
            if case .display(let id) = choices[slot.id] { return id }
            return nil
        }
        for slot in slots {
            switch choices[slot.id] ?? .automatic {
            case .display(let id):
                if requested.count(where: { $0 == id }) == 1 { mapped[slot.id] = displays.first { $0.id == id } }
            case .skip: break
            case .automatic:
                guard let identity = slot.identity, slots.count(where: { $0.identity == identity }) == 1 else { continue }
                let matches = displays.filter { identities[$0.id] == identity }
                if matches.count == 1, let match = matches.first, !requested.contains(match.id) { mapped[slot.id] = match }
            }
        }
        return mapped
    }

    private static func match(entries: [SavedWindowFrame], options: [[WindowDescriptor]],
                              explicit: [Int: WindowID]) -> [Int: WindowDescriptor] {
        var assignments: [Int: WindowDescriptor] = [:]
        let requested = explicit.filter { entries.indices.contains($0.key) }
        var used = Set(requested.values)
        for (index, requestedID) in requested where requested.values.count(where: { $0 == requestedID }) == 1 {
            assignments[index] = options[index].first { $0.id == requestedID }
        }
        for titlesOnly in [true, false] {
            var offers: [Int: WindowDescriptor] = [:]
            for index in entries.indices where assignments[index] == nil && requested[index] == nil {
                let matches = options[index].filter { candidate in
                    !used.contains(candidate.id) && (!titlesOnly || (entries[index].title != nil && candidate.title == entries[index].title))
                }
                if matches.count == 1 { offers[index] = matches.first }
            }
            for (index, candidate) in offers where offers.values.count(where: { $0.id == candidate.id }) == 1 {
                assignments[index] = candidate
                used.insert(candidate.id)
            }
        }
        return assignments
    }

    private static func denormalize(_ rect: CGRect, on display: DisplayDescriptor) -> CGRect? {
        guard isUsable(rect), rect.minX >= 0, rect.minY >= 0,
              rect.maxX <= 1.000_001, rect.maxY <= 1.000_001, isUsable(display.visibleFrame) else { return nil }
        let area = display.visibleFrame, scale = max(display.scale, 1)
        func pixel(_ value: CGFloat) -> CGFloat { (value * scale).rounded() / scale }
        return SnapGeometry.clamped(CGRect(x: pixel(area.minX + rect.minX * area.width), y: pixel(area.minY + rect.minY * area.height),
                                           width: pixel(rect.width * area.width), height: pixel(rect.height * area.height)), to: area)
    }

    private static func isUsable(_ frame: CGRect) -> Bool {
        frame.origin.x.isFinite && frame.origin.y.isFinite && frame.size.width.isFinite && frame.size.height.isFinite
            && frame.size.width > 0 && frame.size.height > 0
    }

    private static func isEligible(_ window: WindowDescriptor) -> Bool {
        !window.isMinimized && window.capabilities.isSuperset(of: [.move, .resize])
    }
}
