import CoreGraphics

enum IdleMonitor {
    private static let inputEventTypes: [CGEventType] = [
        .mouseMoved, .leftMouseDown, .rightMouseDown, .otherMouseDown,
        .leftMouseDragged, .rightMouseDragged, .scrollWheel, .keyDown, .flagsChanged,
    ]

    static func secondsSinceLastInput() -> Double {
        var shortest = Double.greatestFiniteMagnitude
        for eventType in inputEventTypes {
            let seconds = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: eventType)
            if seconds < shortest {
                shortest = seconds
            }
        }
        return shortest
    }
}
