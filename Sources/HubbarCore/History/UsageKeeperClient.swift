import Foundation

/// Keeps the history store up to date with Usage Keeper.
public actor UsageKeeperClient {
    public typealias Transport = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    public let api: UsageKeeperAPI
    let password: String
    let transport: Transport
    private var session: String?

    /// Usage Keeper may record a request a little after a newer one, so each sync reaches this far
    /// back past the newest stored event. Events seen twice are ignored by the store.
    public static let overlap: TimeInterval = 15 * 60

    public init(api: UsageKeeperAPI, password: String, transport: @escaping Transport = UsageKeeperClient.urlSession) {
        self.api = api
        self.password = password
        self.transport = transport
    }

    public static let urlSession: Transport = { request in
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw HubError.malformed("Not an HTTP response") }
        return (data, http)
    }

    /// Fetches the events newer than the store has (the last 90 days on the first run) and adds
    /// them in one write, so a sync that fails halfway leaves no gap. Returns how many were new.
    @discardableResult
    public func sync(into store: HistoryStore, now: Date) async throws -> Int {
        let stopBefore = try store.span(of: Self.source)?.upperBound.addingTimeInterval(-Self.overlap)
        let days = Self.dayRange(endingAt: now, in: .current)
        var events: [UsageEvent] = []
        var cursor: String?
        repeat {
            let page = try await withSession { session in
                let (data, response) = try await transport(api.eventsRequest(session: session, start: days.start, end: days.end, cursor: cursor))
                return try api.decodeEvents(data, response: response)
            }
            events += page.events
            cursor = page.nextCursor
            if let stopBefore, let oldest = page.events.last?.timestamp, oldest < stopBefore { break }
        } while cursor != nil
        return try store.insert(events)
    }

    static let source = "keeper:"

    /// The widest day range Usage Keeper accepts, ending today. Usage Keeper refuses a range that
    /// ends in the future by its own clock, so days are counted in the Mac's time zone, which is the
    /// homelab's too.
    static func dayRange(endingAt now: Date, in timeZone: TimeZone) -> (start: String, end: String) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let start = calendar.date(byAdding: .day, value: -(UsageKeeperAPI.maxDays - 1), to: now)!
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return (formatter.string(from: start), formatter.string(from: now))
    }

    /// Runs `body` with a session, logging in first if needed and once more if the session expired.
    private func withSession<T>(_ body: (String) async throws -> T) async throws -> T {
        if let session {
            do { return try await body(session) } catch HubError.unauthorized { self.session = nil }
        }
        let (_, response) = try await transport(api.loginRequest(password: password))
        let fresh = try api.decodeLogin(response: response)
        session = fresh
        return try await body(fresh)
    }
}
