import CryptoKit
import Foundation

func fail(_ code: Int32, _ why: String) -> Never {
  FileHandle.standardError.write((why + "\n").data(using: .utf8)!)
  exit(code)
}

struct Keys {
  var aes: SymmetricKey
  var mac: SymmetricKey
  var seed: Data
}

func loadKeys(_ path: String, make: Bool) -> Keys? {
  if let d = FileManager.default.contents(atPath: path) {
    guard d.count == 8 + 96, d.prefix(4) == Data("MARK".utf8), d[4] == 1 else { return nil }
    let b = d.subdata(in: 8..<104)
    return Keys(aes: SymmetricKey(data: b.subdata(in: 0..<32)), mac: SymmetricKey(data: b.subdata(in: 32..<64)),
                seed: b.subdata(in: 64..<96))
  }
  guard make else { return nil }
  var bytes = Data(count: 96)
  let ok = bytes.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 96, $0.baseAddress!) }
  guard ok == errSecSuccess else { return nil }
  let fd = open(path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
  guard fd >= 0 else { return loadKeys(path, make: false) }
  let all = Data("MARK".utf8) + Data([1, 0, 0, 0]) + bytes
  let wrote = all.withUnsafeBytes { write(fd, $0.baseAddress, all.count) }
  close(fd)
  guard wrote == all.count else { unlink(path); return nil }
  return loadKeys(path, make: false)
}

func mldsaSign(_ seed: Data, _ body: Data) -> Data? {
  #if NO_MLDSA
  return nil
  #else
  if #available(macOS 26.0, *) {
    guard let key = try? MLDSA65.PrivateKey(seedRepresentation: seed, publicKey: nil) else { return nil }
    return try? key.signature(for: body)
  }
  return nil
  #endif
}
func mldsaValid(_ seed: Data, _ body: Data, _ sig: Data) -> Bool? {
  #if NO_MLDSA
  return nil
  #else
  if #available(macOS 26.0, *) {
    guard let key = try? MLDSA65.PrivateKey(seedRepresentation: seed, publicKey: nil) else { return false }
    return key.publicKey.isValidSignature(sig, for: body)
  }
  return nil
  #endif
}

let args = CommandLine.arguments
guard args.count == 4, args[1] == "seal" || args[1] == "open" else { fail(1, "records seal|open <lock> <key>") }
let lock = args[2], keyPath = args[3]

if args[1] == "seal" {
  let json = FileHandle.standardInput.readDataToEndOfFile()
  guard (try? JSONSerialization.jsonObject(with: json)) != nil else { fail(1, "records: not JSON on the input") }
  guard let keys = loadKeys(keyPath, make: true) else { fail(1, "records: no keys (\(keyPath))") }
  guard let box = try? AES.GCM.seal(json, using: keys.aes), let sealed = box.combined else { fail(1, "records: not sealed") }
  var body = Data("MARL".utf8) + Data([1, 0, 0, 0])
  var n = UInt32(sealed.count).littleEndian
  body += Data(bytes: &n, count: 4)
  body += sealed
  body[5] = 1
  var sig = mldsaSign(keys.seed, body)
  if sig == nil {
    body[5] = 0
    sig = Data()
  }
  let mac = Data(HMAC<SHA256>.authenticationCode(for: body, using: keys.mac))
  let out = body + mac + sig!
  let tmp = lock + ".new"
  guard FileManager.default.createFile(atPath: tmp, contents: out, attributes: [.posixPermissions: 0o600]) else {
    fail(1, "records: \(tmp) not written")
  }
  guard rename(tmp, lock) == 0 else { fail(1, "records: \(lock) not written") }
  exit(0)
}

guard let d = FileManager.default.contents(atPath: lock) else { fail(3, "records: no \(lock)") }
guard let keys = loadKeys(keyPath, make: false) else { fail(2, "records: no keys for it") }
guard d.count >= 12 + 28 + 32, d.prefix(4) == Data("MARL".utf8), d[4] == 1 else { fail(2, "records: not a lock") }
let length = Int(d.subdata(in: 8..<12).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian)
guard length >= 28, d.count >= 12 + length + 32 else { fail(2, "records: cut short") }
let body = d.subdata(in: 0..<(12 + length))
let mac = d.subdata(in: (12 + length)..<(12 + length + 32))
guard HMAC<SHA256>.isValidAuthenticationCode(mac, authenticating: body, using: keys.mac) else { fail(2, "records: changed outside MacAndreas") }
let sig = d.subdata(in: (12 + length + 32)..<d.count)
if d[5] & 1 == 1 {
  guard !sig.isEmpty else { fail(2, "records: its signature is gone") }
  if mldsaValid(keys.seed, body, sig) == false { fail(2, "records: its signature isn't MacAndreas's") }
} else if !sig.isEmpty {
  fail(2, "records: more in it than MacAndreas wrote")
}
guard let box = try? AES.GCM.SealedBox(combined: body.subdata(in: 12..<(12 + length))),
      let json = try? AES.GCM.open(box, using: keys.aes) else { fail(2, "records: doesn't open") }
FileHandle.standardOutput.write(json)
exit(0)
