import Foundation
import Testing
@testable import cmdloop

struct CrontabManagerTests {
    @Test func testReadableCrontabSplitsIntoLines() {
        let lines = CrontabManager.crontabLines(status: 0, output: "0 8 * * * echo hi\n", errorOutput: "")
        #expect(lines == ["0 8 * * * echo hi", ""])
    }

    @Test func testMissingCrontabIsEmptyNotFailure() {
        let lines = CrontabManager.crontabLines(
            status: 1, output: "", errorOutput: "crontab: no crontab for someone\n"
        )
        #expect(lines == [])
    }

    // A failed read must be nil, never an empty list: sync() would write the
    // empty list back and erase the user's other crontab entries.
    @Test func testFailedReadIsNil() {
        #expect(CrontabManager.crontabLines(status: 1, output: "", errorOutput: "crontab: permission denied\n") == nil)
        #expect(CrontabManager.crontabLines(status: 0, output: nil, errorOutput: "") == nil)
    }
}
