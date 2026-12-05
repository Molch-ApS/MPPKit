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

/// The recurring-task payload Project keeps in task var data field 203.
///
/// It is a fixed 76-byte record shared by the four recurrence types: the
/// type's own words sit at fixed offsets and the words another type uses keep
/// Project's defaults. `RecurringTaskReader` in MPXJ reads the same record;
/// the offsets here were checked byte for byte against Project's own
/// `mpp14recurring.mpp` for daily, weekly, monthly and yearly patterns, both
/// absolute and relative.
enum MPP14Recurrence {
    static let typeDaily: UInt16 = 1
    static let typeWeekly: UInt16 = 4
    static let typeMonthly: UInt16 = 8
    static let typeYearly: UInt16 = 16

    /// Decode field 203. `tenthsPerDay` is the file's own day length, since
    /// the occurrence duration is stored like every other MPP duration.
    static func decode(_ raw: [UInt8], tenthsPerDay: Double) -> RecurrencePattern? {
        guard raw.count >= 76, tenthsPerDay > 0 else { return nil }
        let r = BinaryReader(raw)
        let type = r.u16(at: 20) ?? 0
        let frequency: RecurrenceFrequency
        switch type {
        case typeDaily: frequency = .daily
        case typeWeekly: frequency = .weekly
        case typeMonthly: frequency = .monthly
        case typeYearly: frequency = .yearly
        default: return nil
        }
        let startDays = Int(r.u16(at: 6) ?? 0xFFFF)
        guard startDays != 0xFFFF else { return nil }
        let start = MPPTime.date(days: startDays, tenths: Int(r.u16(at: 4) ?? 0))
        let finishDays = Int(r.u16(at: 10) ?? 0xFFFF)
        let finish = finishDays == 0xFFFF ? nil : MPPTime.date(days: finishDays, tenths: 0)
        let durationTenths = Int(r.u16(at: 12) ?? 0)
        let units = MPP.unitCodes[r.u16(at: 16) ?? 7] ?? "d"

        var weeklyDays = Set<Int>()
        for day in 1...7 where (r.u16(at: 28 + (day - 1) * 2) ?? 0) != 0 {
            weeklyDays.insert(day)
        }
        var relative = false
        if frequency == .monthly { relative = (r.u16(at: 42) ?? 0) == 1 }
        if frequency == .yearly { relative = (r.u16(at: 44) ?? 1) != 1 }

        var dayNumber = 1
        var dayOfWeek: Int?
        var monthNumber: Int?
        switch frequency {
        case .daily, .weekly:
            break
        case .monthly:
            if relative {
                dayNumber = Int(r.u16(at: 50) ?? 1)
                dayOfWeek = Int(r.u16(at: 52) ?? 0) + 1
            } else {
                dayNumber = Int(r.u16(at: 56) ?? 1)
            }
        case .yearly:
            let month = Int(r.u16(at: 64) ?? 0)
            if relative {
                dayNumber = Int(r.u16(at: 60) ?? 1)
                dayOfWeek = Int(r.u16(at: 62) ?? 0) + 1
            } else {
                let fromDate = MPPTime.yearMonthDay(MPPTime.date(days: Int(r.u16(at: 70) ?? 0),
                                                                  tenths: 0))
                dayNumber = Int(r.u16(at: 56) ?? 0)
                if dayNumber == 0 { dayNumber = fromDate.day }
            }
            monthNumber = (1...12).contains(month) ? month : MPPTime.yearMonthDay(start).month
        }

        let interval: Int
        switch frequency {
        case .daily: interval = max(1, Int(r.u16(at: 46) ?? 1))
        case .weekly: interval = max(1, Int(r.u16(at: 48) ?? 1))
        case .monthly: interval = max(1, Int(r.u16(at: relative ? 58 : 54) ?? 1))
        case .yearly: interval = max(1, Int(r.u16(at: 72) ?? 1))
        }

        return RecurrencePattern(
            frequency: frequency,
            start: start,
            interval: interval,
            finish: finish,
            occurrences: max(1, Int(r.u16(at: 18) ?? 1)),
            useEndDate: (r.u16(at: 24) ?? 0) == 1,
            workingDaysOnly: (r.u16(at: 26) ?? 0) == 1,
            weeklyDays: weeklyDays,
            relative: relative,
            dayNumber: max(1, dayNumber),
            dayOfWeek: dayOfWeek,
            monthNumber: monthNumber,
            durationDays: Double(durationTenths) / tenthsPerDay,
            durationUnits: units,
            sequence: Int(r.u32(at: 0) ?? 0))
    }

    /// Encode field 203 for a pattern. `durationTenths` comes from the
    /// occurrence task (or the pattern), and `finishDay` is the last nominal
    /// date Project records even when the pattern ends after a count.
    static func encode(_ p: RecurrencePattern, durationTenths: Int, finishDay: Int) -> [UInt8] {
        var w = BinaryWriter()
        let startDay = MPPTime.dayNumber(p.start)
        let startTenths = MPPTime.minuteOfDay(p.start) * 10
        let startMonth = MPPTime.yearMonthDay(p.start).month
        let unit = MPP.unitLabels[p.durationUnits] ?? 7
        let type: UInt16
        switch p.frequency {
        case .daily: type = typeDaily
        case .weekly: type = typeWeekly
        case .monthly: type = typeMonthly
        case .yearly: type = typeYearly
        }
        let monthlyRelative = p.frequency == .monthly && p.relative
        let yearlyRelative = p.frequency == .yearly && p.relative
        let day = max(1, p.dayNumber)
        let weekdayIndex = max(0, min(6, (p.dayOfWeek ?? 2) - 1))
        let month = max(1, min(12, p.monthNumber ?? startMonth))

        w.u32(UInt32(clamping: max(0, p.sequence)))     // +0  Project's recurrence number
        w.u16(UInt16(clamping: max(0, startTenths)))    // +4  start time
        w.u16(UInt16(clamping: startDay))               // +6  start date
        w.u16(0xFFFF)                                   // +8  no finish time
        w.u16(UInt16(clamping: finishDay))              // +10 finish date
        w.u16(UInt16(clamping: max(0, durationTenths))) // +12 occurrence duration
        w.u16(0)                                        // +14
        w.u16(unit)                                     // +16 duration units
        w.u16(UInt16(clamping: max(1, p.occurrences)))  // +18
        w.u16(type)                                     // +20
        w.u16(0)                                        // +22
        w.u16(p.useEndDate ? 1 : 0)                     // +24
        w.u16(p.workingDaysOnly ? 1 : 0)                // +26
        for weekday in 1...7 {                          // +28 Sunday ... +40 Saturday
            w.u16(p.weeklyDays.contains(weekday) ? 1 : 0)
        }
        w.u16(monthlyRelative ? 1 : 0)                  // +42
        w.u16(yearlyRelative ? 0 : 1)                   // +44
        w.u16(UInt16(clamping: p.frequency == .daily ? max(1, p.interval) : 1))   // +46
        w.u16(UInt16(clamping: p.frequency == .weekly ? max(1, p.interval) : 1)) // +48
        w.u16(UInt16(clamping: monthlyRelative ? day : 3))                       // +50
        w.u16(UInt16(clamping: monthlyRelative ? weekdayIndex : 0))              // +52
        w.u16(UInt16(clamping: p.frequency == .monthly && !p.relative ? max(1, p.interval) : 1)) // +54
        w.u16(UInt16(clamping: (p.frequency == .monthly && !p.relative) || (p.frequency == .yearly && !p.relative) ? day : 15)) // +56
        w.u16(UInt16(clamping: monthlyRelative ? max(1, p.interval) : 1))        // +58
        w.u16(UInt16(clamping: yearlyRelative ? day : 3))                        // +60
        w.u16(UInt16(clamping: yearlyRelative ? weekdayIndex : 0))               // +62
        w.u16(UInt16(clamping: p.frequency == .yearly ? month : 6))              // +64
        w.u16(0)                                        // +66
        w.u16(UInt16(clamping: max(0, startTenths)))    // +68
        w.u16(UInt16(clamping: startDay))               // +70 yearly absolute date
        w.u16(UInt16(clamping: p.frequency == .yearly ? max(1, p.interval) : 1)) // +72
        w.u16(0)                                        // +74
        return w.bytes
    }
}
