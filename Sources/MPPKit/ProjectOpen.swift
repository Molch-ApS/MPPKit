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
import MPP14
import MPPModel

public extension Project {
    /// Opens an `.mpp` file, unlocking a read password first.
    ///
    /// A file with a protection password needs `password`; without one it
    /// throws `MPPError.passwordProtected`, and a wrong one throws
    /// `MPPError.wrongPassword`. A file with only a write reservation opens
    /// without its password and comes back with `isReadOnly` set, as does one
    /// marked read-only recommended. A plain file ignores `password`.
    static func open(data: Data, password: String? = nil) throws -> Project {
        let file = try MPP14File(data: data, password: password)
        var project = try file.readProject()
        project.isReadOnly = file.isReadOnly
        return project
    }

    static func open(contentsOf url: URL, password: String? = nil) throws -> Project {
        try open(data: try Data(contentsOf: url), password: password)
    }

    static func open(path: String, password: String? = nil) throws -> Project {
        try open(contentsOf: URL(fileURLWithPath: path), password: password)
    }
}
