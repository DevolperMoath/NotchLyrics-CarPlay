import ActivityKit
import SwiftUI
import WidgetKit

@main
struct NotchLyricsWidgetBundle: WidgetBundle {
    var body: some Widget {
        NotchLyricsLiveActivity()
    }
}

struct NotchLyricsLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: LyricsAttributes.self) { context in
            FamilyActivityView(context: context)
        } dynamicIsland: { context in
            let display = DisplayContent(context: context)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: display.status.symbol)
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.cyan)
                        .accessibilityLabel(display.status.title)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(display.status.title)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(display.title)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        LyricText(text: display.current, font: .system(size: 20, weight: .semibold), lines: 2)
                        if !display.next.isEmpty {
                            LyricText(text: display.next, font: .caption, lines: 1)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.top, 3)
                }
            } compactLeading: {
                Image(systemName: display.status.symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.cyan)
                    .accessibilityLabel(display.status.title)
            } compactTrailing: {
                Text(display.current)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: 105)
                    .environment(\.layoutDirection, LyricDirection.isRTL(display.current) ? .rightToLeft : .leftToRight)
            } minimal: {
                Image(systemName: display.status.symbol)
                    .foregroundStyle(.cyan)
                    .accessibilityLabel(display.status.title)
            }
        }
        .supplementalActivityFamilies([.small, .medium])
    }
}

private struct DisplayContent {
    let title: String
    let current: String
    let next: String
    let status: SyncStatus
    let source: String

    init(context: ActivityViewContext<LyricsAttributes>) {
        title = context.state.source.hasPrefix("Spotify") ? "Spotify · " + context.state.title : context.state.title
        source = context.state.source
        if context.isStale {
            current = "Sync paused"
            next = "Open NotchLyrics"
            status = .background
        } else {
            current = context.state.currentLine
            next = context.state.nextLine
            status = context.state.status
        }
    }
}

private struct FamilyActivityView: View {
    @Environment(\.activityFamily) private var activityFamily
    let context: ActivityViewContext<LyricsAttributes>

    var body: some View {
        let display = DisplayContent(context: context)
        Group {
            switch activityFamily {
            case .small:
                SmallLyricView(display: display)
            default:
                LockScreenLyricView(display: display)
            }
        }
        .activityBackgroundTint(activityFamily == .small ? nil : Color.black.opacity(0.92))
        .activitySystemActionForegroundColor(activityFamily == .small ? nil : .white)
    }
}

private struct SmallLyricView: View {
    let display: DisplayContent

    var body: some View {
        // CarPlay and Apple Watch share ActivityFamily.small. No interactive controls.
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: display.status.symbol)
                    .foregroundStyle(.cyan)
                    .font(.system(size: 11, weight: .semibold))
                Text(display.status == .playing ? display.title : display.status.title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            LyricText(text: display.current, font: .system(size: 20, weight: .semibold), lines: 2)
            if !display.next.isEmpty {
                LyricText(text: display.next, font: .system(size: 12, weight: .medium), lines: 1)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(8)
        .accessibilityElement(children: .combine)
    }
}

private struct LockScreenLyricView: View {
    let display: DisplayContent

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: display.status.symbol)
                    .foregroundStyle(.cyan)
                Text(display.title).lineLimit(1)
                Spacer(minLength: 6)
                Text(display.status.title).lineLimit(1)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white.opacity(0.72))
            LyricText(text: display.current, font: .system(size: 24, weight: .semibold), lines: 2)
                .foregroundStyle(.white)
            if !display.next.isEmpty {
                LyricText(text: display.next, font: .system(size: 15, weight: .medium), lines: 1)
                    .foregroundStyle(.white.opacity(0.7))
            }
            if !display.source.isEmpty {
                Text(display.source)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct LyricText: View {
    let text: String
    let font: Font
    let lines: Int

    var body: some View {
        Text(text)
            .font(font)
            .multilineTextAlignment(.leading)
            .lineLimit(lines)
            .minimumScaleFactor(0.8)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.layoutDirection, LyricDirection.isRTL(text) ? .rightToLeft : .leftToRight)
    }
}
