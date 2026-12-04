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

/// Project's options for one plan (File › Options and Project Information)
/// that MPPKit keeps but does not schedule by. The options it does schedule
/// by are `Project`'s own: `honorsConstraintDates`, `splitsInProgressTasks`,
/// `criticalSlackDays` and `multipleCriticalPaths`.
///
/// Nil means "as the file has it": the reader fills in what the file says,
/// and the writer changes only what is set.
public struct ProjectOptions: Equatable, Sendable {
    /// Schedule from the project start (true) or from its finish (false).
    /// MPPKit's scheduler always schedules from the start.
    public var schedulesFromStart: Bool?
    /// The day weeks start on, as `Calendar.firstWeekday`: 1 Sunday ... 7 Saturday.
    public var firstWeekday: Int?
    /// The month the fiscal year starts in, 1 ... 12.
    public var fiscalYearStartMonth: Int?
    /// "Use starting year for FY numbering": a fiscal year is named after the
    /// calendar year it starts in (true) or ends in (false).
    public var fiscalYearNamedByStart: Bool?

    /// Where the currency symbol goes.
    public var currencyPosition: CurrencyPosition?
    /// Decimal digits in costs.
    public var currencyDigits: Int?

    /// The task type of a new task.
    public var defaultTaskType: TaskType?
    /// New tasks are effort driven.
    public var newTasksEffortDriven: Bool?
    /// New tasks have estimated durations.
    public var newTasksEstimated: Bool?
    /// New tasks are manually scheduled.
    public var newTasksManual: Bool?
    /// "Duration is entered in": the unit of a duration typed without one.
    public var durationUnit: EntryUnit?
    /// "Work is entered in": the unit of work typed without one.
    public var workUnit: EntryUnit?
    /// "Autolink inserted or moved tasks".
    public var autolinksTasks: Bool?

    /// "Default task earned value method".
    public var earnedValueMethod: EarnedValueMethod?
    /// The baseline earned value is measured against: 0 for Baseline,
    /// 1 ... 10 for Baseline1 ... Baseline10.
    public var earnedValueBaseline: Int?
    /// "Actual costs are always calculated by Project".
    public var calculatesActualCosts: Bool?
    /// "Edits to total actual cost will be spread to the status date".
    public var spreadsActualCostToStatusDate: Bool?

    /// "Show project summary task".
    public var showsProjectSummaryTask: Bool?

    public init() {}

    public enum CurrencyPosition: String, CaseIterable, Sendable {
        /// $1
        case before
        /// 1$
        case after
        /// $ 1
        case beforeWithSpace
        /// 1 $
        case afterWithSpace
    }

    public enum EntryUnit: String, CaseIterable, Sendable {
        case minutes, hours, days, weeks, months
    }

    public enum EarnedValueMethod: String, CaseIterable, Codable, Sendable {
        /// From % Complete.
        case percentComplete
        /// From Physical % Complete.
        case physicalPercentComplete
    }
}
