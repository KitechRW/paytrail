import Foundation

@main struct BackupCheck {
  static func main() throws {
    let password = "test backup • sample"
    let source = Data("sample receipt".utf8)
    let encoded = try ProtectedBackup.seal(source, password: password)
    let backup = try JSONDecoder().decode(ProtectedBackup.self, from: encoded)
    let restored = try backup.open(password)
    precondition(restored == source)
    precondition((try? backup.open("different")) == nil)
    var modified = backup.payload
    modified[0] ^= 1
    let altered = ProtectedBackup(format: backup.format, salt: backup.salt, payload: modified)
    precondition((try? altered.open(password)) == nil)
    print("Backup checks passed")
  }
}
