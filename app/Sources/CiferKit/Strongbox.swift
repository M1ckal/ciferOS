import CryptoKit
import Foundation
import LocalAuthentication

/// Secrets that only this Mac can open. The key is made inside the Secure Enclave and never leaves
/// it, so a copy of the file is worthless anywhere else. With `touch`, the Enclave also wants a
/// finger or the Mac's password every single time.
public enum Strongbox {
    public enum Failure: LocalizedError {
        case unavailable, cancelled, broken
        public var errorDescription: String? {
            switch self {
            case .unavailable: "This Mac has no Secure Enclave."
            case .cancelled: "Not unlocked."
            case .broken: "This key belongs to another Mac. Use your recovery words."
            }
        }
    }
    struct Box: Codable { let key: Data, sent: Data, sealed: Data }

    public static func close(_ secret: Data, touch: Bool) throws -> Data {
        guard SecureEnclave.isAvailable, let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            touch ? [.privateKeyUsage, .userPresence] : .privateKeyUsage, nil) else { throw Failure.unavailable }
        let key = try SecureEnclave.MLKEM768.PrivateKey(accessControl: access)
        let shared = try key.publicKey.encapsulate()
        let sealed = try ChaChaPoly.seal(secret, using: derive(shared.sharedSecret)).combined
        return try JSONEncoder().encode(Box(key: key.dataRepresentation, sent: shared.encapsulated, sealed: sealed))
    }

    public static func open(_ data: Data, reason: String) async throws -> Data {
        guard let box = try? JSONDecoder().decode(Box.self, from: data) else { throw Failure.broken }
        let context = LAContext()
        context.localizedReason = reason
        return try await Task.detached {
            do {
                let key = try SecureEnclave.MLKEM768.PrivateKey(dataRepresentation: box.key, authenticationContext: context)
                return try ChaChaPoly.open(.init(combined: box.sealed), using: derive(try key.decapsulate(box.sent)))
            } catch {
                let e = error as NSError
                throw e.domain == LAError.errorDomain || (e.userInfo[NSUnderlyingErrorKey] as? NSError)?.domain == LAError.errorDomain ? Failure.cancelled : Failure.broken
            }
        }.value
    }

    /// Whether this Mac's Enclave made the key in this box. When someone moves to a new Mac the file comes along and
    /// the key does not. Nobody is asked anything: a key that only lacks a finger is ours.
    public static func isOurs(_ data: Data) -> Bool {
        guard let box = try? JSONDecoder().decode(Box.self, from: data) else { return false }
        let quiet = LAContext()
        quiet.interactionNotAllowed = true
        do { _ = try SecureEnclave.MLKEM768.PrivateKey(dataRepresentation: box.key, authenticationContext: quiet).decapsulate(box.sent); return true } catch {
            return (error as NSError).domain == LAError.errorDomain
        }
    }

    private static func derive(_ s: SymmetricKey) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: s, salt: Data(), info: Data("ciferOS strongbox 1".utf8), outputByteCount: 32)
    }
}
