import XCTest
@testable import OhMyGraffleCore

final class FileLockTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OhMyGraffleLockTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir, FileManager.default.fileExists(atPath: tempDir.path) {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    private func documentURL(_ name: String = "demo.graffle") -> URL {
        tempDir.appendingPathComponent(name)
    }

    func testLockFileIsHiddenSidecar() {
        let url = documentURL()
        let lockURL = FileEditLock.lockFileURL(for: url)
        XCTAssertEqual(lockURL.lastPathComponent, ".demo.graffle.omg-lock")
        XCTAssertEqual(lockURL.deletingLastPathComponent().path, tempDir.resolvingSymlinksInPath().path)
    }

    func testExclusiveLockBlocksSecondAcquirerAndReportsHolder() throws {
        let url = documentURL()
        let appHolder = FileEditLockHolder(holderType: .app, processName: "OhMyGraffle", command: "open demo.graffle")
        let lock = try FileEditLock.acquire(for: url, holder: appHolder)

        XCTAssertEqual(FileEditLock.inspect(for: url), .held(appHolder))

        let cliHolder = FileEditLockHolder(holderType: .cli, processName: "omg", command: "omg patch demo.graffle")
        XCTAssertThrowsError(try FileEditLock.acquire(for: url, holder: cliHolder)) { error in
            guard case FileEditLockError.locked(let holder) = error else {
                return XCTFail("expected locked error, got \(error)")
            }
            XCTAssertEqual(holder?.holderType, .app)
            XCTAssertEqual(holder?.processName, "OhMyGraffle")
        }

        lock.release()
        XCTAssertEqual(FileEditLock.inspect(for: url), .unlocked)
        let second = try FileEditLock.acquire(for: url, holder: cliHolder)
        XCTAssertEqual(FileEditLock.inspect(for: url), .held(cliHolder))
        second.release()
    }

    func testStaleLockMetadataWithoutKernelLockIsIgnored() throws {
        let url = documentURL()
        let lockURL = FileEditLock.lockFileURL(for: url)
        let stale = FileEditLockHolder(holderType: .cli, processName: "omg", command: "omg patch stale")
        try JSONEncoder().encode(stale).write(to: lockURL)

        XCTAssertEqual(FileEditLock.inspect(for: url), .unlocked)

        let holder = FileEditLockHolder(holderType: .app, processName: "OhMyGraffle", command: "open")
        let lock = try FileEditLock.acquire(for: url, holder: holder)
        XCTAssertEqual(FileEditLock.inspect(for: url), .held(holder))
        lock.release()
    }

    func testAtomicWriteReplacesFileAndNotifiesWatcher() throws {
        let url = documentURL()
        try Data("old".utf8).write(to: url)
        let before = FileFingerprint.read(url)
        XCTAssertTrue(before.exists)
        XCTAssertEqual(before.size, 3)

        let queue = DispatchQueue(label: "test.file.watcher")
        let expectation = expectation(description: "file changed")
        var observed: FileFingerprint?
        let watcher = FileChangeWatcher(fileURL: url, interval: 0.05, queue: queue) { fingerprint in
            observed = fingerprint
            expectation.fulfill()
        }
        watcher.start()
        defer { watcher.stop() }

        let newData = Data(repeating: 0x41, count: 128)
        try AtomicFileWriter.write(newData, to: url)

        wait(for: [expectation], timeout: 3.0)
        XCTAssertEqual(observed?.exists, true)
        XCTAssertEqual(observed?.size, 128)
        XCTAssertEqual(try Data(contentsOf: url), newData)
        XCTAssertNotEqual(observed?.inode, before.inode)
        XCTAssertEqual(FileFingerprint.read(url), observed)
    }
}
