import XCTest
@testable import DevNest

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
    func testParsesAFullLine() {
        let line = "  4821   1 dylan  12.5  204800    01:02:03 /usr/local/bin/node /Users/dylan/app/server.js --port 3000"

        let process = PSOutputParser.parseLine(line, fileExists: { $0 == "/usr/local/bin/node" })

        XCTAssertEqual(process?.pid, 4821)
        XCTAssertEqual(process?.parentPID, 1)
        XCTAssertEqual(process?.user, "dylan")
        XCTAssertEqual(process?.cpuPercent, 12.5)
        XCTAssertEqual(process?.residentMemoryBytes, 204_800 * 1024)
        XCTAssertEqual(process?.uptime, 3723)
        XCTAssertEqual(process?.executablePath, "/usr/local/bin/node")
        XCTAssertEqual(process?.name, "node")
        XCTAssertEqual(process?.argumentsOnly, "/Users/dylan/app/server.js --port 3000")
    }

    func testResolvesAnExecutablePathContainingSpaces() {
        let line = "  900   1 dylan  0.0  1024    00:10 /Applications/My Dev Tool.app/Contents/MacOS/tool serve"
        let realPath = "/Applications/My Dev Tool.app/Contents/MacOS/tool"

        let process = PSOutputParser.parseLine(line, fileExists: { $0 == realPath })

        XCTAssertEqual(process?.executablePath, realPath)
        XCTAssertEqual(process?.argumentsOnly, "serve")
    }

    func testElapsedTimeFormats() {
        XCTAssertEqual(PSOutputParser.parseElapsedTime("12"), 12)
        XCTAssertEqual(PSOutputParser.parseElapsedTime("05:30"), 330)
        XCTAssertEqual(PSOutputParser.parseElapsedTime("01:02:03"), 3723)
        XCTAssertEqual(PSOutputParser.parseElapsedTime("2-03:04:05"), 183_845)
        XCTAssertNil(PSOutputParser.parseElapsedTime("nonsense"))
    }

    func testMalformedLinesAreDropped() {
        XCTAssertNil(PSOutputParser.parseLine("", fileExists: { _ in false }))
        XCTAssertNil(PSOutputParser.parseLine("1 2 3", fileExists: { _ in false }))
    }
}
