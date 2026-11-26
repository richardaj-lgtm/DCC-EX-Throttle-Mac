// The throttle panels on screen and which one the keyboard shortcuts drive.

import Foundation
import DCCEXCore

struct ThrottleSlot: Identifiable, Codable, Equatable {
    var id = UUID()
    var cab: Int? = nil
}

@MainActor
final class ThrottleBoard: ObservableObject {
    @Published var slots: [ThrottleSlot] { didSet { save() } }
    @Published var activeID: UUID?
    @Published var recentCabs: [Int] { didSet { UserDefaults.standard.set(recentCabs, forKey: "recentCabs") } }

    static let maxSlots = 4

    init() {
        if let d = UserDefaults.standard.data(forKey: "throttleSlots"),
           let s = try? JSONDecoder().decode([ThrottleSlot].self, from: d), !s.isEmpty {
            slots = s
        } else {
            slots = [ThrottleSlot(), ThrottleSlot()]
        }
        recentCabs = UserDefaults.standard.array(forKey: "recentCabs") as? [Int] ?? []
        activeID = slots.first?.id
    }

    private func save() {
        if let d = try? JSONEncoder().encode(slots) { UserDefaults.standard.set(d, forKey: "throttleSlots") }
    }

    var activeCab: Int? { slots.first { $0.id == activeID }?.cab }

    func addSlot() {
        guard slots.count < Self.maxSlots else { return }
        let s = ThrottleSlot()
        slots.append(s)
        activeID = s.id
    }

    func removeSlot(_ id: UUID) {
        guard slots.count > 1 else { return }
        slots.removeAll { $0.id == id }
        if activeID == id { activeID = slots.first?.id }
    }

    func assign(_ cab: Int?, to id: UUID) {
        guard let i = slots.firstIndex(where: { $0.id == id }) else { return }
        slots[i].cab = cab
        activeID = id
        if let cab {
            recentCabs.removeAll { $0 == cab }
            recentCabs.insert(cab, at: 0)
            if recentCabs.count > 12 { recentCabs.removeLast(recentCabs.count - 12) }
        }
    }
}
