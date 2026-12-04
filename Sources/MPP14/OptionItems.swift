// MPPKit: Microsoft Project (.mpp) files in Swift
// Copyright (C) 2026 Henrik Petersen
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU Affero General Public License version 3 as
// published by the Free Software Foundation. It is distributed WITHOUT ANY
// WARRANTY; see the LICENSE file for details. https://mppstudio.com
//
// SPDX-License-Identifier: AGPL-3.0-only

#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

import MPPCFB
import MPPModel

/// Project's options for a plan. Each is one item in the project Props
/// (`   114/Props`), a `u16` unless said; Show project summary task is in the
/// view Props (`   214/Props`). Proven on files Project saved with one option
/// changed at a time, and on files written with a changed item that Project
/// then read back as its own (#1140).
enum OptionItems {
    /// 1 from the project start, 0 from its finish.
    static let schedulesFromStart: UInt32 = 0x0240_0004
    /// 0 before, 1 after, 2 before with a space, 3 after with a space.
    static let currencyPosition: UInt32 = 0x0240_0011
    static let currencyDigits: UInt32 = 0x0240_0012
    /// `u32`, whole days.
    static let criticalSlack: UInt32 = 0x0240_0014
    /// 3 minutes, 5 hours, 7 days, 9 weeks, 11 months.
    static let durationUnit: UInt32 = 0x0240_0015
    /// 1 minutes, 2 hours, 3 days, 4 weeks, 5 months.
    static let workUnit: UInt32 = 0x0240_0016
    /// 1 when the default task type is fixed duration, which Project also
    /// says in `defaultTaskType`.
    static let fixedDurationDefault: UInt32 = 0x0240_0018
    static let autolinksTasks: UInt32 = 0x0240_001B
    /// 0 Sunday ... 6 Saturday.
    static let firstWeekday: UInt32 = 0x0240_0025
    /// The month, 1 ... 12.
    static let fiscalYearStart: UInt32 = 0x0240_002C
    /// 0 fixed units, 1 fixed duration, 2 fixed work.
    static let defaultTaskType: UInt32 = 0x0240_0031
    static let newTasksEffortDriven: UInt32 = 0x0240_0032
    static let multipleCriticalPaths: UInt32 = 0x0240_0039
    /// Inverted: 1 when tasks do **not** honor their constraint dates.
    static let ignoresConstraintDates: UInt32 = 0x0240_003A
    static let fiscalYearNamedByStart: UInt32 = 0x0240_0041
    /// Inverted: 1 when actual costs are **not** calculated by Project.
    static let actualCostsTypedIn: UInt32 = 0x0240_0042
    /// 0xFF on, 0 off.
    static let spreadsActualCost: UInt32 = 0x0240_0044
    static let newTasksEstimated: UInt32 = 0x0240_138A
    /// 0 % Complete, 1 Physical % Complete.
    static let earnedValueMethod: UInt32 = 0x0240_13A9
    /// 1 Baseline; 11 + n Baseline n.
    static let earnedValueBaseline: UInt32 = 0x0240_13AE
    /// 1 manually scheduled, 0 automatically.
    static let newTasksManual: UInt32 = 0x0240_13C8
    /// In the view Props.
    static let showsProjectSummaryTask: UInt32 = 0x0340_0009

    static let durationUnits: [ProjectOptions.EntryUnit: UInt16] = [.minutes: 3, .hours: 5, .days: 7, .weeks: 9, .months: 11]
    static let workUnits: [ProjectOptions.EntryUnit: UInt16] = [.minutes: 1, .hours: 2, .days: 3, .weeks: 4, .months: 5]
    static let positions: [ProjectOptions.CurrencyPosition] = [.before, .after, .beforeWithSpace, .afterWithSpace]
    static let taskTypes: [TaskType] = [.fixedUnits, .fixedDuration, .fixedWork]

    /// The options in the project and view Props, into `project`. An item a
    /// file lacks, or a value Project never writes, leaves the option as it is.
    static func read(_ props: MPP.PropsStream, view: MPP.PropsStream?, into project: inout Project) {
        func u16(_ key: UInt32) -> UInt16? { props[key].flatMap { BinaryReader($0).u16(at: 0) } }
        func on(_ key: UInt32) -> Bool? { u16(key).map { $0 != 0 } }
        if let v = on(ignoresConstraintDates) { project.honorsConstraintDates = !v }
        if let v = on(multipleCriticalPaths) { project.multipleCriticalPaths = v }
        if let v = props.u32(criticalSlack), v < 10_000 { project.criticalSlackDays = Double(v) }

        var o = ProjectOptions()
        o.schedulesFromStart = on(schedulesFromStart)
        o.firstWeekday = u16(firstWeekday).flatMap { $0 <= 6 ? Int($0) + 1 : nil }
        o.fiscalYearStartMonth = u16(fiscalYearStart).flatMap { (1...12).contains($0) ? Int($0) : nil }
        o.fiscalYearNamedByStart = on(fiscalYearNamedByStart)
        o.currencyPosition = u16(currencyPosition).flatMap { Int($0) < positions.count ? positions[Int($0)] : nil }
        o.currencyDigits = u16(currencyDigits).flatMap { $0 <= 9 ? Int($0) : nil }
        o.defaultTaskType = u16(defaultTaskType).flatMap { Int($0) < taskTypes.count ? taskTypes[Int($0)] : nil }
        o.newTasksEffortDriven = on(newTasksEffortDriven)
        o.newTasksEstimated = on(newTasksEstimated)
        o.newTasksManual = on(newTasksManual)
        o.durationUnit = u16(durationUnit).flatMap { v in durationUnits.first { $0.value == v }?.key }
        o.workUnit = u16(workUnit).flatMap { v in workUnits.first { $0.value == v }?.key }
        o.autolinksTasks = on(autolinksTasks)
        o.earnedValueMethod = u16(earnedValueMethod).flatMap { $0 == 0 ? .percentComplete : $0 == 1 ? .physicalPercentComplete : nil }
        o.earnedValueBaseline = u16(earnedValueBaseline).flatMap { $0 == 1 ? 0 : (12...21).contains($0) ? Int($0) - 11 : nil }
        o.calculatesActualCosts = on(actualCostsTypedIn).map { !$0 }
        o.spreadsActualCostToStatusDate = on(spreadsActualCost)
        o.showsProjectSummaryTask = view?[showsProjectSummaryTask].flatMap { BinaryReader($0).u16(at: 0) }.map { $0 != 0 }
        project.options = o
    }

    /// `project`'s options into the project and view Props. Only items the
    /// file already has are changed, each to a value Project writes itself.
    static func write(_ project: Project, into props: inout MPP.PropsStream, view: inout MPP.PropsStream?) {
        func set(_ key: UInt32, _ value: UInt16?, _ p: inout MPP.PropsStream) {
            guard let value, let old = p.values[key], old.count >= 2 else { return }
            p.values[key] = [UInt8(value & 0xFF), UInt8(value >> 8)] + old.dropFirst(2)
        }
        func put(_ key: UInt32, _ value: UInt16?) { set(key, value, &props) }
        // Project writes "on" as 1 in one file and 0xFF in another: an option
        // that is already on keeps the file's own value.
        func set(_ key: UInt32, flag b: Bool?, on: UInt16 = 1, _ p: inout MPP.PropsStream) {
            guard let b else { return }
            let was = p[key].flatMap { BinaryReader($0).u16(at: 0) }.map { $0 != 0 }
            if was != b { set(key, b ? on : 0, &p) }
        }
        func put(_ key: UInt32, flag b: Bool?, on: UInt16 = 1) { set(key, flag: b, on: on, &props) }
        put(ignoresConstraintDates, flag: !project.honorsConstraintDates)
        put(multipleCriticalPaths, flag: project.multipleCriticalPaths)
        put(MPP.PropsKey.splitInProgressTasks, flag: project.splitsInProgressTasks)
        if let old = props.values[criticalSlack], old.count == 4 {
            let days = UInt32(max(0, min(9_999, project.criticalSlackDays.rounded())))
            props.values[criticalSlack] = [UInt8(days & 0xFF), UInt8(days >> 8 & 0xFF), UInt8(days >> 16 & 0xFF), UInt8(days >> 24)]
        }

        let o = project.options
        put(schedulesFromStart, flag: o.schedulesFromStart)
        put(firstWeekday, o.firstWeekday.flatMap { (1...7).contains($0) ? UInt16($0 - 1) : nil })
        put(fiscalYearStart, o.fiscalYearStartMonth.flatMap { (1...12).contains($0) ? UInt16($0) : nil })
        put(fiscalYearNamedByStart, flag: o.fiscalYearNamedByStart)
        put(currencyPosition, o.currencyPosition.flatMap { p in positions.firstIndex(of: p).map { UInt16($0) } })
        put(currencyDigits, o.currencyDigits.flatMap { (0...9).contains($0) ? UInt16($0) : nil })
        if let t = o.defaultTaskType, let i = taskTypes.firstIndex(of: t) {
            put(defaultTaskType, UInt16(i))
            put(fixedDurationDefault, flag: t == .fixedDuration)
        }
        put(newTasksEffortDriven, flag: o.newTasksEffortDriven)
        put(newTasksEstimated, flag: o.newTasksEstimated)
        put(newTasksManual, flag: o.newTasksManual)
        put(durationUnit, o.durationUnit.flatMap { durationUnits[$0] })
        put(workUnit, o.workUnit.flatMap { workUnits[$0] })
        put(autolinksTasks, flag: o.autolinksTasks)
        put(earnedValueMethod, o.earnedValueMethod.map { (m: ProjectOptions.EarnedValueMethod) -> UInt16 in m == .percentComplete ? 0 : 1 })
        put(earnedValueBaseline, o.earnedValueBaseline.flatMap { (n: Int) -> UInt16? in n == 0 ? 1 : (1...10).contains(n) ? UInt16(n + 11) : nil })
        put(actualCostsTypedIn, flag: o.calculatesActualCosts.map { !$0 })
        put(spreadsActualCost, flag: o.spreadsActualCostToStatusDate, on: 0xFF)
        if var v = view { set(showsProjectSummaryTask, flag: o.showsProjectSummaryTask, &v); view = v }
    }
}
