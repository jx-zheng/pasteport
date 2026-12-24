import XCTest
@testable import PasteportCore

final class SSHCommandBuilderTests: XCTestCase {
    private let builder = SSHCommandBuilder()

    func testTestConnectionCommandRespectsSecurityDefaults() throws {
        let dest = Destination(name: "Box", host: "example-host", username: "demo", port: 2222)
        let spec = try builder.testConnectionCommand(destination: dest)

        XCTAssertEqual(spec.executable, "/usr/bin/ssh")
        XCTAssertTrue(spec.arguments.contains("BatchMode=yes"))
        XCTAssertTrue(spec.arguments.contains("NumberOfPasswordPrompts=0"))
        XCTAssertFalse(spec.arguments.contains { $0.contains("StrictHostKeyChecking=no") })
        XCTAssertTrue(spec.arguments.contains("-p"))
        XCTAssertTrue(spec.arguments.contains("2222"))
        XCTAssertTrue(spec.arguments.contains("User=demo"))
        XCTAssertEqual(Array(spec.arguments.suffix(3)), ["--", "example-host", "/bin/sh"])
        let script = String(decoding: spec.stdinData ?? Data(), as: UTF8.self)
        XCTAssertTrue(script.contains(SSHCommandBuilder.okMarker))
    }

    func testSCPCommandUsesUppercasePortAndBracketsIPv6() throws {
        let dest = Destination(name: "IPv6 Box", host: "2001:db8::1", port: 2200)
        let spec = try builder.scpUploadCommand(
            destination: dest,
            localPath: "/tmp/local file.png",
            remoteTempPath: "/home/demo/inbox/.pasteport-tmp-abc.part"
        )
        XCTAssertEqual(spec.executable, "/usr/bin/scp")
        XCTAssertTrue(spec.arguments.contains("-P"))
        XCTAssertTrue(spec.arguments.contains("2200"))
        XCTAssertFalse(spec.arguments.contains("-p"))
        XCTAssertTrue(spec.arguments.contains("BatchMode=yes"))
        XCTAssertFalse(spec.arguments.contains { $0.contains("StrictHostKeyChecking=no") })
        XCTAssertEqual(
            Array(spec.arguments.suffix(3)),
            ["--", "/tmp/local file.png", "[2001:db8::1]:/home/demo/inbox/.pasteport-tmp-abc.part"]
        )
    }

    func testTildeDirectoryExpansionIsSafelyQuoted() {
        XCTAssertEqual(SSHCommandBuilder.posixRemoteDirExpression("~"), "\"$HOME\"")
        XCTAssertEqual(SSHCommandBuilder.posixRemoteDirExpression("~/pasteport-inbox"), "\"$HOME\"/'pasteport-inbox'")
        XCTAssertEqual(SSHCommandBuilder.posixRemoteDirExpression("~/my dir's drop"), "\"$HOME\"/'my dir'\\''s drop'")
        XCTAssertEqual(SSHCommandBuilder.posixRemoteDirExpression("/var/tmp/drop"), "'/var/tmp/drop'")
    }

    func testPrepareDirectoryCommandScriptContainsChecks() throws {
        let dest = Destination(name: "Box", host: "example-host", remoteDirectory: "~/my inbox")
        let spec = try builder.prepareRemoteDirectoryCommand(destination: dest)
        let script = String(decoding: spec.stdinData ?? Data(), as: UTF8.self)
        XCTAssertTrue(script.contains("dir=\"$HOME\"/'my inbox'"))
        XCTAssertTrue(script.contains("mkdir -p -- \"$dir\""))
        XCTAssertTrue(script.contains("pwd -P"))
        XCTAssertTrue(script.contains(SSHCommandBuilder.notWritableErrorMarker))
        XCTAssertTrue(script.contains(SSHCommandBuilder.dirMarkerPrefix))
    }

    func testFinalizeCommandUsesAtomicLinkAndNeverOverwrites() throws {
        let dest = Destination(name: "Box", host: "example-host")
        let spec = try builder.finalizeRemoteFileCommand(
            destination: dest,
            remoteDir: "/home/demo/pasteport-inbox",
            tempFilename: ".pasteport-tmp-abc.part",
            desiredFilename: "architecture-notes.pdf"
        )
        let script = String(decoding: spec.stdinData ?? Data(), as: UTF8.self)
        XCTAssertTrue(script.contains("ln -- \"$tmp_path\" \"$cand_path\""))
        XCTAssertTrue(script.contains("rm -f -- \"$tmp_path\""))
        XCTAssertTrue(script.contains("mv -n -- \"$tmp_path\" \"$cand_path\""))
        XCTAssertTrue(script.contains(SSHCommandBuilder.finalMarkerPrefix))
    }

    func testMarkerParserIgnoresMOTDNoise() {
        let stdout = """
        Welcome to example-host!
        Last login: Thu Dec 24 01:20:00 2026
        PASTEPORT_DIR:/home/demo/pasteport-inbox
        """
        XCTAssertEqual(
            SSHCommandBuilder.parseMarkedLine(prefix: SSHCommandBuilder.dirMarkerPrefix, from: stdout),
            "/home/demo/pasteport-inbox"
        )
        XCTAssertTrue(SSHCommandBuilder.containsMarker(SSHCommandBuilder.okMarker, in: "noise\nPASTEPORT_OK\n"))
        XCTAssertFalse(SSHCommandBuilder.containsMarker(SSHCommandBuilder.okMarker, in: "not PASTEPORT_OK here"))
    }
}
