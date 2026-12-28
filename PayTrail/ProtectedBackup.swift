import Foundation
import CryptoKit
import CommonCrypto

struct ProtectedBackup: Codable {
  let format: String
  let salt: Data
  let payload: Data
  private static let version = "PayTrail-encrypted-v1"
  private static let businessVersion = "PayTrail-business-encrypted-v1"
  var isBusiness: Bool { format == Self.businessVersion }

  private static func key(_ password: String, salt: Data) throws -> SymmetricKey {
    guard salt.count == 16, !password.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
    var bytes = [UInt8](repeating: 0, count: 32)
    defer { for i in bytes.indices { bytes[i] = 0 } }
    let status = password.withCString { string in
      salt.withUnsafeBytes { raw in
        CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), string, password.utf8.count,
          raw.bindMemory(to: UInt8.self).baseAddress!, salt.count,
          CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 600_000, &bytes, 32)
      }
    }
    guard status == kCCSuccess else { throw CocoaError(.fileWriteUnknown) }
    return SymmetricKey(data: bytes)
  }

  static func seal(_ data: Data, password: String) throws -> Data {
    try seal(data, password: password, format: version)
  }

  static func sealBusiness(_ data: Data, password: String) throws -> Data {
    try seal(data, password: password, format: businessVersion)
  }

  private static func seal(_ data: Data, password: String, format: String) throws -> Data {
    let salt = Data((0..<16).map { _ in UInt8.random(in: 0...255) })
    let box = try AES.GCM.seal(data, using: key(password, salt: salt), authenticating: Data(format.utf8))
    guard let payload = box.combined else { throw CocoaError(.fileWriteUnknown) }
    return try JSONEncoder().encode(Self(format: format, salt: salt, payload: payload))
  }

  func open(_ password: String) throws -> Data {
    try open(password, expectedFormat: Self.version)
  }

  func openBusiness(_ password: String) throws -> Data {
    try open(password, expectedFormat: Self.businessVersion)
  }

  private func open(_ password: String, expectedFormat: String) throws -> Data {
    guard format == expectedFormat else { throw CocoaError(.fileReadCorruptFile) }
    return try AES.GCM.open(AES.GCM.SealedBox(combined: payload),
      using: Self.key(password, salt: salt), authenticating: Data(format.utf8))
  }
}
