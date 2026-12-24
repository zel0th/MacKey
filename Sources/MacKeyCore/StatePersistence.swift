import Foundation

/// At most one write and one pending snapshot. Submission order is established
/// on the main actor; encoding and atomic file replacement run off the UI thread.
@MainActor public final class StatePersistence {
    private let queue = DispatchQueue(label: "dev.mackey.persistence", qos: .utility)
    private let write: @Sendable (SavedState) throws -> Void
    private var pending: SavedState?
    private var writing = false
    private var waiters: [CheckedContinuation<String?, Never>] = []
    public private(set) var lastError: String?
    public var onError: ((String) -> Void)?

    public convenience init(url: URL) {
        self.init { state in
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(state)
            // Preserve a one-time pre-upgrade snapshot before adding new enum
            // values an older app may not understand. Never replace the backup.
            let backup = url.deletingLastPathComponent().appendingPathComponent("state-pre-1.2.json")
            if FileManager.default.fileExists(atPath: url.path) && !FileManager.default.fileExists(atPath: backup.path) {
                let original = try Data(contentsOf: url)
                _ = try JSONDecoder().decode(SavedState.self, from: original)
                let temporary = backup.deletingLastPathComponent().appendingPathComponent(".state-backup-\(UUID().uuidString)")
                defer { try? FileManager.default.removeItem(at: temporary) }
                try original.write(to: temporary, options: .atomic)
                try FileManager.default.moveItem(at: temporary, to: backup)
            }
            try data.write(to: url, options: .atomic)
        }
    }

    // Injectable disk operation allows deterministic ordering and failure tests.
    init(write: @escaping @Sendable (SavedState) throws -> Void) { self.write = write }

    public func enqueue(_ state: SavedState) {
        pending = state
        startNextWrite()
    }

    /// Returns only after the newest submitted snapshot has finished writing.
    public func flush() async -> String? {
        guard writing else { return lastError }
        return await withCheckedContinuation { waiters.append($0) }
    }

    private func startNextWrite() {
        guard !writing, let snapshot = pending else { return }
        pending = nil; writing = true
        let operation = write
        queue.async { [self] in
            let error: String?
            do { try operation(snapshot); error = nil }
            catch let failure { error = failure.localizedDescription }
            Task { @MainActor in
                lastError = error
                writing = false
                if let error { onError?(error) }
                if pending != nil { startNextWrite() }
                else {
                    let completed = waiters; waiters.removeAll()
                    for waiter in completed { waiter.resume(returning: error) }
                }
            }
        }
    }
}
