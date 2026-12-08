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

    func test_stopEscalatesToSIGKILLWhenTheBackendIgnoresSIGTERM() throws {
        let pidFile = root.appendingPathComponent("pid")
        let executable = root.appendingPathComponent("VoqoraServer")
        let script = "#!/bin/sh\necho $$ > '\(pidFile.path)'\ntrap '' TERM\nwhile :; do sleep 0.05; done\n"
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)

        let service = try BackendService(
            executableOverride: executable,
            applicationSupportOverride: root,
            connection: BackendConnection(baseURL: XCTUnwrap(URL(string: "http://127.0.0.1:9")), token: "test-token"),
            terminationGrace: 0.2
        )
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
