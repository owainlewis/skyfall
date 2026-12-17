import Foundation

/// The model supplies event fields, never a URL or an instruction to save.
struct CalendarDraft: Equatable {
    let title: String
    let start: Date
    let minutes: Int
    let browser: String?
    let zone: TimeZone

    private static func formatter(_ pattern: String, in zone: TimeZone) -> DateFormatter {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.calendar = Calendar(identifier: .gregorian)
        format.timeZone = zone
        format.dateFormat = pattern
        format.isLenient = false
        return format
    }

    static func localTime(_ date: Date, in zone: TimeZone = .current) -> String {
        formatter("EEEE yyyy-MM-dd HH:mm", in: zone).string(from: date) + " " + zone.identifier
    }

    init(title: String, start: String, minutes: String, browser: String, zone: TimeZone = .current) throws {
        let format = Self.formatter("yyyy-MM-dd'T'HH:mm", in: zone)
        guard Commands.safe(title, limit: 180),
            browser == "default" || Commands.validAppName(browser),
            let duration = Int(minutes), String(duration) == minutes, (1...1440).contains(duration),
            let date = format.date(from: start), format.string(from: date) == start
        else { throw Failure("Check the event title, local date, time and duration.") }

        // A wall time may refer to two instants when daylight saving ends.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let day = calendar.startOfDay(for: date).addingTimeInterval(-1)
        let clock = calendar.dateComponents([.hour, .minute, .second], from: date)
        guard
            calendar.nextDate(
                after: day, matching: clock, matchingPolicy: .strict, repeatedTimePolicy: .first) == date,
            calendar.nextDate(after: day, matching: clock, matchingPolicy: .strict, repeatedTimePolicy: .last)
                == date
        else { throw Failure("That time is ambiguous because the clocks change. Choose a different time.") }
        self.title = title
        self.start = date
        self.minutes = duration
        self.browser = browser == "default" ? nil : browser
        self.zone = zone
    }

    func validateTime(now: Date = Date(), currentZone: TimeZone = .current) throws {
        guard zone == currentZone, start > now else {
            throw Failure("Check the event date and local time. Please give a future time.")
        }
    }

    var description: String {
        "Google Calendar draft in \(browser ?? "the default browser") · “\(title)” · \(Self.localTime(start, in: zone)) · \(minutes) min"
    }

    var url: URL? {
        let utc = Self.formatter("yyyyMMdd'T'HHmmss'Z'", in: .gmt)
        let end = start.addingTimeInterval(Double(minutes * 60))
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = "calendar.google.com"
        parts.path = "/calendar/r/eventedit"
        parts.queryItems = [
            URLQueryItem(name: "action", value: "TEMPLATE"),
            URLQueryItem(name: "text", value: title),
            URLQueryItem(name: "dates", value: utc.string(from: start) + "/" + utc.string(from: end)),
            URLQueryItem(name: "stz", value: zone.identifier),
            URLQueryItem(name: "etz", value: zone.identifier),
        ]
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return parts.url
    }
}
