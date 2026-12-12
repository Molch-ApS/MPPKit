// MPPKit: Microsoft Project (.mpp) files in Swift
// Copyright (C) 2026 Henrik Petersen
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU Affero General Public License version 3 as
// published by the Free Software Foundation. It is distributed WITHOUT ANY
// WARRANTY; see the LICENSE file for details. https://mppstudio.com
//
// SPDX-License-Identifier: AGPL-3.0-only

import XCTest
import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
@testable import MPPModel
import MPP14
import MPPKit

/// Microsoft Project XML: what goes out comes back.
final class MSPDITests: XCTestCase {
    private func assertRoundTrip(_ p: Project, file: StaticString = #filePath, line: UInt = #line) throws {
        let back = try MSPDI.project(from: MSPDI.data(p))
        XCTAssertEqual(back.title, p.title, file: file, line: line)
        XCTAssertEqual(back.tasks.count, p.tasks.count, file: file, line: line)
        for (a, b) in zip(p.tasks, back.tasks) {
            XCTAssertEqual(a.uid, b.uid, file: file, line: line)
            XCTAssertEqual(a.name, b.name, file: file, line: line)
            XCTAssertEqual(a.outlineLevel, b.outlineLevel, "\(a.name)", file: file, line: line)
            XCTAssertEqual(a.parentUID, b.parentUID, "\(a.name)", file: file, line: line)
            XCTAssertEqual(a.start, b.start, "\(a.name)", file: file, line: line)
            XCTAssertEqual(a.finish, b.finish, "\(a.name)", file: file, line: line)
            XCTAssertEqual(a.durationDays, b.durationDays, accuracy: 0.001, "\(a.name)", file: file, line: line)
            XCTAssertEqual(a.durationUnits, b.durationUnits, "\(a.name)", file: file, line: line)
            XCTAssertEqual(a.constraint, b.constraint, "\(a.name)", file: file, line: line)
            XCTAssertEqual(a.constraintDate, b.constraintDate, "\(a.name)", file: file, line: line)
            XCTAssertEqual(a.deadline, b.deadline, "\(a.name)", file: file, line: line)
            XCTAssertEqual(a.percentComplete, b.percentComplete, "\(a.name)", file: file, line: line)
            XCTAssertEqual(a.manual, b.manual, "\(a.name)", file: file, line: line)
            XCTAssertEqual(a.text, b.text, "\(a.name)", file: file, line: line)
            XCTAssertEqual(a.baselines[0]?.start, b.baselines[0]?.start, "\(a.name)", file: file, line: line)
        }
        XCTAssertEqual(Set(p.relations.map { "\($0.predUID)>\($0.succUID) \($0.type) \($0.lagUnits)" }),
                       Set(back.relations.map { "\($0.predUID)>\($0.succUID) \($0.type) \($0.lagUnits)" }), file: file, line: line)
        for (a, b) in zip(p.relations.sorted { ($0.predUID, $0.succUID) < ($1.predUID, $1.succUID) },
                          back.relations.sorted { ($0.predUID, $0.succUID) < ($1.predUID, $1.succUID) }) {
            XCTAssertEqual(a.lagDays, b.lagDays, accuracy: 0.001, file: file, line: line)
        }
        XCTAssertEqual(back.resources.map(\.name), p.resources.map(\.name), file: file, line: line)
        XCTAssertEqual(back.assignments.count, p.assignments.count, file: file, line: line)
        XCTAssertEqual(back.calendar?.exceptions, p.calendar?.exceptions, file: file, line: line)
        XCTAssertEqual(back.calendar?.workWeeks, p.calendar?.workWeeks, file: file, line: line)
        XCTAssertEqual(back.fieldAliases, p.fieldAliases, file: file, line: line)
        // Same plan, same schedule.
        var x = p, y = back
        try Scheduler.schedule(&x)
        try Scheduler.schedule(&y)
        XCTAssertEqual(x.tasks.map(\.finish), y.tasks.map(\.finish), file: file, line: line)
    }

    func testSampleProjectRoundTrips() throws {
        var p = SampleProject.make()
        p.fieldAliases["text1"] = "Area"
        p.tasks[3].text[1] = "Level 3"
        p.tasks[4].deadline = MPPTime.date(2026, 3, 20, 17)
        p.relations[0].lagUnits = "ed"
        p.calendar?.exceptions.append(CalendarException(start: MPPTime.date(2026, 5, 2), name: "Saturday", working: [480...720]))
        try assertRoundTrip(p)
    }

    func testProjectSavedFileRoundTrips() throws {
        let p = try MPP14File(bytes: Fixture.bytes()).readProject()
        try assertRoundTrip(p)
    }

    func testDurationText() {
        XCTAssertEqual(MSPDI.duration(minutes: 480), "PT8H0M0S")
        XCTAssertEqual(MSPDI.parseDuration("PT8H30M0S"), 510)
        XCTAssertEqual(MSPDI.parseDuration("-PT2H0M0S"), -120)
        XCTAssertEqual(MSPDI.textFieldID(1), 188_743_731)
        XCTAssertEqual(MSPDI.textNumber(188_744_016), 30)
    }

    // MARK: Project options and levelling fields (#1140)

    /// Every option away from its default, and every new field set on a task,
    /// a resource and an assignment, in one plan written and read back.
    private func fullPlan() -> Project {
        var p = Project(title: "Options", start: MPPTime.date(2026, 3, 2, 8))
        p.calendar = ProjectCalendar(name: "Standard")
        p.honorsConstraintDates = false
        p.splitsInProgressTasks = false
        p.multipleCriticalPaths = true
        p.criticalSlackDays = 3

        var o = ProjectOptions()
        o.schedulesFromStart = false
        o.firstWeekday = 1
        o.fiscalYearStartMonth = 4
        o.fiscalYearNamedByStart = true
        o.currencyPosition = .after
        o.currencyDigits = 0
        o.defaultTaskType = .fixedDuration
        o.newTasksEffortDriven = true
        o.newTasksEstimated = false
        o.newTasksManual = false
        o.durationUnit = .weeks
        o.workUnit = .minutes
        o.autolinksTasks = false
        o.earnedValueMethod = .physicalPercentComplete
        o.earnedValueBaseline = 2
        o.calculatesActualCosts = false
        o.spreadsActualCostToStatusDate = true
        o.showsProjectSummaryTask = true
        p.options = o

        var t = ProjectTask(uid: 1, name: "Task 1")
        t.durationDays = 5
        t.active = false
        t.earlyStart = MPPTime.date(2026, 3, 2, 8)
        t.earlyFinish = MPPTime.date(2026, 3, 6, 17)
        t.levelAssignments = false
        t.levelingCanSplit = false
        t.levelingDelay = 4320
        t.levelingDelayUnits = "ed"
        t.preleveledStart = MPPTime.date(2026, 2, 25, 8)
        t.preleveledFinish = MPPTime.date(2026, 3, 3, 17)
        p.tasks = [t]

        var r = Resource(uid: 1, name: "Worker")
        r.canLevel = false
        r.bookingType = .proposed
        p.resources = [r]

        var a = Assignment(taskUID: 1, resourceUID: 1)
        a.levelingDelay = 960
        p.assignments = [a]
        return p
    }

    func testOptionsAndFieldsRoundTrip() throws {
        let p = fullPlan()
        let data = MSPDI.data(p)
        let back = try MSPDI.project(from: data)

        // MSPDI has no project-summary-task setting: Project keeps it in the
        // .mpp view, not in the XML.
        var expected = p.options
        expected.showsProjectSummaryTask = nil
        XCTAssertEqual(back.options, expected)
        XCTAssertFalse(back.honorsConstraintDates)
        XCTAssertFalse(back.splitsInProgressTasks)
        XCTAssertTrue(back.multipleCriticalPaths)
        XCTAssertEqual(back.criticalSlackDays, 3)

        let t = try XCTUnwrap(back.task(uid: 1))
        XCTAssertFalse(t.active)
        XCTAssertEqual(t.earlyStart, MPPTime.date(2026, 3, 2, 8))
        XCTAssertEqual(t.earlyFinish, MPPTime.date(2026, 3, 6, 17))
        XCTAssertFalse(t.levelAssignments)
        XCTAssertFalse(t.levelingCanSplit)
        XCTAssertEqual(t.levelingDelay, 4320)
        XCTAssertEqual(t.levelingDelayUnits, "ed")
        XCTAssertEqual(t.preleveledStart, MPPTime.date(2026, 2, 25, 8))
        XCTAssertEqual(t.preleveledFinish, MPPTime.date(2026, 3, 3, 17))

        let r = try XCTUnwrap(back.resource(uid: 1))
        XCTAssertFalse(r.canLevel)
        XCTAssertEqual(r.bookingType, .proposed)

        let a = try XCTUnwrap(back.assignments.first { $0.taskUID == 1 && $0.resourceUID == 1 })
        XCTAssertEqual(a.levelingDelay, 960)

        // The encodings Project reads: FYStartDate is a month number,
        // WorkFormat uses 1...5, HonorConstraints is inverted, the default
        // earned value method is DefaultTaskEVMethod, and a levelling delay
        // is a count in its format's unit.
        let root = try XMLTree.parse(data)
        XCTAssertEqual(root["FYStartDate"], "4")
        XCTAssertEqual(root["WorkFormat"], "1")
        XCTAssertEqual(root["HonorConstraints"], "1")
        XCTAssertEqual(root["DefaultTaskEVMethod"], "1")
        XCTAssertNil(root.child("EarnedValueMethod"))
        XCTAssertNil(root.child("ShowProjectSummaryTask"))
        XCTAssertEqual(root["NewTasksAreManual"], "0")
        let task = try XCTUnwrap(root.child("Tasks")?.children("Task").first)
        XCTAssertEqual(task["LevelingDelay"], "3")
        XCTAssertEqual(task["LevelingDelayFormat"], "8")
        let assignment = try XCTUnwrap(root.child("Assignments")?.children("Assignment").first)
        XCTAssertEqual(assignment["LevelingDelay"], "2")
        XCTAssertEqual(assignment["LevelingDelayFormat"], "7")
    }

    /// A plan with nothing set writes no new elements: `ScheduleFromStart` and
    /// the scheduling options on the project, and the task, resource and
    /// assignment fields with a schema default.
    func testNothingSetWritesOnlyDefaults() throws {
        var p = Project(title: "Blank", start: MPPTime.date(2026, 3, 2, 8))
        p.calendar = ProjectCalendar(name: "Standard")
        p.tasks = [ProjectTask(uid: 1, name: "Task 1")]
        p.resources = [Resource(uid: 1, name: "Worker")]
        p.assignments = [Assignment(taskUID: 1, resourceUID: 1)]

        let root = try XMLTree.parse(MSPDI.data(p))
        XCTAssertEqual(root["ScheduleFromStart"], "1")
        XCTAssertEqual(root["HonorConstraints"], "0")
        XCTAssertEqual(root["MultipleCriticalPaths"], "0")
        XCTAssertEqual(root["CriticalSlackLimit"], "0")
        XCTAssertEqual(root["SplitsInProgressTasks"], "1")
        // Project writes this one even when it is false: absent means manual.
        XCTAssertEqual(root["NewTasksAreManual"], "0")
        for absent in ["WeekStartDay", "FYStartDate", "FiscalYearStart", "CurrencySymbolPosition",
                       "CurrencyDigits", "DefaultTaskType", "NewTasksEffortDriven", "NewTasksEstimated",
                       "DurationFormat", "WorkFormat", "Autolink", "EarnedValueMethod", "DefaultTaskEVMethod",
                       "BaselineForEarnedValue", "ActualsInSync", "SpreadActualCost",
                       "ShowProjectSummaryTask"] {
            XCTAssertNil(root.child(absent), absent)
        }

        let task = try XCTUnwrap(root.child("Tasks")?.children("Task").first)
        XCTAssertEqual(task["Active"], "1")
        XCTAssertEqual(task["LevelAssignments"], "1")
        XCTAssertEqual(task["LevelingCanSplit"], "1")
        XCTAssertEqual(task["LevelingDelay"], "0")
        XCTAssertEqual(task["LevelingDelayFormat"], "8")
        XCTAssertNil(task["EarlyStart"])
        XCTAssertNil(task["PreLeveledStart"])

        let resource = try XCTUnwrap(root.child("Resources")?.children("Resource").first)
        XCTAssertEqual(resource["CanLevel"], "1")
        XCTAssertEqual(resource["BookingType"], "0")

        let assignment = try XCTUnwrap(root.child("Assignments")?.children("Assignment").first)
        XCTAssertEqual(assignment["LevelingDelay"], "0")
        XCTAssertEqual(assignment["LevelingDelayFormat"], "7")
    }

    /// The full plan, written through the public API to a temporary folder for
    /// the lab to open in Microsoft Project.
    func testWritesFullPlanToXMLFile() throws {
        let p = fullPlan()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("mspdi-options.xml")
        try MSPDI.data(p).write(to: url)
        let back = try MSPDI.project(from: Data(contentsOf: url))
        var expected = p.options
        expected.showsProjectSummaryTask = nil
        XCTAssertEqual(back.title, p.title)
        XCTAssertEqual(back.options, expected)
    }

    // MARK: Plain Swift instead of Foundation's formatters and XMLParser (WebAssembly build)

    /// Dates: the same text as DateFormatter wrote, and read back, from 1601 to 2400.
    func testDatesMatchDateFormatter() {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        var rng = SystemRandomNumberGenerator()
        var samples: [TimeInterval] = [0, -1, 86_399, 86_400, -86_400, 951_782_400, 4_107_542_399, -11_644_473_600, 13_569_465_599]
        for _ in 0..<5000 { samples.append(TimeInterval(Int.random(in: -11_644_473_600...13_569_465_599, using: &rng))) }
        samples += [1.5, -0.25, 59.999]
        for t in samples {
            let d = Date(timeIntervalSince1970: t)
            XCTAssertEqual(MSPDI.date(d), f.string(from: d), "\(t)")
            let whole = Date(timeIntervalSince1970: t.rounded(.down))
            XCTAssertEqual(MSPDI.parseDate(MSPDI.date(d)), whole, "\(t)")
        }
        XCTAssertEqual(MSPDI.parseDate("2026-11-19T08:30:00.000+01:00"), f.date(from: "2026-11-19T08:30:00"))
        for bad in ["", "2026-11-19", "2026-13-01T00:00:00", "2026-02-30T00:00:00", "2025-02-29T00:00:00",
                    "2026-11-19T24:00:00", "2026-11-19 08:00:00", "2026-1x-19T08:00:00"] {
            XCTAssertNil(MSPDI.parseDate(bad), bad)
        }
        XCTAssertNotNil(MSPDI.parseDate("2024-02-29T00:00:00"))
        XCTAssertNotNil(MSPDI.parseDate("2000-02-29T23:59:59"))
        XCTAssertNil(MSPDI.parseDate("1900-02-29T00:00:00"))
    }

    /// Either side of 2³¹ seconds and on to the last year XML holds: the web core's Int is
    /// 32 bits, and a plan finishing after 2038 crashed it (MPP-Studio#1076).
    func testDatesPast2038() {
        for s in ["2038-01-19T03:14:07", "2038-01-19T03:14:08", "2106-02-07T06:28:16", "9999-12-31T23:59:59", "0001-01-01T00:00:00"] {
            XCTAssertEqual(MSPDI.parseDate(s).map(MSPDI.date), s, s)
        }
        XCTAssertEqual(MSPDI.date(Date(timeIntervalSince1970: 1e15)), "9999-12-31T23:59:59")
        XCTAssertEqual(MSPDI.date(Date(timeIntervalSince1970: -1e15)), "0001-01-01T00:00:00")
        XCTAssertEqual(MSPDI.date(Date(timeIntervalSince1970: .nan)), "1970-01-01T00:00:00")
    }

    /// Microsoft Project takes dates to 31 December 2149, and an .mpp holds none later:
    /// 2149 opens and saves with its tasks; later is refused in words where it comes in
    /// and by the writer, never saved as a file without its tasks; a calendar's
    /// exceptions past it end there (MPP-Studio#1079).
    func testDatesPast2149() throws {
        func xml(projectFinish: String? = nil, finish: String, deadline: String? = nil, exceptionTo: String = "2026-12-25T23:59:00") -> Data {
            Data("""
            <?xml version="1.0" encoding="UTF-8"?>
            <Project xmlns="http://schemas.microsoft.com/project"><Name>Limit</Name><StartDate>2026-12-07T08:00:00</StartDate>\(projectFinish.map { "<FinishDate>\($0)</FinishDate>" } ?? "")<CalendarUID>1</CalendarUID>
             <Calendars><Calendar><UID>1</UID><Name>Standard</Name><IsBaseCalendar>1</IsBaseCalendar><Exceptions><Exception>
              <TimePeriod><FromDate>2026-12-25T00:00:00</FromDate><ToDate>\(exceptionTo)</ToDate></TimePeriod><Name>Holiday</Name><DayWorking>0</DayWorking>
             </Exception></Exceptions></Calendar></Calendars>
             <Tasks>
              <Task><UID>1</UID><ID>1</ID><Name>Start</Name><OutlineLevel>1</OutlineLevel><Start>2026-12-07T08:00:00</Start><Finish>2026-12-07T17:00:00</Finish><Duration>PT8H0M0S</Duration></Task>
              <Task><UID>2</UID><ID>2</ID><Name>Handover</Name><OutlineLevel>1</OutlineLevel><Start>\(finish.prefix(10))T08:00:00</Start><Finish>\(finish)</Finish><Duration>PT8H0M0S</Duration>\(deadline.map { "<Deadline>\($0)</Deadline>" } ?? "")</Task>
             </Tasks></Project>
            """.utf8)
        }
        func refusal(_ data: Data) -> String? {
            do { _ = try MSPDI.project(from: data); return nil } catch let e as DatePastLimit { return e.description } catch { return "\(error)" }
        }
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Samples/Blank-Template.mpp")
        let writer = try MPP14Writer(template: [UInt8](try Data(contentsOf: url)))

        let last = try MSPDI.project(from: xml(projectFinish: "2149-12-31T17:00:00", finish: "2149-12-31T17:00:00"))
        let back = try MPP14File(bytes: try writer.build(last)).readProject()
        XCTAssertEqual(back.tasks.filter { $0.outlineLevel > 0 }.map(\.name), ["Start", "Handover"])
        XCTAssertEqual(back.tasks.last?.finish.map(MSPDI.date), "2149-12-31T17:00:00")

        for finish in ["2150-01-01T17:00:00", "2164-03-03T17:00:00", "2400-06-30T17:00:00", "9999-12-31T17:00:00"] {
            let said = refusal(xml(finish: finish))
            XCTAssertEqual(said?.hasPrefix("task 2 “Handover” starts on"), true, said ?? finish)
            XCTAssertEqual(said?.hasSuffix(", after 31 December 2149, the last date Microsoft Project can hold"), true, said ?? finish)
        }
        XCTAssertEqual(refusal(xml(projectFinish: "2150-06-30T17:00:00", finish: "2027-01-08T17:00:00")),
                       "the project finishes on 30 June 2150, after 31 December 2149, the last date Microsoft Project can hold")
        XCTAssertEqual(refusal(xml(finish: "2027-01-08T17:00:00", deadline: "2150-01-01T17:00:00")),
                       "the deadline of task 2 “Handover” is 1 January 2150, after 31 December 2149, the last date Microsoft Project can hold")

        // A plan that got there another way (an edit, a typed date) isn't written at all.
        for year in [2150, 2164, 2400] {
            var p = last
            p.tasks[p.tasks.count - 1].finish = MPPTime.date(year, 6, 30, 17)
            XCTAssertThrowsError(try writer.build(p), "\(year)") { e in
                XCTAssertEqual((e as? DatePastLimit)?.what, "task 2 “Handover” finishes on", "\(e)")
            }
        }

        // A holiday "to 2999" ends with Project's last day, and the plan opens.
        let trimmed = try MSPDI.project(from: xml(finish: "2027-01-08T17:00:00", exceptionTo: "2999-12-31T23:59:00"))
        XCTAssertEqual(trimmed.calendar?.exceptions.first?.lastDay, MPPTime.date(2149, 12, 31))
        XCTAssertNoThrow(try writer.build(trimmed))

        // Project's own files hold no date past it: "no value" stays no value.
        for name in ["Blank-Template", "MPPKit-Feature-Sample", "MPPKit-Diagnostic"] {
            let file = url.deletingLastPathComponent().appendingPathComponent("\(name).mpp")
            XCTAssertNil(try MPP14File(bytes: [UInt8](try Data(contentsOf: file))).readProject().datePastLimit(), name)
        }
    }

    /// #1322: a file from another tool linked task 47 to itself, and the plan didn't open
    /// at all ("task 47 cannot depend on itself"). That link and one to a task the file
    /// doesn't have are left out; the rest opens and can be saved as .mpp.
    func testStrayLinksAreLeftOut() throws {
        let xml = Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <Project xmlns="http://schemas.microsoft.com/project"><Name>Links</Name><StartDate>2026-12-07T08:00:00</StartDate>
         <Tasks>
          <Task><UID>1</UID><ID>1</ID><Name>Design</Name><OutlineLevel>1</OutlineLevel><Start>2026-12-07T08:00:00</Start><Finish>2026-12-07T17:00:00</Finish><Duration>PT8H0M0S</Duration></Task>
          <Task><UID>2</UID><ID>2</ID><Name>Build</Name><OutlineLevel>1</OutlineLevel><Start>2026-12-08T08:00:00</Start><Finish>2026-12-08T17:00:00</Finish><Duration>PT8H0M0S</Duration>
           <PredecessorLink><PredecessorUID>1</PredecessorUID><Type>1</Type></PredecessorLink>
           <PredecessorLink><PredecessorUID>2</PredecessorUID><Type>1</Type></PredecessorLink>
           <PredecessorLink><PredecessorUID>9</PredecessorUID><Type>1</Type></PredecessorLink>
          </Task>
         </Tasks></Project>
        """.utf8)
        let p = try MSPDI.project(from: xml)
        XCTAssertEqual(p.relations.map { "\($0.predUID)->\($0.succUID)" }, ["1->2"])
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Samples/Blank-Template.mpp")
        let writer = try MPP14Writer(template: [UInt8](try Data(contentsOf: url)))
        let back = try MPP14File(bytes: try writer.build(p)).readProject()
        XCTAssertEqual(back.relations.map { "\($0.predUID)->\($0.succUID)" }, ["1->2"])
    }

    func testNumbersMatchStringFormat() {
        var values: [Double] = [0, -0.0, 1, 0.5, 0.125, 0.375, 1.005, 2.675, 99.999, 100, 1234.5678, -0.004, -0.5, 0.004, 1e9]
        for _ in 0..<20000 { values.append(Double.random(in: -1000...1000)); values.append(Double(Int.random(in: 0...100_000)) / 1000) }
        for v in values { XCTAssertEqual(MSPDI.fixed2(v), String(format: "%.2f", v), "\(v)") }
        for m in [0, 5, 59, 60, 480, 1020, 1439, 1440] {
            XCTAssertEqual(MSPDI.clock(m), String(format: "%02d:%02d", m / 60, m % 60))
        }
    }

    private func tree(_ xml: String) throws -> XMLTree { try XMLTree.parse(Data(xml.utf8)) }

    func testXMLReader() throws {
        let t = try tree("""
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <!DOCTYPE Project [ <!ENTITY x "never"> ]>
        <!-- Project wrote this -->
        <Project xmlns="http://schemas.microsoft.com/project" a='1' b="x > y">
          <Name>A &amp; B &lt;1&gt; &quot;q&quot; &apos;s&apos; &#233;&#x1F600;</Name>
          <Empty/><Spaced  />
          <Note><![CDATA[<raw> & stuff]]></Note>
          <Lines>one\r\ntwo\rthree</Lines>
          <?pi inside?>
          <!-- a comment -->
          <Tasks><Task><UID>1</UID><Name>Trailing space </Name></Task><Task><UID>2</UID></Task></Tasks>
          <ns:Prefixed>p</ns:Prefixed>
        </Project>
        """)
        XCTAssertEqual(t.name, "Project")
        XCTAssertEqual(t["Name"], "A & B <1> \"q\" 's' é😀")
        XCTAssertEqual(t["Empty"], "")
        XCTAssertNotNil(t.child("Spaced"))
        XCTAssertEqual(t["Note"], "<raw> & stuff")
        XCTAssertEqual(t["Lines"], "one\ntwo\nthree")
        XCTAssertEqual(t.child("Tasks")?.children("Task").count, 2)
        XCTAssertEqual(t.child("Tasks")?.children("Task").first?["Name"], "Trailing space ")
        XCTAssertEqual(t["ns:Prefixed"], "p")
    }

    func testXMLReaderEncodings() throws {
        let xml = "<?xml version=\"1.0\"?><Project><Name>Ærø ✓</Name></Project>"
        XCTAssertEqual(try XMLTree.parse(Data([0xEF, 0xBB, 0xBF] + Array(xml.utf8)))["Name"], "Ærø ✓")
        var le: [UInt8] = [0xFF, 0xFE], be: [UInt8] = [0xFE, 0xFF]
        for u in xml.utf16 { le += [UInt8(u & 0xFF), UInt8(u >> 8)]; be += [UInt8(u >> 8), UInt8(u & 0xFF)] }
        XCTAssertEqual(try XMLTree.parse(Data(le))["Name"], "Ærø ✓")
        XCTAssertEqual(try XMLTree.parse(Data(be))["Name"], "Ærø ✓")
    }

    func testXMLReaderRefusesWhatIsNotWellFormed() {
        for bad in ["", "   ", "plain text", "<a>", "<a></b>", "<a><b></a></b>", "<a>&unknown;</a>", "<a>& </a>",
                    "<a>&#0;</a>", "<a>&#xD800;</a>", "<a></a><b></b>", "<a></a>trailing", "<a b></a>", "<a b=c></a>",
                    "<a b=\"1\"c=\"2\"></a>", "<a b=\"<\"></a>", "<a><![CDATA[x</a>", "<a><!-- x</a>", "<1a></1a>", "<a"] {
            XCTAssertThrowsError(try tree(bad), bad)
        }
        XCTAssertThrowsError(try MSPDI.project(from: Data("<NotAProject/>".utf8)))
    }

    func testXMLReaderTakesDeepNestingWithoutRecursion() throws {
        let n = 100_000
        let t = try tree(String(repeating: "<a>", count: n) + "x" + String(repeating: "</a>", count: n))
        XCTAssertEqual(t.name, "a")
    }

    #if canImport(FoundationXML) || os(macOS) || os(iOS)
    /// The same tree as Foundation's XMLParser built, for every file we write and a Project-style one.
    func testXMLReaderMatchesXMLParser() throws {
        var p = SampleProject.make()
        p.title = "Quotes \" & <angles> 'and' ✓"
        p.tasks[1].name = "Line\r\nbreak & tab\tend "
        var files = [MSPDI.data(p), MSPDI.data(try MPP14File(bytes: Fixture.bytes()).readProject())]
        files.append(Data("""
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>\r
        <Project xmlns="http://schemas.microsoft.com/project">\r
        \t<Name>Röad &amp; Bridge</Name>\r
        \t<Tasks><Task><UID>0</UID><Name>Röad</Name><Notes>a&#13;&#10;b</Notes></Task><Task/></Tasks>\r
        </Project>\r
        """.utf8))
        for data in files {
            XCTAssertEqual(describe(try XMLTree.parse(data)), describe(try Oracle.parse(data)))
        }
    }

    /// Every Microsoft Project XML file in MPXJ's corpus (Tools/ci/fetch-corpus.sh,
    /// Project 2002-2019): the same tree as XMLParser's, and it opens as a plan.
    func testProjectSavedXMLMatchesXMLParser() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let dir = ProcessInfo.processInfo.environment["MPP_CORPUS"].map { URL(fileURLWithPath: $0) } ?? root.appendingPathComponent("Corpus")
        let files = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension.lowercased() == "xml" }.sorted { $0.path < $1.path }
        guard !files.isEmpty else { throw XCTSkip("no XML corpus in \(dir.path) — run Tools/ci/fetch-corpus.sh") }
        var plans = 0
        for url in files {
            let data = try Data(contentsOf: url)
            guard let oracle = try? Oracle.parse(data) else { continue }   // not XML to Foundation either
            assertSame(describe(try XMLTree.parse(data)), describe(oracle), url.lastPathComponent)
            if oracle.name == "Project" {
                XCTAssertNoThrow(try MSPDI.project(from: data), url.lastPathComponent)
                plans += 1
            }
        }
        XCTAssertGreaterThan(plans, 100)
        // Project writes notes as CDATA, which the reader once dropped.
        if let sample = files.first(where: { $0.lastPathComponent == "sample.xml" }) {
            let p = try MSPDI.project(from: Data(contentsOf: sample))
            XCTAssert(p.tasks.contains { $0.notes == "Test Task Notes" }, "the task's notes from CDATA")
        }
    }

    /// Equal, or where they part.
    private func assertSame(_ a: String, _ b: String, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        guard a != b else { return }
        let x = Array(a), y = Array(b)
        var i = 0
        while i < min(x.count, y.count), x[i] == y[i] { i += 1 }
        let from = max(0, i - 80)
        XCTFail("\(what) parts at \(i): ours …\(String(x[from..<min(x.count, i + 80)]))… XMLParser's …\(String(y[from..<min(y.count, i + 80)]))…", file: file, line: line)
    }

    private func describe(_ t: XMLTree) -> String {
        "<\(t.name)>\(t.text.debugDescription)[" + t.kids.map(describe).joined(separator: ",") + "]"
    }
    private func describe(_ t: Oracle) -> String {
        "<\(t.name)>\(t.text.debugDescription)[" + t.kids.map(describe).joined(separator: ",") + "]"
    }

    /// The tree the reader built before, from XMLParser, with CDATA kept.
    private final class Oracle: NSObject, XMLParserDelegate {
        var name = "", text = "", kids: [Oracle] = []
        private var stack: [Oracle] = [], root: Oracle?
        static func parse(_ data: Data) throws -> Oracle {
            let b = Oracle(), parser = XMLParser(data: data)
            parser.delegate = b
            guard parser.parse(), let r = b.root else { throw parser.parserError ?? MSPDI.Failure.notMSPDI }
            return r
        }
        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
            let n = Oracle(); n.name = name
            stack.last?.kids.append(n); if root == nil { root = n }; stack.append(n)
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) { stack.last?.text += string }
        // The old reader dropped CDATA, and with it the notes Project writes there; the new one keeps it.
        func parser(_ parser: XMLParser, foundCDATA data: Data) { stack.last?.text += String(decoding: data, as: UTF8.self) }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) { stack.removeLast() }
    }
    #endif
}
