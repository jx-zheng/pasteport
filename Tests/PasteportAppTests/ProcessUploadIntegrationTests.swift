import Foundation
import PasteportCore
import XCTest

final class ProcessUploadIntegrationTests: XCTestCase {
    private var sandbox: URL!
    private var remoteHome: URL!
    private var fakeSSH: URL!
    private var fakeSCP: URL!
    private var localSource: URL!
    private var logFile: URL!

    override func setUpWithError() throws {
        sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("PasteportProc-\(UUID().uuidString)", isDirectory: true)
        remoteHome = sandbox.appendingPathComponent("remote-home", isDirectory: true)
        localSource = sandbox.appendingPathComponent("local-src", isDirectory: true)
        fakeSSH = sandbox.appendingPathComponent("fake-ssh")
        fakeSCP = sandbox.appendingPathComponent("fake-scp")
        logFile = sandbox.appendingPathComponent("invocations.log")

        try FileManager.default.createDirectory(at: remoteHome, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: localSource, withIntermediateDirectories: true)

        // Real executable shims driven via Foundation.Process to test argument arrays,
        // stdin scripts, remote collision handling, stderr diagnostics, timeout, and cleanup.
        try writeExecutable(at: fakeSSH, body: """
        #!/bin/sh
        set -eu
        echo "SSH:$*" >> "\(logFile.path)"
        if [ "${FAKE_SSH_MODE:-ok}" = "hostkey" ]; then
          echo "Host key verification failed." >&2
          exit 255
        fi
        if [ "${FAKE_SSH_MODE:-ok}" = "sleep" ]; then
          sleep 10
          exit 0
        fi
        HOME="\(remoteHome.path)" /bin/sh
        """)

        try writeExecutable(at: fakeSCP, body: """
        #!/bin/sh
        set -eu
        echo "SCP:$*" >> "\(logFile.path)"
        if [ "${FAKE_SCP_MODE:-ok}" = "fail" ]; then
          # Create partial file so we can verify cleanup removes it.
          dest="$2"
          # Extract last arg
          for a in "$@"; do last="$a"; done
          remote_path="${last#*:}"
          touch "$remote_path"
          echo "scp: write failed: No space left on device" >&2
          exit 1
        fi
        prev=""
        last=""
        for a in "$@"; do
          prev="$last"
          last="$a"
        done
        remote_path="${last#*:}"
        cp "$prev" "$remote_path"
        echo "file  100%  12KB  1.2MB/s  00:00"
        """)
    }

    override func tearDownWithError() throws {
        unsetenv("FAKE_SSH_MODE")
        unsetenv("FAKE_SCP_MODE")
        try? FileManager.default.removeItem(at: sandbox)
    }

    func testEndToEndFixtureUploadWithCollisionAvoidance() async throws {
        let inbox = remoteHome.appendingPathComponent("pasteport-inbox", isDirectory: true)
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        let existing = inbox.appendingPathComponent("report.pdf")
        try Data("existing-do-not-overwrite".utf8).write(to: existing)

        let srcA = localSource.appendingPathComponent("report.pdf")
        let srcB = localSource.appendingPathComponent("my notes.txt")
        try Data("new-report".utf8).write(to: srcA)
        try Data("hello-notes".utf8).write(to: srcB)

        let builder = SSHCommandBuilder(sshExecutable: fakeSSH.path, scpExecutable: fakeSCP.path)
        let pipeline = UploadPipeline(runner: ProcessCommandRunner(), commandBuilder: builder, tokenGenerator: { "fitok1" })
        let dest = Destination(name: "Fixture", host: "example-host", remoteDirectory: "~/pasteport-inbox")

        let result = try await pipeline.upload(
            items: [
                UploadInputItem(localURL: srcA, desiredFilename: "report.pdf", sizeBytes: 10),
                UploadInputItem(localURL: srcB, desiredFilename: "my notes.txt", sizeBytes: 11)
            ],
            destination: dest,
            escapingMode: .terminalSafe
        )

        // Original report.pdf must stay untouched.
        XCTAssertEqual(try String(contentsOf: existing, encoding: .utf8), "existing-do-not-overwrite")
        XCTAssertEqual(result.fileSummaries, ["report-1.pdf", "my notes.txt"])
        XCTAssertTrue(result.formattedOutput.contains("report-1.pdf"))
        XCTAssertTrue(result.formattedOutput.contains("'"))

        let renamedFile = inbox.appendingPathComponent("report-1.pdf")
        XCTAssertEqual(try String(contentsOf: renamedFile, encoding: .utf8), "new-report")
    }

    func testHostKeyFailureReportsSSHConnectionStage() async {
        setenv("FAKE_SSH_MODE", "hostkey", 1)
        let builder = SSHCommandBuilder(sshExecutable: fakeSSH.path, scpExecutable: fakeSCP.path)
        let pipeline = UploadPipeline(runner: ProcessCommandRunner(), commandBuilder: builder)
        let dest = Destination(name: "Fixture", host: "example-host")

        do {
            try await pipeline.testConnection(destination: dest)
            XCTFail("Expected host key error")
        } catch let error as PasteportError {
            XCTAssertEqual(error.stage, .sshConnection)
            XCTAssertEqual(error.summary, "Host key not verified")
            XCTAssertTrue(error.detail.contains("ssh example-host"))
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testSCPFailureCleansUpPartialRemoteTempFile() async throws {
        setenv("FAKE_SCP_MODE", "fail", 1)
        let src = localSource.appendingPathComponent("shot.png")
        try Data("png".utf8).write(to: src)

        let builder = SSHCommandBuilder(sshExecutable: fakeSSH.path, scpExecutable: fakeSCP.path)
        let pipeline = UploadPipeline(runner: ProcessCommandRunner(), commandBuilder: builder, tokenGenerator: { "cleantok" })
        let dest = Destination(name: "Fixture", host: "example-host", remoteDirectory: "~/pasteport-inbox")

        do {
            _ = try await pipeline.upload(
                items: [UploadInputItem(localURL: src, desiredFilename: "shot.png", sizeBytes: 3)],
                destination: dest,
                escapingMode: .terminalSafe
            )
            XCTFail("Expected SCP failure")
        } catch let error as PasteportError {
            XCTAssertEqual(error.stage, .upload)
            XCTAssertEqual(error.summary, "Remote disk is full")
        }

        let inbox = remoteHome.appendingPathComponent("pasteport-inbox", isDirectory: true)
        let contents = try FileManager.default.contentsOfDirectory(atPath: inbox.path)
        XCTAssertTrue(contents.isEmpty, "Expected partial temp file to be removed, found \(contents)")
    }

    func testProcessTimeoutTerminatesHungSubprocess() async throws {
        setenv("FAKE_SSH_MODE", "sleep", 1)
        let runner = ProcessCommandRunner()
        let spec = CommandSpec(executable: fakeSSH.path, arguments: ["--", "example-host", "/bin/sh"], timeout: 0.4)
        let start = Date()
        let result = try await runner.run(spec, onProgress: nil)
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertTrue(result.timedOut)
        XCTAssertLessThan(elapsed, 4.0)
    }

    func testMissingExecutableFailsPromptlyWithoutHanging() async {
        let runner = ProcessCommandRunner()
        let spec = CommandSpec(
            executable: sandbox.appendingPathComponent("does-not-exist").path,
            arguments: ["--", "example-host"],
            stdinData: Data("ignored".utf8),
            timeout: 5.0
        )
        let start = Date()
        do {
            _ = try await runner.run(spec, onProgress: nil)
            XCTFail("Expected launch error for missing executable")
        } catch let error as PasteportError {
            XCTAssertEqual(error.stage, .sshConnection)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 2.0)
    }

    private func writeExecutable(at url: URL, body: String) throws {
        try Data(body.utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: NSNumber(value: Int16(0o755))], ofItemAtPath: url.path)
    }
}
