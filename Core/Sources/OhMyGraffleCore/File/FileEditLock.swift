import Foundation
import Dispatch
import Darwin

// MARK: - Edit ownership lock (single writer, many read-only synced viewers)

/// Who currently owns the exclusive edit lock for a `.graffle` file.
public enum FileEditLockHolderType: String, Codable, Equatable, Sendable {
    case app
    case cli
}

/// Metadata written into the hidden sidecar lock file while a lock is held.
public struct FileEditLockHolder: Codable, Equatable, Sendable {
    public var version: Int
    public var holderType: FileEditLockHolderType
    public var pid: Int32
    public var processName: String
    public var command: String
    public var acquiredAt: String
    public var token: String

    public init(
        holderType: FileEditLockHolderType,
        pid: Int32 = Int32(getpid()),
        processName: String,
        command: String,
        acquiredAt: Date = Date(),
        token: String = UUID().uuidString
    ) {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        self.version = 1
        self.holderType = holderType
        self.pid = pid
        self.processName = processName
        self.command = command
        self.acquiredAt = formatter.string(from: acquiredAt)
        self.token = token
    }
}

public enum FileEditLockState: Equatable, Sendable {
    case unlocked
    case held(FileEditLockHolder?)
}

public enum FileEditLockError: Error, Equatable, LocalizedError, Sendable {
    /// The sidecar lock is held by another process. `nil` when holder metadata is unavailable.
    case locked(FileEditLockHolder?)
    case fileSystem(String)

    public var errorDescription: String? {
        switch self {
        case .locked(let holder):
            switch holder?.holderType {
            case .app:
                return "文件正被 OhMyGraffle 客户端打开，CLI 只能读取"
            case .cli:
                return "文件正被另一个 omg 进程编辑，CLI 只能读取"
            case .none:
                return "文件正被其他进程打开，CLI 只能读取"
            }
        case .fileSystem(let message):
            return message
        }
    }
}

/// Exclusive advisory lock for one `.graffle` file.
///
/// Uses `flock(2)` on a stable hidden sidecar next to the document so atomic replacement of the
/// `.graffle` file never replaces the locked inode. The kernel releases the lock automatically when
/// the process exits or crashes.
public final class FileEditLock {
    public let fileURL: URL
    public let lockFileURL: URL
    public let holder: FileEditLockHolder

    private var fd: Int32
    private var released = false

    private init(fileURL: URL, lockFileURL: URL, holder: FileEditLockHolder, fd: Int32) {
        self.fileURL = fileURL
        self.lockFileURL = lockFileURL
        self.holder = holder
        self.fd = fd
    }

    deinit {
        release()
    }

    /// Hidden sidecar path: `.foo.graffle.omg-lock` in the same directory as `foo.graffle`.
    public static func lockFileURL(for fileURL: URL) -> URL {
        let standardized = fileURL.standardizedFileURL
        let parent = standardized.deletingLastPathComponent().resolvingSymlinksInPath()
        return parent.appendingPathComponent(".\(standardized.lastPathComponent).omg-lock")
    }

    /// Acquire the exclusive edit lock without waiting.
    @discardableResult
    public static func acquire(for fileURL: URL, holder: FileEditLockHolder) throws -> FileEditLock {
        let standardized = fileURL.standardizedFileURL
        let lockURL = lockFileURL(for: standardized)
        let parent = lockURL.deletingLastPathComponent()
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: parent.path, isDirectory: &isDir), isDir.boolValue else {
            throw FileEditLockError.fileSystem("目录不存在：\(parent.path)")
        }

        let fd = open(lockURL.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o666)
        guard fd >= 0 else {
            throw FileEditLockError.fileSystem("无法打开锁文件：\(lastErrorDescription())")
        }

        if flock(fd, LOCK_EX | LOCK_NB) != 0 {
            let code = errno
            if code == EWOULDBLOCK || code == EAGAIN {
                var existing = readHolder(fd: fd)
                if existing == nil {
                    // The owner may have just acquired the lock and not finished writing metadata yet.
                    for _ in 0..<3 where existing == nil {
                        usleep(10_000)
                        existing = readHolder(fd: fd)
                    }
                }
                close(fd)
                throw FileEditLockError.locked(existing)
            }
            let message = String(cString: strerror(code))
            close(fd)
            throw FileEditLockError.fileSystem("无法获取编辑锁：\(message)")
        }

        if !writeHolder(holder, fd: fd) {
            let message = lastErrorDescription()
            flock(fd, LOCK_UN)
            close(fd)
            throw FileEditLockError.fileSystem("无法写入锁信息：\(message)")
        }

        return FileEditLock(fileURL: standardized, lockFileURL: lockURL, holder: holder, fd: fd)
    }

    /// Release the lock. Safe to call multiple times.
    public func release() {
        guard !released else { return }
        released = true
        flock(fd, LOCK_UN)
        close(fd)
        fd = -1
    }

    /// Inspect the lock state without creating a lock file or blocking.
    public static func inspect(for fileURL: URL) -> FileEditLockState {
        let lockURL = lockFileURL(for: fileURL)
        let fd = open(lockURL.path, O_RDONLY | O_CLOEXEC)
        if fd < 0 { return .unlocked }
        defer { close(fd) }
        if flock(fd, LOCK_EX | LOCK_NB) == 0 {
            flock(fd, LOCK_UN)
            return .unlocked
        }
        return .held(readHolder(fd: fd))
    }

    /// Read the last written metadata without checking whether a lock is actively held.
    public static func readHolderMetadata(for fileURL: URL) -> FileEditLockHolder? {
        let lockURL = lockFileURL(for: fileURL)
        let fd = open(lockURL.path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        return readHolder(fd: fd)
    }

    // MARK: - POSIX helpers

    private static func readHolder(fd: Int32) -> FileEditLockHolder? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        var offset: off_t = 0
        while data.count < 64 * 1024 {
            let count = pread(fd, &buffer, buffer.count, offset)
            if count <= 0 { break }
            data.append(buffer, count: count)
            offset += off_t(count)
            if count < buffer.count { break }
        }
        guard !data.isEmpty else { return nil }
        return try? JSONDecoder().decode(FileEditLockHolder.self, from: data)
    }

    private static func writeHolder(_ holder: FileEditLockHolder, fd: Int32) -> Bool {
        guard let data = try? JSONEncoder().encode(holder) else { return false }
        if ftruncate(fd, 0) != 0 { return false }
        if lseek(fd, 0, SEEK_SET) == -1 { return false }
        var offset = 0
        let ok = data.withUnsafeBytes { raw -> Bool in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return true }
            while offset < raw.count {
                let written = Darwin.write(fd, base + offset, raw.count - offset)
                if written < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                offset += written
            }
            return true
        }
        if !ok { return false }
        _ = fsync(fd)
        return true
    }

    private static func lastErrorDescription() -> String {
        String(cString: strerror(errno))
    }
}

// MARK: - Atomic replacement

public enum AtomicFileError: Error, Equatable, LocalizedError, Sendable {
    case writeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .writeFailed(let message): return "写入文件失败：\(message)"
        }
    }
}

/// Write bytes to a temporary file in the same directory, fsync, then rename over the destination.
/// Readers either see the old complete file or the new complete file, never a partial ZIP.
public enum AtomicFileWriter {
    public static func write(_ data: Data, to url: URL) throws {
        let destination = url.standardizedFileURL
        let parent = destination.deletingLastPathComponent()
        let temp = parent.appendingPathComponent(".\(destination.lastPathComponent).\(UUID().uuidString).tmp")
        let fd = open(temp.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o666)
        guard fd >= 0 else {
            throw AtomicFileError.writeFailed(String(cString: strerror(errno)))
        }

        var shouldCleanup = true
        defer {
            if shouldCleanup { unlink(temp.path) }
        }

        var offset = 0
        let wrote = data.withUnsafeBytes { raw -> Bool in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return true }
            while offset < raw.count {
                let written = Darwin.write(fd, base + offset, raw.count - offset)
                if written < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                offset += written
            }
            return true
        }
        guard wrote else {
            let message = String(cString: strerror(errno))
            close(fd)
            throw AtomicFileError.writeFailed(message)
        }
        guard fsync(fd) == 0 else {
            let message = String(cString: strerror(errno))
            close(fd)
            throw AtomicFileError.writeFailed(message)
        }
        close(fd)

        if rename(temp.path, destination.path) != 0 {
            let message = String(cString: strerror(errno))
            throw AtomicFileError.writeFailed(message)
        }
        shouldCleanup = false
    }
}

// MARK: - Change detection for read-only synced viewers

public struct FileFingerprint: Equatable, Sendable {
    public var exists: Bool
    public var size: Int64
    public var modificationTime: TimeInterval
    public var inode: UInt64

    public init(exists: Bool, size: Int64 = 0, modificationTime: TimeInterval = 0, inode: UInt64 = 0) {
        self.exists = exists
        self.size = size
        self.modificationTime = modificationTime
        self.inode = inode
    }

    public static func read(_ url: URL) -> FileFingerprint {
        var info = stat()
        let result = url.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { return -1 }
            return stat(path, &info)
        }
        guard result == 0 else { return FileFingerprint(exists: false) }
        let mtime = TimeInterval(info.st_mtimespec.tv_sec) + TimeInterval(info.st_mtimespec.tv_nsec) / 1_000_000_000
        return FileFingerprint(
            exists: true,
            size: Int64(info.st_size),
            modificationTime: mtime,
            inode: UInt64(info.st_ino)
        )
    }
}

/// Polling file change watcher that also notices atomic replacement (new inode + mtime).
public final class FileChangeWatcher {
    public let fileURL: URL
    public let interval: TimeInterval
    private let queue: DispatchQueue
    private let onChange: (FileFingerprint) -> Void
    private var timer: DispatchSourceTimer?
    private var lastFingerprint: FileFingerprint

    public init(
        fileURL: URL,
        interval: TimeInterval = 0.25,
        queue: DispatchQueue = .main,
        onChange: @escaping (FileFingerprint) -> Void
    ) {
        self.fileURL = fileURL
        self.interval = interval
        self.queue = queue
        self.onChange = onChange
        self.lastFingerprint = FileFingerprint.read(fileURL)
    }

    public func start() {
        guard timer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        let interval = max(0.02, self.interval)
        timer.schedule(deadline: .now() + interval, repeating: interval)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let current = FileFingerprint.read(self.fileURL)
            guard current != self.lastFingerprint else { return }
            self.lastFingerprint = current
            self.onChange(current)
        }
        timer.resume()
        self.timer = timer
    }

    public func stop() {
        timer?.cancel()
        timer = nil
    }

    deinit {
        timer?.cancel()
    }
}
