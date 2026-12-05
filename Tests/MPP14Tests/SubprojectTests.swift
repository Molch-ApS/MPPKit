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
@testable import MPP14
import MPPModel

/// Subprojects and external tasks, read from a file Project saved, written
/// again, and expanded into one plan (roadmap #1146 phase 3).
final class SubprojectTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func corpus(_ name: String) throws -> URL {
        let dir = ProcessInfo.processInfo.environment["MPP_CORPUS"].map { URL(fileURLWithPath: $0) }
            ?? Self.root.appendingPathComponent("Corpus")
        let url = dir.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw XCTSkip("no \(name) in \(dir.path) — run Tools/ci/fetch-corpus.sh")
        }
        return url
    }

    private func template() throws -> URL {
        let url = Self.root.appendingPathComponent("Samples/Blank-Template.mpp")
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw XCTSkip("no Samples/Blank-Template.mpp")
        }
        return url
    }

    private func date(_ day: Int, _ hour: Int = 8) -> Date { MPPTime.date(2027, 1, day, hour) }

    /// The two inserted subprojects MPXJ's own corpus keeps: each is a summary
    /// row with its file, read-only off and Project's unique-ID offset.
    func testReadsInsertedSubprojects() throws {
        let url = try corpus("mpp14subproject.mpp")
        let p = try MPP14File(bytes: [UInt8](try Data(contentsOf: url))).readProject()
        let a = try XCTUnwrap(p.task(uid: 2))
        XCTAssertEqual(a.name, "SubprojectA-9")
        XCTAssertTrue(a.isSubproject)
        XCTAssertTrue(a.summary)
        XCTAssertFalse(a.isExternalTask)
        XCTAssertFalse(try XCTUnwrap(a.subproject).readOnly)
        XCTAssertTrue(try XCTUnwrap(a.subproject).file.hasSuffix("\\SubprojectA-9.mpp"))
        XCTAssertEqual(a.subproject?.uniqueIDOffset, 0x0080_0000)

        let b = try XCTUnwrap(p.task(uid: 3))
        XCTAssertTrue(b.isSubproject)
        XCTAssertEqual(b.subproject?.uniqueIDOffset, 0x00C0_0000)
    }

    /// Saving a plan with inserted subprojects over itself keeps the rows'
    /// summary flag and their paths, and writing it to another template writes
    /// the same directory from the model.
    func testSubprojectRoundTrips() throws {
        let source = try corpus("mpp14subproject.mpp")
        let bytes = [UInt8](try Data(contentsOf: source))
        let read = try MPP14File(bytes: bytes).readProject()

        for saved in [try MPP14Writer(template: bytes).build(read),
                      try MPP14Writer(templateURL: try template()).build(read)] {
            let back = try MPP14File(bytes: saved).readProject()
            XCTAssertEqual(back.tasks.map(\.uid), [1, 2, 3])
            for uid in [2, 3] {
                XCTAssertTrue(try XCTUnwrap(back.task(uid: uid)).summary)
                XCTAssertEqual(back.task(uid: uid)?.subproject?.file, read.task(uid: uid)?.subproject?.file)
                XCTAssertEqual(back.task(uid: uid)?.subproject?.uniqueIDOffset,
                               read.task(uid: uid)?.subproject?.uniqueIDOffset)
            }
        }
    }

    /// An external task and a cross-project link: MSPDI keeps the ghost task's
    /// file and the predecessor's "path\ID", and reading them back builds the
    /// same ghost even when the link was the only place the path appeared.
    func testExternalTaskAndLinkThroughMSPDI() throws {
        var p = Project(title: "Master", start: date(4))
        p.calendar = ProjectCalendar()
        var inserted = ProjectTask(uid: 1, name: "Work", start: date(4), finish: date(8, 17))
        inserted.durationDays = 5
        inserted.subproject = Subproject(file: "C:\\plans\\Work.mpp", readOnly: true,
                                         linked: false, uniqueIDOffset: 0x0080_0000)
        var after = ProjectTask(uid: 2, name: "After", start: date(11), finish: date(11, 17))
        after.durationDays = 1
        var ghost = ProjectTask(uid: 3, name: "External Task", start: date(7), finish: date(7, 17))
        ghost.durationDays = 1
        ghost.subproject = Subproject(file: "C:\\plans\\Other.mpp", external: true, taskID: 12)
        p.tasks = [inserted, after, ghost]
        p.normalizeOutline()
        p.relations = [Relation(predUID: 3, succUID: 2)]

        let xml = MSPDI.data(p)
        let text = String(decoding: xml, as: UTF8.self)
        XCTAssertTrue(text.contains("<SubprojectName>C:\\plans\\Work.mpp</SubprojectName>"))
        XCTAssertTrue(text.contains("<IsSubproject>0</IsSubproject>"))
        XCTAssertTrue(text.contains("<IsSubprojectReadOnly>1</IsSubprojectReadOnly>"))
        XCTAssertTrue(text.contains("<CrossProjectName>C:\\plans\\Other.mpp\\12</CrossProjectName>"))
        XCTAssertTrue(text.contains("<ExternalTask>1</ExternalTask>"))

        let back = try MSPDI.project(from: xml)
        let savedGhost = try XCTUnwrap(back.task(uid: 3))
        XCTAssertTrue(savedGhost.isExternalTask)
        XCTAssertEqual(savedGhost.subproject?.file, "C:\\plans\\Other.mpp")
        XCTAssertEqual(savedGhost.subproject?.taskID, 12)
        let savedInserted = try XCTUnwrap(back.task(uid: 1))
        XCTAssertTrue(savedInserted.isSubproject)
        XCTAssertTrue(savedInserted.subproject?.readOnly == true)
        XCTAssertTrue(savedInserted.subproject?.linked == false)
        XCTAssertEqual(back.relations, p.relations)
    }

    /// A cross-project link alone is enough for Project XML to imply the ghost
    /// row, as Project shows it.
    func testMSPDICrossProjectLinkCreatesGhostTask() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Project xmlns="http://schemas.microsoft.com/project">
          <Name>Master</Name>
          <StartDate>2027-01-04T08:00:00</StartDate>
          <Tasks>
            <Task><UID>1</UID><ID>1</ID><Name>Build</Name><OutlineLevel>1</OutlineLevel>
              <Start>2027-01-11T08:00:00</Start><Finish>2027-01-11T17:00:00</Finish>
              <PredecessorLink>
                <PredecessorUID>7</PredecessorUID>
                <CrossProject>1</CrossProject>
                <CrossProjectName>C:\\plans\\Other.mpp\\12</CrossProjectName>
              </PredecessorLink>
            </Task>
          </Tasks>
        </Project>
        """
        let p = try MSPDI.project(from: Data(xml.utf8))
        let ghost = try XCTUnwrap(p.task(uid: 7))
        XCTAssertTrue(ghost.isExternalTask)
        XCTAssertEqual(ghost.name, "External Task")
        XCTAssertEqual(ghost.subproject?.file, "C:\\plans\\Other.mpp")
        XCTAssertEqual(ghost.subproject?.taskID, 12)
        XCTAssertEqual(p.relations, [Relation(predUID: 7, succUID: 1)])
    }

    /// The read-only bit travels with an inserted subproject in .mpp.
    func testSubprojectReadOnlyRoundTripsInMPP() throws {
        var p = Project(title: "Master", start: date(4))
        p.calendar = ProjectCalendar()
        var task = ProjectTask(uid: 1, name: "Locked", start: date(4), finish: date(8, 17))
        task.durationDays = 5
        task.subproject = Subproject(file: "C:\\plans\\Locked.mpp", readOnly: true)
        p.tasks = [task]
        p.normalizeOutline()

        let saved = try MPP14Writer(templateURL: try template()).build(p)
        let back = try MPP14File(bytes: saved).readProject()
        let savedTask = try XCTUnwrap(back.task(uid: 1))
        XCTAssertTrue(savedTask.isSubproject)
        XCTAssertTrue(savedTask.summary)
        XCTAssertTrue(savedTask.subproject?.readOnly == true)
        XCTAssertEqual(savedTask.subproject?.file, "C:\\plans\\Locked.mpp")
        XCTAssertEqual(savedTask.subproject?.uniqueIDOffset, 0x0080_0000)
    }

    /// An external task written to .mpp reads back with its file, task ID and
    /// external flag.
    func testExternalTaskRoundTripsInMPP() throws {
        var p = Project(title: "Master", start: date(4))
        p.calendar = ProjectCalendar()
        var task = ProjectTask(uid: 1, name: "After", start: date(4), finish: date(4, 17))
        task.durationDays = 1
        var ghost = ProjectTask(uid: 2, name: "External Task", start: date(4), finish: date(4, 17))
        ghost.durationDays = 1
        ghost.subproject = Subproject(file: "C:\\plans\\Other.mpp", external: true,
                                      taskID: 12, taskUniqueID: 4)
        p.tasks = [task, ghost]
        p.normalizeOutline()
        p.relations = [Relation(predUID: 2, succUID: 1)]

        let saved = try MPP14Writer(templateURL: try template()).build(p)
        let back = try MPP14File(bytes: saved).readProject()
        let savedGhost = try XCTUnwrap(back.task(uid: 2))
        XCTAssertTrue(savedGhost.isExternalTask)
        XCTAssertEqual(savedGhost.subproject?.file, "C:\\plans\\Other.mpp")
        XCTAssertEqual(savedGhost.subproject?.taskID, 12)
        XCTAssertEqual(savedGhost.subproject?.taskUniqueID, 4)
        XCTAssertEqual(back.relations, p.relations)
    }

    /// Expanding a master puts the subproject's rows under its insertion task,
    /// remaps every UID and link as Project does, and leaves the master's rows
    /// in order.
    func testExpandingSubprojectsRemapsUIDsAndLinks() throws {
        var master = Project(title: "Master", start: date(4))
        master.calendar = ProjectCalendar()
        var inserted = ProjectTask(uid: 1, name: "Work.mpp", start: date(4), finish: date(5, 17))
        inserted.durationDays = 2
        inserted.subproject = Subproject(file: "C:\\plans\\Work.mpp")
        var after = ProjectTask(uid: 2, name: "After", start: date(6), finish: date(6, 17))
        after.durationDays = 1
        master.tasks = [inserted, after]
        master.normalizeOutline()

        var sub = Project(title: "Work", start: date(4))
        sub.calendar = ProjectCalendar()
        var a = ProjectTask(uid: 1, name: "A", start: date(4), finish: date(4, 17))
        a.durationDays = 1
        var b = ProjectTask(uid: 2, name: "B", start: date(5), finish: date(5, 17))
        b.durationDays = 1
        b.outlineLevel = 1
        var child = ProjectTask(uid: 3, name: "B.1", start: date(5), finish: date(5, 17))
        child.durationDays = 1
        child.outlineLevel = 2
        sub.tasks = [a, b, child]
        sub.normalizeOutline()
        sub.relations = [Relation(predUID: 1, succUID: 2)]

        let expanded = master.expandingSubprojects { path in
            XCTAssertEqual(path, "C:\\plans\\Work.mpp")
            return sub
        }
        XCTAssertEqual(expanded.tasks.map(\.uid), [1, 0x0080_0001, 0x0080_0002, 0x0080_0003, 2])
        XCTAssertEqual(expanded.tasks.map(\.outlineLevel), [1, 2, 2, 3, 1])
        XCTAssertEqual(expanded.tasks.map(\.parentUID), [0, 1, 1, 0x0080_0002, 0])
        XCTAssertEqual(expanded.task(uid: 0x0080_0002)?.name, "B")
        XCTAssertEqual(expanded.relations, [Relation(predUID: 0x0080_0001, succUID: 0x0080_0002)])
        XCTAssertEqual(expanded.task(uid: 1)?.subproject?.uniqueIDOffset, 0x0080_0000)
    }
}
