import CryptoKit
import Foundation

/// Offline licences: a signed payload checked with an embedded public key.
/// Nothing phones home, which matches the privacy promise. Seat counts are
/// on the honour system.
public struct License: Codable, Equatable, Sendable {
    public var email: String
    public var seats: Int
    public var issued: Date
    public var order: String

    public init(email: String, seats: Int, issued: Date, order: String) {
        self.email = email
        self.seats = seats
        self.issued = issued
        self.order = order
    }
}

public enum LicenseCodec {
    public static let prefix = "HNDL1-"

    private static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        e.outputFormatting = .sortedKeys
        return e
    }

    private static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return d
    }

    public static func sign(_ license: License, privateKey: Curve25519.Signing.PrivateKey) throws -> String {
        let payload = try encoder.encode(license)
        let signature = try privateKey.signature(for: payload)
        return prefix + base64url(payload) + "." + base64url(signature)
    }

    /// Returns the licence when the key is well formed and correctly signed.
    public static func verify(_ key: String, publicKey: Curve25519.Signing.PublicKey) -> License? {
        let trimmed = key.filter { !$0.isWhitespace }
        guard trimmed.hasPrefix(prefix) else { return nil }
        let parts = trimmed.dropFirst(prefix.count).split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2,
              let payload = unbase64url(String(parts[0])),
              let signature = unbase64url(String(parts[1])),
              publicKey.isValidSignature(signature, for: payload)
        else { return nil }
        return try? decoder.decode(License.self, from: payload)
    }

    static func base64url(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func unbase64url(_ s: String) -> Data? {
        var b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b += "=" }
        return Data(base64Encoded: b)
    }
}

/// Trial state, kept separate from storage so it can be tested.
public struct Trial: Equatable, Sendable {
    public static let days = 14
    public var started: Date

    public init(started: Date) { self.started = started }

    public func daysLeft(now: Date = Date()) -> Int {
        // A start date in the future (the clock was wrong) counts as today.
        let elapsed = max(0, now.timeIntervalSince(started) / 86_400)
        return max(0, Trial.days - Int(elapsed.rounded(.down)))
    }

    public func expired(now: Date = Date()) -> Bool { daysLeft(now: now) == 0 }
}
