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

/// Resource loading: how much work each person is carrying, week by week,
/// and the most they are booked at one time.
///
/// This lives in the model rather than in a view because two places need the same
/// answer — the Resources screen draws it, and the schedule's status bar reports
/// how many people are over capacity. A figure that decides whether someone is
/// double-booked must be computed once: two implementations that disagree by a
/// rounding step would put "0 over-allocated" on one screen and a red bar on
/// another, and the user would be right to trust neither.
public extension Project {

    /// How much of a week one person can work, in assignment units.
    ///
    /// A resource at 100% units who works a five-day calendar can absorb 1.0 unit
    /// of concurrent assignment; someone at 50% can absorb 0.5. Their own maximum,
    /// not the project's, so a part-time person is not permanently shown as idle.
    func capacity(of resource: Resource) -> Double {
        max(0.01, resource.maxUnits)
    }

    /// Load per week for one resource, as a multiple of *their own* capacity.
    ///
    /// Weeks are calendar weeks starting from the resource's first assignment, so
    /// the series is comparable between people: 1.0 means full, 1.6 means booked
    /// six tenths beyond what they have. `firstWeekday` is the day weeks start on,
    /// as Foundation counts (1 Sunday, 2 Monday, the default: ISO 8601).
    func weeklyLoad(of resource: Resource, limit: Int = 260, firstWeekday: Int = 2) -> [Double] {
        let assignments = assignments.filter { $0.resourceUID == resource.uid }
        guard !assignments.isEmpty else { return [] }
        let byUID = Dictionary(uniqueKeysWithValues: tasks.map { ($0.uid, $0) })
        let starts = assignments.compactMap { byUID[$0.taskUID]?.start }
        let finishes = assignments.compactMap { byUID[$0.taskUID]?.finish }
        guard let first = starts.min(), let last = finishes.max() else { return [] }

        // Wall-clock dates are stored as UTC; weeks start on Monday (ISO 8601) unless
        // the person chose otherwise, so the load is the same on every device.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        calendar.firstWeekday = (1...7).contains(firstWeekday) ? firstWeekday : 2
        var week = calendar.dateInterval(of: .weekOfYear, for: first)?.start ?? first
        var out: [Double] = []
        while week <= last, out.count < limit {
            let end = calendar.date(byAdding: .day, value: 7, to: week) ?? last
            let loaded = assignments.reduce(0.0) { sum, assignment in
                guard let task = byUID[assignment.taskUID],
                      let start = task.start, let finish = task.finish else { return sum }
                let from = max(start, week), to = min(finish, end)
                guard to > from else { return sum }
                // Spread the assignment evenly across its task's span, then take
                // the part of that span falling inside this week.
                let share = to.timeIntervalSince(from) / 7 / 86_400
                return sum + share * assignment.units
            }
            out.append(loaded)
            week = end
        }
        return out
    }

    /// The most a resource is booked at any one time: the units of every
    /// assignment whose task is under way then, added up.
    ///
    /// This is the figure to hold against Max Units. A week's load is an
    /// average: someone at 300% on a three-day task carries 1.3 over that week
    /// and would pass for someone with Max Units 200%, though on each of the
    /// three days they are booked half again beyond what they have.
    func peakLoad(of resource: Resource) -> Double {
        sweep(resource).peak
    }

    /// Whether the resource is booked beyond their Max Units at some time.
    func isOverAllocated(_ resource: Resource) -> Bool {
        peakLoad(of: resource) > capacity(of: resource) + 0.001
    }

    /// The tasks under way while the resource is booked beyond their Max
    /// Units, by `uid`: the ones to move, shorten or hand to someone else.
    func overAllocatedTasks(of resource: Resource) -> Set<Int> {
        sweep(resource).over
    }

    /// Every task that has someone over-allocated on it while it runs.
    func overAllocatedTasks() -> Set<Int> {
        resources.reduce(into: Set<Int>()) { $0.formUnion(sweep($1).over) }
    }

    /// One pass over a resource's assignments in time: the highest load, and
    /// the tasks under way whenever the load is above the resource's capacity.
    /// A task that ends as another starts doesn't meet it, and a milestone
    /// takes no time, so no load.
    private func sweep(_ resource: Resource) -> (peak: Double, over: Set<Int>) {
        let byUID = Dictionary(tasks.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
        struct Edge { let at: Date; let starts: Bool; let task: Int; let units: Double }
        var edges: [Edge] = []
        for a in assignments where a.resourceUID == resource.uid {
            guard let t = byUID[a.taskUID], let start = t.start, let finish = t.finish, finish > start else { continue }
            edges.append(Edge(at: start, starts: true, task: t.uid, units: a.units))
            edges.append(Edge(at: finish, starts: false, task: t.uid, units: a.units))
        }
        // Ends before starts at the same moment.
        edges.sort { $0.at != $1.at ? $0.at < $1.at : (!$0.starts && $1.starts) }
        let limit = capacity(of: resource) + 0.001
        var under: [Int: Double] = [:]      // the tasks under way, with their units
        var peak = 0.0
        var over = Set<Int>()
        var i = 0
        while i < edges.count {
            let at = edges[i].at
            while i < edges.count, edges[i].at == at {
                let e = edges[i]
                if e.starts { under[e.task, default: 0] += e.units } else {
                    let left = (under[e.task] ?? 0) - e.units
                    under[e.task] = left > 0.000_001 ? left : nil
                }
                i += 1
            }
            // Added up afresh each time, so nothing is left over from rounding.
            let load = under.values.reduce(0, +)
            peak = max(peak, load)
            if load > limit { over.formUnion(under.keys) }
        }
        return (peak, over)
    }

    /// How many people are over-allocated, and by how much at the worst.
    ///
    /// Returns the count and the highest load seen, against each person's own
    /// capacity, so a caller can say "2 over capacity" without recomputing. The count is what belongs on the schedule's
    /// status bar: a plan whose dates are fine and whose people are double-booked
    /// is not a plan that can be executed, and nothing else on that screen says so.
    func allocationSummary() -> (over: Int, peak: Double) {
        guard !resources.isEmpty else { return (0, 0) }
        var over = 0
        var peak = 0.0
        for resource in resources {
            let load = peakLoad(of: resource) / capacity(of: resource)
            peak = max(peak, load)
            if load > 1.001 { over += 1 }
        }
        return (over, peak)
    }
}
