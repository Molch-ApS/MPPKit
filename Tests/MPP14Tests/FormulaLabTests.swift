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
@testable import MPP14
import MPPCFB
import MPPModel

/// Custom field formulas against the plans Microsoft Project saved for issue
/// #1146 phase 2. Each scenario reads the plan Project saved, checks every
/// value the transcript printed against the value the plan carries, and then
/// recomputes the formula with MPPKit.
///
/// Project did not calculate the formula fields in this run: the lab set the
/// formula text but never enabled the field's formula attribute, so the plan
/// and the transcript hold the field's empty value (0, blank, False or NA).
/// The comparisons that need Project's calculated value are skipped on Linux
/// and expected failures on Apple platforms, with that reason; `lab.ps1` now
/// calls `CustomFieldPropertiesEx` with Attribute = pjFieldAttributeFormula so
/// the next run fills them in.
final class FormulaLabTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private var directory: URL { Self.root.appendingPathComponent("Tests/Files/Formulas") }

    private func file(_ name: String) throws -> Project {
        try MPP14File(path: directory.appendingPathComponent("\(name).mpp").path).readProject()
    }

    // MARK: - Project's printed results

    private struct OracleRow {
        let field: String
        let id: Int
        let name: String
        let value: String
        let formula: String

        var kind: FormulaValue.FieldType {
            if field.hasPrefix("Text") { return .text }
            if field.hasPrefix("Number") { return .number }
            if field.hasPrefix("Date") { return .date }
            return .flag
        }

        var expected: FormulaValue {
            if value == "#ERROR" { return .error }
            switch kind {
            case .text:
                return value.isEmpty ? .null : .string(value)
            case .number:
                return .number(Double(value) ?? 0)
            case .date:
                return value.isEmpty || value == "NA" ? .null : FormulaLabTests.parseDate(value)
            case .flag:
                return .boolean(value == "True")
            default:
                return .null
            }
        }

        /// Project's own empty value for the field; a formula field that was
        /// never calculated keeps this value in the plan.
        var isDefault: Bool {
            switch kind {
            case .text: return value.isEmpty
            case .number: return Double(value) == 0
            case .date: return value.isEmpty || value == "NA"
            case .flag: return value == "False"
            default: return true
            }
        }
    }

    private struct OracleKey: Hashable {
        let scenario: String
        let block: String
        let field: String
        let id: Int
    }

    private lazy var oracle: [String: [String: [OracleKey: OracleRow]]] = parseOracle()

    private func parseOracle() -> [String: [String: [OracleKey: OracleRow]]] {
        var out: [String: [String: [OracleKey: OracleRow]]] = [:]
        guard let text = try? String(contentsOf: directory.appendingPathComponent("project-results.txt"),
                                     encoding: .utf8) else { return out }
        var scenario = "", block = ""
        for raw in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = String(raw).trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("== ") && line.hasSuffix(" ==") {
                scenario = String(line.dropFirst(3).dropLast(3))
                block = ""
                continue
            }
            if line.hasPrefix("-- ") && line.hasSuffix(" --") {
                block = String(line.dropFirst(3).dropLast(3))
                continue
            }
            guard !scenario.isEmpty, line.contains(" <= "), line.contains("|") else { continue }
            let sides = line.components(separatedBy: " <= ")
            guard sides.count >= 2 else { continue }
            let columns = sides[0].split(separator: "|", omittingEmptySubsequences: false)
                .map { String($0).trimmingCharacters(in: .whitespaces) }
            guard columns.count == 4, let id = Int(columns[1]) else { continue }
            let field = columns[0]
            // The task and resource transcripts print the same four columns.
            guard field.hasPrefix("Text") || field.hasPrefix("Number")
                    || field.hasPrefix("Date") || field.hasPrefix("Flag") else { continue }
            let row = OracleRow(field: field, id: id, name: columns[2], value: columns[3],
                                formula: sides.dropFirst().joined(separator: " <= "))
            out[scenario, default: [:]][block, default: [:]][OracleKey(scenario: scenario, block: block,
                                                                      field: field, id: id)] = row
        }
        return out
    }

    /// `yyyy-MM-ddTHH:mm`, as `project-results.txt` prints dates.
    private static func parseDate(_ text: String) -> FormulaValue {
        let parts = text.split(separator: "T")
        guard parts.count == 2 else { return .null }
        let day = parts[0].split(separator: "-").compactMap { Int($0) }
        let time = parts[1].split(separator: ":").compactMap { Int($0) }
        guard day.count == 3, time.count >= 2 else { return .null }
        return .date(MPPTime.date(day[0], day[1], day[2], time[0], time[1]))
    }

    private func rows(_ scenario: String, block: String = "") -> [OracleKey: OracleRow] {
        oracle[scenario]?[block] ?? [:]
    }

    // MARK: - Values

    private func number(in field: String) -> Int? {
        Int(field.drop(while: { !$0.isNumber }))
    }

    /// The value Project's object model gives for a field that the plan does not
    /// carry: a missing text is blank, a missing number 0, a missing date NA and
    /// a missing flag No.
    private func planValue(_ row: OracleRow, in project: Project) -> FormulaValue {
        guard let n = number(in: row.field) else { return .null }
        if let task = project.tasks.first(where: { $0.rowID == row.id }) {
            switch row.kind {
            case .text: return task.text[n].map { .string($0) } ?? .null
            case .number: return .number(task.numbers[n] ?? 0)
            case .date: return task.dateFields[n].map { .date($0) } ?? .null
            case .flag: return .boolean(task.flags[n] ?? false)
            default: return .null
            }
        }
        if let resource = project.resources.first(where: { $0.rowID == row.id }) {
            switch row.kind {
            case .text: return resource.text[n].map { .string($0) } ?? .null
            case .number: return .number(resource.numbers[n] ?? 0)
            case .date: return resource.dateFields[n].map { .date($0) } ?? .null
            case .flag: return .boolean(resource.flags[n] ?? false)
            default: return .null
            }
        }
        return .null
    }

    private func equals(_ a: FormulaValue, _ b: FormulaValue) -> Bool {
        switch (a, b) {
        case (.null, .null), (.error, .error):
            return true
        case (.null, .string(let s)), (.string(let s), .null):
            return s.isEmpty
        case (.string(let x), .string(let y)):
            return x == y
        case (.number(let x), .number(let y)):
            return abs(x - y) < 1e-9
        case (.date(let x), .date(let y)):
            return abs(x.timeIntervalSince(y)) < 60
        case (.boolean(let x), .boolean(let y)):
            return x == y
        default:
            return false
        }
    }

    private func assertValue(_ got: FormulaValue, _ want: FormulaValue,
                             _ message: @autoclosure () -> String,
                             file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(equals(got, want), "\(message()): got \(got), Project \(want)",
                      file: file, line: line)
    }

    // MARK: - Project wrote what it printed

    /// Every value in `project-results.txt` is also the value Project saved in
    /// the plan: the two halves of the oracle agree, including the empty value
    /// of a formula field this run never calculated.
    func testPrintoutMatchesSavedPlans() throws {
        for (scenario, blocks) in oracle {
            for (block, rows) in blocks {
                let name = scenario == "summary-rollups" ? "\(scenario)-\(block)" : scenario
                let project = try file(name)
                for row in rows.values {
                    let got = planValue(row, in: project)
                    // Project prints #ERROR but stores no value in the field.
                    if row.expected == .error && got == .null { continue }
                    assertValue(got, row.expected, "\(name) \(row.field) id \(row.id) \(row.name)")
                }
            }
        }
    }

    // MARK: - Comparisons against Project's saved inputs

    private func check(_ source: String, on task: ProjectTask, in project: Project,
                       equals expected: FormulaValue,
                       file: StaticString = #filePath, line: UInt = #line) {
        assertValue(Formula(source).evaluate(on: task, in: project), expected, source,
                    file: file, line: line)
    }

    private func check(_ source: String, on resource: Resource, in project: Project,
                       equals expected: FormulaValue,
                       file: StaticString = #filePath, line: UInt = #line) {
        assertValue(Formula(source).evaluate(on: resource, in: project), expected, source,
                    file: file, line: line)
    }

    /// `task-fields`: every formula references a value Project saved on the task,
    /// so the plan itself is the oracle even though the formula field is empty.
    func testTaskFields() throws {
        let project = try file("task-fields")
        let task = try XCTUnwrap(project.tasks.first { $0.rowID == 1 })
        let minutes = Double(project.minutesPerDay)

        check("[Duration]", on: task, in: project, equals: .number(task.durationDays * minutes))
        check("[% Complete]", on: task, in: project, equals: .number(Double(task.percentComplete)))
        check("[Percent Complete]", on: task, in: project, equals: .number(Double(task.percentComplete)))
        check("[Name]", on: task, in: project, equals: .string(task.name))
        check("[Text1]", on: task, in: project, equals: .string(try XCTUnwrap(task.text[1])))
        check("[Number1]", on: task, in: project, equals: .number(try XCTUnwrap(task.numbers[1])))
        check("[Date1]", on: task, in: project, equals: .date(try XCTUnwrap(task.dateFields[1])))
        check("[Flag1]", on: task, in: project, equals: .boolean(try XCTUnwrap(task.flags[1])))
        check("[Start]", on: task, in: project, equals: .date(try XCTUnwrap(task.start)))
        check("[Finish]", on: task, in: project, equals: .date(try XCTUnwrap(task.finish)))
        check("[Unique ID]", on: task, in: project, equals: .number(Double(task.uid)))
        check("[Outline Level]", on: task, in: project, equals: .number(Double(task.outlineLevel)))
    }

    /// `field-alias`: Project saved the alias, and Text1 carries the value.
    func testFieldAlias() throws {
        let project = try file("field-alias")
        let task = try XCTUnwrap(project.tasks.first { $0.rowID == 1 })
        let value = try XCTUnwrap(task.text[1])
        XCTAssertEqual(project.fieldAliases["text1"], "Code")
        check("[Code]", on: task, in: project, equals: .string(value))
        check("[code]", on: task, in: project, equals: .string(value))
    }

    /// `resource-fields`: the resource and its assignment carry every input.
    func testResourceFields() throws {
        let project = try file("resource-fields")
        let resource = try XCTUnwrap(project.resources.first { $0.rowID == 1 })
        let assignment = try XCTUnwrap(project.assignments.first { $0.resourceUID == resource.uid })
        let rate = try XCTUnwrap(resource.costRateTables.first?.last)

        check("[Name]", on: resource, in: project, equals: .string(resource.name))
        check("[Max Units]", on: resource, in: project, equals: .number(resource.maxUnits * 100))
        check("[Standard Rate]", on: resource, in: project, equals: .number(rate.standardPerHour))
        check("[Overtime Rate]", on: resource, in: project, equals: .number(rate.overtimePerHour))
        check("[Cost Per Use]", on: resource, in: project, equals: .number(rate.costPerUse))
        check("[Text1]", on: resource, in: project, equals: .string(try XCTUnwrap(resource.text[1])))
        check("[Number1]", on: resource, in: project, equals: .number(try XCTUnwrap(resource.numbers[1])))
        check("[Work]", on: resource, in: project, equals: .number(assignment.workHours * 60))
        check("[Cost]", on: resource, in: project, equals: .number(assignment.cost))
    }

    /// `duration-functions`: the plan's own day and the task's duration are the
    /// oracle. `ProjDurFormat` is not a Project formula function, so the fixed
    /// lab no longer sets it.
    func testDurationFunctions() throws {
        let project = try file("duration-functions")
        let task = try XCTUnwrap(project.tasks.first { $0.rowID == 1 })
        let day = Double(project.minutesPerDay)
        let minutes = task.durationDays * day

        check("ProjDurValue([Duration])", on: task, in: project, equals: .number(minutes))
        check("ProjDurValue(\"3d\")", on: task, in: project, equals: .number(3 * day))
        check("ProjDurValue(\"4h\")", on: task, in: project, equals: .number(240))
        check("ProjDurConv([Duration], \"h\")", on: task, in: project, equals: .number(minutes / 60))
        check("ProjDurConv([Duration], \"d\")", on: task, in: project, equals: .number(minutes / day))
        check("ProjDurConv([Duration], \"m\")", on: task, in: project, equals: .number(minutes))
        check("[Duration] / 480", on: task, in: project, equals: .number(task.durationDays))
    }

    /// `indicator-values`: Number1 is what Project saved, and that is what the
    /// graphical-indicator rules compare.
    func testIndicatorValues() throws {
        let project = try file("indicator-values")
        for task in project.tasks {
            guard let value = task.numbers[1] else { continue }
            check("[Number1]", on: task, in: project, equals: .number(value))
        }
    }

    /// The one formula value Project did calculate in this run: the file named
    /// `summary-rollups-Average` used SummaryCalc 2, which is
    /// `pjCalcRollupCountAll`, not Average. Project wrote 4 on the top summary
    /// (A, child summary, B and C) and 2 on the child summary (B and C).
    func testSummaryCountAllMatchesProject() throws {
        let project = try file("summary-rollups-Average")
        guard project.task(uid: 1)?.numbers[2] == 4 else {
            throw XCTSkip("this run's Average file holds Count All; a rerun with the fixed constants will hold Average")
        }
        XCTAssertEqual(project.task(uid: 1)?.numbers[2], 4)
        XCTAssertEqual(project.task(uid: 3)?.numbers[2], 2)

        let values = project.formulaValues(Formula("[Number1]"), summary: .count)
        XCTAssertEqual(values[1], .number(4))
        XCTAssertEqual(values[3], .number(2))
        XCTAssertEqual(values[2], .number(10))
        XCTAssertEqual(values[4], .number(20))
        XCTAssertEqual(values[5], .number(30))
    }

    // MARK: - Comparisons against Project's printed formula values

    private struct Case {
        let field: String
        let source: String
        var id: Int = 1
        var resource = false
    }

    private func assertPrinted(_ scenario: String, block: String = "", _ cases: [Case],
                               file: StaticString = #filePath, line: UInt = #line) throws {
        let project = try self.file(scenario == "summary-rollups" ? "\(scenario)-\(block)" : scenario)
        let printed = rows(scenario, block: block)
        for item in cases {
            guard let row = printed[OracleKey(scenario: scenario, block: block,
                                              field: item.field, id: item.id)] else {
                XCTFail("\(scenario): project-results has no \(item.field) for \(item.id)",
                        file: file, line: line)
                continue
            }
            let got: FormulaValue
            if item.resource {
                guard let resource = project.resources.first(where: { $0.rowID == item.id }) else {
                    XCTFail("\(scenario): no resource \(item.id)", file: file, line: line)
                    continue
                }
                got = Formula(item.source).evaluate(on: resource, in: project)
            } else {
                guard let task = project.tasks.first(where: { $0.rowID == item.id }) else {
                    XCTFail("\(scenario): no task \(item.id)", file: file, line: line)
                    continue
                }
                got = Formula(item.source).evaluate(on: task, in: project)
            }
            assertValue(got, row.expected, "\(scenario): \(item.field) \(item.source)",
                        file: file, line: line)
        }
    }

    private func hasCalculatedValues(_ scenario: String, block: String = "") -> Bool {
        rows(scenario, block: block).values.contains { !$0.isDefault }
    }

    /// One formula whose Project answer is not the field's empty value decides
    /// whether this scenario ran: another field may carry an input value that
    /// looks calculated, as Date1 does in `conversion-functions`.
    private func hasCalculatedValue(_ scenario: String, field: String, id: Int = 1) -> Bool {
        guard let row = rows(scenario)[OracleKey(scenario: scenario, block: "",
                                                  field: field, id: id)] else { return false }
        return !row.isDefault
    }

    /// Compare MPPKit's answer with what Project printed. This run saved no
    /// calculated formula values, so the comparison is a skip on Linux and an
    /// expected failure on Apple platforms; after a rerun with the fixed lab the
    /// same comparison runs normally.
    private func comparePrinted(_ scenario: String, sentinel: String, _ cases: [Case], reason: String,
                                file: StaticString = #filePath, line: UInt = #line) throws {
        if hasCalculatedValue(scenario, field: sentinel) {
            try assertPrinted(scenario, cases, file: file, line: line)
            return
        }
        #if os(macOS)
        XCTExpectFailure(reason) {
            try? assertPrinted(scenario, cases, file: file, line: line)
        }
        #else
        throw XCTSkip(reason)
        #endif
    }

    func testOperatorsPrecedence() throws {
        try comparePrinted("operators-precedence", sentinel: "Text1", [
            Case(field: "Text1", source: "1 + 2 * 3"),
            Case(field: "Text2", source: "(1 + 2) * 3"),
            Case(field: "Text3", source: "2 ^ 3 ^ 2"),
            Case(field: "Text4", source: "-2 ^ 2"),
            Case(field: "Text5", source: "10 \\ 3"),
            Case(field: "Text6", source: "10 Mod 3"),
            Case(field: "Text7", source: "2 + 3 * 4 ^ 2"),
            Case(field: "Flag1", source: "True Or False And False"),
            Case(field: "Flag2", source: "Not True And False"),
            Case(field: "Flag3", source: "True Xor False Eqv False"),
            Case(field: "Flag4", source: "True Eqv False Imp True"),
            Case(field: "Flag5", source: "1 + 2 = 3"),
            Case(field: "Flag6", source: "1 < 2 And 2 < 3"),
            Case(field: "Flag7", source: "1 = 1 And 2 = 2 Or 1 = 2"),
        ], reason: "Project stored the formulas but did not calculate them: the lab never enabled the formula attribute")
    }

    func testStringConcatenation() throws {
        try comparePrinted("string-concatenation", sentinel: "Text1", [
            Case(field: "Text1", source: "\"a\" & \"b\" & \"c\""),
            Case(field: "Text2", source: "1 + 2 & 3"),
            Case(field: "Text3", source: "\"Task: \" & [Name]"),
        ], reason: "Project stored the formulas but did not calculate them: the lab never enabled the formula attribute")
    }

    func testConversionFunctions() throws {
        try comparePrinted("conversion-functions", sentinel: "Text2", [
            Case(field: "Text2", source: "CStr(42)"),
            Case(field: "Number2", source: "CInt(2.5)"),
            Case(field: "Number3", source: "CInt(3.5)"),
            Case(field: "Date1", source: "CDate(\"January 4, 2027\")"),
            Case(field: "Number4", source: "Val(\"12.5 days\")"),
            Case(field: "Number5", source: "Val(\"nonsense\")"),
            Case(field: "Text3", source: "Str(5)"),
            Case(field: "Text4", source: "Str(-3)"),
            Case(field: "Text5", source: "CStr(1.25)"),
            Case(field: "Flag1", source: "IsNull([Number19])"),
            Case(field: "Flag2", source: "IsNull([Number20])"),
            Case(field: "Flag3", source: "IsNull([Text1])"),
            Case(field: "Flag4", source: "IsNumeric([Number20])"),
            Case(field: "Flag5", source: "IsNumeric([Text1])"),
            Case(field: "Flag6", source: "IsDate([Date1])"),
            Case(field: "Flag7", source: "IsDate([Number20])"),
            Case(field: "Flag8", source: "IsError(1/0)"),
            Case(field: "Text6", source: "CDbl(\"nonsense\")"),
        ], reason: "Project stored the formulas but did not calculate them: the lab never enabled the formula attribute")
    }

    func testFormatFunctions() throws {
        try comparePrinted("format", sentinel: "Text4", [
            Case(field: "Text4", source: "Format(DateValue(\"January 4, 2027\"), \"dddd\")"),
            Case(field: "Text5", source: "Format(DateValue(\"January 4, 2027\"), \"ddd\")"),
            Case(field: "Text6", source: "Format(DateValue(\"January 4, 2027\"), \"dd/mm/yyyy\")"),
            Case(field: "Text7", source: "Format(DateValue(\"January 4, 2027\"), \"mmmm d, yyyy\")"),
            Case(field: "Text8", source: "Format(DateValue(\"January 4, 2027\"), \"q\")"),
        ], reason: "Project stored the formulas but did not calculate them: the lab never enabled the formula attribute")
    }

    func testMathFunctions() throws {
        try comparePrinted("math-functions", sentinel: "Number1", [
            Case(field: "Number1", source: "Abs(-5)"),
            Case(field: "Number2", source: "Int(-1.5)"),
            Case(field: "Number3", source: "Fix(-1.5)"),
            Case(field: "Number4", source: "Round(2.5)"),
            Case(field: "Number5", source: "Round(3.5)"),
            Case(field: "Number6", source: "Int(1.2345 * 100 + 0.5) / 100"),
            Case(field: "Number7", source: "Sgn(-3)"),
            Case(field: "Number8", source: "Sgn(0)"),
            Case(field: "Number9", source: "Sgn(3)"),
            Case(field: "Number10", source: "Sqr(9)"),
            Case(field: "Number11", source: "Exp(0)"),
            Case(field: "Number12", source: "Log(1)"),
            Case(field: "Text1", source: "Sqr(-1)"),
            Case(field: "Text2", source: "Log(0)"),
        ], reason: "Project stored the formulas but did not calculate them: the lab never enabled the formula attribute")
    }

    func testStringFunctions() throws {
        try comparePrinted("string-functions", sentinel: "Text1", [
            Case(field: "Text1", source: "Len(\"hello\")"),
            Case(field: "Text2", source: "Left(\"abcdef\", 3)"),
            Case(field: "Text3", source: "Right(\"abcdef\", 3)"),
            Case(field: "Text4", source: "Mid(\"abcdef\", 2, 3)"),
            Case(field: "Text5", source: "Mid(\"abcdef\", 4)"),
            Case(field: "Number1", source: "InStr(\"abcdef\", \"cd\")"),
            Case(field: "Number2", source: "InStr(Mid(\"abcdef\", 3), \"c\") + 2"),
            Case(field: "Number3", source: "InStr(\"abcdef\", \"zz\")"),
            Case(field: "Text6", source: "LCase(\"ABC\")"),
            Case(field: "Text7", source: "UCase(\"abc\")"),
            Case(field: "Text8", source: "Trim(\"  ab  \")"),
            Case(field: "Text9", source: "LTrim(\"  ab  \")"),
            Case(field: "Text10", source: "RTrim(\"  ab  \")"),
            Case(field: "Number4", source: "Len(Left(\"abcdef\", 2) & Right(\"abcdef\", 2))"),
        ], reason: "Project stored the formulas but did not calculate them: the lab never enabled the formula attribute")
    }

    func testProgramFlow() throws {
        try comparePrinted("program-flow", sentinel: "Text1", [
            Case(field: "Text1", source: "Switch(1 = 1, \"yes\", True, \"no\")"),
            Case(field: "Text2", source: "Switch(1 = 2, \"yes\", True, \"no\")"),
            Case(field: "Text3", source: "Switch(False, \"a\", True, \"b\", True, \"c\")"),
            Case(field: "Text4", source: "Switch(2 = 1, \"a\", 2 = 2, \"b\", True, \"c\")"),
            Case(field: "Text5", source: "Switch(9 = 1, \"a\", 9 = 2, \"b\", True, \"\")"),
        ], reason: "Project stored the formulas but did not calculate them: the lab never enabled the formula attribute")
    }

    func testDateFunctions() throws {
        try comparePrinted("date-functions", sentinel: "Number1", [
            Case(field: "Number1", source: "Year(#1/4/2027#)"),
            Case(field: "Number2", source: "Month(#1/4/2027#)"),
            Case(field: "Number3", source: "Day(#1/4/2027#)"),
            Case(field: "Number4", source: "Weekday(#1/4/2027#)"),
            Case(field: "Date1", source: "DateSerial(2027, 1, 4)"),
            Case(field: "Date2", source: "DateValue(\"January 4, 2027\")"),
            Case(field: "Date3", source: "DateAdd(\"d\", 7, #1/4/2027#)"),
            Case(field: "Date4", source: "DateAdd(\"m\", 1, #1/31/2027#)"),
            Case(field: "Number5", source: "DateDiff(\"d\", #1/1/2027#, #1/11/2027#)"),
            Case(field: "Number6", source: "DateDiff(\"m\", #1/31/2027#, #3/1/2027#)"),
            Case(field: "Number7", source: "DatePart(\"q\", #4/15/2027#)"),
            Case(field: "Number8", source: "DatePart(\"d\", #4/15/2027#)"),
            Case(field: "Date5", source: "#1/4/2027# + 7"),
            Case(field: "Date6", source: "#1/11/2027# - 7"),
            Case(field: "Number9", source: "#1/11/2027# - #1/4/2027#"),
            Case(field: "Flag1", source: "#1/4/2027# < #1/5/2027#"),
            Case(field: "Date7", source: "DateAdd(\"h\", 2, DateSerial(2027, 1, 4) + 8/24)"),
            Case(field: "Number10", source: "Hour([Start])"),
            Case(field: "Number11", source: "Minute([Start])"),
        ], reason: "Project stored the formulas but did not calculate them: the lab never enabled the formula attribute")
    }

    /// Date and Now depend on the lab's clock; the transcript's values cannot be
    /// fixed to another machine. Only their shape is checked here.
    func testNowDate() throws {
        let project = try file("now-date")
        let task = try XCTUnwrap(project.tasks.first)
        XCTAssertNotNil(Formula("Date()").evaluate(on: task, in: project).dateValue)
        XCTAssertNotNil(Formula("Now()").evaluate(on: task, in: project).dateValue)
        #if !os(macOS)
        throw XCTSkip("Date() and Now() use the lab clock; the printed time is not fixed")
        #endif
    }

    func testProjDateAddAndSub() throws {
        try comparePrinted("proj-date-add-sub", sentinel: "Date1", [
            Case(field: "Date1", source: "ProjDateAdd(DateValue(\"January 4, 2027\") + 8/24, 480)"),
            Case(field: "Date2", source: "ProjDateAdd(DateValue(\"January 4, 2027\") + 8/24, 540)"),
            Case(field: "Date3", source: "ProjDateAdd(DateValue(\"January 8, 2027\") + 16/24, 120)"),
            Case(field: "Date4", source: "ProjDateSub(DateValue(\"January 4, 2027\") + 8/24, 60)"),
            Case(field: "Date5", source: "ProjDateAdd(DateValue(\"January 8, 2027\") + 16/24, 120, \"Standard\")"),
            Case(field: "Text1", source: "ProjDateAdd(DateValue(\"January 4, 2027\") + 8/24, 60, \"No such calendar\")"),
        ], reason: "Project stored the formulas but did not calculate them: the lab never enabled the formula attribute")
    }

    func testProjDateDiff() throws {
        try comparePrinted("proj-date-diff", sentinel: "Number1", [
            Case(field: "Number1", source: "ProjDateDiff(DateValue(\"January 8, 2027\") + 15/24, DateValue(\"January 11, 2027\") + 10/24)"),
            Case(field: "Number2", source: "ProjDateDiff(DateValue(\"January 9, 2027\") + 8/24, DateValue(\"January 10, 2027\") + 17/24)"),
            Case(field: "Number3", source: "ProjDateDiff(DateValue(\"January 11, 2027\") + 10/24, DateValue(\"January 8, 2027\") + 15/24)"),
        ], reason: "Project stored the formulas but did not calculate them: the lab never enabled the formula attribute")
    }

    func testNullAndErrors() throws {
        try comparePrinted("null-na", sentinel: "Text4", [
            Case(field: "Date2", source: "[Date9]"),
            Case(field: "Text2", source: "IIf(IsNull([Date9]), \"NA\", \"set\")"),
            Case(field: "Number1", source: "[Number9] + 1"),
            Case(field: "Text3", source: "CStr([Number9])"),
            Case(field: "Flag1", source: "[Flag9]"),
            Case(field: "Text4", source: "1 / 0"),
            Case(field: "Text5", source: "1 \\ 0"),
            Case(field: "Text6", source: "1 Mod 0"),
            Case(field: "Text7", source: "\"abc\" * 2"),
            Case(field: "Text8", source: "Year([Date9])"),
            Case(field: "Text9", source: "[No Such Field]"),
            Case(field: "Text10", source: "NoSuchFunction(1)"),
            Case(field: "Text11", source: "1 +"),
        ], reason: "Project stored the formulas but did not calculate them: the lab never enabled the formula attribute")
    }

    // MARK: - Summary roll-ups

    private func assertSummary(_ scenario: String, block: String, _ summary: FormulaSummary,
                               file: StaticString = #filePath, line: UInt = #line) throws {
        let project = try self.file("\(scenario)-\(block)")
        let values = project.formulaValues(Formula("[Number1]"), summary: summary)
        let printed = rows(scenario, block: block)
        for task in project.tasks {
            guard let row = printed[OracleKey(scenario: scenario, block: block,
                                              field: "Number2", id: task.rowID)] else { continue }
            assertValue(values[task.uid] ?? .null, row.expected,
                        "\(scenario) \(block): \(task.name) \(summary)",
                        file: file, line: line)
        }
    }

    private func compareSummary(_ block: String, _ summary: FormulaSummary, reason: String,
                                file: StaticString = #filePath, line: UInt = #line) throws {
        if hasCalculatedValues("summary-rollups", block: block) {
            try assertSummary("summary-rollups", block: block, summary, file: file, line: line)
            return
        }
        #if os(macOS)
        XCTExpectFailure(reason) {
            try? assertSummary("summary-rollups", block: block, summary, file: file, line: line)
        }
        #else
        throw XCTSkip(reason)
        #endif
    }

    func testSummaryRollUpsSum() throws {
        try compareSummary("Sum", .sum,
                           reason: "Project did not calculate the summary field in this run (SummaryCalc was pjCalcRollupMin, not Sum)")
    }

    func testSummaryRollUpsMax() throws {
        try compareSummary("Max", .max,
                           reason: "Project did not calculate the summary field in this run (SummaryCalc was pjCalcRollupSum, not Max)")
    }

    func testSummaryRollUpsMin() throws {
        try compareSummary("Min", .min,
                           reason: "Project did not calculate the summary field in this run (SummaryCalc was pjCalcRollupAverage, not Min)")
    }

    func testSummaryRollUpsAverage() throws {
        // This run's file named Average used SummaryCalc 2, which Project
        // documents as pjCalcRollupCountAll; its values are 4 and 2, not 20.
        let project = try file("summary-rollups-Average")
        if project.task(uid: 1)?.numbers[2] == 4 {
            #if os(macOS)
            XCTExpectFailure("the lab's Average constant was SummaryCalc 2 (pjCalcRollupCountAll); the fixed lab uses 4") {
                try? assertSummary("summary-rollups", block: "Average", .average)
            }
            #else
            throw XCTSkip("the lab's Average constant was SummaryCalc 2 (pjCalcRollupCountAll); the fixed lab uses 4")
            #endif
        } else {
            try assertSummary("summary-rollups", block: "Average", .average)
        }
    }

    func testSummaryRollUpsCount() throws {
        try compareSummary("Count", .count,
                           reason: "Project did not calculate the summary field in this run (SummaryCalc was pjCalcRollupAverageFirstSublevel, not Count All)")
    }
}

private extension FormulaValue {
    var dateValue: Date? {
        if case .date(let value) = self { return value }
        return nil
    }
}
