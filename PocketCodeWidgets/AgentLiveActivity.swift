import ActivityKit
import SwiftUI
import WidgetKit

@main
struct PocketCodeWidgets: WidgetBundle {
    var body: some Widget {
        AgentLiveActivity()
    }
}

struct AgentLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AgentActivityAttributes.self) { context in
            LockScreenActivityView(attributes: context.attributes, state: context.state)
                .activityBackgroundTint(Color(red: 11/255, green: 11/255, blue: 36/255))
                .activitySystemActionForegroundColor(Color.white)
        } dynamicIsland: { context in
            let state = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    PhaseIcon(state: state, size: 34)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    ElapsedText(state: state)
                        .font(.system(size: 15, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Color(red: 133/255, green: 133/255, blue: 1))
                        .frame(maxWidth: 70, alignment: .trailing)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.attributes.title)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(context.attributes.context)
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.55))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(state.action)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        StatsRow(state: state)
                    }
                    .padding(.horizontal, 4)
                    .padding(.top, 2)
                }
            } compactLeading: {
                PhaseIcon(state: state, size: 22)
            } compactTrailing: {
                CompactTrailing(state: state)
            } minimal: {
                PhaseIcon(state: state, size: 22)
            }
            .keylineTint(Color(red: 133/255, green: 133/255, blue: 1))
        }
    }
}

// MARK: - Pieces

private struct PhaseIcon: View {
    let state: AgentActivityAttributes.ContentState
    let size: CGFloat

    private var symbol: String {
        switch state.phase {
        case .done: return "checkmark"
        case .failed: return "exclamationmark"
        case .stopped: return "stop.fill"
        case .waiting: return "hand.raised.fill"
        case .retrying: return "arrow.clockwise"
        case .compacting: return "arrow.down.right.and.arrow.up.left"
        case .thinking: return "brain"
        case .writing: return "text.bubble"
        case .working: return state.icon
        }
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.18)
                .fill(state.phase.isFinal ? Color.white : Color(red: 0, green: 0, blue: 242/255))
            Image(systemName: symbol)
                .font(.system(size: size * 0.46, weight: .semibold))
                .foregroundStyle(state.phase.isFinal ? Color.black : Color.white)
        }
        .frame(width: size, height: size)
    }
}

private struct ElapsedText: View {
    let state: AgentActivityAttributes.ContentState

    var body: some View {
        if let end = state.endedAt {
            Text(Self.format(end.timeIntervalSince(state.startedAt)))
        } else {
            Text(timerInterval: state.startedAt...Date.distantFuture, countsDown: false)
                .multilineTextAlignment(.trailing)
        }
    }

    static func format(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded()))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}

private struct CompactTrailing: View {
    let state: AgentActivityAttributes.ContentState

    var body: some View {
        switch state.phase {
        case .done:
            Text("Готово").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
        case .failed:
            Text("Ошибка").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
        case .stopped:
            Text("Стоп").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
        case .waiting:
            Text("Ждёт").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
        default:
            ElapsedText(state: state)
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white)
                .frame(maxWidth: 46)
        }
    }
}

private struct StatsRow: View {
    let state: AgentActivityAttributes.ContentState

    var body: some View {
        HStack(spacing: 14) {
            Label("\(state.steps)", systemImage: "list.bullet")
            if state.files > 0 {
                Label("\(state.files)", systemImage: "doc")
            }
            Spacer(minLength: 0)
            Text(phaseTitle)
        }
        .font(.system(size: 12, weight: .medium).monospacedDigit())
        .foregroundStyle(.white.opacity(0.6))
    }

    private var phaseTitle: String {
        switch state.phase {
        case .thinking: return "думает"
        case .working: return "работает"
        case .writing: return "пишет ответ"
        case .waiting: return "нужно разрешение"
        case .retrying: return "переподключается"
        case .compacting: return "сжимает контекст"
        case .done: return "готово"
        case .failed: return "ошибка"
        case .stopped: return "остановлен"
        }
    }
}

private struct LockScreenActivityView: View {
    let attributes: AgentActivityAttributes
    let state: AgentActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                PhaseIcon(state: state, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(attributes.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(attributes.context)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                ElapsedText(state: state)
                    .font(.system(size: 15, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .frame(maxWidth: 80, alignment: .trailing)
            }
            Text(state.action)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(2)
            StatsRow(state: state)
        }
        .padding(16)
    }
}
