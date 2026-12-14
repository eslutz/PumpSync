import Foundation

/// Used only for the response to the regional token exchange over authenticated
/// HTTPS. The access token authorizes the reports. The ID payload supplies the
/// report identifier and is never accepted from a caller or persisted.
struct TandemReportAuthorization: Sendable, RedactedValue {
    let token: String
    let pumperId: String

    private struct Tokens: Decodable, RedactedValue {
        let accessToken: String
        let idToken: String
        let tokenType: String?

        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token"
            case idToken = "id_token"
            case tokenType = "token_type"
        }
    }

    init(response: Data, clientID: String, now: Date) throws {
        let tokens = try JSONDecoder().decode(Tokens.self, from: response)
        let parts = tokens.idToken.split(separator: ".", omittingEmptySubsequences: false)
        guard tokens.accessToken.wholeMatch(of: /[A-Za-z0-9._~+\/-]+=*/) != nil,
              tokens.tokenType.map({ $0.lowercased() == "bearer" }) ?? true,
              parts.count == 3, parts.allSatisfy({ !$0.isEmpty }) else { throw DirectTandemError.invalidResponse }
        var encoded = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        encoded += String(repeating: "=", count: (4 - encoded.count % 4) % 4)
        guard let claimsData = Data(base64Encoded: encoded),
              let claims = try JSONSerialization.jsonObject(with: claimsData) as? [String: Any] else {
            throw DirectTandemError.invalidResponse
        }
        try Self.checkContext(claims, clientID: clientID, now: now)
        pumperId = try Self.reportIdentity(from: claims)
        token = tokens.accessToken
    }

    /// Keep supporting minimal report payloads. When the service
    /// supplies audience, authorized party or validity bounds, every value must
    /// agree with this exchange before constructing a report request.
    private static func checkContext(_ claims: [String: Any], clientID: String, now: Date) throws {
        if let audience = claims["aud"] {
            guard audience as? String == clientID || audience as? [String] == [clientID] else {
                throw DirectTandemError.invalidResponse
            }
        }
        if let party = claims["azp"], party as? String != clientID { throw DirectTandemError.invalidResponse }
        let seconds = now.timeIntervalSince1970
        if let expiry = claims["exp"], try numericValue(expiry).doubleValue <= seconds { throw DirectTandemError.invalidResponse }
        if let start = claims["nbf"], try numericValue(start).doubleValue > seconds { throw DirectTandemError.invalidResponse }
    }

    /// Never pick one report alias by dictionary iteration order.
    private static func reportIdentity(from claims: [String: Any]) throws -> String {
        let matches = claims.filter { ["pumperid", "pumper_id"].contains($0.key.lowercased()) }
        guard matches.count == 1, let claim = matches.first?.value else { throw DirectTandemError.invalidResponse }
        if let id = claim as? String { return id }
        guard let id = UInt64(try numericValue(claim).stringValue) else { throw DirectTandemError.invalidResponse }
        return String(id)
    }

    private static func numericValue(_ value: Any) throws -> NSNumber {
        // JSON booleans bridge to NSNumber as 0 and 1.
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue.isFinite else {
            throw DirectTandemError.invalidResponse
        }
        return number
    }
}
