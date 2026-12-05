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

extension MPP {
    /// Project's first availability date, 1 January 1984: an availability
    /// row that starts earlier reads as this, as MPXJ and Project show it.
    public static var availabilityStartNA: Date { MPPTime.date(days: 1, tenths: 0) }

    /// Project's last availability date, 31 December 2049 23:59. The blob's
    /// final word uses the same `0x14B12AF7` sentinel as an open-ended pay
    /// rate, so the table's last period ends a minute before it.
    public static var availabilityEndNA: Date { MPPTime.date(2049, 12, 31, 23, 59) }

    /// A resource's availability table (var data 276).
    ///
    /// The 12-byte header holds the row count. Each 20-byte row is a start
    /// date (u32 tenths of a minute since the MPP epoch), the units as an f64
    /// where 10000 is 100%, and eight bytes Project writes but neither reads
    /// nor documents. A row's end is the next row's start less one minute;
    /// a final 20-byte sentinel (`0x14B12AF7`, Project's last date)
    /// gives the last row its end. Rows with zero units mark a gap and are
    /// not periods, so they are left out of the model.
    public static func resourceAvailability(_ b: [UInt8]) -> [ResourceAvailability] {
        let r = BinaryReader(b)
        guard b.count >= 12, let count = r.u16(at: 0), count > 0 else { return [] }
        var out: [ResourceAvailability] = []
        for n in 0..<Int(count) {
            let offset = 12 + n * 20
            guard let startRaw = r.i32(at: offset),
                  let unitsValue = r.f64(at: offset + 4)?.fromFile else { break }
            let nextRaw = r.i32(at: offset + 20) ?? Int32(clamping: Int(openRateEnd))
            guard unitsValue > 0 else { continue }
            var from = date(tenths: startRaw)
            var to = date(tenths: nextRaw).addingTimeInterval(-60)
            if from < availabilityStartNA { from = availabilityStartNA }
            if to > availabilityEndNA { to = availabilityEndNA }
            guard to >= from else { continue }
            // 10000 is 100% in the file, 1.0 in the model.
            out.append(ResourceAvailability(from: from, to: to, units: unitsValue / 10_000))
        }
        return out.sorted { $0.from < $1.from }
    }

    /// The bytes of a resource's availability table, as Project writes them:
    /// a zero row before the first period when it starts after NA, a zero row
    /// in each gap, then Project's sentinel.
    public static func encodeResourceAvailability(_ periods: [ResourceAvailability]) -> [UInt8] {
        let sorted = periods.filter { $0.to >= $0.from }.sorted { $0.from < $1.from }
        guard !sorted.isEmpty else { return [] }
        var rows: [(start: UInt32, units: Double)] = []
        if let first = sorted.first, first.from > availabilityStartNA {
            rows.append((0, 0))
        }
        for (n, period) in sorted.enumerated() {
            rows.append((wire(period.from), period.units * 10_000))
            let gapStart = period.to.addingTimeInterval(60)
            let nextStart = n + 1 < sorted.count ? sorted[n + 1].from : availabilityEndNA
            if n + 1 == sorted.count {
                if gapStart < availabilityEndNA { rows.append((wire(gapStart), 0)) }
            } else if gapStart < nextStart {
                rows.append((wire(gapStart), 0))
            }
        }
        var w = BinaryWriter()
        w.u16(UInt16(clamping: rows.count))
        w.u16(4); w.u16(16); w.u16(32)
        w.u32(0)
        for row in rows {
            w.u32(row.start)
            w.f64(row.units)
            w.append([UInt8](repeating: 0, count: 8))
        }
        // The Project-saved file's final row: the last date and a 16-byte
        // footer Project and MPXJ ignore. Kept as Project wrote it so a file
        // this writer builds has the shape Project's own table has.
        w.u32(openRateEnd)
        w.append([0x00, 0x01, 0x90, 0x64, 0xF0, 0x20, 0x00, 0x00,
                  0x5A, 0x01, 0x00, 0x00, 0x5A, 0x01, 0x00, 0x00])
        return w.bytes
    }

    /// A row's date: tenths of a minute since 31 December 1983.
    static func date(tenths: Int32) -> Date {
        let value = max(0, Int(tenths))
        return MPPTime.date(days: value / 14_400, tenths: value % 14_400)
    }

    /// The reverse: tenths of a minute since the MPP epoch.
    static func wire(_ date: Date) -> UInt32 {
        let (days, tenths) = MPPTime.wire(from: date)
        return UInt32(clamping: max(0, days) * 14_400 + tenths)
    }
}
