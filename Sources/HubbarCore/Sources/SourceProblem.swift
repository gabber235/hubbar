import Foundation

/// What went wrong with a source, in plain words: what happened, then what to do about it.
public enum SourceProblem {
    public static func describe(_ error: any Error, source: SourceConfig) -> String {
        let place = source.url?.host(percentEncoded: false) ?? source.displayName
        let server = serverWords(source.kind)
        switch error {
        case HubError.unauthorized:
            return "\(server.capitalizedFirst) refused the \(keyWords(source.kind)). Paste it again in the editor."
        case let HubError.provider(_, message):
            return message
        case let HubError.upstream(status):
            return "The hub reached the provider, which answered with error \(status). It often clears by itself."
        case let HubError.http(status):
            return httpWords(status, place: place, server: server)
        case HubError.malformed, is DecodingError:
            return "\(place) answered with something hubbar can't read. Check that the address points at \(server)."
        case let error as URLError:
            return urlWords(error, place: place, server: server)
        case let SourceError.cliNotFound(name):
            return "Can't find the \(name) command. Install it, or set its path in the editor."
        case let SourceError.cliFailed(code, stderr):
            let said = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return said.isEmpty ? "The command stopped with error \(code)." : "The command stopped with error \(code): \(said)"
        case SourceError.malformed:
            return "The command answered with something hubbar can't read. It may be a newer version than hubbar knows."
        case let SourceError.timeout(name):
            return "\(name) took too long to answer. hubbar tries again soon."
        default:
            return String(describing: error)
        }
    }

    /// Who answers for a source of `kind`, in words.
    static func serverWords(_ kind: SourceConfig.Kind) -> String {
        switch kind {
        case .cliProxy: "the hub"
        case .machine: "hubbar-node"
        case .cloudCredits: "the provider"
        case .antigravity: "the Antigravity CLI"
        default: "the source"
        }
    }

    private static func keyWords(_ kind: SourceConfig.Kind) -> String {
        switch kind {
        case .cliProxy: "management key"
        case .machine: "token"
        default: "API key"
        }
    }

    private static func httpWords(_ status: Int, place: String, server: String) -> String {
        switch status {
        case 401, 403:
            "\(place) refused the key. Paste it again in the editor."
        case 404:
            "\(place) answered, but not as \(server). Check the address and port."
        case 429:
            "\(place) asks hubbar to slow down. hubbar tries again soon."
        case 500 ... 599:
            "\(place) had a problem of its own (error \(status)). It often clears by itself."
        default:
            "\(place) answered with error \(status)."
        }
    }

    private static func urlWords(_ error: URLError, place: String, server: String) -> String {
        switch error.code {
        case .cannotFindHost, .dnsLookupFailed:
            "Can't find \(place). Check the address."
        case .cannotConnectToHost:
            "Nothing answers at \(place). Check that \(server) is running and the port is right."
        case .timedOut:
            "\(place) took too long to answer. hubbar tries again soon."
        case .notConnectedToInternet, .networkConnectionLost:
            "This Mac is offline. hubbar tries again once it is back."
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
             .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot, .clientCertificateRejected:
            "The secure connection to \(place) failed. Check whether the address starts with http or https."
        case .badURL, .unsupportedURL:
            "The address is not one hubbar can use. Check it in the editor."
        default:
            "Can't reach \(place): \(error.localizedDescription)"
        }
    }
}

extension String {
    /// The text with its first letter in capitals.
    var capitalizedFirst: String {
        prefix(1).uppercased() + dropFirst()
    }
}
