import CoreFoundation
import Darwin
import Foundation

/// The lifetime count survives removal of Proofly's settings and downloaded models.
final class LifetimeUsage {
    static let preferenceKey = "successfulShortcutUses"

    let directory: URL
    private let defaults: UserDefaults
    private let currentID: String
    private let previousID: String
    private let lock = NSLock()
    private var lastKnown = 0

    init(supportDirectory: URL, currentID: String, previousID: String, defaults: UserDefaults = .standard) {
        directory = supportDirectory.appendingPathComponent(currentID + ".Usage", isDirectory: true)
        self.defaults = defaults
        self.currentID = currentID
        self.previousID = previousID
    }

    func current() -> Int { update(increment: false) }
    func recordUse() -> Int { update(increment: true) }

    /// Verify the durable count before deleting either preferences domain. An I/O error stops removal.
    @discardableResult func preserve() throws -> Int {
        try lock.withLock { try withCounterLock { try persist(increment: false) } }
    }

    private func update(increment: Bool) -> Int {
        lock.withLock {
            // Release acceptance runs use an argument-domain count to avoid touching real usage.
            if let override = Self.count(defaults.volatileDomain(forName: UserDefaults.argumentDomain)[Self.preferenceKey]) {
                return increment ? Self.next(override) : override
            }
            do {
                return try withCounterLock {
                    do { return try persist(increment: increment) }
                    catch { return fallback(increment: increment) }
                }
            } catch {
                // When even the counter directory is unavailable, serialize preference fallback
                // writers on its parent. No additional lock file is left behind.
                return (try? withDirectoryLock(directory.deletingLastPathComponent()) {
                    fallback(increment: increment)
                }) ?? fallback(increment: increment)
            }
        }
    }

    private func fallback(increment: Bool) -> Int {
        defaults.synchronize()
        lastKnown = max(lastKnown, previousCount())
        if increment {
            lastKnown = Self.next(lastKnown)
            defaults.set(lastKnown, forKey: Self.preferenceKey)
            defaults.synchronize()
        }
        return lastKnown
    }

    private func withCounterLock<T>(_ body: () throws -> T) throws -> T {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        // Lock the directory rather than the counter file, which is replaced by an atomic rename.
        return try withDirectoryLock(directory, body)
    }

    private func withDirectoryLock<T>(_ location: URL, _ body: () throws -> T) throws -> T {
        let handle = open(location.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard handle >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(handle) }
        while flock(handle, LOCK_EX) != 0 {
            if errno != EINTR { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        }
        return try body()
    }

    private func persist(increment: Bool) throws -> Int {
        let file = directory.appendingPathComponent("count")
        let saved = try read(file)
        lastKnown = max(lastKnown, previousCount(), saved ?? 0)
        let result = increment ? Self.next(lastKnown) : lastKnown
        if saved != result {
            try Data("\(result)\n".utf8).write(to: file, options: .atomic)
        }
        // An explicit uninstall must only clear the old preferences after this independent file is readable.
        if !increment {
            guard try read(file) == result else { throw CocoaError(.fileReadCorruptFile) }
        }
        lastKnown = result
        return result
    }

    private func previousCount() -> Int {
        let key = Self.preferenceKey
        return max(Self.count(defaults.persistentDomain(forName: currentID)?[key]) ?? 0,
                   Self.count(defaults.persistentDomain(forName: previousID)?[key]) ?? 0)
    }

    private func read(_ file: URL) throws -> Int? {
        do {
            let data = try Data(contentsOf: file)
            guard let text = String(data: data, encoding: .utf8),
                  let value = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)), value >= 0 else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return value
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }

    private static func count(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              let result = Int(number.stringValue), result >= 0 else { return nil }
        return result
    }

    private static func next(_ count: Int) -> Int { count == Int.max ? count : count + 1 }
}
