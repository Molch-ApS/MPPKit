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
import MPPKit

/// The custom field formula language as Microsoft Project documents it:
/// parsing and precedence, the functions, field references, dates on the
/// plan's calendar, summary roll-ups and graphical indicators.
final class FormulaTests: XCTestCase {
    private func d(_ y: Int, _ m: Int, _ day: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        MPPTime.date(y, m, day, h, min)
    }

    /// Monday 4 Jan 2027, Standard calendar, 480 minutes to the day.
    private func plan() -> Project {
        var p = Project(title: "Formulas", start: d(2027, 1, 4, 8))
        p.calendar = ProjectCalendar(name: "Standard")
        p.minutesPerDay = 480
        p.minutesPerWeek = 2_400
        p.daysPerMonth = 20
        return p
    }

    private func task(_ uid: Int, _ name: String = "Task", _ configure: (inout ProjectTask) -> Void = { _ in }) -> ProjectTask {
        var t = ProjectTask(uid: uid, name: name)
        configure(&t)
        return t
    }

    private func value(_ source: String, on task: ProjectTask, in project: Project) -> FormulaValue {
        Formula(source).evaluate(on: task, in: project)
    }

    private func number(_ source: String, on task: ProjectTask? = nil, in project: Project? = nil) -> Double? {
        let p = project ?? plan()
        let t = task ?? ProjectTask(uid: 1, name: "Task")
        if case .number(let n) = Formula(source).evaluate(on: t, in: p) { return n }
        return nil
    }

    private func string(_ source: String, on task: ProjectTask? = nil, in project: Project? = nil) -> String? {
        let p = project ?? plan()
        let t = task ?? ProjectTask(uid: 1, name: "Task")
        let result = Formula(source).evaluate(on: t, in: p)
        return result == .error ? nil : result.display(as: .text)
    }

    private func date(_ source: String, on task: ProjectTask? = nil, in project: Project? = nil) -> Date? {
        let p = project ?? plan()
        let t = task ?? ProjectTask(uid: 1, name: "Task")
        if case .date(let date) = Formula(source).evaluate(on: t, in: p) { return date }
        return nil
    }

    private func boolean(_ source: String, on task: ProjectTask? = nil, in project: Project? = nil) -> Bool? {
        let p = project ?? plan()
        let t = task ?? ProjectTask(uid: 1, name: "Task")
        if case .boolean(let value) = Formula(source).evaluate(on: t, in: p) { return value }
        return nil
    }

    private func assertError(_ source: String, on task: ProjectTask? = nil, in project: Project? = nil,
                             file: StaticString = #filePath, line: UInt = #line) {
        let p = project ?? plan()
        let t = task ?? ProjectTask(uid: 1, name: "Task")
        let result = Formula(source).evaluate(on: t, in: p)
        XCTAssertEqual(result, .error, "expected #ERROR for \(source)", file: file, line: line)
        XCTAssertEqual(result.display(), "#ERROR", file: file, line: line)
    }

    // MARK: - Precedence and operators

    func testArithmeticPrecedence() {
        XCTAssertEqual(number("1 + 2 * 3"), 7)
        XCTAssertEqual(number("(1 + 2) * 3"), 9)
        XCTAssertEqual(number("2 ^ 3 ^ 2"), 512)          // right-associative
        XCTAssertEqual(number("-2 ^ 2"), -4)              // as in VBA
        XCTAssertEqual(number("10 \\ 3"), 3)
        XCTAssertEqual(number("10 Mod 3"), 1)
        XCTAssertEqual(number("2 + 3 * 4 ^ 2"), 50)
    }

    func testLogicalAndComparisonPrecedence() {
        XCTAssertEqual(boolean("True Or False And False"), true)   // And first
        XCTAssertEqual(boolean("Not True And False"), false)       // Not first
        XCTAssertEqual(boolean("True Xor False Eqv False"), false) // Xor before Eqv
        XCTAssertEqual(boolean("True Eqv False Imp True"), true)   // Eqv before Imp
        XCTAssertEqual(boolean("1 + 2 = 3"), true)
        XCTAssertEqual(boolean("1 < 2 And 2 < 3"), true)
        XCTAssertEqual(boolean("1 = 1 And 2 = 2 Or 1 = 2"), true)
    }

    func testStringConcatenation() {
        XCTAssertEqual(string("\"a\" & \"b\" & \"c\""), "abc")
        XCTAssertEqual(string("1 + 2 & 3"), "33")
        let t = task(1, "Alpha")
        XCTAssertEqual(string("\"Task: \" & [Name]", on: t), "Task: Alpha")
    }

    func testBitwiseStyleOperatorsUseProjectBooleans() {
        XCTAssertEqual(boolean("Not False"), true)
        XCTAssertEqual(boolean("True And True"), true)
        XCTAssertEqual(boolean("True Or False"), true)
        XCTAssertEqual(boolean("True Xor True"), false)
        XCTAssertEqual(boolean("True Eqv True"), true)
        XCTAssertEqual(boolean("False Imp False"), true)
        XCTAssertEqual(boolean("False Imp True"), true)
    }

    // MARK: - Field references

    func testTaskFieldReferences() {
        var p = plan()
        var t = task(1, "Alpha")
        t.start = d(2027, 1, 4, 8)
        t.finish = d(2027, 1, 6, 17)
        t.durationDays = 2.5
        t.workHours = 20
        t.cost = 123.45
        t.percentComplete = 40
        t.outlineLevel = 2
        t.summary = false
        t.milestone = true
        t.text[1] = "Hello"
        t.numbers[1] = 3.5
        t.dateFields[1] = d(2027, 1, 4)
        t.flags[1] = true
        t.baselines[0] = Baseline(start: d(2027, 1, 4, 8), finish: d(2027, 1, 5, 17),
                                  durationDays: 2, workHours: 16, cost: 100)
        t.baselines[1] = Baseline(start: d(2027, 1, 4, 8), finish: d(2027, 1, 8, 17),
                                  durationDays: 5, workHours: 40, cost: 250)
        p.tasks = [t]

        XCTAssertEqual(number("[Duration]", on: t, in: p), 1200)
        XCTAssertEqual(number("[Work]", on: t, in: p), 1200)
        XCTAssertEqual(number("[Cost]", on: t, in: p), 123.45)
        XCTAssertEqual(number("[% Complete]", on: t, in: p), 40)
        XCTAssertEqual(number("[Percent Complete]", on: t, in: p), 40)
        XCTAssertEqual(number("[Outline Level]", on: t, in: p), 2)
        XCTAssertEqual(boolean("[Milestone]", on: t, in: p), true)
        XCTAssertEqual(string("[Name]", on: t, in: p), "Alpha")
        XCTAssertEqual(string("[Text1]", on: t, in: p), "Hello")
        XCTAssertEqual(string("[Text 1]", on: t, in: p), "Hello")
        XCTAssertEqual(number("[Number1]", on: t, in: p), 3.5)
        XCTAssertEqual(date("[Date1]", on: t, in: p), d(2027, 1, 4))
        XCTAssertEqual(boolean("[Flag1]", on: t, in: p), true)
        XCTAssertEqual(date("[Start]", on: t, in: p), d(2027, 1, 4, 8))
        XCTAssertEqual(date("[Finish]", on: t, in: p), d(2027, 1, 6, 17))
        XCTAssertEqual(date("[Baseline Start]", on: t, in: p), d(2027, 1, 4, 8))
        XCTAssertEqual(date("[Baseline Finish]", on: t, in: p), d(2027, 1, 5, 17))
        XCTAssertEqual(number("[Baseline Duration]", on: t, in: p), 960)
        XCTAssertEqual(number("[Baseline Work]", on: t, in: p), 960)
        XCTAssertEqual(number("[Baseline Cost]", on: t, in: p), 100)
        XCTAssertEqual(date("[Baseline1 Finish]", on: t, in: p), d(2027, 1, 8, 17))
        XCTAssertEqual(number("[Baseline 1 Duration]", on: t, in: p), 2400)
        XCTAssertEqual(number("[Unique ID]", on: t, in: p), 1)
    }

    func testRenamedFieldIsFoundByItsAlias() {
        var p = plan()
        p.fieldAliases["text1"] = "Code"
        p.fieldAliases["number2"] = "Effort"
        var t = task(1)
        t.text[1] = "A-12"
        t.numbers[2] = 7
        p.tasks = [t]
        XCTAssertEqual(string("[Code]", on: t, in: p), "A-12")
        XCTAssertEqual(number("[Effort]", on: t, in: p), 7)
        // The alias is case- and space-insensitive.
        XCTAssertEqual(string("[code]", on: t, in: p), "A-12")
    }

    func testResourceFieldReferences() {
        var p = plan()
        var r = Resource(uid: 1, name: "Ana")
        r.initials = "A"
        r.maxUnits = 0.5
        r.group = "Crew"
        r.code = "R1"
        r.text[1] = "Site"
        r.numbers[1] = 12
        r.costRateTables = [[PayRate(standardPerHour: 80, overtimePerHour: 120, costPerUse: 25)]]
        p.resources = [r]
        p.assignments = [Assignment(taskUID: 1, resourceUID: 1, units: 1)]
        p.assignments[0].workHours = 8
        p.assignments[0].cost = 640

        XCTAssertEqual(Formula("[Name]").evaluate(on: r, in: p).display(), "Ana")
        XCTAssertEqual(Formula("[Max Units]").evaluate(on: r, in: p), .number(50))
        XCTAssertEqual(Formula("[Standard Rate]").evaluate(on: r, in: p), .number(80))
        XCTAssertEqual(Formula("[Overtime Rate]").evaluate(on: r, in: p), .number(120))
        XCTAssertEqual(Formula("[Cost Per Use]").evaluate(on: r, in: p), .number(25))
        XCTAssertEqual(Formula("[Text1]").evaluate(on: r, in: p).display(), "Site")
        XCTAssertEqual(Formula("[Number1]").evaluate(on: r, in: p), .number(12))
        XCTAssertEqual(Formula("[Work]").evaluate(on: r, in: p), .number(480))
        XCTAssertEqual(Formula("[Cost]").evaluate(on: r, in: p), .number(640))
    }

    func testUnknownFieldAndFunctionAreErrors() {
        assertError("[No Such Field]")
        assertError("NoSuchFunction(1)")
        assertError("1 +")
        assertError("(")
    }

    // MARK: - Conversion functions

    func testConversionFunctions() {
        XCTAssertEqual(string("CStr(42)"), "42")
        XCTAssertEqual(number("CDbl(\"3.5\")"), 3.5)
        XCTAssertEqual(number("CInt(2.5)"), 2)      // VBA rounds half to even
        XCTAssertEqual(number("CInt(3.5)"), 4)
        XCTAssertEqual(date("CDate(\"1/4/2027\")"), d(2027, 1, 4))
        XCTAssertEqual(number("Val(\"12.5 days\")"), 12.5)
        XCTAssertEqual(number("Val(\"nonsense\")"), 0)
        XCTAssertEqual(string("Str(5)"), " 5")
        XCTAssertEqual(string("Str(-3)"), "-3")
        XCTAssertEqual(string("CStr(1.25)"), "1.25")
        assertError("CDbl(\"nonsense\")")
    }

    func testIsNullIsNumericAndIsDate() {
        var t = task(1)
        t.numbers[1] = 2
        t.dateFields[1] = d(2027, 1, 4)
        XCTAssertEqual(boolean("IsNull([Number2])", on: t), true)
        XCTAssertEqual(boolean("IsNull([Number1])", on: t), false)
        XCTAssertEqual(boolean("IsNull([Text1])", on: t), true)
        XCTAssertEqual(boolean("IsNumeric([Number1])", on: t), true)
        XCTAssertEqual(boolean("IsNumeric([Text1])", on: t), false)
        XCTAssertEqual(boolean("IsDate([Date1])", on: t), true)
        XCTAssertEqual(boolean("IsDate([Number1])", on: t), false)
        XCTAssertEqual(boolean("IsError(1/0)"), true)
    }

    func testFormatDatesAndNumbers() {
        XCTAssertEqual(string("Format(1234.5, \"#,##0.00\")"), "1,234.50")
        XCTAssertEqual(string("Format(0.256, \"0.0%\")"), "25.6%")
        XCTAssertEqual(string("Format(3, \"000\")"), "003")
        XCTAssertEqual(string("Format(#1/4/2027#, \"dddd\")"), "Monday")
        XCTAssertEqual(string("Format(#1/4/2027#, \"ddd\")"), "Mon")
        XCTAssertEqual(string("Format(#1/4/2027#, \"dd/mm/yyyy\")"), "04/01/2027")
        XCTAssertEqual(string("Format(#1/4/2027#, \"mmmm d, yyyy\")"), "January 4, 2027")
        XCTAssertEqual(string("Format(#1/4/2027#, \"q\")"), "1")
        XCTAssertEqual(string("Format(1234.5, \"Standard\")"), "1,234.50")
        XCTAssertEqual(string("Format(12.5, \"Fixed\")"), "12.50")
    }

    // MARK: - Math and string functions

    func testMathFunctions() {
        XCTAssertEqual(number("Abs(-5)"), 5)
        XCTAssertEqual(number("Int(-1.5)"), -2)
        XCTAssertEqual(number("Fix(-1.5)"), -1)
        XCTAssertEqual(number("Round(2.5)"), 2)
        XCTAssertEqual(number("Round(3.5)"), 4)
        XCTAssertEqual(number("Round(1.2345, 2)"), 1.23)
        XCTAssertEqual(number("Sgn(-3)"), -1)
        XCTAssertEqual(number("Sgn(0)"), 0)
        XCTAssertEqual(number("Sgn(3)"), 1)
        XCTAssertEqual(number("Sqr(9)"), 3)
        XCTAssertEqual(number("Exp(0)"), 1)
        XCTAssertEqual(number("Log(1)"), 0)
        assertError("Sqr(-1)")
        assertError("Log(0)")
    }

    func testStringFunctions() {
        XCTAssertEqual(string("Len(\"hello\")"), "5")
        XCTAssertEqual(string("Left(\"abcdef\", 3)"), "abc")
        XCTAssertEqual(string("Right(\"abcdef\", 3)"), "def")
        XCTAssertEqual(string("Mid(\"abcdef\", 2, 3)"), "bcd")
        XCTAssertEqual(string("Mid(\"abcdef\", 4)"), "def")
        XCTAssertEqual(number("InStr(\"abcdef\", \"cd\")"), 3)
        XCTAssertEqual(number("InStr(3, \"abcdef\", \"c\")"), 3)
        XCTAssertEqual(number("InStr(\"abcdef\", \"zz\")"), 0)
        XCTAssertEqual(string("LCase(\"ABC\")"), "abc")
        XCTAssertEqual(string("UCase(\"abc\")"), "ABC")
        XCTAssertEqual(string("Trim(\"  ab  \")"), "ab")
        XCTAssertEqual(string("LTrim(\"  ab  \")"), "ab  ")
        XCTAssertEqual(string("RTrim(\"  ab  \")"), "  ab")
        XCTAssertEqual(number("Len(Left(\"abcdef\", 2) & Right(\"abcdef\", 2))"), 4)
    }

    // MARK: - Program flow

    func testProgramFlowFunctions() {
        XCTAssertEqual(string("IIf(1 = 1, \"yes\", \"no\")"), "yes")
        XCTAssertEqual(string("IIf(1 = 2, \"yes\", \"no\")"), "no")
        XCTAssertEqual(string("Switch(False, \"a\", True, \"b\", True, \"c\")"), "b")
        XCTAssertEqual(string("Choose(2, \"a\", \"b\", \"c\")"), "b")
        XCTAssertEqual(string("Choose(9, \"a\", \"b\")"), "")
        XCTAssertEqual(Formula("Choose(9, \"a\", \"b\")").evaluate(on: ProjectTask(uid: 1), in: plan()), .null)
    }

    // MARK: - Dates

    func testDateComponentsAndConstruction() {
        XCTAssertEqual(number("Year(#1/4/2027#)"), 2027)
        XCTAssertEqual(number("Month(#1/4/2027#)"), 1)
        XCTAssertEqual(number("Day(#1/4/2027#)"), 4)
        XCTAssertEqual(number("Weekday(#1/4/2027#)"), 2)   // Monday, Sunday = 1
        XCTAssertEqual(date("DateSerial(2027, 1, 4)"), d(2027, 1, 4))
        XCTAssertEqual(date("DateValue(\"January 4, 2027\")"), d(2027, 1, 4))
        XCTAssertEqual(date("DateAdd(\"d\", 7, #1/4/2027#)"), d(2027, 1, 11))
        XCTAssertEqual(date("DateAdd(\"m\", 1, #1/31/2027#)"), d(2027, 2, 28))
        XCTAssertEqual(number("DateDiff(\"d\", #1/1/2027#, #1/11/2027#)"), 10)
        XCTAssertEqual(number("DateDiff(\"m\", #1/31/2027#, #3/1/2027#)"), 1)
        XCTAssertEqual(number("DatePart(\"q\", #4/15/2027#)"), 2)
        XCTAssertEqual(number("DatePart(\"d\", #4/15/2027#)"), 15)

        let t = task(1) { $0.start = d(2027, 1, 4, 8, 30) }
        XCTAssertEqual(number("Hour([Start])", on: t), 8)
        XCTAssertEqual(number("Minute([Start])", on: t), 30)
    }

    func testDateArithmeticUsesDays() {
        XCTAssertEqual(date("#1/4/2027# + 7"), d(2027, 1, 11))
        XCTAssertEqual(date("#1/11/2027# - 7"), d(2027, 1, 4))
        XCTAssertEqual(number("#1/11/2027# - #1/4/2027#"), 7)
        XCTAssertEqual(boolean("#1/4/2027# < #1/5/2027#"), true)
        XCTAssertEqual(date("DateAdd(\"h\", 2, #1/4/2027 08:00#)"), d(2027, 1, 4, 10))
    }

    func testNowAndDateReturnDates() {
        XCTAssertNotNil(date("Date()"))
        XCTAssertNotNil(date("Now()"))
        let today = Formula("Date()").evaluate(on: ProjectTask(uid: 1), in: plan())
        XCTAssertNotEqual(today, .null)
        XCTAssertEqual(today.display(as: .date).split(separator: "/").count, 3)
    }

    // MARK: - Project's own date and duration functions

    func testProjDateAddAndSubUseWorkingTime() {
        // 480 working minutes fill Monday 08:00 to 17:00.
        XCTAssertEqual(date("ProjDateAdd(#1/4/2027 08:00#, 480)"), d(2027, 1, 4, 17))
        // Another 60 minutes starts the next morning.
        XCTAssertEqual(date("ProjDateAdd(#1/4/2027 08:00#, 540)"), d(2027, 1, 5, 9))
        // Friday 16:00 plus two hours crosses the weekend.
        XCTAssertEqual(date("ProjDateAdd(#1/8/2027 16:00#, 120)"), d(2027, 1, 11, 9))
        // Monday 08:00 less an hour is Friday 16:00.
        XCTAssertEqual(date("ProjDateSub(#1/4/2027 08:00#, 60)"), d(2027, 1, 1, 16))
        XCTAssertEqual(date("ProjDateAdd(#1/8/2027 16:00#, 120, \"Standard\")"), d(2027, 1, 11, 9))
        assertError("ProjDateAdd(#1/4/2027 08:00#, 60, \"No such calendar\")")
    }

    func testProjDateDiffCountsWorkingTimeAcrossWeekend() {
        // Friday 15:00 to Monday 10:00: two hours Friday and two on Monday.
        XCTAssertEqual(number("ProjDateDiff(#1/8/2027 15:00#, #1/11/2027 10:00#)"), 240)
        // A date range wholly over a weekend holds no working time.
        XCTAssertEqual(number("ProjDateDiff(#1/9/2027 08:00#, #1/10/2027 17:00#)"), 0)
        // The sign follows the order of the dates.
        XCTAssertEqual(number("ProjDateDiff(#1/11/2027 10:00#, #1/8/2027 15:00#)"), -240)
    }

    func testDurationFunctions() {
        let t = task(1) { $0.durationDays = 2 }
        XCTAssertEqual(number("ProjDurValue([Duration])", on: t), 960)
        XCTAssertEqual(number("ProjDurValue(\"3d\")"), 1_440)
        XCTAssertEqual(number("ProjDurValue(\"4h\")"), 240)
        XCTAssertEqual(number("ProjDurConv([Duration], \"h\")", on: t), 16)
        XCTAssertEqual(number("ProjDurConv([Duration], \"d\")", on: t), 2)
        XCTAssertEqual(number("ProjDurConv([Duration], \"m\")", on: t), 960)
        // ProjDurFormat is not one of Project's formula functions.
        assertError("ProjDurFormat([Duration], \"h\")")
        // A duration is minutes: two days divided by a day is two.
        XCTAssertEqual(number("[Duration] / 480", on: t), 2)
    }

    // MARK: - Null, NA and errors

    func testNullAndNAHandling() {
        var t = task(1)
        t.text[1] = ""
        t.dateFields[1] = d(2027, 1, 4)
        XCTAssertEqual(value("[Text1]", on: t, in: plan()), .null)
        XCTAssertEqual(value("[Date2]", on: t, in: plan()), .null)
        XCTAssertEqual(value("[Date2]", on: t, in: plan()).display(as: .date), "NA")
        XCTAssertEqual(boolean("IsNull([Date2])", on: t), true)
        XCTAssertEqual(string("IIf(IsNull([Date2]), \"NA\", \"set\")", on: t), "NA")
        XCTAssertEqual(number("[Number1] + 1", on: t), 1)   // an empty number is 0
        XCTAssertEqual(string("CStr([Number1])", on: t), "")
        XCTAssertEqual(boolean("[Flag9]", on: t), false)    // a flag is No until set
    }

    func testDivisionByZeroAndTypeErrorsAreERROR() {
        assertError("1 / 0")
        assertError("1 \\ 0")
        assertError("1 Mod 0")
        assertError("\"abc\" * 2")
        assertError("Year([Date2])")
        XCTAssertEqual(Formula("1 / 0").evaluate(on: ProjectTask(uid: 1), in: plan()).display(), "#ERROR")
    }

    func testEmptyFormulaIsAnError() {
        assertError("")
        assertError("   ")
    }

    // MARK: - Summary roll-ups

    func testSummaryRollUps() {
        var p = plan()
        var summary = task(1, "Summary")
        summary.outlineLevel = 1
        summary.summary = true
        summary.numbers[1] = 99
        var childSummary = task(3, "Child summary")
        childSummary.outlineLevel = 2
        childSummary.parentUID = 1
        childSummary.summary = true
        childSummary.numbers[1] = 88
        var a = task(2, "A"); a.outlineLevel = 2; a.parentUID = 1; a.numbers[1] = 10
        var b = task(4, "B"); b.outlineLevel = 3; b.parentUID = 3; b.numbers[1] = 20
        var c = task(5, "C"); c.outlineLevel = 3; c.parentUID = 3; c.numbers[1] = 30
        p.tasks = [summary, a, childSummary, b, c]

        let formula = Formula("[Number1]")
        let before = p
        let sums = p.formulaValues(formula, summary: .sum)
        XCTAssertEqual(sums[1], .number(60))
        XCTAssertEqual(sums[3], .number(50))
        XCTAssertEqual(sums[2], .number(10))
        XCTAssertEqual(sums[4], .number(20))
        XCTAssertEqual(p, before, "evaluating a formula must not change the plan")

        XCTAssertEqual(p.formulaValues(formula, summary: .max)[1], .number(30))
        XCTAssertEqual(p.formulaValues(formula, summary: .min)[1], .number(10))
        XCTAssertEqual(p.formulaValues(formula, summary: .average)[1], .number(20))
        // Project's Count All counts every task under the summary, the child
        // summary included, not just the leaves that carry a value.
        XCTAssertEqual(p.formulaValues(formula, summary: .count)[1], .number(4))
        XCTAssertEqual(p.formulaValues(formula, summary: .count)[3], .number(2))

        let own = p.formulaValues(formula, summary: .own)
        XCTAssertEqual(own[1], .number(99))
        XCTAssertEqual(own[3], .number(88))
        XCTAssertEqual(own[2], .number(10))

        let durations = p.formulaValues(Formula("[Duration]"), summary: .sum)
        XCTAssertEqual(durations[1], .number(3 * 480))   // three leaves, one day each
    }

    // MARK: - Graphical indicators

    func testIndicatorTestsAndFirstMatch() {
        let indicators = [
            FormulaIndicator(test: .lessThan, value: .number(0), indicator: 1),
            FormulaIndicator(test: .isWithin, value: .number(0), to: .number(10), indicator: 2),
            FormulaIndicator(test: .greaterThan, value: .number(10), indicator: 3),
        ]
        XCTAssertEqual(indicators.indicator(for: .number(-5)), 1)
        XCTAssertEqual(indicators.indicator(for: .number(5)), 2)
        XCTAssertEqual(indicators.indicator(for: .number(10)), 2)
        XCTAssertEqual(indicators.indicator(for: .number(11)), 3)
        XCTAssertNil(indicators.indicator(for: .null))
    }

    func testTextIndicatorTests() {
        let indicators = [
            FormulaIndicator(test: .equals, value: .string("Done"), indicator: 1),
            FormulaIndicator(test: .contains, value: .string("urgent"), indicator: 2),
            FormulaIndicator(test: .doesNotContain, value: .string("hold"), indicator: 3),
        ]
        XCTAssertEqual(indicators.indicator(for: .string("done")), 1)
        XCTAssertEqual(indicators.indicator(for: .string("Urgent work")), 2)
        XCTAssertEqual(indicators.indicator(for: .string("Waiting")), 3)
        XCTAssertNil(indicators.indicator(for: .string("On hold")))
    }

    func testEveryIndicatorTest() {
        let cases: [(FormulaIndicator, FormulaValue, FormulaValue)] = [
            (FormulaIndicator(test: .equals, value: .number(5), indicator: 7), .number(5), .number(6)),
            (FormulaIndicator(test: .doesNotEqual, value: .number(5), indicator: 7), .number(6), .number(5)),
            (FormulaIndicator(test: .greaterThan, value: .number(5), indicator: 7), .number(6), .number(5)),
            (FormulaIndicator(test: .greaterThanOrEqual, value: .number(5), indicator: 7), .number(5), .number(4)),
            (FormulaIndicator(test: .lessThan, value: .number(5), indicator: 7), .number(4), .number(5)),
            (FormulaIndicator(test: .lessThanOrEqual, value: .number(5), indicator: 7), .number(5), .number(6)),
            (FormulaIndicator(test: .isWithin, value: .number(1), to: .number(9), indicator: 7),
             .number(5), .number(10)),
            (FormulaIndicator(test: .isNotWithin, value: .number(1), to: .number(9), indicator: 7),
             .number(10), .number(5)),
            (FormulaIndicator(test: .contains, value: .string("bc"), indicator: 7),
             .string("abcd"), .string("xyz")),
            (FormulaIndicator(test: .doesNotContain, value: .string("bc"), indicator: 7),
             .string("xyz"), .string("abcd")),
        ]
        for (indicator, match, miss) in cases {
            XCTAssertTrue(indicator.matches(match), "\(indicator.test) should match \(match)")
            XCTAssertFalse(indicator.matches(miss), "\(indicator.test) should not match \(miss)")
        }
    }
}
