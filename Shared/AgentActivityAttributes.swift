import ActivityKit
import Foundation

/// Live Activity shown in the Dynamic Island and on the Lock Screen while the agent works.
/// Shared by the app (which starts and updates it) and the widget extension (which draws it).
struct AgentActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        enum Phase: String, Codable, Hashable {
            case thinking, working, writing, waiting, retrying, compacting, done, failed, stopped

            var isFinal: Bool { self == .done || self == .failed || self == .stopped }
        }

        var phase: Phase
        /// What the agent is doing right now: "Читает ChatView.swift".
        var action: String
        /// SF Symbol for the current action.
        var icon: String
        /// Tool calls made in this run.
        var steps: Int
        /// Files changed in this run.
        var files: Int
        var startedAt: Date
        var endedAt: Date?
    }

    /// Chat title.
    var title: String
    /// Project or computer name.
    var context: String
}
