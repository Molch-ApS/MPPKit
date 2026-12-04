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

/// Earned value as Microsoft Project calculates it (#1146).
///
/// BCWS (Planned Value) is the baseline cost spread over the baseline's dates
/// by working time up to the status date. Project spreads it by the timing of
/// the baseline work; MPPKit does not keep that timephased work, so the spread
/// here is even across the baseline's working time. BCWP (Earned Value) is the
/// baseline cost times % Complete, or Physical % Complete for a task whose
/// earned value method — its own, or the plan's default — says so. ACWP (Actual
/// Cost) is the actual cost the plan holds; MPPKit keeps no timephased actual
/// cost, so it cannot cut the total off at the status date.
///
/// A summary rolls its children up as Project does: BCWS, BCWP, ACWP, BAC, EAC
/// and VAC add up the children's values, and the variances and indices come
/// from those totals.
///
/// A division by zero gives 0, as Project shows its indices. EAC is Project's
/// default, ACWP + (BAC - BCWP) / CPI; where CPI is 0 there is no performance
/// to project from, so the remaining budget is added whole
/// (ACWP + BAC - BCWP, which is BAC for a task that has not started).
public struct EarnedValue: Equatable, Sendable {
    /// Budgeted cost of work scheduled: BCWS, or Planned Value.
    public var bcws: Double
    /// Budgeted cost of work performed: BCWP, or Earned Value.
    public var bcwp: Double
    /// Actual cost of work performed: ACWP, or Actual Cost.
    public var acwp: Double
    /// Schedule variance, BCWP - BCWS.
    public var sv: Double
    /// Cost variance, BCWP - ACWP.
    public var cv: Double
    /// Schedule variance as a percentage of BCWS (100 × SV / BCWS); 0 when
    /// BCWS is 0.
    public var svPercent: Double
    /// Cost variance as a percentage of BCWP (100 × CV / BCWP); 0 when BCWP is
    /// 0.
    public var cvPercent: Double
    /// Cost performance index, BCWP / ACWP; 0 when ACWP is 0.
    public var cpi: Double
    /// Schedule performance index, BCWP / BCWS; 0 when BCWS is 0.
    public var spi: Double
    /// Estimate at completion, Project's default EAC.
    public var eac: Double
    /// Variance at completion, BAC - EAC.
    public var vac: Double
    /// To-complete performance index, (BAC - BCWP) / (BAC - ACWP); 0 when the
    /// budget is spent.
    public var tcpi: Double
    /// Budget at completion: the baseline cost.
    public var bac: Double

    /// Nothing scheduled, performed or spent: what a plan with no baseline
    /// gives.
    public static let zero = EarnedValue(bcws: 0, bcwp: 0, acwp: 0, bac: 0, eac: 0)

    /// From a task's or assignment's four inputs, with Project's default EAC.
    public init(bcws: Double, bcwp: Double, acwp: Double, bac: Double) {
        let cpi = Self.ratio(bcwp, acwp)
        let eac = cpi == 0 ? acwp + (bac - bcwp) : acwp + (bac - bcwp) / cpi
        self.init(bcws: bcws, bcwp: bcwp, acwp: acwp, bac: bac, eac: eac)
    }

    /// From a summary's totals, whose EAC is its children's added up.
    init(bcws: Double, bcwp: Double, acwp: Double, bac: Double, eac: Double) {
        self.bcws = bcws
        self.bcwp = bcwp
        self.acwp = acwp
        self.bac = bac
        self.eac = eac
        sv = bcwp - bcws
        cv = bcwp - acwp
        svPercent = Self.ratio(sv, bcws) * 100
        cvPercent = Self.ratio(cv, bcwp) * 100
        self.cpi = Self.ratio(bcwp, acwp)
        spi = Self.ratio(bcwp, bcws)
        vac = bac - eac
        tcpi = Self.ratio(bac - bcwp, bac - acwp)
    }

    private static func ratio(_ numerator: Double, _ denominator: Double) -> Double {
        denominator == 0 ? 0 : numerator / denominator
    }
}

extension Project {
    /// The baseline earned value is measured against: `earnedValueBaseline`,
    /// 0...10, or 0, as Project defaults.
    private var earnedValueSlot: Int {
        min(max(options.earnedValueBaseline ?? 0, 0), 10)
    }

    /// The date earned value is measured at: the plan's status date, or today
    /// when it has none, as Project does.
    public var earnedValueStatusDate: Date { statusDate ?? Date() }

    /// A task's earned value at `date` (the status date by default), with a
    /// summary rolled up from its children. Nil when the plan has no such task.
    public func earnedValue(uid: Int, at date: Date? = nil) -> EarnedValue? {
        guard tasks.contains(where: { $0.uid == uid }) else { return nil }
        return taskEarnedValues(at: date ?? earnedValueStatusDate)[uid]
    }

    /// A task's earned value; a summary is rolled up from its children.
    public func earnedValue(of task: ProjectTask, at date: Date? = nil) -> EarnedValue {
        earnedValue(uid: task.uid, at: date) ?? .zero
    }

    /// A task's earned value by uid; nil when the plan has no such task.
    public func earnedValue(of uid: Int, at date: Date? = nil) -> EarnedValue? {
        earnedValue(uid: uid, at: date)
    }

    /// An assignment's earned value: its baseline cost spread over its baseline
    /// dates by the task's working time, at the task's % Complete (or Physical
    /// % Complete for its method).
    public func earnedValue(of assignment: Assignment, at date: Date? = nil) -> EarnedValue {
        guard let task = task(uid: assignment.taskUID) else { return .zero }
        let date = date ?? earnedValueStatusDate
        let b = assignment.baselines[earnedValueSlot]
        let bac = b?.cost ?? 0
        let percent = Self.earnedValuePercent(of: task, default: options.earnedValueMethod)
        return EarnedValue(bcws: Self.plannedValue(b, at: date, time: workingTimes()(task)),
                           bcwp: bac * percent / 100,
                           acwp: assignment.actualCost,
                           bac: bac)
    }

    /// The whole plan's earned value, as its project summary row.
    public var earnedValue: EarnedValue {
        let values = taskEarnedValues(at: earnedValueStatusDate)
        return Self.rollUp(tasks.filter { $0.parentUID == 0 }.compactMap { values[$0.uid] })
    }

    /// Every task's earned value at `date`, keyed by uid, in one pass.
    public func earnedValues(at date: Date? = nil) -> [Int: EarnedValue] {
        taskEarnedValues(at: date ?? earnedValueStatusDate)
    }

    private func taskEarnedValues(at date: Date) -> [Int: EarnedValue] {
        let slot = earnedValueSlot
        let defaultMethod = options.earnedValueMethod
        let time = workingTimes()
        var children: [Int: [Int]] = [:]
        for t in tasks { children[t.parentUID, default: []].append(t.uid) }
        var out: [Int: EarnedValue] = [:]
        out.reserveCapacity(tasks.count)
        // Children before their parents: deepest first.
        for i in tasks.indices.sorted(by: { tasks[$0].outlineLevel > tasks[$1].outlineLevel }) {
            let t = tasks[i]
            guard let kids = children[t.uid], !kids.isEmpty else {
                let b = t.baselines[slot]
                let bac = b?.cost ?? 0
                let percent = Self.earnedValuePercent(of: t, default: defaultMethod)
                out[t.uid] = EarnedValue(bcws: Self.plannedValue(b, at: date, time: time(t)),
                                         bcwp: bac * percent / 100,
                                         acwp: t.actualCost,
                                         bac: bac)
                continue
            }
            out[t.uid] = Self.rollUp(kids.compactMap { out[$0] })
        }
        return out
    }

    /// The progress BCWP is measured from: the task's own method, else the
    /// plan's default, else % Complete.
    private static func earnedValuePercent(of task: ProjectTask,
                                           default method: ProjectOptions.EarnedValueMethod?) -> Double {
        let choice = task.earnedValueMethod ?? method ?? .percentComplete
        let percent: Int
        switch choice {
        case .percentComplete: percent = task.percentComplete
        case .physicalPercentComplete: percent = task.physicalPercentComplete ?? 0
        }
        return Double(min(100, max(0, percent)))
    }

    /// The baseline cost planned by `date`, spread evenly over the baseline's
    /// working time.
    private static func plannedValue(_ baseline: Baseline?, at date: Date, time: WorkingTime) -> Double {
        guard let b = baseline, let start = b.start, let finish = b.finish, b.cost != 0 else { return 0 }
        guard date < finish else { return b.cost }
        guard date > start else { return 0 }
        let total = time.minutes(from: start, to: finish)
        guard total > 0 else { return 0 }
        return b.cost * Double(time.minutes(from: start, to: date)) / Double(total)
    }

    private static func rollUp(_ values: [EarnedValue]) -> EarnedValue {
        guard !values.isEmpty else { return .zero }
        return EarnedValue(bcws: values.reduce(0) { $0 + $1.bcws },
                           bcwp: values.reduce(0) { $0 + $1.bcwp },
                           acwp: values.reduce(0) { $0 + $1.acwp },
                           bac: values.reduce(0) { $0 + $1.bac },
                           eac: values.reduce(0) { $0 + $1.eac })
    }
}
