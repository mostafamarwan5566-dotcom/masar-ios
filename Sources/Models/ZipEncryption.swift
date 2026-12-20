import CommonCrypto
import CryptoKit
import Foundation

/// Traditional PKWARE ZipCrypto (legacy ZIP password) and WinZip AES
/// decryption helpers.
enum ZipEncryption {
    struct ZipCryptoState {
        var k0: UInt32 = 0x12345678
        var k1: UInt32 = 0x23456789
        var k2: UInt32 = 0x34567890

        init(password: String) {
            for byte in password.utf8 {
                update(byte)
            }
        }

        init() {}

        mutating func update(_ byte: UInt8) {
            k0 = ZipEncryption.crc32Update(k0, byte)
            k1 = (k1 &+ (k0 & 0xFF)) &* 134775813 &+ 1
            k2 = ZipEncryption.crc32Update(k2, UInt8((k1 >> 24) & 0xFF))
        }

        func decryptByte() -> UInt8 {
            let temp = k2 | 2
            return UInt8((temp &* (temp ^ 1)) >> 8 & 0xFF)
        }
    }

    struct AESInfo {
        let strength: Int
        let actualMethod: Int

        var saltLength: Int {
            switch strength {
            case 1: return 8
            case 2: return 12
            default: return 16
            }
        }

        var keyLength: Int {
            switch strength {
            case 1: return 16
            case 2: return 24
            default: return 32
            }
        }
    }

    // MARK: - CRC32

    private static let crcTable: [UInt32] = {
        var table = [UInt32](repeating: 0, count: 256)
        for i in 0..<256 {
            var value = UInt32(i)
            for _ in 0..<8 {
                if value & 1 != 0 {
                    value = 0xEDB88320 ^ (value >> 1)
                } else {
                    value >>= 1
                }
            }
            table[i] = value
        }
        return table
    }()

    static func crc32Update(_ crc: UInt32, _ byte: UInt8) -> UInt32 {
        (crc >> 8) ^ crcTable[Int((crc ^ UInt32(byte)) & 0xFF)]
    }

    static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            crc = crc32Update(crc, byte)
        }
        return crc ^ 0xFFFFFFFF
    }

    // MARK: - ZipCrypto

    static func zipCryptoHeader(password: String, checkByte: UInt8) -> Data {
        var state = ZipCryptoState(password: password)
        return zipCryptoHeader(checkByte: checkByte, state: &state)
    }

    /// Encrypts the 12-byte ZipCrypto header and advances `state` so the same
    /// state can continue encrypting the file payload that follows.
    static func zipCryptoHeader(checkByte: UInt8, state: inout ZipCryptoState) -> Data {
        var plain = Data(count: 11)
        for i in 0..<11 {
            plain[i] = UInt8.random(in: 0...255)
        }
        plain.append(checkByte)
        var out = Data(capacity: 12)
        for byte in plain {
            out.append(byte ^ state.decryptByte())
            state.update(byte)
        }
        return out
    }

    static func encryptZipCrypto(_ data: Data, password: String, checkByte: UInt8) -> Data {
        var state = ZipCryptoState(password: password)
        var out = Data(capacity: data.count + 12)
        var headerPlain = Data(count: 11)
        for i in 0..<11 {
            headerPlain[i] = UInt8.random(in: 0...255)
        }
        headerPlain.append(checkByte)
        for byte in headerPlain {
            out.append(byte ^ state.decryptByte())
            state.update(byte)
        }
        for byte in data {
            out.append(byte ^ state.decryptByte())
            state.update(byte)
        }
        return out
    }

    /// Decrypts a ZipCrypto-protected payload (12-byte encryption header
    /// followed by the encrypted data). Returns nil when the password is wrong.
    static func decryptZipCrypto(_ payload: Data, password: String, checkByte: UInt8) -> Data? {
        guard payload.count >= 12 else { return nil }
        var state = ZipCryptoState(password: password)
        var header = Data(capacity: 12)
        var out = Data(capacity: payload.count - 12)
        var index = 0
        for byte in payload {
            let plain = byte ^ state.decryptByte()
            state.update(plain)
            if index < 12 {
                header.append(plain)
            } else {
                out.append(plain)
            }
            index += 1
        }
        guard header.count == 12, header[11] == checkByte else { return nil }
        return out
    }

    /// Incremental ZipCrypto encryption for streaming large files.
    static func encryptZipCryptoChunk(_ chunk: Data, state: inout ZipCryptoState) -> Data {
        var out = Data(capacity: chunk.count)
        for byte in chunk {
            out.append(byte ^ state.decryptByte())
            state.update(byte)
        }
        return out
    }

    // MARK: - WinZip AES

    private static func pbkdf2(password: String, salt: Data, keyLength: Int) -> Data? {
        let pw = Array(password.utf8)
        var derived = [UInt8](repeating: 0, count: keyLength)
        let status: Int32 = pw.withUnsafeBytes { pwRaw in
            salt.withUnsafeBytes { saltRaw in
                derived.withUnsafeMutableBufferPointer { outPtr in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        pwRaw.bindMemory(to: Int8.self).baseAddress,
                        pw.count,
                        saltRaw.bindMemory(to: UInt8.self).baseAddress,
                        salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1),
                        1000,
                        outPtr.baseAddress,
                        keyLength
                    )
                }
            }
        }
        guard status == kCCSuccess else { return nil }
        return Data(derived)
    }

    private static func aesECBEncryptBlock(key: Data, block: Data) -> Data? {
        var out = Data(count: kCCBlockSizeAES128)
        var moved = 0
        let status: CCCryptorStatus = out.withUnsafeMutableBytes { outRaw in
            block.withUnsafeBytes { blockRaw in
                key.withUnsafeBytes { keyRaw in
                    CCCrypt(
                        CCOperation(kCCEncrypt),
                        CCAlgorithm(kCCAlgorithmAES),
                        CCOptions(kCCOptionECBMode),
                        keyRaw.baseAddress,
                        key.count,
                        nil,
                        blockRaw.baseAddress,
                        block.count,
                        outRaw.baseAddress,
                        kCCBlockSizeAES128,
                        &moved
                    )
                }
            }
        }
        guard status == kCCSuccess, moved == kCCBlockSizeAES128 else { return nil }
        return out
    }

    private static func aesCTR(key: Data, data: Data) -> Data? {
        guard !data.isEmpty else { return Data() }
        var out = Data(capacity: data.count)
        var counter = [UInt8](repeating: 0, count: 16)
        counter[0] = 1
        let input = [UInt8](data)
        var offset = 0
        while offset < input.count {
            guard let stream = aesECBEncryptBlock(key: key, block: Data(counter)) else {
                return nil
            }
            let count = min(16, input.count - offset)
            for i in 0..<count {
                out.append(input[offset + i] ^ stream[i])
            }
            offset += count
            // Increment the 128-bit little-endian counter.
            var carry = true
            var i = 0
            while carry && i < 16 {
                counter[i] = counter[i] &+ 1
                carry = counter[i] == 0
                i += 1
            }
        }
        return out
    }

    /// Decrypts WinZip AES payload: salt + 2-byte verifier + ciphertext +
    /// 10-byte authentication code.
    static func decryptAES(_ payload: Data, password: String, info: AESInfo) -> Data? {
        let saltLength = info.saltLength
        let keyLength = info.keyLength
        guard keyLength == 16 || keyLength == 24 || keyLength == 32,
              payload.count >= saltLength + 2 + 10 else {
            return nil
        }
        let salt = payload.prefix(saltLength)
        let verifierStart = saltLength
        let cipherStart = saltLength + 2
        let cipherEnd = payload.count - 10
        guard cipherStart <= cipherEnd else { return nil }
        let ciphertext = payload.subdata(in: cipherStart..<cipherEnd)
        let authCode = payload.suffix(10)
        guard let derived = pbkdf2(password: password, salt: salt, keyLength: keyLength * 2 + 2) else {
            return nil
        }
        let encryptionKey = derived.prefix(keyLength)
        let macKey = derived.subdata(in: keyLength..<(keyLength * 2))
        let storedVerifier = payload.subdata(in: verifierStart..<(verifierStart + 2))
        let expectedVerifier = derived.suffix(2)
        guard storedVerifier == expectedVerifier else { return nil }
        let hmac = HMAC<Insecure.SHA1>.authenticationCode(for: ciphertext, using: SymmetricKey(data: macKey))
        guard Data(hmac.prefix(10)) == authCode else { return nil }
        return aesCTR(key: Data(encryptionKey), data: ciphertext)
    }
}
