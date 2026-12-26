import Foundation
import NuzevaCore

/// Desk data in the groups the export and import sheets show. The raw value is stored nowhere but in reports.
public enum DeskGroup: String, Codable, Sendable, CaseIterable, Identifiable {
    case feeds, saved, filters, tasks, markets, ytt, chats, briefs, connections, automations, notices
    public var id: String { rawValue }
    public var kinds: [String] {
        switch self {
        case .feeds: return ["feed", "topic", "vote"]
        case .saved: return ["saved", "link", "idea", "pin"]
        case .filters: return ["prefs"]
        case .tasks: return ["task", "event"]
        case .markets: return ["watch", "holding", "alert"]
        case .ytt: return ["channel", "ytt-source", "ytt-settings", "ytt-search"]
        case .chats: return ["chat"]
        case .briefs: return ["brief", "history", "brief-feedback", "brief-guidance"]
        case .connections: return ["connection-rule", "brain-insight"]
        case .automations: return ["automation"]
        case .notices: return ["notice"]
        }
    }
    public var label: String {
        switch self {
        case .feeds: return "Feeds and topics"
        case .saved: return "Saved items"
        case .filters: return "Filters and preferences"
        case .tasks: return "Tasks and events"
        case .markets: return "Markets"
        case .ytt: return "YTT channels and searches"
        case .chats: return "Assistant chats"
        case .briefs: return "Briefs and feedback"
        case .connections: return "Connection rules and findings"
        case .automations: return "Automations"
        case .notices: return "Notices"
        }
    }
    static let byKind: [String: DeskGroup] = Dictionary(uniqueKeysWithValues: allCases.flatMap { g in g.kinds.map { ($0, g) } })
}

/// What goes into a bundle.
public struct ExportScope: Sendable, Equatable {
    public var settings = true, desk: Set<DeskGroup> = Set(DeskGroup.allCases).subtracting([.notices]), notes = true
    public var attachments = false, secretNotes = false, history = false, wikiArticles = false
    public init() {}
    public var isEmpty: Bool { !settings && desk.isEmpty && !notes && !attachments && !wikiArticles }
}

/// What is never written to a bundle, in the words the sheet and the manifest use. No option adds any of it.
public enum ExclusionPolicy {
    public static let excluded = ["machine paths", "volume identity", "Mac names", "node identity", "pairing", "fleet", "passcode", "Keychain service keys", "YouTube cookies file", "transcript queue", "caches", "logs", "snapshots", "trash"]
    public static let sentence = "Never included: machine paths, Mac names, link identity, pairing, passcodes, Keychain keys, cookies files, caches, logs, snapshots and trash."
}
