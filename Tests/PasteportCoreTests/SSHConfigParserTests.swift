import XCTest
@testable import PasteportCore

final class SSHConfigParserTests: XCTestCase {
    func testParsesLiteralHostAliasesAndIgnoresSensitiveDirectives() {
        let config = """
        # Example SSH configuration
        Host example-host build-box
            HostName 192.0.2.10
            User secretuser
            IdentityFile ~/.ssh/private_key_do_not_expose
            ProxyCommand nc -X connect %h %p

        Host=staging-box
            Port 2222

        Host *.example.com !excluded ?short host-%n -badalias
            User ignored

        Match host internal-* exec "test -f /tmp/flag"
            HostName 198.51.100.20
            IdentityFile ~/.ssh/other_key

        Host example-host lab-node # inline comment
            ForwardAgent no
        """

        let suggestions = SSHConfigParser.parse(content: config)
        XCTAssertEqual(suggestions.map(\.alias), ["example-host", "build-box", "staging-box", "lab-node"])
    }

    func testIgnoresWildcardOnlyAndEmptyConfigs() {
        let config = """
        Host *
            ServerAliveInterval 60
        """
        XCTAssertTrue(SSHConfigParser.parse(content: config).isEmpty)
        XCTAssertTrue(SSHConfigParser.parse(content: "").isEmpty)
    }
}
