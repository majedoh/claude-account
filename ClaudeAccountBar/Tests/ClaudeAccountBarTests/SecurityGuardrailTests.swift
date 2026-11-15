import Foundation
import XCTest

final class SecurityGuardrailTests: XCTestCase {

    private var packageRootURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    func testSourcesContainZeroForbiddenPatterns() throws {
        let sourcesRoot = packageRootURL.appendingPathComponent("Sources/ClaudeAccountBar", isDirectory: true)
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: sourcesRoot.path),
            "Expected Sources/ClaudeAccountBar directory at \(sourcesRoot.path)"
        )

        let forbiddenPatterns = [
            "import Security",
            "import Network",
            "URLSession",
            "URLRequest",
            "NWConnection",
            "NWPathMonitor",
            "SecItem",
            "SecKeychain",
            "/usr/bin/security",
            "Claude Code-credentials",
            "api.anthropic.com",
            "sk-ant-oat",
            "sh -c",
            "zsh -c",
            "bash -c"
        ]

        guard let enumerator = FileManager.default.enumerator(
            at: sourcesRoot,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            XCTFail("Unable to enumerate \(sourcesRoot.path)")
            return
        }

        var swiftFiles: [URL] = []
        for case let fileURL as URL in enumerator {
            if fileURL.pathExtension == "swift" {
                swiftFiles.append(fileURL)
            }
        }

        XCTAssertFalse(swiftFiles.isEmpty, "Expected at least one .swift file under \(sourcesRoot.path)")

        for fileURL in swiftFiles.sorted(by: { $0.path < $1.path }) {
            let sourceText = try String(contentsOf: fileURL, encoding: .utf8)
            let relativePath = fileURL.path.replacingOccurrences(of: packageRootURL.path + "/", with: "")

            for pattern in forbiddenPatterns {
                XCTAssertFalse(
                    sourceText.contains(pattern),
                    "Security guardrail violation in \(relativePath): forbidden pattern '\(pattern)' found"
                )
            }
        }
    }

    func testEntitlementsDisableNetworkClientAndServer() throws {
        let entitlementsURL = packageRootURL.appendingPathComponent("ClaudeAccountBar.entitlements")
        let data = try Data(contentsOf: entitlementsURL)
        let rawPlist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)

        guard let entitlements = rawPlist as? [String: Any] else {
            XCTFail("Expected dictionary root in ClaudeAccountBar.entitlements")
            return
        }

        XCTAssertEqual(entitlements["com.apple.security.network.client"] as? Bool, false)
        XCTAssertEqual(entitlements["com.apple.security.network.server"] as? Bool, false)
    }

    func testInfoPlistConfiguresLSUIElement() throws {
        let infoPlistURL = packageRootURL.appendingPathComponent("Info.plist")
        let data = try Data(contentsOf: infoPlistURL)
        let rawPlist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)

        guard let infoPlist = rawPlist as? [String: Any] else {
            XCTFail("Expected dictionary root in Info.plist")
            return
        }

        XCTAssertEqual(infoPlist["LSUIElement"] as? Bool, true)
    }
}
