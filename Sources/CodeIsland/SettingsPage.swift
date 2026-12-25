import SwiftUI

enum SettingsPage: String, Identifiable, Hashable, CaseIterable {
    case general
    case behavior
    case appearance
    case mascots
    case sound
    case shortcuts
    case remote
    case hooks
    case buddy
    case about

    var id: String { rawValue }

    /// L10n key for the in-notch tab label (same string as the sidebar row).
    var tabKey: String { rawValue }

    var icon: String {
        switch self {
        case .general: return "gearshape.fill"
        case .behavior: return "slider.horizontal.3"
        case .appearance: return "paintbrush.fill"
        case .mascots: return "person.2.fill"
        case .sound: return "speaker.wave.2.fill"
        case .shortcuts: return "command.circle.fill"
        case .remote: return "network"
        case .hooks: return "link.circle.fill"
        case .buddy: return "dot.radiowaves.left.and.right"
        case .about: return "info.circle.fill"
        }
    }

    var color: Color {
        switch self {
        case .general: return .gray
        case .behavior: return .orange
        case .appearance: return .blue
        case .mascots: return .pink
        case .sound: return .green
        case .shortcuts: return .indigo
        case .remote: return .mint
        case .hooks: return .purple
        case .buddy: return .red
        case .about: return .cyan
        }
    }
}
