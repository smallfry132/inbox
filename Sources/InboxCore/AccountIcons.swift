import Foundation

/// A picture you chose for an account (the Mac's accounts bar, the iPhone's accounts row), kept as a
/// small PNG on this device. Your own pictures: Inbox ships no provider's logo.
public enum AccountIcons {
    public static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Inbox/Account icons", isDirectory: true)
    }

    /// An account's id is its address or a UUID; anything else in it can't leave the folder.
    public static func file(_ id: String, in folder: URL = folder) -> URL {
        let safe = String(id.map { $0.isLetter || $0.isNumber || "@._-".contains($0) ? $0 : "_" })
        return folder.appendingPathComponent((safe.allSatisfy { $0 == "." } ? "_" : safe) + ".png")
    }

    public static func data(_ id: String, in folder: URL = folder) -> Data? {
        try? Data(contentsOf: file(id, in: folder))
    }

    /// `nil` takes the picture away.
    public static func set(_ png: Data?, for id: String, in folder: URL = folder) throws {
        guard let png else { try? FileManager.default.removeItem(at: file(id, in: folder)); return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try png.write(to: file(id, in: folder), options: .atomic)
    }
}
