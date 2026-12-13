import Foundation
import CryptoKit

// Subsonic salted-token auth: token = md5(password + salt). md5 mandated by the spec (not crypto).
// Port of src/api/auth.ts. Password never stored — only the derived token + salt.

// nonisolated: pure functions — also lets the nonisolated-by-default test target call them.
nonisolated func md5hex(_ s: String) -> String {
    Insecure.MD5.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
}

nonisolated func randomSalt(_ len: Int = 16) -> String {
    let hex = Array("abcdef0123456789")
    return String((0..<len).map { _ in hex.randomElement()! })
}

nonisolated func makeToken(_ password: String) -> (salt: String, token: String) {
    let salt = randomSalt()
    return (salt, md5hex(password + salt))
}
