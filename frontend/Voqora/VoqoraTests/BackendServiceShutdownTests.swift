import Foundation
@testable import Voqora
import XCTest

final class BackendServiceShutdownTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("voqora-backend-shutdown-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }

    private var pidFile: URL {
        root.appendingPathComponent("pid")
    }

    private func makeStubbornBackend(grace: TimeInterval = 0.2) throws -> BackendService {
        let executable = root.appendingPathComponent("VoqoraServer")
        let script = "#!/bin/sh\ntrap '' TERM\necho $$ > '\(pidFile.path)'\nwhile :; do sleep 0.05; done\n"
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        return try BackendService(
            executableOverride: executable,
            applicationSupportOverride: root,
            connection: BackendConnection(baseURL: XCTUnwrap(URL(string: "http://127.0.0.1:9")), token: "test-token"),
            terminationGrace: grace
        )
    }

    @MainActor
    func test_forceRestartKeepsTheMainThreadFreeAndReplacesTheProcess() async throws {
        let service = try makeStubbornBackend(grace: 0.6)
        service.start()
        let first = try waitForPID(in: pidFile)
        defer { kill(first, SIGKILL) }
        try FileManager.default.removeItem(at: pidFile)

        var ticks = 0
        let ticker = Task { @MainActor in
            while !Task.isCancelled {
                ticks += 1
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
        await service.forceRestart()
        ticker.cancel()
        let second = try waitForPID(in: pidFile)
        defer { kill(second, SIGKILL) }

        XCTAssertGreaterThan(ticks, 5)
        XCTAssertEqual(kill(first, 0), -1)
        XCTAssertNotEqual(first, second)
        service.stop()
    }

    @MainActor
    func test_quittingDuringARestartLeavesNoBackendBehind() async throws {
        let service = try makeStubbornBackend(grace: 5)
        service.start()
        let pid = try waitForPID(in: pidFile)
        defer { kill(pid, SIGKILL) }

        let restart = Task { await service.forceRestart() }
        try await Task.sleep(for: .milliseconds(100))
        service.stop()

        XCTAssertEqual(kill(pid, 0), -1)
        await restart.value
        service.stop()
    }

    func test_stopEscalatesToSIGKILLWhenTheBackendIgnoresSIGTERM() throws {
        let service = try makeStubbornBackend()
        service.start()
        let pid = try waitForPID(in: pidFile)
        defer { kill(pid, SIGKILL) }

        service.stop()

        XCTAssertEqual(kill(pid, 0), -1, "a backend that ignores SIGTERM must not survive quit")
        XCTAssertFalse(service.hasOwnedProcess)
    }

    private struct PIDTimeout: Error {}

    private func waitForPID(in file: URL) throws -> pid_t {
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            if let text = try? String(contentsOf: file, encoding: .utf8),
               let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines))
            {
                return pid
            }
            Thread.sleep(forTimeInterval: 0.02)
        }
        throw PIDTimeout()
    }
}
