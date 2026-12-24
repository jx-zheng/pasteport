import XCTest
@testable import PasteportCore

private actor MockCommandRunner: CommandRunning {
    var recordedSpecs: [CommandSpec] = []
    private var responses: [CommandResult]
    private var progressEvents: [[Double]]

    init(responses: [CommandResult], progressEvents: [[Double]] = []) {
        self.responses = responses
        self.progressEvents = progressEvents
    }

    func run(
        _ spec: CommandSpec,
        onProgress: (@Sendable (Double) -> Void)?
    ) async throws -> CommandResult {
        recordedSpecs.append(spec)
        if !progressEvents.isEmpty {
            let events = progressEvents.removeFirst()
            for fraction in events {
                onProgress?(fraction)
            }
        }
        guard !responses.isEmpty else {
            return CommandResult(exitCode: 0)
        }
        return responses.removeFirst()
    }
}

final class UploadPipelineTests: XCTestCase {
    private let dest = Destination(name: "Example Host", host: "example-host")

    func testSingleImageUploadAndProgress() async throws {
        let runner = MockCommandRunner(
            responses: [
                CommandResult(exitCode: 0, stdout: "PASTEPORT_DIR:/home/demo/pasteport-inbox\n"),
                CommandResult(exitCode: 0),
                CommandResult(exitCode: 0, stdout: "PASTEPORT_FINAL:/home/demo/pasteport-inbox/pasteport-2026-12-24-013000-a1b2c3.png\n")
            ],
            progressEvents: [[], [0.5, 1.0], []]
        )
        let pipeline = UploadPipeline(runner: runner, tokenGenerator: { "tok123" })
        let item = UploadInputItem(
            localURL: URL(fileURLWithPath: "/tmp/pasteport-2026-12-24-013000-a1b2c3.png"),
            desiredFilename: "pasteport-2026-12-24-013000-a1b2c3.png",
            sizeBytes: 245_000
        )

        let result = try await pipeline.upload(items: [item], destination: dest, escapingMode: .terminalSafe)
        XCTAssertEqual(result.remotePaths, ["/home/demo/pasteport-inbox/pasteport-2026-12-24-013000-a1b2c3.png"])
        XCTAssertEqual(result.formattedOutput, "/home/demo/pasteport-inbox/pasteport-2026-12-24-013000-a1b2c3.png")
        XCTAssertEqual(result.fileSummaries, ["pasteport-2026-12-24-013000-a1b2c3.png"])

        let specs = await runner.recordedSpecs
        XCTAssertEqual(specs.count, 3)
        XCTAssertEqual(specs[0].executable, "/usr/bin/ssh")
        XCTAssertEqual(specs[1].executable, "/usr/bin/scp")
        XCTAssertTrue(specs[1].arguments.last?.hasSuffix("/.pasteport-tmp-tok123.part") == true)
        XCTAssertEqual(specs[2].executable, "/usr/bin/ssh")
    }

    func testMultiFileUploadWithCollisionRenameAndEscaping() async throws {
        let runner = MockCommandRunner(responses: [
            CommandResult(exitCode: 0, stdout: "PASTEPORT_DIR:/home/demo/pasteport-inbox\n"),
            CommandResult(exitCode: 0),
            CommandResult(exitCode: 0, stdout: "PASTEPORT_FINAL:/home/demo/pasteport-inbox/architecture-notes-1.pdf\n"),
            CommandResult(exitCode: 0),
            CommandResult(exitCode: 0, stdout: "PASTEPORT_FINAL:/home/demo/pasteport-inbox/my notes.txt\n")
        ])
        let pipeline = UploadPipeline(runner: runner, tokenGenerator: { "tok" })
        let items = [
            UploadInputItem(localURL: URL(fileURLWithPath: "/tmp/architecture-notes.pdf"), desiredFilename: "architecture-notes.pdf", sizeBytes: 120_000),
            UploadInputItem(localURL: URL(fileURLWithPath: "/tmp/my notes.txt"), desiredFilename: "my notes.txt", sizeBytes: 4_000)
        ]

        let result = try await pipeline.upload(items: items, destination: dest, escapingMode: .terminalSafe)
        XCTAssertEqual(
            result.formattedOutput,
            "/home/demo/pasteport-inbox/architecture-notes-1.pdf '/home/demo/pasteport-inbox/my notes.txt'"
        )
        XCTAssertEqual(result.totalBytes, 124_000)
    }

    func testUploadFailureTriggersRemoteTempCleanup() async {
        let runner = MockCommandRunner(responses: [
            CommandResult(exitCode: 0, stdout: "PASTEPORT_DIR:/home/demo/pasteport-inbox\n"),
            CommandResult(exitCode: 1, stderr: "scp: write failed: No space left on device"),
            CommandResult(exitCode: 0) // cleanup
        ])
        let pipeline = UploadPipeline(runner: runner, tokenGenerator: { "deadbeef" })
        let item = UploadInputItem(localURL: URL(fileURLWithPath: "/tmp/a.png"), desiredFilename: "a.png", sizeBytes: 100)

        do {
            _ = try await pipeline.upload(items: [item], destination: dest, escapingMode: .terminalSafe)
            XCTFail("Expected upload to fail")
        } catch let error as PasteportError {
            XCTAssertEqual(error.stage, .upload)
            XCTAssertEqual(error.summary, "Remote disk is full")
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }

        let specs = await runner.recordedSpecs
        XCTAssertEqual(specs.count, 3)
        let cleanupScript = String(decoding: specs[2].stdinData ?? Data(), as: UTF8.self)
        XCTAssertTrue(cleanupScript.contains("rm -f -- '/home/demo/pasteport-inbox/.pasteport-tmp-deadbeef.part'"))
    }

    func testRenameFailureTriggersRemoteTempCleanup() async {
        let runner = MockCommandRunner(responses: [
            CommandResult(exitCode: 0, stdout: "PASTEPORT_DIR:/home/demo/pasteport-inbox\n"),
            CommandResult(exitCode: 0),
            CommandResult(exitCode: 1, stderr: "Permission denied"),
            CommandResult(exitCode: 0)
        ])
        let pipeline = UploadPipeline(runner: runner, tokenGenerator: { "renamefail" })
        let item = UploadInputItem(localURL: URL(fileURLWithPath: "/tmp/a.png"), desiredFilename: "a.png", sizeBytes: 100)

        do {
            _ = try await pipeline.upload(items: [item], destination: dest, escapingMode: .terminalSafe)
            XCTFail("Expected finalize to fail")
        } catch let error as PasteportError {
            XCTAssertEqual(error.stage, .rename)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        let specs = await runner.recordedSpecs
        XCTAssertEqual(specs.count, 4)
        let cleanupScript = String(decoding: specs[3].stdinData ?? Data(), as: UTF8.self)
        XCTAssertTrue(cleanupScript.contains(".pasteport-tmp-renamefail.part"))
    }

    func testTestConnectionVerifiesMarker() async throws {
        let okRunner = MockCommandRunner(responses: [
            CommandResult(exitCode: 0, stdout: "Welcome\nPASTEPORT_OK\n")
        ])
        try await UploadPipeline(runner: okRunner).testConnection(destination: dest)

        let badRunner = MockCommandRunner(responses: [
            CommandResult(exitCode: 0, stdout: "No marker here\n")
        ])
        do {
            try await UploadPipeline(runner: badRunner).testConnection(destination: dest)
            XCTFail("Expected marker check failure")
        } catch let error as PasteportError {
            XCTAssertEqual(error.stage, .sshConnection)
        }
    }

    func testSCPProgressParserHandlesValidAndNonTTYOutput() {
        XCTAssertEqual(SCPProgressParser.parseFraction(from: "file.png  42%  1.2MB 500KB/s"), 0.42)
        XCTAssertEqual(SCPProgressParser.parseFraction(from: "file.png  10%\rfile.png 100% 2.0MB"), 1.0)
        XCTAssertNil(SCPProgressParser.parseFraction(from: "connecting to example-host"))
        XCTAssertNil(SCPProgressParser.parseFraction(from: "report50%.png"))
    }
}
