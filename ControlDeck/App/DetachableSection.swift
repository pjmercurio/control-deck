import SwiftUI

/// Panel sections that can be moved out into their own menu bar item (right-click a section's
/// header → Move to Menu Bar), and back again from that item's window.
enum DetachableSection: String, CaseIterable, Identifiable {
    case battery, drumSet, piano, sports, quickRecord, temps

    var id: String { rawValue }

    var title: String {
        switch self {
        case .battery: return "Battery"
        case .drumSet: return "Drum Set"
        case .piano: return "Piano"
        case .sports: return "Sports"
        case .quickRecord: return "Quick Record"
        case .temps: return "Temps"
        }
    }

    /// UserDefaults key holding the detached sections, comma-separated.
    static let key = "detachedSections"

    static func contains(_ raw: String, _ section: DetachableSection) -> Bool {
        raw.split(separator: ",").contains(Substring(section.rawValue))
    }

    static func updated(_ raw: String, _ section: DetachableSection, detached: Bool) -> String {
        var ids = Set(raw.split(separator: ",").map(String.init))
        if detached { ids.insert(section.rawValue) } else { ids.remove(section.rawValue) }
        return allCases.map(\.rawValue).filter(ids.contains).joined(separator: ",")
    }

    var isDetached: Bool { Self.contains(UserDefaults.standard.string(forKey: Self.key) ?? "", self) }

    func setDetached(_ detached: Bool) {
        let raw = UserDefaults.standard.string(forKey: Self.key) ?? ""
        UserDefaults.standard.set(Self.updated(raw, self, detached: detached), forKey: Self.key)
        // Opening the panel again would show the section's old place for a moment; close it now.
        for window in NSApp.windows where window.isVisible && PanelCoordinator.isMenuBarPanel(window) {
            window.close()
        }
    }
}

/// Right-click a section header in the panel to move that section into the menu bar.
struct DetachMenu: ViewModifier {
    let section: DetachableSection

    func body(content: Content) -> some View {
        // The whole header row takes the right-click, not just its title and buttons.
        content.contentShape(Rectangle()).contextMenu {
            Button("Move to Menu Bar") { section.setDetached(true) }
        }
    }
}

extension View {
    func detachable(_ section: DetachableSection) -> some View { modifier(DetachMenu(section: section)) }
}
