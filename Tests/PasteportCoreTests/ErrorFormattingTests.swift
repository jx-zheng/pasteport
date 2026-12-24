import XCTest
@testable import PasteportCore

final class ErrorFormattingTests: XCTestCase {
    private let dest = Destination(name: "Example", host: "example-host", remoteDirectory: "~/pasteport-inbox")

    func testHostKeyFailureInstructsTerminalVerification() {
        let err = ErrorFormatting.classifySubprocessFailure(
            stage: .sshConnection,
            destination: dest,
            exitCode: 255,
            stderr: "Host key verification failed.",
            timedOut: false,
            cancelled: false
        )
        XCTAssertEqual(err.stage, .sshConnection)
        XCTAssertEqual(err.summary, "Host key not verified")
        XCTAssertTrue(err.detail.contains("ssh example-host"))
        XCTAssertFalse(err.detail.contains("StrictHostKeyChecking=no"))
    }

    func testAuthFailureMentionsBatchMode() {
        let err = ErrorFormatting.classifySubprocessFailure(
            stage: .sshConnection,
            destination: dest,
            exitCode: 255,
            stderr: "demo@example-host: Permission denied (publickey,password).",
            timedOut: false,
            cancelled: false
        )
        XCTAssertEqual(err.summary, "SSH authentication failed")
        XCTAssertTrue(err.detail.contains("BatchMode"))
    }

    func testOfflineAndUnresolvedHostErrors() {
        let unresolved = ErrorFormatting.classifySubprocessFailure(
            stage: .remoteDirectory,
            destination: dest,
            exitCode: 255,
            stderr: "ssh: Could not resolve hostname example-host: nodename nor servname provided",
            timedOut: false,
            cancelled: false
        )
        XCTAssertEqual(unresolved.summary, "Host could not be resolved")

        let unreachable = ErrorFormatting.classifySubprocessFailure(
            stage: .upload,
            destination: dest,
            exitCode: 1,
            stderr: "ssh: connect to host example-host port 22: Operation timed out",
            timedOut: false,
            cancelled: false
        )
        XCTAssertEqual(unreachable.summary, "Cannot reach example-host")
        XCTAssertTrue(unreachable.detail.contains("Tailscale"))
    }

    func testDiskFullAndNotWritableErrors() {
        let full = ErrorFormatting.classifySubprocessFailure(
            stage: .upload,
            destination: dest,
            exitCode: 1,
            stderr: "scp: write failed: No space left on device",
            timedOut: false,
            cancelled: false
        )
        XCTAssertEqual(full.summary, "Remote disk is full")

        let unwritable = ErrorFormatting.classifySubprocessFailure(
            stage: .remoteDirectory,
            destination: dest,
            exitCode: 73,
            stderr: SSHCommandBuilder.notWritableErrorMarker,
            timedOut: false,
            cancelled: false
        )
        XCTAssertEqual(unwritable.summary, "Remote folder is not writable")
    }

    func testTimeoutAndCancelledFlags() {
        let timeout = ErrorFormatting.classifySubprocessFailure(
            stage: .upload,
            destination: dest,
            exitCode: -1,
            stderr: "",
            timedOut: true,
            cancelled: false
        )
        XCTAssertEqual(timeout.summary, "Timed out")
        XCTAssertFalse(timeout.isCancelled)

        let cancelled = ErrorFormatting.classifySubprocessFailure(
            stage: .upload,
            destination: dest,
            exitCode: -1,
            stderr: "",
            timedOut: false,
            cancelled: true
        )
        XCTAssertTrue(cancelled.isCancelled)
    }

    func testSanitizeDiagnosticTruncatesLongOutput() {
        let longText = String(repeating: "x", count: 500)
        let sanitized = ErrorFormatting.sanitizeDiagnostic(longText, maxCharacters: 120)
        XCTAssertEqual(sanitized.count, 120)
        XCTAssertTrue(sanitized.hasSuffix("…"))
    }
}
