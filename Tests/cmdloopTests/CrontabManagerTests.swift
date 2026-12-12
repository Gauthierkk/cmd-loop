import XCTest
@testable import cmdloop

final class CrontabManagerTests: XCTestCase {
    func testReadableCrontabSplitsIntoLines() {
        let lines = CrontabManager.crontabLines(status: 0, output: "0 8 * * * echo hi\n", errorOutput: "")
        XCTAssertEqual(lines, ["0 8 * * * echo hi", ""])
    }

    func testMissingCrontabIsEmptyNotFailure() {
        let lines = CrontabManager.crontabLines(
            status: 1, output: "", errorOutput: "crontab: no crontab for someone\n"
        )
        XCTAssertEqual(lines, [])
    }

    // A failed read must be nil, never an empty list: sync() would write the
    // empty list back and erase the user's other crontab entries.
    func testFailedReadIsNil() {
        XCTAssertNil(CrontabManager.crontabLines(status: 1, output: "", errorOutput: "crontab: permission denied\n"))
        XCTAssertNil(CrontabManager.crontabLines(status: 0, output: nil, errorOutput: ""))
    }
}
