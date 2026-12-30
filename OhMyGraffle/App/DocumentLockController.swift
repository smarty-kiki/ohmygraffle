import Foundation
import Observation
import OhMyGraffleCore

/// Coordinates single-writer ownership of one `.graffle` file between the app window and the CLI.
///
/// - If the app acquires the exclusive edit lock, CLI write commands fail with `LOCKED_BY_CLIENT`
///   while CLI read commands remain available.
/// - If another process (e.g. `omg`) already holds the lock, the window enters read-only synced
///   mode: local edits are rejected, and external atomic writes reload into the canvas.
@MainActor
@Observable
final class DocumentLockController {
    private let model: EditorModel

    /// Current holder when this window is in read-only synced mode.
    private(set) var lockHolder: FileEditLockHolder?
    /// True once the lock becomes available and the user may switch to editing.
    private(set) var canRequestEditable = false
    private(set) var lastSyncedAt: Date?
    private(set) var syncError: String?

    @ObservationIgnored private var fileURL: URL?
    @ObservationIgnored private var lock: FileEditLock?
    @ObservationIgnored private var watcher: FileChangeWatcher?
    @ObservationIgnored private var lockPollTimer: DispatchSourceTimer?
    @ObservationIgnored var onBecomeEditable: (() -> Void)?

    init(model: EditorModel) {
        self.model = model
    }

    deinit {
        watcher?.stop()
        lockPollTimer?.cancel()
        lock?.release()
    }

    // MARK: Lifecycle

    /// Call once when the window appears and whenever DocumentConfiguration.fileURL changes.
    func activate(fileURL newURL: URL?) {
        shutdownCurrent()
        let standardized = newURL?.standardizedFileURL
        fileURL = standardized
        lockHolder = nil
        canRequestEditable = false
        lastSyncedAt = nil
        syncError = nil

        guard let url = standardized else {
            // Untitled new document: editable until it is saved to a real path.
            model.enterEditableMode(resetHistory: false)
            return
        }

        let wasReadOnly = model.isReadOnly
        do {
            let holder = FileEditLockHolder(
                holderType: .app,
                processName: "OhMyGraffle",
                command: "open \(url.lastPathComponent)"
            )
            lock = try FileEditLock.acquire(for: url, holder: holder)
            model.enterEditableMode(resetHistory: wasReadOnly)
        } catch let error as FileEditLockError {
            if case .locked(let existing) = error {
                enterReadOnlySync(url: url, holder: existing)
            } else {
                enterReadOnlySync(url: url, holder: nil)
                syncError = error.localizedDescription
            }
        } catch {
            enterReadOnlySync(url: url, holder: nil)
            syncError = error.localizedDescription
        }
    }

    /// Called when the window closes.
    func shutdown() {
        shutdownCurrent()
        fileURL = nil
        lockHolder = nil
        canRequestEditable = false
        lastSyncedAt = nil
        syncError = nil
    }

    private func shutdownCurrent() {
        watcher?.stop()
        watcher = nil
        lockPollTimer?.cancel()
        lockPollTimer = nil
        lock?.release()
        lock = nil
    }

    // MARK: Read-only sync mode

    private func enterReadOnlySync(url: URL, holder: FileEditLockHolder?) {
        model.enterReadOnlyMode()
        lockHolder = holder
        canRequestEditable = false
        syncError = nil
        lastSyncedAt = nil
        startWatcher(url: url)
        startLockPolling(url: url)
        // The file may have been modified between DocumentGroup decoding it and this window appearing.
        handleFileChanged(attempt: 0)
    }

    private func startWatcher(url: URL) {
        let watcher = FileChangeWatcher(fileURL: url, interval: 0.25, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleFileChanged(attempt: 0)
            }
        }
        watcher.start()
        self.watcher = watcher
    }

    private func startLockPolling(url: URL) {
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 0.3, repeating: .milliseconds(500))
        timer.setEventHandler { [weak self] in
            Task { @MainActor [weak self] in
                self?.pollLockState(url: url)
            }
        }
        timer.resume()
        lockPollTimer = timer
    }

    private func handleFileChanged(attempt: Int) {
        guard model.isReadOnly, let url = fileURL else { return }
        do {
            let data = try Data(contentsOf: url)
            let decoded = try OmnidraftFile.decode(data)
            if decoded != model.document {
                model.applyExternalDocument(decoded)
            }
            lastSyncedAt = Date()
            syncError = nil
        } catch {
            if attempt < 2 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                    self?.handleFileChanged(attempt: attempt + 1)
                }
            } else {
                syncError = "无法读取外部更新：\(error.localizedDescription)"
            }
        }
    }

    private func pollLockState(url: URL) {
        guard model.isReadOnly else { return }
        switch FileEditLock.inspect(for: url) {
        case .unlocked:
            lockHolder = nil
            if !canRequestEditable { canRequestEditable = true }
        case .held(let holder):
            if canRequestEditable { canRequestEditable = false }
            if holder != lockHolder { lockHolder = holder }
        }
    }

    /// User explicitly asks to turn this read-only synced window back into an editor.
    func requestEditableMode() {
        guard model.isReadOnly else { return }
        guard let url = fileURL else {
            model.enterEditableMode(resetHistory: true)
            onBecomeEditable?()
            return
        }
        let holder = FileEditLockHolder(
            holderType: .app,
            processName: "OhMyGraffle",
            command: "edit \(url.lastPathComponent)"
        )
        do {
            let newLock = try FileEditLock.acquire(for: url, holder: holder)
            // Pull the newest disk version before enabling editing.
            if let data = try? Data(contentsOf: url), let diskDoc = try? OmnidraftFile.decode(data), diskDoc != model.document {
                model.applyExternalDocument(diskDoc)
            }
            lock = newLock
            watcher?.stop()
            watcher = nil
            lockPollTimer?.cancel()
            lockPollTimer = nil
            lockHolder = nil
            canRequestEditable = false
            syncError = nil
            lastSyncedAt = nil
            model.enterEditableMode(resetHistory: true)
            onBecomeEditable?()
        } catch let error as FileEditLockError {
            if case .locked(let existing) = error {
                lockHolder = existing
                canRequestEditable = false
            } else {
                syncError = error.localizedDescription
            }
        } catch {
            syncError = error.localizedDescription
        }
    }

    // MARK: URL changes (Save As / rename)

    func updateFileURL(_ newURL: URL?) {
        let standardized = newURL?.standardizedFileURL
        if standardized == fileURL { return }
        activate(fileURL: standardized)
    }
}
