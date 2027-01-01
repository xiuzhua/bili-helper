// 登录信息的加解密，对应安卓的 SecureStore.kt：AES-GCM，收发都用 base64，密文格式也一样（12 字节随机数 + 密文 + 校验）。
// 钥匙随机生成，放在系统钥匙串里，只认这台手机，不进 iCloud 也不进备份。
import CryptoKit
import Foundation
import Security

enum MiaoSecure {
  struct Bad: LocalizedError {
    let msg: String
    var errorDescription: String? { msg }
  }

  private static let lock = NSLock()

  private static func key() throws -> SymmetricKey {
    let who: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "com.xiuzhu.biliHelper",
      kSecAttrAccount as String: "bili_helper_login_v1",
    ]
    var find = who
    find[kSecReturnData as String] = true
    find[kSecMatchLimit as String] = kSecMatchLimitOne
    var got: CFTypeRef?
    let st = SecItemCopyMatching(find as CFDictionary, &got)
    if st == errSecSuccess {
      if let d = got as? Data, d.count == 32 { return SymmetricKey(data: d) }
      SecItemDelete(who as CFDictionary)
    } else if st != errSecItemNotFound {
      // 比如刚开机还没解过锁：这时候不能当成没有钥匙再造一把，不然旧的就解不开了
      throw Bad(msg: "钥匙串现在读不了（\(st)）")
    }
    let k = SymmetricKey(size: .bits256)
    var add = who
    add[kSecValueData as String] = k.withUnsafeBytes { Data($0) }
    add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    let a = SecItemAdd(add as CFDictionary, nil)
    if a != errSecSuccess { throw Bad(msg: "钥匙串存不进去（\(a)）") }
    return k
  }

  static func encrypt(_ b64: String) throws -> String {
    guard let d = Data(base64Encoded: b64) else { throw Bad(msg: "要加密的内容不对") }
    lock.lock()
    defer { lock.unlock() }
    guard let out = try AES.GCM.seal(d, using: key()).combined else { throw Bad(msg: "加密没成功") }
    return out.base64EncodedString()
  }

  /// 钥匙不对、文件被改过都会报错，Dart 那边当作「没有登录信息」
  static func decrypt(_ b64: String) throws -> String {
    guard let d = Data(base64Encoded: b64) else { throw Bad(msg: "要解密的内容不对") }
    lock.lock()
    defer { lock.unlock() }
    return try AES.GCM.open(AES.GCM.SealedBox(combined: d), using: key()).base64EncodedString()
  }

  /// 加密再解密一遍对得上才算能用
  static func selfTest() -> Bool {
    let p = Data("bili-helper".utf8).base64EncodedString()
    guard let c = try? encrypt(p), let q = try? decrypt(c) else { return false }
    return p == q
  }
}
