import XCTest
@testable import Overture

/// Answers for a fixed set of paths, so the resolver's rules are tested as rules rather
/// than against whatever happens to exist on the machine running the tests.
private struct FixedPaths: PathExistenceChecking {
    let present: Set<String>
    func exists(_ path: String) -> Bool { present.contains(path) }
}

final class ProjectResolverTests: XCTestCase {
    private func resolver(_ paths: Set<String>, home: String = "/Users/dylan") -> ProjectResolver {
        ProjectResolver(checker: FixedPaths(present: paths), homeDirectory: home)
    }

    func testWorkingDirectoryThatIsTheProjectRoot() {
        let root = "/Users/dylan/Sites/Mint-Theory"
        let project = resolver([root + "/package.json"]).resolve(workingDirectory: root)

        XCTAssertEqual(project?.root, root)
        XCTAssertEqual(project?.marker, "package.json")
        XCTAssertEqual(project?.displayName, "Mint Theory")
    }

    func testClimbsOutOfASubfolder() {
        let root = "/Users/dylan/Sites/Mint-Theory"
        let project = resolver([root + "/package.json"])
            .resolve(workingDirectory: root + "/dist/assets")

        XCTAssertEqual(project?.root, root)
        XCTAssertEqual(project?.subfolderPath, "dist/assets")
    }

    func testNearestManifestWinsInsideAMonorepo() {
        let repo = "/Users/dylan/Sites/monorepo"
        let package = repo + "/packages/web"
        let project = resolver([repo + "/.git", package + "/package.json"])
            .resolve(workingDirectory: package)

        XCTAssertEqual(project?.root, package, "A package inside a repo is the project, not the whole repo")
    }

    func testGitIsABackstopWhenThereIsNoManifest() {
        let root = "/Users/dylan/Sites/plain-site"
        let project = resolver([root + "/.git"]).resolve(workingDirectory: root + "/public")

        XCTAssertEqual(project?.root, root)
        XCTAssertEqual(project?.marker, ".git")
    }

    func testHomeDirectoryIsNotAProject() {
        XCTAssertNil(
            resolver(["/Users/dylan/package.json"]).resolve(workingDirectory: "/Users/dylan"),
            "A server started from home has no project to name"
        )
    }

    func testFilesystemRootIsNotAProject() {
        XCTAssertNil(resolver(["/package.json"]).resolve(workingDirectory: "/"))
    }

    /// The false positive the first version produced: Homebrew's PostgreSQL data directory
    /// climbed to `/opt/homebrew`, which is a git repository, and PostgreSQL was labelled
    /// "Homebrew".
    func testHomebrewDataDirectoryIsNotAProject() {
        XCTAssertNil(
            resolver(["/opt/homebrew/.git"]).resolve(workingDirectory: "/opt/homebrew/var/postgresql@15")
        )
    }

    func testSystemAndLibraryPrefixesAreNotProjects() {
        let paths: Set<String> = [
            "/Library/.git", "/System/Library/package.json", "/usr/local/.git", "/var/tmp/package.json",
        ]
        for directory in ["/Library/WebServer", "/System/Library/CoreServices", "/usr/local/var/www", "/var/tmp"] {
            XCTAssertNil(
                resolver(paths).resolve(workingDirectory: directory),
                "\(directory) must never be reported as a project"
            )
        }
    }

    /// `NSTemporaryDirectory()` lives here, so this rule is also why the live test puts
    /// its throwaway project under `/private/tmp` instead.
    func testSystemTemporaryDirectoryIsNotAProject() {
        XCTAssertNil(
            resolver(["/var/folders/ab/xyz/T/package.json"])
                .resolve(workingDirectory: "/var/folders/ab/xyz/T")
        )
    }

    func testStopsClimbingRatherThanInventingAProject() {
        let deep = "/Users/dylan/a/b/c/d/e/f/g/h/i/j"
        XCTAssertNil(
            resolver(["/Users/dylan/a/package.json"]).resolve(workingDirectory: deep),
            "A root further than the climb limit is not something to guess at"
        )
    }

    func testRelativeOrEmptyWorkingDirectoryIsRejected() {
        XCTAssertNil(resolver([]).resolve(workingDirectory: ""))
        XCTAssertNil(resolver([]).resolve(workingDirectory: "relative/path"))
    }

    func testTrailingSlashIsIgnored() {
        let root = "/Users/dylan/Sites/Mint-Theory"
        let project = resolver([root + "/package.json"]).resolve(workingDirectory: root + "/")

        XCTAssertEqual(project?.root, root)
        XCTAssertFalse(project?.isServingFromSubfolder ?? true)
    }
}

final class ProjectLocationNamingTests: XCTestCase {
    private func name(forRoot root: String) -> String {
        ProjectLocation(root: root, workingDirectory: root, marker: ".git").displayName
    }

    func testPunctuationBecomesSpacesAndWordsAreCapitalized() {
        XCTAssertEqual(name(forRoot: "/x/Mint-Theory"), "Mint Theory")
        XCTAssertEqual(name(forRoot: "/x/mint_theory"), "Mint Theory")
        XCTAssertEqual(name(forRoot: "/x/mint-theory-site"), "Mint Theory Site")
    }

    func testInternalCapitalsAreKept() {
        XCTAssertEqual(name(forRoot: "/x/GymTracker"), "GymTracker")
        XCTAssertEqual(name(forRoot: "/x/MyAPIServer"), "MyAPIServer")
    }

    func testAbbreviatesHomeDirectory() {
        let root = NSHomeDirectory() + "/Sites/Mint-Theory"
        let project = ProjectLocation(root: root, workingDirectory: root, marker: ".git")

        XCTAssertEqual(project.abbreviatedRoot, "~/Sites/Mint-Theory")
    }

    func testSubfolderPathIsNilWhenServingFromTheRoot() {
        let root = "/x/site"
        XCTAssertNil(ProjectLocation(root: root, workingDirectory: root, marker: ".git").subfolderPath)
    }
}

final class LsofCwdParserTests: XCTestCase {
    func testParsesOneDirectoryPerProcess() {
        let output = """
        p7373
        fcwd
        n/Users/dylan/Sites/Mint-Theory
        p1476
        fcwd
        n/opt/homebrew/var/postgresql@15
        """

        let directories = LsofCwdParser.parse(output)

        XCTAssertEqual(directories.count, 2)
        XCTAssertEqual(directories[7373], "/Users/dylan/Sites/Mint-Theory")
        XCTAssertEqual(directories[1476], "/opt/homebrew/var/postgresql@15")
    }

    func testIgnoresDescriptorsThatAreNotTheWorkingDirectory() {
        let output = """
        p100
        ftxt
        n/usr/local/bin/node
        p101
        fcwd
        n/Users/dylan/Sites/app
        """

        let directories = LsofCwdParser.parse(output)

        XCTAssertNil(directories[100], "Only the cwd descriptor may become a project root")
        XCTAssertEqual(directories[101], "/Users/dylan/Sites/app")
    }

    func testIgnoresRelativeAndEmptyPathsAndJunk() {
        XCTAssertTrue(LsofCwdParser.parse("n/Users/dylan/orphan").isEmpty, "A path with no process block is skipped")
        XCTAssertTrue(LsofCwdParser.parse("p1\nfcwd\nnrelative").isEmpty)
        XCTAssertTrue(LsofCwdParser.parse("").isEmpty)
    }

    /// The reason this parses field output instead of columns: a path with spaces in it
    /// would shift a column split and produce a truncated project root.
    func testPathWithSpacesSurvivesIntact() {
        let directories = LsofCwdParser.parse("p5\nfcwd\nn/Users/dylan/My Projects/the site")

        XCTAssertEqual(directories[5], "/Users/dylan/My Projects/the site")
    }
}
