// MPPKit: Microsoft Project (.mpp) files in Swift
// Copyright (C) 2026 Henrik Petersen
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU Affero General Public License version 3 as
// published by the Free Software Foundation. It is distributed WITHOUT ANY
// WARRANTY; see the LICENSE file for details. https://mppstudio.com
//
// SPDX-License-Identifier: AGPL-3.0-only

#if canImport(CommonCrypto)

import CommonCrypto

/// The hash functions and the cipher behind password-protected plans, from the
/// system: SHA-1, SHA-512 and AES in CBC mode. The same calls and the same bytes
/// as CryptoSwift.swift, which other platforms use.
enum Crypto {

    static func sha1(_ message: [UInt8]) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: Int(CC_SHA1_DIGEST_LENGTH))
        CC_SHA1(message, CC_LONG(message.count), &out)
        return out
    }

    static func sha512(_ message: [UInt8]) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: Int(CC_SHA512_DIGEST_LENGTH))
        CC_SHA512(message, CC_LONG(message.count), &out)
        return out
    }

    /// AES with a 128, 192 or 256-bit key, in CBC mode without padding: the
    /// data is already a whole number of 16-byte blocks.
    struct AES {
        private let key: [UInt8]

        init(key: [UInt8]) {
            precondition([16, 24, 32].contains(key.count), "AES keys are 16, 24 or 32 bytes")
            self.key = key
        }

        func encryptCBC(_ data: [UInt8], iv: [UInt8]) -> [UInt8] {
            precondition(iv.count == 16)
            return run(kCCEncrypt, data, iv: iv)
        }

        func decryptCBC(_ data: [UInt8], iv: [UInt8]) -> [UInt8] {
            precondition(iv.count == 16)
            return run(kCCDecrypt, data, iv: iv)
        }

        /// One block.
        func encrypt(_ block: inout [UInt8]) { block = run(kCCEncrypt, block, iv: nil) }
        func decrypt(_ block: inout [UInt8]) { block = run(kCCDecrypt, block, iv: nil) }

        /// CBC with an iv, each block by itself without one; never padded.
        private func run(_ operation: Int, _ data: [UInt8], iv: [UInt8]?) -> [UInt8] {
            precondition(data.count % kCCBlockSizeAES128 == 0)
            guard !data.isEmpty else { return [] }
            var out = [UInt8](repeating: 0, count: data.count)
            var written = 0
            let status = CCCrypt(CCOperation(operation), CCAlgorithm(kCCAlgorithmAES), CCOptions(iv == nil ? kCCOptionECBMode : 0),
                                 key, key.count, iv, data, data.count, &out, out.count, &written)
            precondition(status == kCCSuccess && written == data.count, "AES failed (\(status))")
            return out
        }
    }
}

#endif
