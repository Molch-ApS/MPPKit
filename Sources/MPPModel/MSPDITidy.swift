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

/// Project XML from scripts, other tools and AI chats says the same things in other ways:
/// `true` for `1`, `P5D` for `PT40H0M0S`, a date without its time, the same UID twice.
/// This puts them the way Project writes them before the plan is read, in one place. A value
/// Project could have written is never touched; one that can be read two ways isn't guessed.
extension MSPDI {
    /// What was put right, and what couldn't be read, for the app to tell the person.
    public struct Repairs: Equatable, Sendable {
        /// Tasks and resources that had another's UID, or none that is a number, and got a new one.
        public var renumberedTasks = 0
        public var renumberedResources = 0
        /// Dates and durations that couldn't be read: left out, so the plan works them out.
        public var unreadDates = 0
        public var unreadDurations = 0
        /// Per cent complete that couldn't be read: 0.
        public var unreadPercents = 0
        /// Tasks whose Finish was before their Start: worked out again from the Start and the
        /// Duration, as Project does.
        public var repairedFinishes = 0
        public init() {}
        public var isEmpty: Bool { self == Repairs() }
    }

    static func tidy(_ tree: XMLTree) -> Repairs {
        var repairs = Repairs()
        let day = Double(Int(plain(tree["MinutesPerDay"]) ?? "") ?? 480)
        let week = Double(Int(plain(tree["MinutesPerWeek"]) ?? "") ?? 2_400)
        let month = Double(Int(plain(tree["DaysPerMonth"]) ?? "") ?? 20) * day
        let opens = plain(tree["DefaultStartTime"]).flatMap(parseClock) ?? 480
        let closes = plain(tree["DefaultFinishTime"]).flatMap(parseClock) ?? 1_020
        let dayFirst = dayComesFirst(tree)

        var rest = [tree]
        while let node = rest.popLast() {
            for kid in node.kids where !kid.kids.isEmpty { rest.append(kid) }
            for kid in node.kids where kid.kids.isEmpty && !kid.text.isEmpty {
                let name = kid.name
                if flags.contains(name) {
                    switch trimmedValue(kid).lowercased() {
                    case "true", "yes": kid.text = "1"
                    case "false", "no": kid.text = "0"
                    case let value: kid.text = value
                    }
                } else if dates.contains(name) || dayEnds.contains(name) {
                    guard parseDate(kid.text) == nil else { continue }
                    let value = trimmedValue(kid)
                    if value.isEmpty || value == "NA" { kid.text = ""; continue }
                    let calendar = node.name == "TimePeriod"
                    let time = dayEnds.contains(name) ? (calendar ? 1_439 : closes) : (calendar ? 0 : opens)
                    if let read = spelledDate(value, time: time, dayFirst: dayFirst) { kid.text = read } else {
                        kid.text = ""
                        repairs.unreadDates += 1
                    }
                } else if durations.contains(name) {
                    guard !isDuration(kid.text) else { continue }
                    let value = trimmedValue(kid)
                    if value.isEmpty { continue }
                    if let minutes = spelledDuration(value, day: day, week: week, month: month) {
                        kid.text = duration(minutes: Int.clamped(minutes.rounded()))
                    } else {
                        kid.text = ""
                        if name == "Duration" { repairs.unreadDurations += 1 }
                    }
                } else if percents.contains(name) {
                    var value = trimmedValue(kid)
                    if value.hasSuffix("%") { value = trimmed(String(value.dropLast())) }
                    if let whole = Int(value) { kid.text = String(whole); continue }
                    // 0.5 can be a half or half a per cent.
                    if let v = Double(value), v.isFinite, v == 0 || v >= 1 { kid.text = String(Int.clamped(v.rounded())) } else {
                        kid.text = "0"
                        repairs.unreadPercents += 1
                    }
                } else if numbers.contains(name) {
                    kid.text = trimmedValue(kid)
                } else if name == "Name", let first = kid.text.first, first.isNewline || kid.text.last?.isNewline == true {
                    // Laid out on its own line; a name's own spaces at its ends stay.
                    kid.text = trimmed(kid.text)
                }
            }
            // The words for a link's kind and a resource's.
            if node.name == "PredecessorLink", let type = node["Type"] {
                let key = type.lowercased().filter(\.isLetter)
                if let code = ["ff": "0", "finishtofinish": "0", "fs": "1", "finishtostart": "1", "sf": "2", "starttofinish": "2",
                               "ss": "3", "starttostart": "3"][key] { node.set("Type", code) } else { node.set("Type", trimmed(type)) }
            } else if node.name == "Resource", let type = node["Type"] {
                let key = type.lowercased().filter(\.isLetter)
                if key == "cost" { node.set("IsCostResource", "1") }
                node.set("Type", ["work": "1", "material": "0", "cost": "0"][key] ?? trimmed(type))
            }
        }
        // A date or duration that couldn't be read isn't there.
        for task in tree.child("Tasks")?.children("Task") ?? [] where task["Duration"] == "" { task.set("Duration", nil) }

        let tasks = tree.child("Tasks")?.children("Task") ?? [], resources = tree.child("Resources")?.children("Resource") ?? []
        let taskUIDs = number(tasks, isSummary: { $0["OutlineLevel"].map { $0 == "0" } ?? ($0["ID"].map { $0 == "0" } ?? ($0 === tasks.first)) },
                              repaired: &repairs.renumberedTasks)
        let resourceUIDs = number(resources, isSummary: { ($0["Name"] ?? "").isEmpty || $0["ID"] == "0" }, repaired: &repairs.renumberedResources)
        for task in tasks {
            for link in task.children("PredecessorLink") {
                if let uid = plain(link["PredecessorUID"]) { link.set("PredecessorUID", taskUIDs[uid] ?? uid) }
            }
        }
        for a in tree.child("Assignments")?.children("Assignment") ?? [] {
            if let uid = plain(a["TaskUID"]) { a.set("TaskUID", taskUIDs[uid] ?? uid) }
            if let uid = plain(a["ResourceUID"]) { a.set("ResourceUID", resourceUIDs[uid] ?? uid) }
        }
        return repairs
    }

    // MARK: UIDs

    /// Gives every row a UID that is a whole number and its own: the row's ID where it has no
    /// UID, a new number where it is a word, or was used by a row before it. What the file calls
    /// a row is returned with the number it got; a UID used twice stands for the first.
    private static func number(_ rows: [XMLTree], isSummary: (XMLTree) -> Bool, repaired: inout Int) -> [String: String] {
        var used: Set<Int> = [], again: [XMLTree] = [], names: [String: String] = [:]
        for row in rows {
            let text = plain(row["UID"]) ?? ""
            let own = text.isEmpty ? plain(row["ID"]) ?? "" : text
            if own == "0", isSummary(row) { row.set("UID", "0"); continue }
            guard let uid = Int(own), uid > 0 else { again.append(row); continue }
            guard used.insert(uid).inserted else { again.append(row); continue }
            row.set("UID", String(uid))
            if names[own] == nil { names[own] = String(uid) }
        }
        var next = 1
        for row in again {
            while used.contains(next) { next += 1 }
            used.insert(next)
            let text = plain(row["UID"]) ?? ""
            if !text.isEmpty, names[text] == nil { names[text] = String(next) }
            row.set("UID", String(next))
            repaired += 1
        }
        return names
    }

    // MARK: Spellings

    private static func plain(_ s: String?) -> String? { s.map(trimmed) }
    private static func trimmed(_ s: String) -> String { XMLTree.trimmed(s) }
    private static func trimmedValue(_ node: XMLTree) -> String { trimmed(node.text) }

    /// `2027-03-15`, with a time after a `T` or a space, with or without seconds; and with the
    /// day or month first where the file shows which (`dayFirst`). As Project writes it, or nil.
    static func spelledDate(_ s: String, time: Int, dayFirst: Bool?) -> String? {
        let halves = s.split(maxSplits: 1, whereSeparator: { $0 == "T" || $0 == " " })
        guard let first = halves.first else { return nil }
        let parts = first.split(whereSeparator: { "-/.".contains($0) }).map(String.init)
        guard parts.count == 3, parts.allSatisfy({ $0.utf8.allSatisfy { (0x30...0x39).contains($0) } && $0.utf8.count <= 4 }) else { return nil }
        var ymd = parts
        if parts[0].utf8.count != 4 {
            guard parts[2].utf8.count == 4, let dayFirst else { return nil }
            ymd = dayFirst ? [parts[2], parts[1], parts[0]] : [parts[2], parts[0], parts[1]]
        }
        var minutes = time, seconds = 0
        if halves.count == 2 {
            // A zone after the time is left out, as it is after Project's own form.
            let clock = halves[1].prefix { $0.isNumber || $0 == ":" }
            let bits = clock.split(separator: ":").compactMap { Int($0) }
            guard bits.count >= 2, (0...23).contains(bits[0]), (0...59).contains(bits[1]) else { return nil }
            let after = halves[1].dropFirst(clock.count).lowercased()
            guard !after.contains("am"), !after.contains("pm") else { return nil }
            minutes = bits[0] * 60 + bits[1]
            seconds = bits.count > 2 ? min(max(bits[2], 0), 59) : 0
        }
        let two: (Int) -> String = { ($0 < 10 ? "0" : "") + String($0) }
        guard let m = Int(ymd[1]), let d = Int(ymd[2]) else { return nil }
        let read = "\(ymd[0])-\(two(m))-\(two(d))T\(two(minutes / 60)):\(two(minutes % 60)):\(two(seconds))"
        return parseDate(read) == nil ? nil : read
    }

    /// Whether dates like 15/03/2027 have the day first: true or false when a date in the file
    /// can be read only one way, nil when none can, or they disagree.
    private static func dayComesFirst(_ tree: XMLTree) -> Bool? {
        var day = false, month = false, rest = [tree]
        while let node = rest.popLast() {
            for kid in node.kids {
                if !kid.kids.isEmpty { rest.append(kid); continue }
                guard dates.contains(kid.name) || dayEnds.contains(kid.name) else { continue }
                let first = trimmed(kid.text).prefix { $0 != " " && $0 != "T" }
                let parts = first.split(whereSeparator: { "-/.".contains($0) })
                guard parts.count == 3, parts[2].count == 4, let a = Int(parts[0]), let b = Int(parts[1]) else { continue }
                if a > 12, b <= 12 { day = true }
                if b > 12, a <= 12 { month = true }
            }
        }
        return day == month ? nil : day
    }

    /// Project's own form, `PT40H0M0S`: hours, minutes and seconds only.
    private static func isDuration(_ s: String) -> Bool {
        let rest = s.hasPrefix("-") ? s.dropFirst() : Substring(s)
        return rest.hasPrefix("PT") && rest.count > 2 && rest.dropFirst(2).allSatisfy { $0.isNumber || ".HMS".contains($0) }
    }

    /// `P5D`, `PT5D`, `5 days`, `40h`, `2 wks`: working minutes. A bare number has no unit, so it isn't read.
    static func spelledDuration(_ s: String, day: Double, week: Double, month: Double) -> Double? {
        var text = Substring(s.lowercased()), sign = 1.0
        if text.hasPrefix("-") { sign = -1; text = text.dropFirst() }
        let iso = text.hasPrefix("p")
        if iso { text = text.dropFirst() }
        var minutes = 0.0, read = false, afterT = false
        while true {
            text = text.drop { $0 == " " }
            if iso, text.first == "t" { afterT = true; text = text.dropFirst(); continue }
            guard !text.isEmpty else { break }
            let digits = text.prefix { $0.isNumber || $0 == "." }
            guard let n = Double(digits), n.isFinite else { return nil }
            text = text.dropFirst(digits.count).drop { $0 == " " }
            let unit = iso ? text.prefix(1) : text.prefix { $0.isLetter }
            text = text.dropFirst(unit.count)
            switch unit {
            case "d", "day", "days": minutes += n * day
            case "h", "hr", "hrs", "hour", "hours": minutes += n * 60
            case "m" where iso && !afterT: minutes += n * month
            case "m", "min", "mins", "minute", "minutes": minutes += n
            case "w", "wk", "wks", "week", "weeks": minutes += n * week
            case "mo", "mon", "mons", "month", "months": minutes += n * month
            case "s", "sec", "secs", "second", "seconds": minutes += n / 60
            default: return nil
            }
            read = true
        }
        return read ? sign * minutes : nil
    }

    // MARK: The elements, by what they hold

    private static let flags: Set<String> = [
        "SplitsInProgressTasks", "MultipleCriticalPaths", "ScheduleFromStart", "FiscalYearStart", "NewTasksEffortDriven",
        "NewTasksEstimated", "NewTasksAreManual", "Autolink", "ActualsInSync", "SpreadActualCost", "IsBaseCalendar", "DayWorking",
        "IsNull", "Manual", "Estimated", "Milestone", "EffortDriven", "Active", "DisplayOnTimeline", "IgnoreResourceCalendar",
        "LevelAssignments", "LevelingCanSplit", "ExternalTask", "IsSubprojectReadOnly", "CrossProject", "IsCostResource", "CanLevel",
        "EnteredByOccurrences", "UseEndDate", "WorkingDaysOnly", "Relative", "Summary", "Critical", "Recurring", "IsSubproject",
    ]
    private static let dates: Set<String> = [
        "StartDate", "Start", "ActualStart", "ConstraintDate", "StatusDate", "CurrentDate", "FromDate", "AvailableFrom",
        "EarlyStart", "LateStart", "Stop", "Resume",
    ]
    /// A day without a time stands for its end here.
    private static let dayEnds: Set<String> = [
        "FinishDate", "Finish", "ActualFinish", "Deadline", "ToDate", "EndDate", "AvailableTo", "EarlyFinish", "LateFinish",
    ]
    private static let durations: Set<String> = [
        "Duration", "Work", "ActualDuration", "RemainingDuration", "ActualWork", "RemainingWork", "RegularWork", "OvertimeWork",
    ]
    private static let percents: Set<String> = ["PercentComplete", "PercentWorkComplete", "PhysicalPercentComplete"]
    private static let numbers: Set<String> = [
        "UID", "ID", "OutlineLevel", "Priority", "PredecessorUID", "TaskUID", "ResourceUID", "CalendarUID", "ConstraintType",
        "LinkLag", "LagFormat", "DurationFormat", "DayType", "FromTime", "ToTime", "Units", "MaxUnits", "MinutesPerDay",
        "MinutesPerWeek", "DaysPerMonth", "DefaultStartTime", "DefaultFinishTime", "WeekStartDay", "FieldID", "Number",
    ]
}

public extension Project {
    /// A task or resource with the UID of one before it gets a new one: everything keyed by UID
    /// (the schedule, a row's cells) needs them to differ. Project never writes the same twice,
    /// a damaged file or another tool can. Links and assignments stay with the first.
    mutating func renumberRepeatedUIDs() {
        func renumber(_ uids: [Int]) -> [Int: Int] {
            var used: Set<Int> = [], again: [Int] = [], new: [Int: Int] = [:]
            for (i, uid) in uids.enumerated() where !used.insert(uid).inserted { again.append(i) }
            var next = 1
            for i in again {
                while used.contains(next) { next += 1 }
                used.insert(next)
                new[i] = next
            }
            return new
        }
        for (i, uid) in renumber(tasks.map(\.uid)) { tasks[i].uid = uid }
        for (i, uid) in renumber(resources.map(\.uid)) { resources[i].uid = uid }
    }
}
