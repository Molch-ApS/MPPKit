// MPPKit: Microsoft Project (.mpp) files in Swift
// Copyright (C) 2026 Henrik Petersen
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU Affero General Public License version 3 as
// published by the Free Software Foundation. It is distributed WITHOUT ANY
// WARRANTY; see the LICENSE file for details. https://mppstudio.com
//
// SPDX-License-Identifier: AGPL-3.0-only

/// The hash functions and the cipher behind password-protected plans:
/// SHA-1 and SHA-512 (FIPS 180-4) and AES in CBC mode (FIPS 197, SP 800-38A).
///
/// Plain Swift, so the same code runs on Apple platforms, Linux and in the web
/// app's WebAssembly core, which has no system crypto library.
enum Crypto {

    // MARK: - SHA-1

    static func sha1(_ message: [UInt8]) -> [UInt8] {
        var h: [UInt32] = [0x6745_2301, 0xEFCD_AB89, 0x98BA_DCFE, 0x1032_5476, 0xC3D2_E1F0]
        let m = padded(message, block: 64, lengthBytes: 8)
        var w = [UInt32](repeating: 0, count: 80)
        for chunk in stride(from: 0, to: m.count, by: 64) {
            for t in 0..<16 { w[t] = bigEndian32(m, chunk + t * 4) }
            for t in 16..<80 { w[t] = rotl(w[t - 3] ^ w[t - 8] ^ w[t - 14] ^ w[t - 16], 1) }
            var a = h[0], b = h[1], c = h[2], d = h[3], e = h[4]
            for t in 0..<80 {
                let f: UInt32, k: UInt32
                switch t {
                case 0..<20: f = (b & c) | (~b & d); k = 0x5A82_7999
                case 20..<40: f = b ^ c ^ d; k = 0x6ED9_EBA1
                case 40..<60: f = (b & c) | (b & d) | (c & d); k = 0x8F1B_BCDC
                default: f = b ^ c ^ d; k = 0xCA62_C1D6
                }
                let temp = rotl(a, 5) &+ f &+ e &+ k &+ w[t]
                e = d; d = c; c = rotl(b, 30); b = a; a = temp
            }
            h[0] &+= a; h[1] &+= b; h[2] &+= c; h[3] &+= d; h[4] &+= e
        }
        var out = [UInt8](repeating: 0, count: 20)
        for i in 0..<20 { out[i] = UInt8(truncatingIfNeeded: h[i >> 2] >> (24 - 8 * UInt32(i & 3))) }
        return out
    }

    // MARK: - SHA-512

    /// Hashed with unchecked buffers: password keys run this 100,000 times.
    static func sha512(_ message: [UInt8]) -> [UInt8] {
        var h: [UInt64] = [0x6A09_E667_F3BC_C908, 0xBB67_AE85_84CA_A73B, 0x3C6E_F372_FE94_F82B, 0xA54F_F53A_5F1D_36F1,
                           0x510E_527F_ADE6_82D1, 0x9B05_688C_2B3E_6C1F, 0x1F83_D9AB_FB41_BD6B, 0x5BE0_CD19_137E_2179]
        let m = padded(message, block: 128, lengthBytes: 16)
        var w = [UInt64](repeating: 0, count: 80)
        m.withUnsafeBufferPointer { m in
            w.withUnsafeMutableBufferPointer { w in
                h.withUnsafeMutableBufferPointer { h in
                    k512.withUnsafeBufferPointer { k in
                        for chunk in stride(from: 0, to: m.count, by: 128) {
                            for t in 0..<16 {
                                var v: UInt64 = 0
                                for b in 0..<8 { v = v << 8 | UInt64(m[chunk + t * 8 + b]) }
                                w[t] = v
                            }
                            for t in 16..<80 {
                                let s0 = rotr(w[t - 15], 1) ^ rotr(w[t - 15], 8) ^ (w[t - 15] >> 7)
                                let s1 = rotr(w[t - 2], 19) ^ rotr(w[t - 2], 61) ^ (w[t - 2] >> 6)
                                w[t] = w[t - 16] &+ s0 &+ w[t - 7] &+ s1
                            }
                            var a = h[0], b = h[1], c = h[2], d = h[3], e = h[4], f = h[5], g = h[6], hh = h[7]
                            for t in 0..<80 {
                                let t1 = hh &+ (rotr(e, 14) ^ rotr(e, 18) ^ rotr(e, 41)) &+ ((e & f) ^ (~e & g)) &+ k[t] &+ w[t]
                                let t2 = (rotr(a, 28) ^ rotr(a, 34) ^ rotr(a, 39)) &+ ((a & b) ^ (a & c) ^ (b & c))
                                hh = g; g = f; f = e; e = d &+ t1; d = c; c = b; b = a; a = t1 &+ t2
                            }
                            h[0] &+= a; h[1] &+= b; h[2] &+= c; h[3] &+= d; h[4] &+= e; h[5] &+= f; h[6] &+= g; h[7] &+= hh
                        }
                    }
                }
            }
        }
        var out = [UInt8](repeating: 0, count: 64)
        for i in 0..<64 { out[i] = UInt8(truncatingIfNeeded: h[i >> 3] >> (56 - 8 * UInt64(i & 7))) }
        return out
    }

    /// The first 64 bits of the fractional parts of the cube roots of the
    /// first 80 primes (FIPS 180-4, 4.2.3).
    private static let k512: [UInt64] = [
        0x428a2f98d728ae22, 0x7137449123ef65cd, 0xb5c0fbcfec4d3b2f, 0xe9b5dba58189dbbc,
        0x3956c25bf348b538, 0x59f111f1b605d019, 0x923f82a4af194f9b, 0xab1c5ed5da6d8118,
        0xd807aa98a3030242, 0x12835b0145706fbe, 0x243185be4ee4b28c, 0x550c7dc3d5ffb4e2,
        0x72be5d74f27b896f, 0x80deb1fe3b1696b1, 0x9bdc06a725c71235, 0xc19bf174cf692694,
        0xe49b69c19ef14ad2, 0xefbe4786384f25e3, 0x0fc19dc68b8cd5b5, 0x240ca1cc77ac9c65,
        0x2de92c6f592b0275, 0x4a7484aa6ea6e483, 0x5cb0a9dcbd41fbd4, 0x76f988da831153b5,
        0x983e5152ee66dfab, 0xa831c66d2db43210, 0xb00327c898fb213f, 0xbf597fc7beef0ee4,
        0xc6e00bf33da88fc2, 0xd5a79147930aa725, 0x06ca6351e003826f, 0x142929670a0e6e70,
        0x27b70a8546d22ffc, 0x2e1b21385c26c926, 0x4d2c6dfc5ac42aed, 0x53380d139d95b3df,
        0x650a73548baf63de, 0x766a0abb3c77b2a8, 0x81c2c92e47edaee6, 0x92722c851482353b,
        0xa2bfe8a14cf10364, 0xa81a664bbc423001, 0xc24b8b70d0f89791, 0xc76c51a30654be30,
        0xd192e819d6ef5218, 0xd69906245565a910, 0xf40e35855771202a, 0x106aa07032bbd1b8,
        0x19a4c116b8d2d0c8, 0x1e376c085141ab53, 0x2748774cdf8eeb99, 0x34b0bcb5e19b48a8,
        0x391c0cb3c5c95a63, 0x4ed8aa4ae3418acb, 0x5b9cca4f7763e373, 0x682e6ff3d6b2b8a3,
        0x748f82ee5defb2fc, 0x78a5636f43172f60, 0x84c87814a1f0ab72, 0x8cc702081a6439ec,
        0x90befffa23631e28, 0xa4506cebde82bde9, 0xbef9a3f7b2c67915, 0xc67178f2e372532b,
        0xca273eceea26619c, 0xd186b8c721c0c207, 0xeada7dd6cde0eb1e, 0xf57d4f7fee6ed178,
        0x06f067aa72176fba, 0x0a637dc5a2c898a6, 0x113f9804bef90dae, 0x1b710b35131c471b,
        0x28db77f523047d84, 0x32caab7b40c72493, 0x3c9ebe0a15c9bebc, 0x431d67c49c100d4c,
        0x4cc5d4becb3e42b6, 0x597f299cfc657e2a, 0x5fcb6fab3ad6faec, 0x6c44198c4a475817,
    ]

    /// The message, a 1 bit, zeros, and the bit length big-endian in the
    /// block's last `lengthBytes`.
    private static func padded(_ message: [UInt8], block: Int, lengthBytes: Int) -> [UInt8] {
        let total = (message.count + 1 + lengthBytes + block - 1) / block * block
        var m = [UInt8](repeating: 0, count: total)
        m.replaceSubrange(0..<message.count, with: message)
        m[message.count] = 0x80
        let bits = UInt64(message.count) &* 8
        for i in 0..<8 { m[total - 1 - i] = UInt8(truncatingIfNeeded: bits >> (8 * UInt64(i))) }
        return m
    }

    private static func bigEndian32(_ b: [UInt8], _ i: Int) -> UInt32 {
        UInt32(b[i]) << 24 | UInt32(b[i + 1]) << 16 | UInt32(b[i + 2]) << 8 | UInt32(b[i + 3])
    }

    private static func rotl(_ x: UInt32, _ n: UInt32) -> UInt32 { x << n | x >> (32 - n) }
    private static func rotr(_ x: UInt64, _ n: UInt64) -> UInt64 { x >> n | x << (64 - n) }

    // MARK: - Random bytes

    static func random(_ count: Int) -> [UInt8] {
        var g = SystemRandomNumberGenerator()
        return (0..<count).map { _ in UInt8.random(in: .min ... .max, using: &g) }
    }

    // MARK: - AES

    /// AES with a 128, 192 or 256-bit key, in CBC mode without padding: the
    /// data is already a whole number of 16-byte blocks.
    struct AES {
        private let roundKeys: [UInt8]
        private let rounds: Int

        init(key: [UInt8]) {
            precondition([16, 24, 32].contains(key.count), "AES keys are 16, 24 or 32 bytes")
            let nk = key.count / 4
            rounds = nk + 6
            var w = key
            var i = nk
            while w.count < 16 * (rounds + 1) {
                var t = Array(w[(w.count - 4)...])
                if i % nk == 0 {
                    t = [AES.sbox[Int(t[1])] ^ AES.rcon[i / nk], AES.sbox[Int(t[2])], AES.sbox[Int(t[3])], AES.sbox[Int(t[0])]]
                } else if nk > 6 && i % nk == 4 {
                    t = t.map { AES.sbox[Int($0)] }
                }
                let back = w.count - 4 * nk
                w.append(contentsOf: (0..<4).map { w[back + $0] ^ t[$0] })
                i += 1
            }
            roundKeys = w
        }

        func encryptCBC(_ data: [UInt8], iv: [UInt8]) -> [UInt8] {
            precondition(data.count % 16 == 0 && iv.count == 16)
            var out = [UInt8](repeating: 0, count: data.count)
            var s = iv
            for at in stride(from: 0, to: data.count, by: 16) {
                for j in 0..<16 { s[j] ^= data[at + j] }
                encrypt(&s)
                for j in 0..<16 { out[at + j] = s[j] }
            }
            return out
        }

        func decryptCBC(_ data: [UInt8], iv: [UInt8]) -> [UInt8] {
            precondition(data.count % 16 == 0 && iv.count == 16)
            var out = [UInt8](repeating: 0, count: data.count)
            var s = [UInt8](repeating: 0, count: 16)
            for at in stride(from: 0, to: data.count, by: 16) {
                for j in 0..<16 { s[j] = data[at + j] }
                decrypt(&s)
                for j in 0..<16 { out[at + j] = s[j] ^ (at == 0 ? iv[j] : data[at - 16 + j]) }
            }
            return out
        }

        /// One block. The state is column by column: byte `r + 4c` is row r of column c.
        func encrypt(_ block: inout [UInt8]) {
            roundKeys.withUnsafeBufferPointer { key in
                AES.sbox.withUnsafeBufferPointer { sbox in
                    AES.mul[0].withUnsafeBufferPointer { m2 in
                        AES.mul[1].withUnsafeBufferPointer { m3 in
                            block.withUnsafeMutableBufferPointer { s in
                                var t = (UInt8(0), UInt8(0), UInt8(0), UInt8(0))
                                for j in 0..<16 { s[j] ^= key[j] }
                                for round in 1...rounds {
                                    for j in 0..<16 { s[j] = sbox[Int(s[j])] }
                                    // ShiftRows: row r moves r columns to the left.
                                    t = (s[1], s[5], s[9], s[13]); s[1] = t.1; s[5] = t.2; s[9] = t.3; s[13] = t.0
                                    t = (s[2], s[6], s[10], s[14]); s[2] = t.2; s[6] = t.3; s[10] = t.0; s[14] = t.1
                                    t = (s[3], s[7], s[11], s[15]); s[3] = t.3; s[7] = t.0; s[11] = t.1; s[15] = t.2
                                    if round < rounds {
                                        for c in stride(from: 0, to: 16, by: 4) {
                                            let a0 = Int(s[c]), a1 = Int(s[c + 1]), a2 = Int(s[c + 2]), a3 = Int(s[c + 3])
                                            s[c] = m2[a0] ^ m3[a1] ^ UInt8(a2) ^ UInt8(a3)
                                            s[c + 1] = UInt8(a0) ^ m2[a1] ^ m3[a2] ^ UInt8(a3)
                                            s[c + 2] = UInt8(a0) ^ UInt8(a1) ^ m2[a2] ^ m3[a3]
                                            s[c + 3] = m3[a0] ^ UInt8(a1) ^ UInt8(a2) ^ m2[a3]
                                        }
                                    }
                                    for j in 0..<16 { s[j] ^= key[16 * round + j] }
                                }
                            }
                        }
                    }
                }
            }
        }

        func decrypt(_ block: inout [UInt8]) {
            let (m9, m11, m13, m14) = (AES.mul[2], AES.mul[3], AES.mul[4], AES.mul[5])
            roundKeys.withUnsafeBufferPointer { key in
                AES.inverseSbox.withUnsafeBufferPointer { inv in
                    block.withUnsafeMutableBufferPointer { s in
                        var t = (UInt8(0), UInt8(0), UInt8(0), UInt8(0))
                        for j in 0..<16 { s[j] ^= key[16 * rounds + j] }
                        for round in stride(from: rounds - 1, through: 0, by: -1) {
                            // InvShiftRows: row r moves r columns to the right.
                            t = (s[1], s[5], s[9], s[13]); s[1] = t.3; s[5] = t.0; s[9] = t.1; s[13] = t.2
                            t = (s[2], s[6], s[10], s[14]); s[2] = t.2; s[6] = t.3; s[10] = t.0; s[14] = t.1
                            t = (s[3], s[7], s[11], s[15]); s[3] = t.1; s[7] = t.2; s[11] = t.3; s[15] = t.0
                            for j in 0..<16 { s[j] = inv[Int(s[j])] ^ key[16 * round + j] }
                            if round > 0 {
                                for c in stride(from: 0, to: 16, by: 4) {
                                    let a0 = Int(s[c]), a1 = Int(s[c + 1]), a2 = Int(s[c + 2]), a3 = Int(s[c + 3])
                                    s[c] = m14[a0] ^ m11[a1] ^ m13[a2] ^ m9[a3]
                                    s[c + 1] = m9[a0] ^ m14[a1] ^ m11[a2] ^ m13[a3]
                                    s[c + 2] = m13[a0] ^ m9[a1] ^ m14[a2] ^ m11[a3]
                                    s[c + 3] = m11[a0] ^ m13[a1] ^ m9[a2] ^ m14[a3]
                                }
                            }
                        }
                    }
                }
            }
        }

        // The tables are worked out once rather than typed in: the S-box is the
        // multiplicative inverse in GF(2^8) followed by FIPS 197's affine map.

        private static func times(_ a: UInt8, _ b: UInt8) -> UInt8 {
            var a = a, b = b, p: UInt8 = 0
            while b != 0 {
                if b & 1 != 0 { p ^= a }
                a = a & 0x80 != 0 ? (a << 1) ^ 0x1B : a << 1
                b >>= 1
            }
            return p
        }

        static let sbox: [UInt8] = (0..<256).map { x -> UInt8 in
            let inv: UInt8 = x == 0 ? 0 : (1...255).map { UInt8($0) }.first { times(UInt8(x), $0) == 1 }!
            var s = inv
            for n in 1...4 { s ^= inv << n | inv >> (8 - n) }
            return s ^ 0x63
        }

        static let inverseSbox: [UInt8] = {
            var t = [UInt8](repeating: 0, count: 256)
            for (x, s) in sbox.enumerated() { t[Int(s)] = UInt8(x) }
            return t
        }()

        /// Multiplication by 2, 3, 9, 11, 13 and 14, the MixColumns factors.
        static let mul: [[UInt8]] = [2, 3, 9, 11, 13, 14].map { f in (0..<256).map { times(UInt8($0), f) } }

        static let rcon: [UInt8] = [0x00, 0x01, 0x02, 0x04, 0x08, 0x10, 0x20, 0x40, 0x80, 0x1B, 0x36]
    }
}
