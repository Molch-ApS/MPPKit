// MPPKit: Microsoft Project (.mpp) files in Swift
// Copyright (C) 2026 Henrik Petersen
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU Affero General Public License version 3 as
// published by the Free Software Foundation. It is distributed WITHOUT ANY
// WARRANTY; see the LICENSE file for details. https://mppstudio.com
//
// SPDX-License-Identifier: AGPL-3.0-only

import XCTest
import Foundation
@testable import MPPModel
import MPP14

/// Shared resource pools (roadmap #1146 phase 3): matching a sharer's
/// resources to the pool's, remapping assignments, and adding the load of all
/// sharers together.
final class SharingTests: XCTestCase {
    private func day(_ day: Int, _ hour: Int = 8) -> Date {
        MPPTime.date(2026, 1, day, hour)
    }

    private func pool() -> Project {
        var p = Project(title: "Pool", start: day(5))
        var ana = Resource(uid: 1, name: "Ana")
        ana.maxUnits = 1
        ana.email = "ana@pool"
        var ben = Resource(uid: 2, name: "Ben")
        ben.maxUnits = 1
        p.resources = [ana, ben, Resource(uid: 3, name: "Idle")]
        return p
    }

    private func sharer() -> Project {
        var p = Project(title: "Sharer", start: day(5))
        p.tasks = [ProjectTask(uid: 1, name: "A", start: day(5), finish: day(5, 17)),
                   ProjectTask(uid: 2, name: "B", start: day(6), finish: day(6, 17)),
                   ProjectTask(uid: 3, name: "C", start: day(7), finish: day(7, 17))]
        var ana = Resource(uid: 10, name: "ana")    // same name, different case
        ana.maxUnits = 0.5
        ana.email = "ana@sharer"
        let ben = Resource(uid: 20, name: "Ben")
        let cara = Resource(uid: 1, name: "Cara")  // uid collides with pool's Ana
        p.resources = [ana, ben, cara]
        p.assignments = [Assignment(taskUID: 1, resourceUID: 10),
                         Assignment(taskUID: 2, resourceUID: 20),
                         Assignment(taskUID: 3, resourceUID: 1)]
        return p
    }

    func testSharingResourcesMatchesByNameAndRemapsAssignments() {
        let result = sharer().sharingResources(from: pool())
        XCTAssertEqual(result.resources.map(\.name), ["Ana", "Ben", "Idle", "Cara"])
        XCTAssertEqual(result.resources.map(\.uid), [1, 2, 3, 4])
        XCTAssertEqual(result.assignments.map(\.resourceUID), [1, 2, 4])
        XCTAssertEqual(result.assignments.map(\.taskUID), [1, 2, 3])
    }

    func testPoolTakesPrecedenceKeepsThePoolsDetails() {
        let result = sharer().sharingResources(from: pool(), precedence: .pool)
        let ana = result.resource(uid: 1)
        XCTAssertEqual(ana?.maxUnits, 1)
        XCTAssertEqual(ana?.email, "ana@pool")
    }

    func testSharerTakesPrecedenceKeepsTheSharersDetailsOnThePoolsRow() {
        let result = sharer().sharingResources(from: pool(), precedence: .sharer)
        let ana = result.resource(uid: 1)
        XCTAssertEqual(ana?.maxUnits, 0.5)
        XCTAssertEqual(ana?.email, "ana@sharer")
    }

    /// The same resource booked in two plans leaves one pool day, and the
    /// combined work is over the one person's capacity.
    func testPoolLoadAddsEverySharersWork() throws {
        let pool = pool()
        let a = sharer()
        var b = sharer()
        b.title = "Other"
        let load = pool.poolLoad(sharers: [a, b])
        let days = try XCTUnwrap(load[1])
        let monday = try XCTUnwrap(days.first { MPPTime.dayNumber($0.date) == MPPTime.dayNumber(day(5, 0)) })
        XCTAssertEqual(monday.workMinutes, 960, accuracy: 0.001)
        XCTAssertEqual(monday.capacityMinutes, 480, accuracy: 0.001)
        XCTAssertEqual(monday.units, 2, accuracy: 0.001)
        XCTAssertTrue(monday.isOverAllocated)
        XCTAssertFalse(load[3]?.contains(where: \.isOverAllocated) ?? true)
    }

    // MARK: - The link in each file format

    private var root: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    func testMPP14WritesAndReadsTheSharingLink() throws {
        var p = sharer()
        p.tasks = [ProjectTask(uid: 1, name: "A", start: day(5), finish: day(5, 17))]
        p.assignments = [Assignment(taskUID: 1, resourceUID: 10)]
        p.sharingLink = SharingLink(path: "C:\\plans\\Shared Pool.mpp", precedence: .sharer)
        let template = [UInt8](try Data(contentsOf: root.appendingPathComponent("Samples/Blank-Template.mpp")))
        let bytes = try MPP14Writer(template: template).build(p)
        XCTAssertEqual(try MPP14File(bytes: bytes).readProject().sharingLink, p.sharingLink)
    }

    func testMSPDIWritesAndReadsTheSharingLink() throws {
        var p = sharer()
        p.sharingLink = SharingLink(path: "C:\\plans\\Shared Pool.mpp", precedence: .sharer)
        let back = try MSPDI.project(from: MSPDI.data(p))
        XCTAssertEqual(back.sharingLink, p.sharingLink)
    }

    func testLinkIsDroppedWhenThePlanStopsSharing() throws {
        var p = sharer()
        p.tasks = [ProjectTask(uid: 1, name: "A", start: day(5), finish: day(5, 17))]
        p.assignments = [Assignment(taskUID: 1, resourceUID: 10)]
        p.sharingLink = SharingLink(path: "C:\\plans\\Pool.mpp")
        let template = [UInt8](try Data(contentsOf: root.appendingPathComponent("Samples/Blank-Template.mpp")))
        let shared = try MPP14Writer(template: template).build(p)
        let back = try MPP14File(bytes: shared).readProject()
        var unshared = back
        unshared.sharingLink = nil
        let cleared = try MPP14Writer(template: shared).build(unshared)
        XCTAssertNil(try MPP14File(bytes: cleared).readProject().sharingLink)
    }
}
