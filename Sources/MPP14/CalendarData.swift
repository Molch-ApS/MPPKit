// MPPKit: Microsoft Project (.mpp) files in Swift
// Copyright (C) 2026 Henrik Petersen
//
// Portions are ported from pymppwriter, Copyright (c) Kevin McAleer,
// under the MIT License; see THIRD_PARTY_NOTICES.md.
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

/// The calendar definition blob: var-data entry 8 on a `TBkndCal` record.
///
/// Layout, in the dialect Microsoft 365 writes, checked against the
/// Project-saved files the tests read:
///
/// - seven 60-byte day blocks, **Sunday first**. Each is `u16 type` (1 = keep
///   Project's default for the weekday, 0 = explicit), `u16 rangeCount` (0 on an
///   explicit day means non-working), `u32` total working tenths of a minute,
///   up to five range starts as `u16` tenths at +8, the matching durations as
///   `u32` tenths at +20, and running totals of those durations at +40;
/// - then a `u16` exception count and two zero bytes. One record per exception,
///   92 bytes: `u16` first day, `u16` last day, `u16` occurrences, two zero
///   bytes, then `u32` at +8 that is 1 when the recurrence ends after those
///   occurrences and 0 when it ends on the last day. A 60-byte day block is at
///   +12 — range count 0 for a non-working exception, otherwise the exception's
///   working hours — the recurrence words at +72...+87, and `u32` name byte
///   length at +88, followed by the UTF-16 name, zero-padded to four bytes.
///   The recurrence type at +72 is 1 = every day, 7 = every N days,
///   6 = weekly, 4/5 = monthly absolute/relative, 2/3 = yearly
///   absolute/relative; +76...+79 carry the pattern:
///   `Corpus/calendar-recurring-exceptions-project2013-mpp14.mpp` has
///   "Weekly 1 Monday" at +72 `06 00`, +76 `02 00` (Monday's bit, Sunday is
///   bit 0) and +78 `01 00`; "Monthly Relative 2" has +76 `01` (second),
///   +77 `05` (Tuesday + 2) and +78 `03 00`; "Yearly Absolute 1" has +76
///   `01` (February), +77 `01`. Every one of its records has +8
///   `01 00 00 00`, while the plain exceptions in
///   `Corpus/mpp14exceptions.mpp` have +8 `00 00 00 00`; the matching MSPDI
///   file's `EnteredByOccurrences` is 1 and 0 in the same way.
/// - a `u32` work-week header (zero), then one record per named work week:
///   seven 60-byte day blocks, `u16` first day, `u16` last day, eight unknown
///   bytes, `u32` name byte length, and the UTF-16 name padded to four bytes.
///   A day block of type 1 means the calendar's normal week applies.
/// - the blob ends at the last work-week name.
///
/// Day numbers count from the MPP epoch, 1983-12-31.
public enum CalendarData {
    static let dayBlockSize = 60
    static let exceptionHeaderSize = 92
    static let workWeekSize = 436
    static let maxRanges = 5

    public struct Decoded: Equatable, Sendable {
        public var week: [Int: [ClosedRange<Int>]?]
        public var exceptions: [CalendarException]
        public var workWeeks: [CalendarWorkWeek]

        public init(week: [Int: [ClosedRange<Int>]?],
                    exceptions: [CalendarException],
                    workWeeks: [CalendarWorkWeek] = []) {
            self.week = week
            self.exceptions = exceptions
            self.workWeeks = workWeeks
        }
    }

    public static func parse(_ blob: [UInt8]) -> Decoded {
        let r = BinaryReader(blob)
        var week: [Int: [ClosedRange<Int>]?] = [:]
        /// The working ranges of a day block; empty for a non-working day.
        func ranges(at base: Int) -> [ClosedRange<Int>] {
            let count = min(Int(r.u16(at: base + 2) ?? 0), maxRanges)
            var out: [ClosedRange<Int>] = []
            for i in 0..<count {
                guard let start = r.u16(at: base + 8 + 2 * i),
                      let length = r.u32(at: base + 20 + 4 * i) else { break }
                // A day's shift ends by midnight (24:00 = 1440): a longer one is
                // damage, and summed over the days it overflowed Int where it's
                // 32 bits (MPP Studio #978).
                let lo = Int(start) / 10
                out.append(lo...max(lo, min(lo + Int(length) / 10, 24 * 60)))
            }
            return out
        }
        for block in 0..<7 where (block + 1) * dayBlockSize <= blob.count {
            let base = block * dayBlockSize
            let weekday = block + 1                       // Foundation: 1 = Sunday
            let type = r.u16(at: base) ?? 1
            if type == 1 { continue }                     // Project's default
            let day = ranges(at: base)
            week[weekday] = day.isEmpty ? .some(nil) : day
        }

        var exceptions: [CalendarException] = []
        var pos = 7 * dayBlockSize
        if let count = r.u16(at: pos) {
            pos += 4
            for _ in 0..<Int(count) {
                guard pos + exceptionHeaderSize <= blob.count,
                      let from = r.u16(at: pos), let to = r.u16(at: pos + 2),
                      let nameLength = r.u32(at: pos + 88) else { break }
                let nameStart = pos + exceptionHeaderSize
                let nameEnd = min(nameStart + Int(nameLength), blob.count)
                let name = nameStart < nameEnd
                    ? MPP.decodeUnicode(Array(blob[nameStart..<nameEnd])) : ""
                let first = MPPTime.date(days: Int(from), tenths: 0)
                let last = MPPTime.date(days: Int(to), tenths: 0)
                exceptions.append(CalendarException(start: first,
                                                    finish: to == from ? nil : last,
                                                    name: name,
                                                    working: ranges(at: pos + 12),
                                                    recurrence: recurrence(r, at: pos),
                                                    enteredByOccurrences: r.u32(at: pos + 8) == 1))
                pos = nameStart + ((Int(nameLength) + 3) / 4) * 4
            }
        }

        var workWeeks: [CalendarWorkWeek] = []
        pos += 4                                          // work-week header
        while pos + workWeekSize <= blob.count {
            var weekDays: [Int: [ClosedRange<Int>]?] = [:]
            for block in 0..<7 {
                let base = pos + block * dayBlockSize
                guard let type = r.u16(at: base) else { break }
                if type == 1 { continue }                 // the calendar's week
                let day = ranges(at: base)
                weekDays[block + 1] = day.isEmpty ? .some(nil) : day
            }
            guard let start = r.u16(at: pos + 420),
                  let finish = r.u16(at: pos + 422),
                  let nameLength = r.u32(at: pos + 432) else { break }
            let nameStart = pos + workWeekSize
            let nameEnd = min(nameStart + Int(nameLength), blob.count)
            let name = nameStart < nameEnd
                ? MPP.decodeUnicode(Array(blob[nameStart..<nameEnd])) : ""
            workWeeks.append(CalendarWorkWeek(
                name: name,
                start: MPPTime.date(days: Int(start), tenths: 0),
                finish: MPPTime.date(days: Int(finish), tenths: 0),
                week: weekDays))
            pos = nameStart + ((Int(nameLength) + 3) / 4) * 4
        }
        return Decoded(week: week, exceptions: exceptions, workWeeks: workWeeks)
    }

    /// The recurrence pattern a 92-byte exception record carries. Type 1 is
    /// every day, which is just the record's range, so it has no pattern.
    private static func recurrence(_ r: BinaryReader, at pos: Int) -> CalendarRecurrence? {
        guard let raw = r.u16(at: pos + 72) else { return nil }
        let occurrences = max(1, Int(r.u16(at: pos + 4) ?? 1))
        switch Int(raw) {
        case 7:
            let interval = max(1, Int(r.u16(at: pos + 76) ?? 1))
            return CalendarRecurrence(frequency: .daily, interval: interval,
                                      occurrences: occurrences)
        case 6:
            let mask = Int(r.u8(at: pos + 76) ?? 0)
            let days = Set((0..<7).filter { mask & (1 << $0) != 0 }.map { $0 + 1 })
            guard !days.isEmpty else { return nil }
            let interval = max(1, Int(r.u16(at: pos + 78) ?? 1))
            return CalendarRecurrence(frequency: .weekly, interval: interval,
                                      occurrences: occurrences, weeklyDays: days)
        case 5:
            let ordinal = Int(r.u8(at: pos + 76) ?? 0) + 1
            let weekday = Int(r.u8(at: pos + 77) ?? 0) - 2
            guard (1...7).contains(weekday) else { return nil }
            let interval = max(1, Int(r.u16(at: pos + 78) ?? 1))
            return CalendarRecurrence(frequency: .monthly, interval: interval,
                                      occurrences: occurrences, relative: true,
                                      dayNumber: ordinal, dayOfWeek: weekday)
        case 4:
            let day = Int(r.u8(at: pos + 76) ?? 1)
            let interval = max(1, Int(r.u8(at: pos + 78) ?? 1))
            return CalendarRecurrence(frequency: .monthly, interval: interval,
                                      occurrences: occurrences, dayNumber: day)
        case 3:
            let month = Int(r.u8(at: pos + 76) ?? 0) + 1
            let ordinal = Int(r.u8(at: pos + 77) ?? 0) + 1
            let weekday = Int(r.u8(at: pos + 78) ?? 0) - 2
            guard (1...7).contains(weekday) else { return nil }
            return CalendarRecurrence(frequency: .yearly, occurrences: occurrences,
                                      relative: true, dayNumber: ordinal,
                                      dayOfWeek: weekday, monthNumber: month)
        case 2:
            let month = Int(r.u8(at: pos + 76) ?? 0) + 1
            let day = Int(r.u8(at: pos + 77) ?? 1)
            return CalendarRecurrence(frequency: .yearly, occurrences: occurrences,
                                      dayNumber: day, monthNumber: month)
        default:
            return nil                                     // type 1, or damage
        }
    }

    /// Encode a week, its exceptions and named work weeks.
    public static func build(week: [Int: [ClosedRange<Int>]?],
                             exceptions: [CalendarException],
                             workWeeks: [CalendarWorkWeek] = []) -> [UInt8] {
        var out = BinaryWriter()
        for weekday in 1...7 {
            if let entry = week[weekday] {
                out.append(dayBlock(entry ?? []))
            } else {
                out.append(defaultBlock())
            }
        }

        let sorted = exceptions.sorted { $0.start < $1.start }
        out.u16(UInt16(clamping: sorted.count))
        out.u16(0)
        for exception in sorted {
            let first = MPPTime.dayNumber(exception.start)
            let last = MPPTime.dayNumber(exception.lastDay)
            var record = BinaryWriter()
            record.append([UInt8](repeating: 0, count: exceptionHeaderSize))
            record.patchU16(at: 0, UInt16(clamping: first))
            record.patchU16(at: 2, UInt16(clamping: last))
            let occurrences = exception.recurrence?.occurrences ?? max(1, last - first + 1)
            record.patchU16(at: 4, UInt16(clamping: occurrences))
            // Project's own files set this flag on a recurring exception even
            // when its pattern words are only "every day" (type 1).
            record.patchU32(at: 8, exception.enteredByOccurrences ? 1 : 0)
            encodeWorking(exception.working, into: &record, at: 12)
            encode(exception.recurrence, into: &record)
            let name = MPP.encodeUnicode(exception.name)
            record.patchU32(at: 88, UInt32(name.count))
            record.append(name)
            record.pad(toMultipleOf: 4)
            out.append(record.bytes)
        }

        out.u32(0)                                        // no work-week header data
        for workWeek in workWeeks.sorted(by: { $0.start < $1.start }) {
            for weekday in 1...7 {
                if let entry = workWeek.week[weekday] {
                    out.append(dayBlock(entry ?? []))
                } else {
                    out.append(defaultBlock())
                }
            }
            var meta = BinaryWriter()
            meta.u16(UInt16(clamping: MPPTime.dayNumber(workWeek.start)))
            meta.u16(UInt16(clamping: MPPTime.dayNumber(workWeek.finish)))
            meta.append([UInt8](repeating: 0, count: 8))
            let name = MPP.encodeUnicode(workWeek.name)
            meta.u32(UInt32(name.count))
            meta.append(name)
            meta.pad(toMultipleOf: 4)
            out.append(meta.bytes)
        }
        return out.bytes
    }

    /// A day block Project's default week applies to.
    private static func defaultBlock() -> [UInt8] {
        var block = BinaryWriter()
        block.append([UInt8](repeating: 0, count: dayBlockSize))
        block.patchU16(at: 0, 1)
        return block.bytes
    }

    /// One explicit day: ranges, or none for a non-working day.
    private static func dayBlock(_ ranges: [ClosedRange<Int>]) -> [UInt8] {
        var block = BinaryWriter()
        block.append([UInt8](repeating: 0, count: dayBlockSize))
        encodeWorking(ranges, into: &block, at: 0)
        return block.bytes
    }

    /// Write working ranges into a 60-byte day block at `base`.
    private static func encodeWorking(_ ranges: [ClosedRange<Int>], into block: inout BinaryWriter,
                                      at base: Int) {
        let hours = Array(ranges.prefix(maxRanges))
        block.patchU16(at: base, 0)
        block.patchU16(at: base + 2, UInt16(hours.count))
        let total = hours.reduce(0) { $0 + ($1.upperBound - $1.lowerBound) * 10 }
        block.patchU32(at: base + 4, UInt32(clamping: total))
        var cumulative = 0
        for (i, range) in hours.enumerated() {
            let length = (range.upperBound - range.lowerBound) * 10
            cumulative += length
            block.patchU16(at: base + 8 + 2 * i, UInt16(clamping: range.lowerBound * 10))
            block.patchU32(at: base + 20 + 4 * i, UInt32(clamping: length))
            block.patchU32(at: base + 40 + 4 * i, UInt32(clamping: cumulative))
        }
    }

    /// The recurrence words at +72...+87. Type 1 means every day, so it is
    /// what a non-recurring exception (and a daily pattern of one day) writes.
    private static func encode(_ recurrence: CalendarRecurrence?, into record: inout BinaryWriter) {
        guard let recurrence else {
            record.patchU16(at: 72, 1)
            record.patchU32(at: 80, 1)
            record.patchU32(at: 84, 0x4000)
            return
        }
        let interval = max(1, recurrence.interval)
        switch recurrence.frequency {
        case .daily:
            if interval == 1 {
                record.patchU16(at: 72, 1)
            } else {
                record.patchU16(at: 72, 7)
                record.patchU16(at: 76, UInt16(clamping: interval))
            }
        case .weekly:
            var mask = 0
            for weekday in recurrence.weeklyDays where (1...7).contains(weekday) {
                mask |= 1 << (weekday - 1)
            }
            record.patchU16(at: 72, 6)
            record.patchU16(at: 76, UInt16(clamping: mask))
            record.patchU16(at: 78, UInt16(clamping: interval))
        case .monthly:
            if recurrence.relative {
                record.patchU16(at: 72, 5)
                record.patchU16(at: 76, UInt16(clamping: max(0, recurrence.dayNumber - 1)))
                record.patchU16(at: 77, UInt16(clamping: (recurrence.dayOfWeek ?? 2) + 2))
                record.patchU16(at: 78, UInt16(clamping: interval))
            } else {
                record.patchU16(at: 72, 4)
                record.patchU16(at: 76, UInt16(clamping: recurrence.dayNumber))
                record.patchU16(at: 78, UInt16(clamping: interval))
            }
        case .yearly:
            let month = min(max(1, recurrence.monthNumber ?? 1), 12)
            if recurrence.relative {
                record.patchU16(at: 72, 3)
                record.patchU16(at: 76, UInt16(clamping: month - 1))
                record.patchU16(at: 77, UInt16(clamping: max(0, recurrence.dayNumber - 1)))
                record.patchU16(at: 78, UInt16(clamping: (recurrence.dayOfWeek ?? 2) + 2))
            } else {
                record.patchU16(at: 72, 2)
                record.patchU16(at: 76, UInt16(clamping: month - 1))
                record.patchU16(at: 77, UInt16(clamping: recurrence.dayNumber))
            }
        }
        record.patchU32(at: 80, 1)
        record.patchU32(at: 84, 0x4000)
    }
}
