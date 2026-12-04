import Foundation
import os

final class EventLog {
    struct Entry {
        let date: Date
        let message: String
    }

    private(set) var entries: [Entry] = []
    private let capacity = 50
    private let logger = Logger(subsystem: "in.vjex.seatlock", category: "events")
    private let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    func record(_ message: String) {
        entries.append(Entry(date: Date(), message: message))
        if entries.count > capacity {
            entries.removeFirst(entries.count - capacity)
        }
        logger.notice("\(message, privacy: .public)")
    }

    func formatted(_ entry: Entry) -> String {
        "\(formatter.string(from: entry.date))  \(entry.message)"
    }
}
