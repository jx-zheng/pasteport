import XCTest
@testable import PasteportCore

final class DestinationValidationTests: XCTestCase {
    func testValidDestinationDefaults() throws {
        let dest = Destination(name: "Example Host", host: "example-host")
        XCTAssertEqual(dest.remoteDirectory, "~/pasteport-inbox")
        XCTAssertTrue(dest.isEnabled)
        XCTAssertNoThrow(try dest.validate())
        XCTAssertEqual(dest.endpointSummary, "example-host")
    }

    func testValidDestinationWithUserAndPort() throws {
        let dest = Destination(
            name: "Build Box",
            host: "build-box.example.ts.net",
            username: "builder",
            port: 2222,
            remoteDirectory: "/var/tmp/inbox"
        )
        XCTAssertNoThrow(try dest.validate())
        XCTAssertEqual(dest.endpointSummary, "builder@build-box.example.ts.net:2222")
    }

    func testRejectsEmptyFields() {
        XCTAssertThrowsError(try Destination(name: "   ", host: "example-host").validate()) { error in
            XCTAssertEqual(error as? DestinationValidationError, .emptyName)
        }
        XCTAssertThrowsError(try Destination(name: "Host", host: " ").validate()) { error in
            XCTAssertEqual(error as? DestinationValidationError, .emptyHost)
        }
        XCTAssertThrowsError(try Destination(name: "Host", host: "example-host", remoteDirectory: "").validate()) { error in
            XCTAssertEqual(error as? DestinationValidationError, .emptyRemoteDirectory)
        }
    }

    func testRejectsFlagInjectionInHostAndUsername() {
        XCTAssertThrowsError(try Destination(name: "Bad", host: "-oProxyCommand=id").validate())
        XCTAssertThrowsError(try Destination(name: "Bad", host: "example-host", username: "-root").validate())
        XCTAssertThrowsError(try Destination(name: "Bad", host: "example host").validate())
        XCTAssertThrowsError(try Destination(name: "Bad", host: "example-host\nfoo").validate())
    }

    func testRejectsInvalidUsernameCharacters() {
        XCTAssertThrowsError(try Destination(name: "Bad", host: "example-host", username: "a b").validate())
        XCTAssertThrowsError(try Destination(name: "Bad", host: "example-host", username: "user@host").validate())
        XCTAssertThrowsError(try Destination(name: "Bad", host: "example-host", username: "user:pw").validate())
    }

    func testRejectsInvalidPorts() {
        XCTAssertThrowsError(try Destination(name: "Bad", host: "example-host", port: 0).validate()) { error in
            XCTAssertEqual(error as? DestinationValidationError, .invalidPort(0))
        }
        XCTAssertThrowsError(try Destination(name: "Bad", host: "example-host", port: 65536).validate()) { error in
            XCTAssertEqual(error as? DestinationValidationError, .invalidPort(65536))
        }
        XCTAssertNoThrow(try Destination(name: "Min", host: "example-host", port: 1).validate())
        XCTAssertNoThrow(try Destination(name: "Max", host: "example-host", port: 65535).validate())
    }

    func testRejectsControlCharactersInRemoteDirectory() {
        XCTAssertThrowsError(try Destination(name: "Bad", host: "example-host", remoteDirectory: "~/inbox\nrm -rf /").validate())
        XCTAssertThrowsError(try Destination(name: "Bad", host: "example-host", remoteDirectory: "~/inbox\0x").validate())
    }

    func testNormalizationTrimsWhitespaceAndEmptyUsername() {
        let dest = Destination(name: " Box ", host: " example-host ", username: "   ", remoteDirectory: " ~/drop ")
        let norm = dest.normalized
        XCTAssertEqual(norm.name, "Box")
        XCTAssertEqual(norm.host, "example-host")
        XCTAssertNil(norm.username)
        XCTAssertEqual(norm.remoteDirectory, "~/drop")
    }
}
