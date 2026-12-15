// Подпись выпуска для кнопки обновления (Ed25519, CryptoKit).
//
//   swift scripts/sign_update.swift make-key <файл-ключа>   — создать ключ; печатает открытую половину
//   swift scripts/sign_update.swift public   <файл-ключа>   — открытая половина (base64)
//   swift scripts/sign_update.swift sign     <файл-ключа> <файл>  — пишет <файл>.sig (base64)
//
// Файл ключа — закрытая половина в base64. Он живёт вне репозитория, и его надо хранить в
// резервной копии: без него следующий выпуск не встанет через кнопку обновления у тех, у кого
// программа уже проверяет подпись. Открытая половина вшита в AppUpdater.swift
// (`UpdatePlan.releasePublicKeyBase64`).
import CryptoKit
import Foundation

func fail(_ text: String) -> Never {
    FileHandle.standardError.write(Data((text + "\n").utf8))
    exit(1)
}

func readKey(_ path: String) -> Curve25519.Signing.PrivateKey {
    guard let text = try? String(contentsOfFile: path, encoding: .utf8),
          let raw = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
          let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw)
    else { fail("Нет ключа подписи или он испорчен: \(path)") }
    return key
}

let args = CommandLine.arguments.dropFirst()
switch (args.first, args.count) {
case ("make-key", 2):
    let path = args[args.startIndex + 1]
    if FileManager.default.fileExists(atPath: path) { fail("Ключ уже есть, не перезаписываю: \(path)") }
    let key = Curve25519.Signing.PrivateKey()
    try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                            withIntermediateDirectories: true,
                                            attributes: [.posixPermissions: 0o700])
    guard FileManager.default.createFile(atPath: path, contents: Data(key.rawRepresentation.base64EncodedString().utf8),
                                         attributes: [.posixPermissions: 0o600])
    else { fail("Не записать \(path)") }
    print(key.publicKey.rawRepresentation.base64EncodedString())
case ("public", 2):
    print(readKey(args[args.startIndex + 1]).publicKey.rawRepresentation.base64EncodedString())
case ("sign", 3):
    let key = readKey(args[args.startIndex + 1])
    let file = args[args.startIndex + 2]
    guard let data = FileManager.default.contents(atPath: file) else { fail("Нет файла \(file)") }
    let signature = try key.signature(for: data)
    try (signature.base64EncodedString() + "\n").write(toFile: file + ".sig", atomically: true, encoding: .utf8)
default:
    fail("Использование: sign_update.swift make-key|public <ключ> | sign <ключ> <файл>")
}
