import CryptoKit
import Foundation

enum LockWire {
    static let serviceType = "_maclock._tcp"

    enum MessageType: String, Codable {
        case pair
        case pairResponse
        case unpair
        case unpairResponse
        case lock
        case lockResponse
        case trackpadStart
        case trackpadEvent
        case trackpadStop
        case trackpadResponse
        case error
    }

    enum TrackpadAction: String, Codable {
        case move
        case scroll
        case leftClick
        case rightClick
    }

    struct Message: Codable {
        var type: MessageType
        var deviceID: String?
        var deviceName: String?
        var code: String?
        var secret: String?
        var nonce: String?
        var signature: String?
        var ok: Bool?
        var text: String?
        var trackpadAction: TrackpadAction? = nil
        var deltaX: Int? = nil
        var deltaY: Int? = nil
        var authenticationRequired: Bool? = nil
    }

    struct PairedMac: Codable, Identifiable, Hashable {
        var id: String
        var serviceName: String
        var displayName: String
        var secret: String
        var pairedAt: Date
    }

    static func encodeLine(_ message: Message) throws -> Data {
        var data = try JSONEncoder().encode(message)
        data.append(0x0A)
        return data
    }

    static func decodeLine(_ data: Data) throws -> Message {
        var trimmed = data
        while trimmed.last == 0x0A || trimmed.last == 0x0D {
            trimmed.removeLast()
        }
        return try JSONDecoder().decode(Message.self, from: trimmed)
    }

    static func newSecret() -> String {
        let key = SymmetricKey(size: .bits256)
        return key.withUnsafeBytes { Data($0).base64EncodedString() }
    }

    static func signature(for payload: String, secret: String) -> String {
        let key = SymmetricKey(data: Data(secret.utf8))
        let code = HMAC<SHA256>.authenticationCode(for: Data(payload.utf8), using: key)
        return Data(code).base64EncodedString()
    }

    static func lockPayload(nonce: String) -> String {
        "lock:\(nonce)"
    }

    static func unpairPayload(nonce: String) -> String {
        "unpair:\(nonce)"
    }

    static func trackpadStartPayload(nonce: String) -> String {
        "trackpad-start:\(nonce)"
    }

    static func trackpadPayload(action: TrackpadAction, deltaX: Int, deltaY: Int, nonce: String) -> String {
        "trackpad:\(action.rawValue):\(deltaX):\(deltaY):\(nonce)"
    }

    static func trackpadStopPayload(nonce: String) -> String {
        "trackpad-stop:\(nonce)"
    }

    static func makePairingCode() -> String {
        String(format: "%06d", Int.random(in: 0...999_999))
    }
}
