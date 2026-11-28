import XCTest
@testable import Overture

final class FrameworkDetectorTests: XCTestCase {
    private let detector = FrameworkDetector()

    private func process(_ commandLine: String, name: String) -> SystemProcess {
        SystemProcess(
            pid: 1234,
            parentPID: 1,
            user: "dylan",
            cpuPercent: 1,
            residentMemoryBytes: 1024,
            uptime: 60,
            executablePath: "/usr/local/bin/\(name)",
            commandLine: commandLine
        )
    }

    private func port(_ number: Int, name: String = "node") -> ListeningPort {
        ListeningPort(port: number, address: "127.0.0.1", networkProtocol: .tcp, pid: 1234, processName: name)
    }

    func testRecognizesViteOverGenericNode() {
        let detected = detector.detect(
            process: process("/usr/local/bin/node /Users/dylan/site/node_modules/.bin/vite", name: "node"),
            port: port(5173)
        )
        XCTAssertEqual(detected, .vite)
    }

    func testRecognizesDatabasesByExecutableName() {
        XCTAssertEqual(
            detector.detect(process: process("/opt/homebrew/bin/postgres -D /opt/homebrew/var/postgres", name: "postgres"), port: port(5432, name: "postgres")),
            .postgres
        )
        XCTAssertEqual(
            detector.detect(process: process("/opt/homebrew/bin/redis-server 127.0.0.1:6379", name: "redis-server"), port: port(6379, name: "redis-server")),
            .redis
        )
    }

    func testFallsBackToNothingWhenUncertain() {
        let detected = detector.detect(
            process: process("/usr/bin/some-private-tool --serve", name: "some-private-tool"),
            port: port(9999, name: "some-private-tool")
        )
        XCTAssertNil(detected, "An unknown process must not be guessed at from its port")
    }

    func testPortAloneNeverIdentifiesAFramework() {
        let detected = detector.detect(
            process: process("/usr/bin/python3 /Users/dylan/thing.py", name: "python3"),
            port: port(5432)
        )
        XCTAssertNil(detected)
    }

    func testJavaWithoutSpringIsNotSpringBoot() {
        XCTAssertNil(detector.detect(process: process("/usr/bin/java -jar unrelated.jar", name: "java"), port: port(8080, name: "java")))
        XCTAssertEqual(
            detector.detect(process: process("/usr/bin/java -jar target/spring-boot-demo.jar", name: "java"), port: port(8080, name: "java")),
            .springBoot
        )
    }

    func testGenericNodeStillResolvesToNode() {
        XCTAssertEqual(
            detector.detect(process: process("/usr/local/bin/node server.js", name: "node"), port: port(4000)),
            .node
        )
    }
}
