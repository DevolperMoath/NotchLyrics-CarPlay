import ActivityKit
import Foundation

@MainActor
final class LiveActivityController {
    private var activity: Activity<LyricsAttributes>?
    private var lastState: LyricsAttributes.ContentState?
    private var lastSent = Date.distantPast

    var isActive: Bool {
        guard let activity else { return false }
        return activity.activityState == .active || activity.activityState == .stale
    }

    func clearPreviousSessions() async {
        for previous in Activity<LyricsAttributes>.activities {
            await previous.end(nil, dismissalPolicy: .immediate)
        }
        activity = nil
        lastState = nil
    }

    func start(_ state: LyricsAttributes.ContentState) async throws {
        guard Bundle.main.object(forInfoDictionaryKey: "NSSupportsLiveActivities") as? Bool == true else {
            throw ServiceError.unavailable("Installed app is missing NSSupportsLiveActivities. Reinstall the IPA with its widget extension retained.")
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            throw ServiceError.unavailable("Live Activities are disabled. Enable them in iPhone Settings.")
        }
        await stop()
        try Task.checkCancellation()
        let bounded = state.bounded()
        activity = try Activity.request(
            attributes: LyricsAttributes(sessionID: UUID().uuidString),
            content: ActivityContent(state: bounded, staleDate: .now.addingTimeInterval(15)),
            pushType: nil
        )
        lastState = bounded
        lastSent = .now
    }

    func publish(_ state: LyricsAttributes.ContentState, force: Bool = false) async {
        guard let activity, isActive else { return }
        let bounded = state.bounded()
        let age = Date().timeIntervalSince(lastSent)
        guard force || bounded != lastState || age >= 10 else { return }
        lastState = bounded
        lastSent = .now
        // ActivityKit can throttle rendering; avoid sending playback ticks to the extension.
        await activity.update(ActivityContent(state: bounded, staleDate: .now.addingTimeInterval(15)))
    }

    func stop() async {
        let previous = activity
        activity = nil
        lastState = nil
        if let previous { await previous.end(nil, dismissalPolicy: .immediate) }
    }
}
