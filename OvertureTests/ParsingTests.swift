import XCTest
@testable import Overture

final class LsofFieldParserTests: XCTestCase {
    func testParsesProcessBlocksAndSockets() {
        let output = """
        p42831
        cnode
        PTCP
        n127.0.0.1:5173
        PTCP
        n[::1]:5173
        p512
        cpostgres
        PTCP
        n*:5432
        """

        let ports = LsofFieldParser.parse(output)

        XCTAssertEqual(ports.count, 3)
        XCTAssertEqual(ports[0].pid, 42831)
        XCTAssertEqual(ports[0].processName, "node")
        XCTAssertEqual(ports[0].port, 5173)
        XCTAssertEqual(ports[0].address, "127.0.0.1")
        XCTAssertEqual(ports[1].address, "::1", "Bracketed IPv6 addresses lose their brackets")
        XCTAssertEqual(ports[2].pid, 512)
        XCTAssertEqual(ports[2].address, "*")
        XCTAssertEqual(ports[2].port, 5432)
    }

    func testIgnoresConnectedSocketsAndJunk() {
        XCTAssertNil(LsofFieldParser.parseEndpoint("127.0.0.1:52344->140.82.113.3:443"))
        XCTAssertNil(LsofFieldParser.parseEndpoint("127.0.0.1:notaport"))
        XCTAssertNil(LsofFieldParser.parseEndpoint("127.0.0.1:99999"))
        XCTAssertNil(LsofFieldParser.parseEndpoint("no-colon-here"))
    }

    func testSocketWithoutAProcessBlockIsSkipped() {
        XCTAssertTrue(LsofFieldParser.parse("n127.0.0.1:3000").isEmpty)
    }
}

final class PSOutputParserTests: XCTestCase {
    func testParsesTheDetailPass() {
        let line = "  4821   1  4800 dylan  12.5  204800    01:02:03 /Users/dylan/.nvm/versions/node/v20.19.0/bin/node"

        let row = PSOutputParser.parseRow(line)

        XCTAssertEqual(row?.pid, 4821)
        XCTAssertEqual(row?.parentPID, 1)
        XCTAssertEqual(row?.processGroup, 4800, "A child of a service carries the group its leader started")
        XCTAssertEqual(row?.user, "dylan")
        XCTAssertEqual(row?.cpuPercent, 12.5)
        XCTAssertEqual(row?.residentMemoryBytes, 204_800 * 1024)
        XCTAssertEqual(row?.uptime, 3723)
        XCTAssertEqual(row?.executablePath, "/Users/dylan/.nvm/versions/node/v20.19.0/bin/node")
    }

    func testAnExecutablePathContainingSpacesSurvives() {
        let line = "  900   1  900 dylan  0.0  1024    00:10 /Applications/OneDrive.app/Contents/MacOS/OneDrive Sync Service"
        XCTAssertEqual(
            PSOutputParser.parseRow(line)?.executablePath,
            "/Applications/OneDrive.app/Contents/MacOS/OneDrive Sync Service"
        )
    }

    func testMergeJoinsTheTwoPasses() {
        let rows = PSOutputParser.parseRows("  4821   1  4821 dylan  1.0  1024    00:30 /opt/homebrew/bin/node")
        let commandLines = PSOutputParser.parseCommandLines("  4821 node /Users/dylan/app/node_modules/.bin/vite")

        let processes = PSOutputParser.merge(rows: rows, commandLines: commandLines)
        let process = processes[4821]

        XCTAssertEqual(process?.executablePath, "/opt/homebrew/bin/node", "comm is the real path, not argv zero")
        XCTAssertEqual(process?.commandLine, "node /Users/dylan/app/node_modules/.bin/vite")
        XCTAssertEqual(process?.name, "node")
        XCTAssertEqual(process?.processGroup, 4821)
    }

    func testAProcessMissingItsCommandLineFallsBackToItsPath() {
        let rows = PSOutputParser.parseRows("  77   1  77 dylan  0.0  512    00:01 /usr/bin/whatever")
        let processes = PSOutputParser.merge(rows: rows, commandLines: [:])
        XCTAssertEqual(processes[77]?.commandLine, "/usr/bin/whatever")
    }

    func testTheResolverOnlyFillsInNonAbsolutePaths() async throws {
        struct StubRunner: CommandRunning {
            func run(_ command: Command) async throws -> CommandResult {
                let isDetailPass = command.arguments.contains { $0.contains("comm=") }
                let output = isDetailPass
                    ? "  10   1  10 dylan  0.0  1024    00:30 node\n  11   1  11 dylan  0.0  1024    00:30 /opt/homebrew/bin/postgres"
                    : "  10 node server.js\n  11 /opt/homebrew/bin/postgres -D /data"
                return CommandResult(exitCode: 0, standardOutput: output, standardError: "")
            }
        }
        struct StubResolver: ProcessPathResolving {
            func path(for pid: Int32) -> String? { "/resolved/by/libproc/\(pid)" }
        }

        let processes = try await PSProcessInspector(runner: StubRunner(), pathResolver: StubResolver())
            .runningProcesses()

        XCTAssertEqual(processes[10]?.executablePath, "/resolved/by/libproc/10", "A bare name must be resolved")
        XCTAssertEqual(processes[11]?.executablePath, "/opt/homebrew/bin/postgres", "An absolute path is left alone")
    }

    func testElapsedTimeFormats() {
        XCTAssertEqual(PSOutputParser.parseElapsedTime("12"), 12)
        XCTAssertEqual(PSOutputParser.parseElapsedTime("05:30"), 330)
        XCTAssertEqual(PSOutputParser.parseElapsedTime("01:02:03"), 3723)
        XCTAssertEqual(PSOutputParser.parseElapsedTime("2-03:04:05"), 183_845)
        XCTAssertNil(PSOutputParser.parseElapsedTime("nonsense"))
    }

    func testMalformedLinesAreDropped() {
        XCTAssertNil(PSOutputParser.parseRow(""))
        XCTAssertNil(PSOutputParser.parseRow("1 2 3"))
        XCTAssertTrue(PSOutputParser.parseCommandLines("notapid something").isEmpty)
    }
}
