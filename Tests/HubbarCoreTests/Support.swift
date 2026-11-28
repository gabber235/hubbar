import Foundation

/// Reads a fixture shipped with the test bundle.
func fixture(_ name: String, extension ext: String = "json") throws -> Data {
    guard let url = Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "Fixtures") else {
        throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: name])
    }
    return try Data(contentsOf: url)
}

/// A UTC timestamp like "2026-12-02T16:00:00.289412Z", exact to the microsecond
/// (ISO8601DateFormatter would round the fraction to milliseconds).
func date(_ iso: String) -> Date {
    let parts = iso.dropLast().split(separator: ".")
    let f = ISO8601DateFormatter()
    let whole = f.date(from: parts[0] + "Z")!
    let fraction = parts.count > 1 ? Double("0." + parts[1])! : 0
    return whole.addingTimeInterval(fraction)
}

func httpResponse(_ status: Int) -> HTTPURLResponse {
    HTTPURLResponse(url: URL(string: "https://hub.test")!, statusCode: status, httpVersion: nil, headerFields: nil)!
}
