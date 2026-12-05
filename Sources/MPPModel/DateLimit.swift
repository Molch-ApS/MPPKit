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

/// A date after 31 December 2149, the last one Microsoft Project takes (it
/// takes 1 January 1984 to 31 December 2149). An `.mpp` can't hold one: its
/// day numbers end in mid-2163, so a plan past that saved with no tasks, and
/// one past about 2392 stopped the 32-bit web core (MPP-Studio#1079). Plans
/// are refused with this, in words, where the date comes in and before one is
/// written.
public struct DatePastLimit: Error, CustomStringConvertible, Equatable, Sendable {
    /// What holds the date, up to the date itself: "task 3 “Handover” finishes on".
    public let what: String
    public let date: Date

    public init(what: String, date: Date) {
        self.what = what
        self.date = date
    }

    /// "task 3 “Handover” finishes on 30 June 2150".
    public var detail: String { "\(what) \(Project.dateInWords(date))" }

    public var description: String {
        "\(detail), after 31 December 2149, the last date Microsoft Project can hold"
    }
}

extension Project {
    /// 31 December 2149, 23:59:59 wall-clock: the last moment Microsoft Project takes.
    public static let lastDate = Date(timeIntervalSince1970: Double(MSPDI.days(2149, 12, 31)) * 86_400 + 86_399)

    /// The first date in the plan after `lastDate`, and what holds it; nil when
    /// there is none. The project's start, each task's dates (its own, actual,
    /// constraint, deadline, custom dates and baselines), the assignments', then
    /// the project's finish and status date.
    /// Calendar exceptions aren't counted: `trimCalendarsToLastDate` ends them.
    public func datePastLimit() -> DatePastLimit? {
        func past(_ d: Date?) -> Date? { d.flatMap { $0 > Project.lastDate ? $0 : nil } }
        func check(_ d: Date?, _ what: @autoclosure () -> String) -> DatePastLimit? {
            past(d).map { DatePastLimit(what: what(), date: $0) }
        }
        if let e = check(start, "the project starts on") { return e }
        // Names are worked out only for a date past the limit (`check`'s autoclosure): this runs on
        // every edit and save, so a plan with nothing past it costs one comparison per date.
        func named(_ t: ProjectTask) -> String { t.name.isEmpty ? "task \(t.rowID)" : "task \(t.rowID) “\(t.name)”" }
        for t in tasks where t.outlineLevel > 0 {
            let name = { named(t) }
            if let e = check(t.start, "\(name()) starts on") ?? check(t.finish, "\(name()) finishes on")
                ?? check(t.actualStart, "\(name()) started on") ?? check(t.actualFinish, "\(name()) finished on")
                ?? check(t.constraintDate, "the constraint date of \(name()) is") ?? check(t.deadline, "the deadline of \(name()) is") {
                return e
            }
            if t.dateFields.values.contains(where: { $0 > Project.lastDate }) {
                for (n, d) in t.dateFields.sorted(by: { $0.key < $1.key }) {
                    if let e = check(d, "Date\(n) of \(name()) is") { return e }
                }
            }
            if t.baselines.values.contains(where: { past($0.start) != nil || past($0.finish) != nil }) {
                for (slot, b) in t.baselines.sorted(by: { $0.key < $1.key }) {
                    let which = slot == 0 ? "the baseline" : "baseline \(slot)"
                    if let e = check(b.start, "\(which) of \(name()) starts on") ?? check(b.finish, "\(which) of \(name()) finishes on") {
                        return e
                    }
                }
            }
        }
        for a in assignments {
            let name = { tasks.first(where: { $0.uid == a.taskUID }).map(named) ?? "task UID \(a.taskUID)" }
            if let e = check(a.start, "an assignment on \(name()) starts on") ?? check(a.finish, "an assignment on \(name()) finishes on") {
                return e
            }
        }
        // Last: the project's finish follows from its tasks, so a task names the cause first.
        return check(finish, "the project finishes on") ?? check(statusDate, "the project’s status date is")
    }

    /// Calendar exceptions ended at `lastDate`, and those that start after it
    /// left out. A holiday "every year to 2999" in a file from another tool
    /// means the same within the dates Project takes, so it isn't a reason to
    /// refuse the plan. True when anything changed.
    @discardableResult
    public mutating func trimCalendarsToLastDate() -> Bool {
        let lastDay = MPPTime.startOfDay(Project.lastDate)
        func trim(_ c: inout ProjectCalendar) -> Bool {
            let before = c.exceptions
            c.exceptions = c.exceptions.compactMap { e in
                guard e.start <= lastDay else { return nil }
                var e = e
                if e.lastDay > lastDay { e.finish = lastDay }
                return e
            }
            let beforeWeeks = c.workWeeks
            c.workWeeks = c.workWeeks.compactMap { w in
                guard w.start <= lastDay else { return nil }
                var w = w
                if w.finish > lastDay { w.finish = lastDay }
                return w
            }
            return c.exceptions != before || c.workWeeks != beforeWeeks
        }
        var changed = false
        if var c = calendar { changed = trim(&c) || changed; calendar = c }
        for i in calendars.indices { changed = trim(&calendars[i]) || changed }
        for i in resourceCalendars.indices { changed = trim(&resourceCalendars[i]) || changed }
        return changed
    }

    /// "30 June 2150", as people write a date in a sentence.
    static func dateInWords(_ d: Date) -> String {
        let months = ["January", "February", "March", "April", "May", "June", "July",
                      "August", "September", "October", "November", "December"]
        let t = d.timeIntervalSince1970
        let days = t.isFinite ? Int((min(max(t, -62_135_596_800), 253_402_300_799) / 86_400).rounded(.down)) : 0
        let (y, m, day) = MSPDI.civil(days)
        return "\(day) \(months[m - 1]) \(y)"
    }
}
