import Foundation

struct ActiveSchedule: Equatable {
    var isAlwaysActive: Bool
    var startMinute: Int
    var endMinute: Int

    static let officeHours = ActiveSchedule(isAlwaysActive: false, startMinute: 10 * 60, endMinute: 19 * 60)

    private var hasTimeWindow: Bool {
        !isAlwaysActive && startMinute != endMinute
    }

    func isActive(at date: Date, calendar: Calendar = .current) -> Bool {
        guard hasTimeWindow else { return true }
        let components = calendar.dateComponents([.hour, .minute], from: date)
        let minuteOfDay = (components.hour ?? 0) * 60 + (components.minute ?? 0)
        if startMinute < endMinute {
            return minuteOfDay >= startMinute && minuteOfDay < endMinute
        }
        return minuteOfDay >= startMinute || minuteOfDay < endMinute
    }

    func nextTransition(after date: Date, calendar: Calendar = .current) -> Date? {
        guard hasTimeWindow else { return nil }
        return [startMinute, endMinute]
            .compactMap { minuteOfDay in
                calendar.nextDate(
                    after: date,
                    matching: DateComponents(hour: minuteOfDay / 60, minute: minuteOfDay % 60, second: 0),
                    matchingPolicy: .nextTime)
            }
            .min()
    }

    var startText: String { Self.timeText(forMinute: startMinute) }
    var endText: String { Self.timeText(forMinute: endMinute) }

    var summary: String {
        hasTimeWindow ? "\(startText) – \(endText)" : "Always"
    }

    static func timeText(forMinute minuteOfDay: Int, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        let date = calendar.date(bySettingHour: minuteOfDay / 60, minute: minuteOfDay % 60, second: 0, of: Date()) ?? Date()
        return formatter.string(from: date)
    }
}
