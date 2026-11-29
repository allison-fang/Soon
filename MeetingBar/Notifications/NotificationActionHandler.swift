//
//  NotificationActionHandler.swift
//  MeetingBar
//

import Foundation

/// Executes scheduled in-app notification actions through their owning routes.
@MainActor
final class NotificationActionHandler: NotificationActionSink {
    private let isScreenLocked: () -> Bool
    private let showFullscreen: (MBEvent, NotificationTrigger) -> Void
    private let runEventStartScript: (MBEvent) -> Void

    init(
        isScreenLocked: @escaping () -> Bool,
        showFullscreen: @escaping (MBEvent, NotificationTrigger) -> Void,
        runEventStartScript: @escaping (MBEvent) -> Void
    ) {
        self.isScreenLocked = isScreenLocked
        self.showFullscreen = showFullscreen
        self.runEventStartScript = runEventStartScript
    }

    func performNotificationAction(_ kind: NotificationKind, event: MBEvent) -> Bool {
        guard !isScreenLocked() else { return false }

        switch kind {
        case .fullscreenStart, .fullscreenEnd:
            showFullscreen(event, kind.trigger)
        case .scriptOnStart:
            runEventStartScript(event)
        case .eventStart, .eventEnd:
            return false
        }

        return true
    }
}
