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
import MPPModel
import MPP14

/// Project XML the way scripts, other tools and AI chats write it: the plan is the one the
/// file means, and what can't be read is said.
final class MSPDITidyTests: XCTestCase {

    /// Three tasks in a row from 1 March 2027 (a Monday): 5, 3 and 5 days, the first half done.
    private static let plain = """
    <?xml version="1.0" encoding="UTF-8"?>
    <Project xmlns="http://schemas.microsoft.com/project">
    <Name>Garden</Name><StartDate>2027-03-01T08:00:00</StartDate>
    <Tasks>
    <Task><UID>1</UID><ID>1</ID><Name>Dig</Name><Active>1</Active><Manual>0</Manual><OutlineLevel>1</OutlineLevel><Start>2027-03-01T08:00:00</Start><Finish>2027-03-05T17:00:00</Finish><Duration>PT40H0M0S</Duration><PercentComplete>50</PercentComplete><Milestone>0</Milestone></Task>
    <Task><UID>2</UID><ID>2</ID><Name>Pour</Name><Active>1</Active><Manual>0</Manual><OutlineLevel>1</OutlineLevel><Start>2027-03-08T08:00:00</Start><Finish>2027-03-10T17:00:00</Finish><Duration>PT24H0M0S</Duration><PercentComplete>0</PercentComplete><Milestone>0</Milestone><PredecessorLink><PredecessorUID>1</PredecessorUID><Type>1</Type></PredecessorLink></Task>
    <Task><UID>3</UID><ID>3</ID><Name>Build</Name><Active>1</Active><Manual>0</Manual><OutlineLevel>1</OutlineLevel><Start>2027-03-11T08:00:00</Start><Finish>2027-03-17T17:00:00</Finish><Duration>PT40H0M0S</Duration><PercentComplete>0</PercentComplete><Milestone>0</Milestone><PredecessorLink><PredecessorUID>2</PredecessorUID><Type>1</Type></PredecessorLink></Task>
    </Tasks>
    </Project>
    """

    private func read(_ changes: [(String, String)], file: StaticString = #filePath, line: UInt = #line) throws -> (project: Project, repairs: MSPDI.Repairs) {
        var xml = Self.plain
        for (from, to) in changes {
            XCTAssertTrue(xml.contains(from), "nothing to change: \(from)", file: file, line: line)
            xml = xml.replacingOccurrences(of: from, with: to)
        }
        return try MSPDI.reading(Data(xml.utf8))
    }

    /// What a person sees of a task: its name, dates, length, progress, and what it waits for.
    private func rows(_ p: Project) -> [String] {
        let names = Dictionary(p.tasks.map { ($0.uid, $0.name) }, uniquingKeysWith: { a, _ in a })
        return p.tasks.map { t in
            let links = p.relations.filter { $0.succUID == t.uid }.map { "\(names[$0.predUID] ?? "?") \($0.type)" }
            return [t.name, t.start.map(MSPDITidyTests.day) ?? "-", t.finish.map(MSPDITidyTests.day) ?? "-", "\(t.durationDays)d", "\(t.percentComplete)%",
                    t.active ? "on" : "off", t.manual ? "manual" : "auto", links.joined(separator: ",")].joined(separator: " ")
        }
    }
    private static func day(_ d: Date) -> String { String(d.ISO8601Format().prefix(16)) }

    private func same(_ changes: [(String, String)], _ repairs: MSPDI.Repairs = .init(), file: StaticString = #filePath, line: UInt = #line) throws {
        let expected = try read([]), got = try read(changes, file: file, line: line)
        XCTAssertEqual(rows(got.project), rows(expected.project), file: file, line: line)
        XCTAssertEqual(got.repairs, repairs, file: file, line: line)
    }

    func testProjectsOwnFormNeedsNothing() throws {
        let r = try read([])
        XCTAssertTrue(r.repairs.isEmpty)
        XCTAssertEqual(rows(r.project).first, "Dig 2027-03-01T08:00 2027-03-05T17:00 5.0d 50% on auto ")
        XCTAssertEqual(rows(r.project).last, "Build 2027-03-11T08:00 2027-03-17T17:00 5.0d 0% on auto Pour FS")
    }

    func testYesAndNoInWords() throws {
        try same([("<Active>1<", "<Active>true<"), ("<Manual>0<", "<Manual>false<"), ("<Milestone>0<", "<Milestone>False<")])
        XCTAssertTrue(try read([("<Manual>0<", "<Manual>true<")]).project.tasks.allSatisfy(\.manual))
        XCTAssertFalse(try read([("<Active>1<", "<Active>false<")]).project.tasks.contains(where: \.active))
    }

    func testDates() throws {
        try same([("T08:00:00<", "T08:00<"), ("T17:00:00<", "T17:00<")])
        try same([("T08:00:00<", " 08:00:00<"), ("T17:00:00<", " 17:00:00<")])
        try same([("T08:00:00<", "<"), ("T17:00:00<", "<")])
        try same([("T08:00:00<", "T08:00:00Z<")])
        try same([("<Start>2027-03-01T08:00:00<", "<Start>\n  2027-03-01T08:00:00\n  <")])
    }

    /// 17/03/2027 shows that the file has the day first. 01/03 and 05/03 alone could be either.
    func testDatesWithTheDayFirst() throws {
        let days = [("2027-03-01", "01/03/2027"), ("2027-03-05", "05/03/2027"), ("2027-03-08", "08/03/2027"), ("2027-03-10", "10/03/2027"),
                    ("2027-03-11", "11/03/2027")]
        try same(days + [("2027-03-17", "17/03/2027")])
        let unsure = try read(days + [("<Finish>2027-03-17T17:00:00</Finish>", "")])
        XCTAssertEqual(unsure.repairs.unreadDates, 6)
    }

    func testDurations() throws {
        try same([("PT40H0M0S", "P5D"), ("PT24H0M0S", "P3D")])
        try same([("PT40H0M0S", "PT5D"), ("PT24H0M0S", "3 days")])
        try same([("PT40H0M0S", "1w"), ("PT24H0M0S", "24 hours")])
        // No unit: not guessed, and said. The dates still give the length.
        XCTAssertEqual(try read([("PT40H0M0S", "40")]).repairs.unreadDurations, 2)
    }

    func testPercents() throws {
        try same([("<PercentComplete>50<", "<PercentComplete>50%<")])
        try same([("<PercentComplete>50<", "<PercentComplete>50.0<")])
        XCTAssertEqual(try read([("<PercentComplete>50<", "<PercentComplete>0.5<")]).repairs.unreadPercents, 1)
    }

    func testLinksInWords() throws {
        try same([("<Type>1<", "<Type>FS<")])
        XCTAssertEqual(try read([("<Type>1<", "<Type>SS<")]).project.relations.map(\.type), ["SS", "SS"])
        XCTAssertEqual(try read([("<Type>1<", "<Type>FinishToFinish<")]).project.relations.map(\.type), ["FF", "FF"])
    }

    func testUIDs() throws {
        // The ID stands in, without a word: it is the file's own number.
        try same([("<UID>1</UID>", ""), ("<UID>2</UID>", ""), ("<UID>3</UID>", "")])
        var words = MSPDI.Repairs()
        words.renumberedTasks = 3
        try same([("UID>1<", "UID>T1<"), ("UID>2<", "UID>T2<"), ("UID>3<", "UID>T3<")], words)
        // Counted from 0: the first is a task, not the project's own row.
        var zero = MSPDI.Repairs()
        zero.renumberedTasks = 1
        try same([("UID>1<", "UID>0<")], zero)
    }

    func testTwoTasksWithTheSameUID() throws {
        let r = try read([("<UID>3</UID>", "<UID>2</UID>")])
        XCTAssertEqual(r.project.tasks.map(\.name), ["Dig", "Pour", "Build"])
        XCTAssertEqual(Set(r.project.tasks.map(\.uid)).count, 3)
        XCTAssertEqual(r.repairs.renumberedTasks, 1)
        // Without dates it stopped the program.
        let bare = try read([("<UID>3</UID>", "<UID>2</UID>"), ("<Start>2027-03-11T08:00:00</Start><Finish>2027-03-17T17:00:00</Finish>", "")])
        var p = bare.project
        XCTAssertNoThrow(try Scheduler.schedule(&p))
        XCTAssertEqual(p.tasks.count, 3)
    }

    /// Project's own row, UID 0, is still not a task.
    func testTheProjectsOwnRow() throws {
        try same([("<Tasks>", "<Tasks><Task><UID>0</UID><ID>0</ID><Name>Garden</Name><OutlineLevel>0</OutlineLevel></Task>")])
    }

    func testAnImpossibleWorkingTime() throws {
        let calendar = """
        <CalendarUID>1</CalendarUID><Calendars><Calendar><UID>1</UID><Name>Standard</Name><IsBaseCalendar>true</IsBaseCalendar><WeekDays>\
        <WeekDay><DayType>2</DayType><DayWorking>true</DayWorking><WorkingTimes><WorkingTime><FromTime>48:00:00</FromTime><ToTime>08:00:00</ToTime></WorkingTime></WorkingTimes></WeekDay>\
        <WeekDay><DayType>3</DayType><DayWorking>true</DayWorking><WorkingTimes><WorkingTime><FromTime>08:00:00</FromTime><ToTime>16:00:00</ToTime></WorkingTime></WorkingTimes></WeekDay>\
        </WeekDays></Calendar></Calendars><Tasks>
        """
        let p = try read([("<Tasks>", calendar)]).project
        XCTAssertEqual(p.calendar?.week[3], .some([480...960]))
    }

    /// Project opens a task that finishes before it starts: the Start stays, and the Finish
    /// follows from the Duration, in the task's own calendar where it has one.
    func testAFinishBeforeItsStart() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let r = try MSPDI.reading(Data(contentsOf: root.appendingPathComponent("Tests/Files/MSPDI/finish-before-start.xml")))
        XCTAssertEqual(r.repairs.repairedFinishes, 4)
        XCTAssertEqual(r.project.tasks.map { $0.start.map(Self.day) ?? "-" },
                       ["2027-03-01T08:00", "2027-03-11T08:00", "2027-03-16T08:00", "2027-03-19T17:00", "2027-03-22T08:00"])
        XCTAssertEqual(r.project.tasks.map { $0.finish.map(Self.day) ?? "-" },
                       ["2027-03-05T17:00", "2027-03-15T17:00", "2027-03-16T08:00", "2027-03-21T17:00", "2027-03-25T12:00"])
        let blank = try Data(contentsOf: root.appendingPathComponent("Samples/Blank-Template.mpp"))
        let written = try MPP14Writer(template: [UInt8](blank)).build(r.project)
        let back = try MPP14File(bytes: written).readProject()
        XCTAssertEqual(back.tasks.map(\.finish), r.project.tasks.map(\.finish))
    }
}
