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
@testable import MPPModel

/// MPX, the text format Project 98 and earlier wrote.
final class MPXTests: XCTestCase {
    private func project(_ text: String) throws -> Project {
        try MPX.project(from: Data(text.utf8))
    }

    private let weekdays = """
    5,Standard,2,08:00,12:00,13:00,17:00
    5,Standard,3,08:00,12:00,13:00,17:00
    5,Standard,4,08:00,12:00,13:00,17:00
    5,Standard,5,08:00,12:00,13:00,17:00
    5,Standard,6,08:00,12:00,13:00,17:00
    """

    // MARK: A minimal file

    func testMinimalFile() throws {
        let p = try project("""
        MPX,MPPKit MPX test,1.0,1252
        2,2,0,2,0,08:00,17:00,480,2400,20
        3,0,/,0,:
        4,Standard,,0,1,1,1,1,1,0
        \(weekdays)
        7,Minimal,01/05/2026 08:00,01/09/2026 17:00,0,Standard
        10,1,2,3,4,5,39
        11,1,Design,5d,01/05/2026 08:00,01/09/2026 17:00,1
        """)

        XCTAssertEqual(p.title, "Minimal")
        XCTAssertEqual(p.start, MPPTime.date(2026, 1, 5, 8))
        XCTAssertEqual(p.finish, MPPTime.date(2026, 1, 9, 17))
        XCTAssertEqual(p.minutesPerDay, 480)
        XCTAssertEqual(p.minutesPerWeek, 2_400)
        XCTAssertEqual(p.daysPerMonth, 20)
        XCTAssertEqual(p.defaultStartTime, 480)
        XCTAssertEqual(p.defaultFinishTime, 1_020)
        XCTAssertEqual(p.options.schedulesFromStart, true)
        XCTAssertEqual(p.options.durationUnit, .days)
        XCTAssertEqual(p.calendar?.name, "Standard")
        XCTAssertEqual(p.calendar?.workingRanges(weekday: 2), [480...720, 780...1_020])
        XCTAssertEqual(p.calendar?.workingRanges(weekday: 1), [])

        let task = try XCTUnwrap(p.task(uid: 1))
        XCTAssertEqual(task.name, "Design")
        XCTAssertEqual(task.outlineLevel, 1)
        XCTAssertEqual(task.durationDays, 5, accuracy: 0.0001)
        XCTAssertEqual(task.durationUnits, "d")
        XCTAssertEqual(task.start, MPPTime.date(2026, 1, 5, 8))
        XCTAssertEqual(task.finish, MPPTime.date(2026, 1, 9, 17))
    }

    // MARK: Every record kind

    func testEveryRecordKind() throws {
        let p = try project("""
        MPX,MPPKit MPX test,1.0,1252
        1,$,0,2,,.
        2,2,0,2,0,08:00,17:00,480,2400,20
        3,0,/,0,:
        4,Standard,,0,1,1,1,1,1,0
        \(weekdays)
        6,Standard,Company holiday,12/25/2026,12/25/2026,0
        6,Standard,Short day,12/24/2026,12/24/2026,1,08:00,12:00
        7,Feature File,01/05/2026 08:00,01/16/2026 17:00,0,Standard
        8,1,2,3,4,5,6,7,8,9,10
        9,1,Alice,A,Engineering,100,20.00,30.00,5.00,Prorated,Standard
        10,1,2,3,4,5,6,13,14,16,19,25,26,27,39,41,44
        11,1,Phase,10d,,,,600,No,0,0,Fixed Duration,Start No Earlier Than,01/05/2026 08:00,1,,1.1
        11,2,Step A,2d,,,,500,No,50,125.50,Fixed Units,As Soon As Possible,,2,,
        11,3,Step B,3d,,,,400,Yes,100,0,Fixed Units,As Soon As Possible,,3,,1.2
        11,4,Other,1d,,,,500,No,0,0,Fixed Units,As Soon As Possible,,1,,
        12,3,4,1,1d
        13,3,1,100,3d
        """)

        XCTAssertEqual(p.currencySymbol, "$")
        XCTAssertEqual(p.options.currencyPosition, .before)
        XCTAssertEqual(p.options.currencyDigits, 2)

        XCTAssertEqual(p.calendar?.exceptions.count, 2)
        let holiday = try XCTUnwrap(p.calendar?.exceptions.first)
        XCTAssertEqual(holiday.name, "Company holiday")
        XCTAssertTrue(holiday.isNonWorking)
        XCTAssertEqual(holiday.start, MPPTime.date(2026, 12, 25))
        XCTAssertEqual(holiday.lastDay, MPPTime.date(2026, 12, 25))
        let shortDay = try XCTUnwrap(p.calendar?.exceptions.last)
        XCTAssertFalse(shortDay.isNonWorking)
        XCTAssertEqual(shortDay.working, [480...720])

        let alice = try XCTUnwrap(p.resource(uid: 1))
        XCTAssertEqual(alice.name, "Alice")
        XCTAssertEqual(alice.initials, "A")
        XCTAssertEqual(alice.group, "Engineering")
        XCTAssertEqual(alice.maxUnits, 1, accuracy: 0.0001)
        XCTAssertEqual(alice.accrueAt, "prorated")
        let rate = try XCTUnwrap(alice.costRateTables.first?.first)
        XCTAssertEqual(rate.standardPerHour, 20, accuracy: 0.0001)
        XCTAssertEqual(rate.overtimePerHour, 30, accuracy: 0.0001)
        XCTAssertEqual(rate.costPerUse, 5, accuracy: 0.0001)

        // Outline levels 1, 2, 3, 1: the first two rows are summaries.
        XCTAssertEqual(p.tasks.map(\.parentUID), [0, 1, 2, 0])
        XCTAssertEqual(p.tasks.map(\.summary), [true, true, false, false])

        let phase = try XCTUnwrap(p.task(uid: 1))
        XCTAssertEqual(phase.name, "Phase")
        XCTAssertEqual(phase.taskType, "fixed_duration")
        XCTAssertEqual(phase.constraint, "SNET")
        XCTAssertEqual(phase.constraintDate, MPPTime.date(2026, 1, 5, 8))
        XCTAssertEqual(phase.wbs, "1.1")
        XCTAssertEqual(phase.priority, 600)

        let stepA = try XCTUnwrap(p.task(uid: 2))
        XCTAssertEqual(stepA.percentComplete, 50)
        XCTAssertEqual(stepA.fixedCost, 125.50, accuracy: 0.0001)

        let stepB = try XCTUnwrap(p.task(uid: 3))
        XCTAssertTrue(stepB.milestone)
        XCTAssertEqual(stepB.percentComplete, 100)
        XCTAssertEqual(stepB.wbs, "1.2")

        XCTAssertEqual(p.relations.count, 1)
        let relation = try XCTUnwrap(p.relations.first)
        XCTAssertEqual(relation.predUID, 4)
        XCTAssertEqual(relation.succUID, 3)
        XCTAssertEqual(relation.type, "FS")
        XCTAssertEqual(relation.lagDays, 1, accuracy: 0.0001)

        let assignment = try XCTUnwrap(p.assignments.first)
        XCTAssertEqual(assignment.taskUID, 3)
        XCTAssertEqual(assignment.resourceUID, 1)
        XCTAssertEqual(assignment.units, 1, accuracy: 0.0001)
        XCTAssertEqual(assignment.workHours, 24, accuracy: 0.0001)
    }

    // MARK: Comma and semicolon, European dates and decimal separator

    func testSemicolonDelimiterAndEuropeanNumbers() throws {
        let p = try project("""
        MPX;MPPKit MPX test;1.0;65001
        1;€;1;2;.;,
        2;2;0;2;0;08:00;17:00;480;2400;20
        3;1;.;0;:
        4;Standard;;0;1;1;1;1;1;0
        5;Standard;2;08:00;12:00;13:00;17:00
        5;Standard;3;08:00;12:00;13:00;17:00
        5;Standard;4;08:00;12:00;13:00;17:00
        5;Standard;5;08:00;12:00;13:00;17:00
        5;Standard;6;08:00;12:00;13:00;17:00
        7;Europäisch;05.01.2026 08:00;09.01.2026 17:00;0;Standard
        8;1;2;3;4;5;6;7;8;9;10
        9;1;Jorg;J;Team;100;10,50;15,00;2,50;Prorated;Standard
        10;1;2;3;4;5;44;19
        11;1;Entwurf;5d;05.01.2026 08:00;09.01.2026 17:00;1.2.3;1.234,56
        """)

        XCTAssertEqual(p.currencySymbol, "€")
        XCTAssertEqual(p.options.currencyPosition, .after)
        XCTAssertEqual(p.start, MPPTime.date(2026, 1, 5, 8))
        XCTAssertEqual(p.finish, MPPTime.date(2026, 1, 9, 17))

        let resource = try XCTUnwrap(p.resource(uid: 1))
        XCTAssertEqual(resource.maxUnits, 1, accuracy: 0.0001)
        let rate = try XCTUnwrap(resource.costRateTables.first?.first)
        XCTAssertEqual(rate.standardPerHour, 10.50, accuracy: 0.0001)
        XCTAssertEqual(rate.overtimePerHour, 15, accuracy: 0.0001)
        XCTAssertEqual(rate.costPerUse, 2.50, accuracy: 0.0001)

        let task = try XCTUnwrap(p.task(uid: 1))
        XCTAssertEqual(task.name, "Entwurf")
        XCTAssertEqual(task.start, MPPTime.date(2026, 1, 5, 8))
        XCTAssertEqual(task.finish, MPPTime.date(2026, 1, 9, 17))
        XCTAssertEqual(task.wbs, "1.2.3")
        XCTAssertEqual(task.fixedCost, 1_234.56, accuracy: 0.0001)
    }

    func testUTF8CodePage() throws {
        let text = """
        MPX,MPPKit MPX test,1.0,65001
        2,2,0,2,0,08:00,17:00,480,2400,20
        3,0,/,0,:
        4,Standard,,0,1,1,1,1,1,0
        \(weekdays)
        7,UTF-8,01/05/2026 08:00,01/06/2026 17:00,0,Standard
        10,1,2,3,4,5,39
        11,1,Entwurf Ærø ✓,1d,01/05/2026 08:00,01/06/2026 17:00,1
        """
        let p = try MPX.project(from: Data(text.utf8))
        XCTAssertEqual(p.task(uid: 1)?.name, "Entwurf Ærø ✓")
    }

    func testWindows1252IsTheDefault() throws {
        let text = """
        MPX,MPPKit MPX test,1.0,1252
        2,2,0,2,0,08:00,17:00,480,2400,20
        3,0,/,0,:
        4,Standard,,0,1,1,1,1,1,0
        \(weekdays)
        7,Windows-1252,01/05/2026 08:00,01/06/2026 17:00,0,Standard
        10,1,2,3,4,5,39
        11,1,Jörg,1d,01/05/2026 08:00,01/06/2026 17:00,1
        """
        // The 1252 byte for ö, not its two UTF-8 bytes.
        var bytes: [UInt8] = []
        for scalar in text.unicodeScalars {
            if scalar.value == 0xF6 { bytes.append(0xF6) } else { bytes.append(contentsOf: Array(String(scalar).utf8)) }
        }
        let p = try MPX.project(from: Data(bytes))
        XCTAssertEqual(p.task(uid: 1)?.name, "Jörg")
    }

    // MARK: Predecessors

    func testPredecessorTypesAndLags() throws {
        let p = try project("""
        MPX,MPPKit MPX test,1.0,1252
        2,2,0,2,0,08:00,17:00,480,2400,20
        3,0,/,0,:
        4,Standard,,0,1,1,1,1,1,0
        \(weekdays)
        7,Links,01/05/2026 08:00,01/30/2026 17:00,0,Standard
        10,1,2,3,4,5,6,39
        11,1,A,1d,,,,1
        11,2,B,1d,,,,1
        11,3,C,1d,,,,1
        11,4,D,1d,,,,1
        11,5,E,2d,,,,1
        11,6,F,1d,,,"1FS+2d,2SS-1d",1
        12,5,1,0,2d
        12,5,2,1,-1d
        12,5,3,2,3h
        12,5,4,3,1w
        """)

        func link(_ pred: Int, _ succ: Int) -> Relation? {
            p.relations.first { $0.predUID == pred && $0.succUID == succ }
        }
        let ff = try XCTUnwrap(link(1, 5))
        XCTAssertEqual(ff.type, "FF")
        XCTAssertEqual(ff.lagDays, 2, accuracy: 0.0001)
        XCTAssertEqual(ff.lagUnits, "d")
        let fs = try XCTUnwrap(link(2, 5))
        XCTAssertEqual(fs.type, "FS")
        XCTAssertEqual(fs.lagDays, -1, accuracy: 0.0001)
        let sf = try XCTUnwrap(link(3, 5))
        XCTAssertEqual(sf.type, "SF")
        XCTAssertEqual(sf.lagDays, 3.0 / 8.0, accuracy: 0.0001)
        XCTAssertEqual(sf.lagUnits, "h")
        let ss = try XCTUnwrap(link(4, 5))
        XCTAssertEqual(ss.type, "SS")
        XCTAssertEqual(ss.lagDays, 5, accuracy: 0.0001)
        XCTAssertEqual(ss.lagUnits, "w")

        let textFS = try XCTUnwrap(link(1, 6))
        XCTAssertEqual(textFS.type, "FS")
        XCTAssertEqual(textFS.lagDays, 2, accuracy: 0.0001)
        let textSS = try XCTUnwrap(link(2, 6))
        XCTAssertEqual(textSS.type, "SS")
        XCTAssertEqual(textSS.lagDays, -1, accuracy: 0.0001)
        XCTAssertEqual(p.relations.count, 6)
    }

    // MARK: Base calendars

    func testResourceBaseCalendar() throws {
        let p = try project("""
        MPX,MPPKit MPX test,1.0,1252
        2,2,0,2,0,08:00,17:00,480,2400,20
        3,0,/,0,:
        4,Standard,,0,1,1,1,1,1,0
        \(weekdays)
        4,Night Shift,Standard,0,1,1,1,1,1,0
        5,Night Shift,2,18:00,23:00
        5,Night Shift,3,18:00,23:00
        5,Night Shift,4,18:00,23:00
        5,Night Shift,5,18:00,23:00
        5,Night Shift,6,18:00,23:00
        7,Shift work,01/05/2026 08:00,01/06/2026 17:00,0,Standard
        8,1,2,3,5,10
        9,1,Alice,A,100,Night Shift
        10,1,2,3,4,5,39
        11,1,Night work,1d,01/05/2026 18:00,01/05/2026 23:00,1
        """)

        let night = try XCTUnwrap(p.calendars.first { $0.name == "Night Shift" })
        XCTAssertEqual(night.workingRanges(weekday: 2), [1_080...1_380])
        XCTAssertEqual(night.workingRanges(weekday: 1), [])
        let alice = try XCTUnwrap(p.resource(uid: 1))
        let own = try XCTUnwrap(p.resourceCalendars.first { $0.resourceUID == 1 })
        XCTAssertEqual(alice.calendarUID, own.uid)
        XCTAssertEqual(own.name, "Alice")
        XCTAssertEqual(own.baseCalendarUID, night.uid)
        XCTAssertEqual(own.workingRanges(weekday: 2), [1_080...1_380])
    }

    // MARK: Outline levels

    func testOutlineLevelsMakeSummaries() throws {
        let p = try project("""
        MPX,MPPKit MPX test,1.0,1252
        2,2,0,2,0,08:00,17:00,480,2400,20
        3,0,/,0,:
        4,Standard,,0,1,1,1,1,1,0
        \(weekdays)
        7,Outline,01/05/2026 08:00,01/30/2026 17:00,0,Standard
        10,1,2,3,39
        11,1,Phase,10d,1
        11,2,Step A,2d,2
        11,3,Step B,3d,3
        11,4,Other,1d,1
        """)

        XCTAssertEqual(p.tasks.map(\.rowID), [1, 2, 3, 4])
        XCTAssertEqual(p.tasks.map(\.parentUID), [0, 1, 2, 0])
        XCTAssertEqual(p.tasks.map(\.summary), [true, true, false, false])
        XCTAssertEqual(p.tasks.map(\.outlineLevel), [1, 2, 3, 1])
        // The summary durations roll up from their children.
        let phase = try XCTUnwrap(p.task(uid: 1))
        let stepB = try XCTUnwrap(p.task(uid: 3))
        XCTAssertEqual(phase.durationDays, stepB.durationDays, accuracy: 0.0001)
    }

    // MARK: Field order

    func testFieldsFollowTheTableDefinitionWhateverTheirOrder() throws {
        let one = try project("""
        MPX,MPPKit MPX test,1.0,1252
        3,0,/,0,:
        7,Order,01/05/2026 08:00,01/06/2026 17:00,0,Standard
        10,1,2,3,4,5
        11,1,First,1d,01/05/2026 08:00,01/06/2026 17:00
        """)
        let two = try project("""
        MPX,MPPKit MPX test,1.0,1252
        3,0,/,0,:
        7,Order,01/05/2026 08:00,01/06/2026 17:00,0,Standard
        10,5,4,3,2,1
        11,01/06/2026 17:00,01/05/2026 08:00,1d,First,1
        """)
        XCTAssertEqual(one.tasks.map(\.name), two.tasks.map(\.name))
        XCTAssertEqual(one.tasks.map(\.start), two.tasks.map(\.start))
        XCTAssertEqual(one.tasks.map(\.finish), two.tasks.map(\.finish))
        XCTAssertEqual(one.tasks.map(\.durationDays), two.tasks.map(\.durationDays))
    }

    // MARK: Damaged files

    func testDamagedFilesSayWhatIsWrong() {
        XCTAssertThrowsError(try MPX.project(from: Data())) { error in
            XCTAssertEqual(error as? MPX.Failure, .empty)
        }
        XCTAssertThrowsError(try MPX.project(from: Data("not an MPX file".utf8))) { error in
            XCTAssertEqual(error as? MPX.Failure, .notMPX)
        }
        XCTAssertThrowsError(try MPX.project(from: Data("""
        MPX,MPPKit MPX test,1.0,1252
        7,"Broken
        """.utf8))) { error in
            XCTAssertEqual(error as? MPX.Failure, .unterminatedQuote(line: 2))
        }
    }

    /// MPP-Studio#1322: a task's link to itself is left out, like a link to a task that's gone.
    func testLinkToItselfIsLeftOut() throws {
        let p = try project("""
        MPX,MPPKit MPX test,1.0,1252
        2,2,0,2,0,08:00,17:00,480,2400,20
        3,0,/,0,:
        4,Standard,,0,1,1,1,1,1,0
        \(weekdays)
        7,Self,01/05/2026 08:00,01/30/2026 17:00,0,Standard
        10,1,2,3,4,5,6,39
        11,1,A,1d,,,,1
        11,2,B,1d,,,"1,2,9",1
        """)
        XCTAssertEqual(p.relations.map { "\($0.predUID)->\($0.succUID)" }, ["1->2"])
    }

    func testDependencyCycleIsAClearError() {
        let text = """
        MPX,MPPKit MPX test,1.0,1252
        2,2,0,2,0,08:00,17:00,480,2400,20
        3,0,/,0,:
        4,Standard,,0,1,1,1,1,1,0
        \(weekdays)
        7,Cycle,01/05/2026 08:00,01/30/2026 17:00,0,Standard
        10,1,2,3,4,5,39
        11,1,A,1d,,,,1
        11,2,B,1d,,,,1
        12,2,1,1,0
        12,1,2,1,0
        """
        XCTAssertThrowsError(try project(text)) { error in
            guard let failure = error as? MPX.Failure else {
                return XCTFail("expected MPX.Failure, got \(error)")
            }
            guard case .cannotSchedule(let reason) = failure else {
                return XCTFail("expected cannotSchedule, got \(failure)")
            }
            XCTAssertTrue(reason.contains("cycle"), reason)
        }
    }
}
