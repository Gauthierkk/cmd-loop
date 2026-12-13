import Foundation
import Testing
@testable import cmdloop

struct LaunchDManagerTests {
    private let manager = LaunchDManager.shared

    // MARK: - Managed plist generation

    @Test func testManagedPlistContainsLabelProgramAndSchedule() {
        let job = CronJob(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!,
            name: "Nightly sync",
            command: "echo hello",
            schedule: .calendar([CalendarInterval(minute: 0, hour: 2)]),
            backend: .launchd
        )

        let plist = manager.plistContent(for: job)

        #expect(plist.contains("<key>Label</key>"))
        #expect(plist.contains("com.cmdloop.11111111-1111-1111-1111-111111111111"))
        #expect(plist.contains("/bin/zsh"))
        #expect(plist.contains("<string>-l</string>"))
        #expect(plist.contains("<string>-c</string>"))
        #expect(plist.contains("echo hello"))
        #expect(plist.contains("<key>StartCalendarInterval</key>"))
        // Per-run redirection gives each launchd fire its own log file.
        #expect(plist.contains("run-$(date"))
    }

    // We deliberately don't use RunAtLoad (a scheduled job shouldn't fire on every
    // load) or StandardOutPath (per-run logging is handled by the wrapped command).
    @Test func testManagedPlistOmitsRunAtLoadAndStandardOutPath() {
        let job = CronJob(name: "j", command: "echo hi", schedule: .interval(300), backend: .launchd)
        let plist = manager.plistContent(for: job)
        #expect(!(plist.contains("RunAtLoad")))
        #expect(!(plist.contains("StandardOutPath")))
        #expect(!(plist.contains("StandardErrorPath")))
    }

    // MARK: - Adoption: extra-key preservation

    /// Round-trips an external plist's extra keys through `extractExtrasData` (what
    /// adoption stores on the job) → `plistDictionary` (what a sync writes).
    @Test func testExtractedExtrasSurviveIntoManagedPlist() {
        let external: [String: Any] = [
            "Label": "com.example.old",
            "ProgramArguments": ["/old/path"],
            "StartInterval": 999,
            "EnvironmentVariables": ["PATH": "/opt/bin"],
            "WorkingDirectory": "/tmp/work",
            "Nice": 5,
        ]
        let extras = manager.extractExtrasData(fromPlist: external)
        #expect(extras != nil, "agent carries extra keys, so data should not be nil")

        let job = CronJob(
            id: UUID(uuidString: "22222222-2222-2222-2222-222222222222")!,
            name: "Adopted", command: "run.sh",
            schedule: .interval(600), backend: .launchd, launchdExtrasData: extras
        )
        let dict = manager.plistDictionary(for: job)

        // cmdloop's three owned keys are rewritten (owned keys from the source are
        // not carried through)...
        #expect(dict["Label"] as? String == "com.cmdloop.22222222-2222-2222-2222-222222222222")
        #expect(dict["StartInterval"] as? Int == 600)
        let args = dict["ProgramArguments"] as? [String]
        #expect(args?.first == "/bin/zsh")
        #expect((args?.last ?? "").contains("run.sh"))
        // ...while every extra key the agent carried survives.
        #expect(dict["WorkingDirectory"] as? String == "/tmp/work")
        #expect(dict["Nice"] as? Int == 5)
        #expect((dict["EnvironmentVariables"] as? [String: String])?["PATH"] == "/opt/bin")
    }

    @Test func testExtractExtrasReturnsNilWhenAgentHasNoExtraKeys() {
        let external: [String: Any] = [
            "Label": "com.example.plain",
            "ProgramArguments": ["/bin/zsh", "-l", "-c", "echo hi"],
            "StartInterval": 300,
        ]
        #expect(manager.extractExtrasData(fromPlist: external) == nil)
    }

    @Test func testManagedPlistDropsStaleScheduleKeysFromStoredExtras() {
        // Stored extras accidentally include a schedule key; a schedule change to a
        // calendar interval must not leave the stale StartInterval behind.
        let extras = try? PropertyListSerialization.data(
            fromPropertyList: ["StartInterval": 300], format: .xml, options: 0)
        let job = CronJob(name: "j", command: "echo hi",
                          schedule: .calendar([CalendarInterval(hour: 3)]),
                          backend: .launchd, launchdExtrasData: extras)
        let dict = manager.plistDictionary(for: job)
        #expect(dict["StartInterval"] == nil, "stale interval key must not linger")
        #expect(dict["StartCalendarInterval"] != nil)
    }

    // MARK: - Schedule translation

    @Test func testCalendarScheduleRoundTripsThroughPlistKeys() {
        let schedule = JobSchedule.calendar([CalendarInterval(minute: 30, hour: 8, weekday: 1)])
        let dict = manager.scheduleDict(for: schedule)
        #expect(dict["StartCalendarInterval"] != nil)
        #expect(manager.schedule(fromPlist: dict) == schedule)
    }

    @Test func testIntervalScheduleRoundTripsThroughPlistKeys() {
        let schedule = JobSchedule.interval(300)
        let dict = manager.scheduleDict(for: schedule)
        #expect(dict["StartInterval"] as? Int == 300)
        #expect(manager.schedule(fromPlist: dict) == schedule)
    }

    @Test func testMultipleCalendarIntervalsUseAnArray() {
        let schedule = JobSchedule.calendar([
            CalendarInterval(hour: 8), CalendarInterval(hour: 20),
        ])
        let dict = manager.scheduleDict(for: schedule)
        #expect(dict["StartCalendarInterval"] is [[String: Int]])
        #expect(manager.schedule(fromPlist: dict) == schedule)
    }

    // MARK: - External agent parsing

    @Test func testExternalJobUnwrapsShellCommandAndSchedule() {
        let dict: [String: Any] = [
            "Label": "com.example.backup",
            "ProgramArguments": ["/bin/zsh", "-l", "-c", "backup.sh --now"],
            "StartInterval": 3600,
        ]
        let job = manager.externalJob(fromPlist: dict, fallbackLabel: "com.example.backup")
        #expect(job?.command == "backup.sh --now")
        #expect(job?.schedule == .interval(3600))
        #expect(job?.backend == .launchd)
        #expect(job?.source == .external)
    }

    @Test func testExternalJobJoinsRawProgramArguments() {
        let dict: [String: Any] = [
            "Label": "com.example.raw",
            "ProgramArguments": ["/usr/local/bin/tool", "--flag"],
            "StartInterval": 60,
        ]
        let job = manager.externalJob(fromPlist: dict, fallbackLabel: "com.example.raw")
        #expect(job?.command == "/usr/local/bin/tool --flag")
    }

    @Test func testExternalJobRejectsAgentsWithoutSchedule() {
        let dict: [String: Any] = [
            "Label": "com.example.daemon",
            "ProgramArguments": ["/usr/local/bin/tool"],
            "KeepAlive": true,
        ]
        #expect(manager.externalJob(fromPlist: dict, fallbackLabel: "com.example.daemon") == nil)
    }

    // MARK: - Noise filter

    @Test func testNoiseLabelsAreFiltered() {
        #expect(manager.isNoiseLabel("com.apple.something"))
        #expect(manager.isNoiseLabel("homebrew.mxcl.postgresql"))
        #expect(manager.isNoiseLabel("com.cmdloop.some-uuid")) // our own managed agents
        #expect(!(manager.isNoiseLabel("com.mycompany.backup")))
    }

    // MARK: - Editor round-trip guardrail

    @Test func testMultiDictCalendarIsNotEditable() {
        #expect(manager.isEditableSchedule(.calendar([CalendarInterval(hour: 8)])))
        #expect(manager.isEditableSchedule(.interval(300)))
        #expect(!(manager.isEditableSchedule(.calendar([
            CalendarInterval(hour: 8), CalendarInterval(hour: 20),
        ]))))
    }
}
