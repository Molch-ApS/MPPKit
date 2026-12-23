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

/// Costs as Microsoft Project calculates them: each hour of work at the
/// standard rate in force that day, from the assignment's cost rate table,
/// plus the table's cost per use; overtime work at the overtime rate in
/// force. A material resource costs its units consumed at the rate (a rate
/// per day for a variable consumption rate, once for a fixed amount) plus
/// cost per use; a cost resource's assignment keeps its own amount. A task
/// adds its fixed cost, and a summary adds up its children. Actual cost
/// follows the accrual: at the start, at the end, or as work is done
/// (prorated; cost per use is due once work has started).
extension Project {
    /// Recalculates every assignment whose cost the plan as it was read
    /// (`was`) does not already describe, then every task's and summary's
    /// cost from them, and every resource's total. An assignment with no
    /// rate to work from (a cost resource, or work nobody pays for) keeps
    /// what it has. A resource's total is kept too where every assignment it
    /// adds up is unchanged: Project writes the total it last worked out,
    /// which can differ from the assignments' sum.
    public mutating func recalculateCosts(keepingFrom was: Project? = nil) {
        let time = workingTimes()
        let resources = Dictionary(uniqueKeysWithValues: self.resources.map { ($0.uid, $0) })
        let byUID = Dictionary(uniqueKeysWithValues: tasks.indices.map { (tasks[$0].uid, $0) })
        var changedResources: Set<Int> = []
        for i in assignments.indices {
            let a = assignments[i]
            guard let ti = byUID[a.taskUID], let r = resources[a.resourceUID] else { continue }
            let t = tasks[ti]
            if let was, Self.sameCostInputs(a, t, r, in: was) { continue }
            changedResources.insert(a.resourceUID)
            let table = a.costRateTable < r.costRateTables.count ? r.costRateTables[a.costRateTable] : []
            guard !table.isEmpty else { continue }
            let (cost, actual): (Double, Double)
            switch r.type {
            case "material":
                (cost, actual) = Self.materialCost(of: a, on: t, quantity: materialQuantity(of: a, on: t, rate: r, in: was),
                                                   rates: table, accrual: r.accrueAt,
                                                   variable: r.materialRatePerDay, time: time(t),
                                                   minutesPerDay: minutesPerDay)
            case "cost":
                continue
            default:
                (cost, actual) = Self.cost(of: a, on: t, rates: table, accrual: r.accrueAt, time: time(t),
                                           minutesPerDay: minutesPerDay)
            }
            assignments[i].cost = cost
            assignments[i].actualCost = actual
        }
        var cost: [Int: Double] = [:], actual: [Int: Double] = [:]
        for a in assignments {
            cost[a.taskUID, default: 0] += a.cost
            actual[a.taskUID, default: 0] += a.actualCost
        }
        // Children before their parents: deepest first.
        let order = tasks.indices.sorted { tasks[$0].outlineLevel > tasks[$1].outlineLevel }
        for i in order {
            let t = tasks[i]
            let total = (cost[t.uid] ?? 0) + t.fixedCost
            let done = (actual[t.uid] ?? 0) + Self.accrued(t.fixedCost, t.fixedCostAccrual, percent: t.percentComplete)
            tasks[i].cost = total
            tasks[i].actualCost = done
            if t.parentUID != 0 {
                cost[t.parentUID, default: 0] += total
                actual[t.parentUID, default: 0] += done
            }
        }
        // A resource's total is the sum of its assignments, as Project shows
        // it, unless the file's own total is still the one that describes
        // them: then it is kept as Project wrote it, like an assignment's
        // cost. An assignment the plan no longer has changes its resource too.
        if let was {
            let present = Set(assignments.map { "\($0.taskUID)/\($0.resourceUID)" })
            for a in was.assignments where !present.contains("\(a.taskUID)/\(a.resourceUID)") {
                changedResources.insert(a.resourceUID)
            }
        }
        var resourceCost: [Int: Double] = [:], resourceActual: [Int: Double] = [:]
        for a in assignments {
            resourceCost[a.resourceUID, default: 0] += a.cost
            resourceActual[a.resourceUID, default: 0] += a.actualCost
        }
        let wasResources = was.map {
            Dictionary(uniqueKeysWithValues: $0.resources.map { ($0.uid, $0) })
        } ?? [:]
        for i in self.resources.indices {
            let uid = self.resources[i].uid
            if let old = wasResources[uid], !changedResources.contains(uid) {
                self.resources[i].cost = old.cost
                self.resources[i].actualCost = old.actualCost
            } else {
                self.resources[i].cost = resourceCost[uid] ?? 0
                self.resources[i].actualCost = resourceActual[uid] ?? 0
            }
        }
    }

    /// The task total over the leaves: what Project shows on its project
    /// summary row.
    public var totalCost: (cost: Double, actual: Double) {
        let top = tasks.filter { $0.parentUID == 0 }
        return (top.reduce(0) { $0 + $1.cost }, top.reduce(0) { $0 + $1.actualCost })
    }

    static func sameCostInputs(_ a: Assignment, _ t: ProjectTask, _ r: Resource, in was: Project) -> Bool {
        guard let wt = was.task(uid: t.uid), let wr = was.resource(uid: r.uid),
              let wa = was.assignments.first(where: { $0.taskUID == a.taskUID && $0.resourceUID == a.resourceUID })
        else { return false }
        return wt.start == t.start && wt.finish == t.finish && wt.durationDays == t.durationDays
            && wt.percentComplete == t.percentComplete && wt.splits == t.splits && wt.calendar == t.calendar
            && wt.ignoreResourceCalendars == t.ignoreResourceCalendars
            && wa.units == a.units && wa.overtimeWork == a.overtimeWork && wa.costRateTable == a.costRateTable
            && wr.type == r.type && wr.materialRatePerDay == r.materialRatePerDay
            && wr.costRateTables == r.costRateTables && wr.accrueAt == r.accrueAt
            && wa.cost == a.cost && wa.actualCost == a.actualCost
    }

    public static func accrued(_ amount: Double, _ accrual: String, percent: Int) -> Double {
        switch accrual {
        case "start": return percent > 0 ? amount : 0
        case "end": return percent >= 100 ? amount : 0
        default: return amount * Double(percent) / 100
        }
    }

    /// One work assignment's cost and actual cost, its work laid over the
    /// rates in force on the days it falls on. Overtime hours are part of
    /// its work and cost the overtime rate in force, spread over the same
    /// days as the work.
    static func cost(of a: Assignment, on t: ProjectTask, rates: [PayRate], accrual: String,
                     time: WorkingTime, minutesPerDay: Int) -> (Double, Double) {
        guard let start = t.start, let finish = t.finish, !rates.isEmpty else { return (0, 0) }
        let minutes = Int.clamped(t.durationDays * Double(minutesPerDay))
        let gaps = t.splits.filter { $0.workMinutes < minutes }
        /// The task's working minutes from its start to `date`, its gaps left out.
        func work(until date: Date) -> Int {
            guard date > start else { return 0 }
            var span = time.minutes(from: start, to: min(date, finish))
            var at = 0
            for g in gaps {
                let gapStart = g.workMinutes + at
                span -= max(0, min(span, gapStart + g.idleMinutes) - gapStart)
                at += g.idleMinutes
            }
            return min(minutes, max(0, span))
        }
        let done = Int.clamped(Double(minutes) * Double(t.percentComplete) / 100)
        let units = max(0, a.units)
        // Overtime is work beyond the task's duration, so it sits on top of
        // the regular minutes rather than inside them.
        let regularMinutes = Double(minutes) * units
        let overtime = min(regularMinutes, max(0, (a.overtimeWork ?? 0) * 60))
        var total = 0.0, actual = 0.0, before = 0
        for (n, rate) in rates.enumerated() {
            let upTo = n == rates.count - 1 ? minutes : work(until: rate.until ?? finish)
            guard upTo > before else { continue }
            let segment = Double(upTo - before) * units
            let overtimeShare = regularMinutes > 0 ? segment / regularMinutes : 0
            let overtimeMinutes = overtime * overtimeShare
            total += segment * rate.standardPerHour / 60 + overtimeMinutes * rate.overtimePerHour / 60
            let doneSegment = Double(max(0, min(done, upTo) - before)) * units
            let doneOvertime = segment > 0 ? doneSegment * overtimeMinutes / segment : 0
            actual += doneSegment * rate.standardPerHour / 60
                + doneOvertime * rate.overtimePerHour / 60
            before = upTo
        }
        let first = rates.first { ($0.until ?? .distantFuture) > start } ?? rates[rates.count - 1]
        total += first.costPerUse
        if done > 0 { actual += first.costPerUse }
        switch accrual {
        case "start": actual = t.percentComplete > 0 ? total : 0
        case "end": actual = t.percentComplete >= 100 ? total : 0
        default: break
        }
        return ((total * 100).rounded() / 100, (actual * 100).rounded() / 100)
    }

    /// How much of a material an assignment uses. A file puts it in the
    /// assignment's work: 4 for a fixed 4 tons, 6 for 2 a day over 3 days. With
    /// the plan as it was (`was`), a changed task leaves a fixed amount as it
    /// is, and a variable one follows the task's length and the units. A plan
    /// built in code has no work to read: its units are the quantity, times the
    /// days for a variable rate.
    func materialQuantity(of a: Assignment, on t: ProjectTask, rate r: Resource, in was: Project?) -> Double {
        let units = max(0, a.units)
        guard a.workHours > 0 else { return r.materialRatePerDay ? units * t.durationDays : units }
        guard let was, let wt = was.task(uid: t.uid),
              let wa = was.assignments.first(where: { $0.taskUID == a.taskUID && $0.resourceUID == a.resourceUID }),
              wa.workHours == a.workHours else { return a.workHours }
        if abs(wa.workHours - wa.units) < 0.0001 { return units }
        let before = wa.units * wt.durationDays
        return before > 0 ? a.workHours * (units * t.durationDays) / before : a.workHours
    }

    /// One material assignment's cost and actual cost: the quantity consumed
    /// at the standard rate in force, plus the table's cost per use. A
    /// variable rate's quantity is spread over the rate periods; a fixed amount
    /// is taken at the rate in force when the task starts.
    static func materialCost(of a: Assignment, on t: ProjectTask, quantity: Double, rates: [PayRate], accrual: String,
                             variable: Bool, time: WorkingTime, minutesPerDay: Int) -> (Double, Double) {
        guard let start = t.start, let finish = t.finish, !rates.isEmpty else { return (0, 0) }
        let first = rates.first { ($0.until ?? .distantFuture) > start } ?? rates[rates.count - 1]
        let percent = min(100, max(0, t.percentComplete))
        let minutes = Int.clamped(t.durationDays * Double(minutesPerDay))
        let done = Int.clamped(Double(minutes) * Double(percent) / 100)
        var total = 0.0, actual = 0.0
        if variable {
            let gaps = t.splits.filter { $0.workMinutes < minutes }
            /// The task's working minutes from its start to `date`, its gaps left out.
            func work(until date: Date) -> Int {
                guard date > start else { return 0 }
                var span = time.minutes(from: start, to: min(date, finish))
                var at = 0
                for g in gaps {
                    let gapStart = g.workMinutes + at
                    span -= max(0, min(span, gapStart + g.idleMinutes) - gapStart)
                    at += g.idleMinutes
                }
                return min(minutes, max(0, span))
            }
            var before = 0
            for (n, rate) in rates.enumerated() {
                let upTo = n == rates.count - 1 ? minutes : work(until: rate.until ?? finish)
                guard upTo > before else { continue }
                let share = Double(upTo - before) / Double(max(1, minutes))
                total += quantity * share * rate.standardPerHour
                let doneShare = Double(max(0, min(done, upTo) - before)) / Double(max(1, minutes))
                actual += quantity * doneShare * rate.standardPerHour
                before = upTo
            }
        } else {
            total = quantity * first.standardPerHour
            actual = quantity * Double(percent) / 100 * first.standardPerHour
        }
        total += first.costPerUse
        if done > 0 { actual += first.costPerUse }
        switch accrual {
        case "start": actual = percent > 0 ? total : 0
        case "end": actual = percent >= 100 ? total : 0
        default: break
        }
        return ((total * 100).rounded() / 100, (actual * 100).rounded() / 100)
    }
}
