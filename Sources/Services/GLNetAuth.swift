import Foundation
import CryptoKit

enum GLNetAuthError: LocalizedError {
    case invalidURL
    case challengeFailed
    case loginFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "Неверный адрес роутера"
        case .challengeFailed: return "Не удалось получить challenge от GL.iNet"
        case .loginFailed(let msg): return "Ошибка входа GL.iNet: \(msg)"
        }
    }
}

final class GLNetAuth {
    private struct ChallengeResp: Decodable {
        struct Result: Decodable {
            let alg: Int?
            let hashMethod: String?
            let salt: String
            let nonce: String

            enum CodingKeys: String, CodingKey {
                case alg
                case hashMethod = "hash-method"
                case salt
                case nonce
            }
        }
        let result: Result?
    }

    private struct LoginResp: Decodable {
        struct Result: Decodable {
            let sid: String?
        }
        struct RpcError: Decodable {
            let message: String?
        }
        let result: Result?
        let error: RpcError?
    }

    static func login(routerURL: String, username: String, password: String) async throws -> String {
        let base = routerURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(base)/rpc") else { throw GLNetAuthError.invalidURL }

        // 1. Challenge
        let challengeBody: [String: Any] = [
            "jsonrpc": "2.0",
            "id": 1,
            "method": "challenge",
            "params": ["username": username]
        ]
        var req1 = URLRequest(url: url)
        req1.httpMethod = "POST"
        req1.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req1.httpBody = try JSONSerialization.data(withJSONObject: challengeBody)
        req1.timeoutInterval = 10

        let (data1, _) = try await URLSession.shared.data(for: req1)
        let ch = try JSONDecoder().decode(ChallengeResp.self, from: data1)
        guard let res1 = ch.result else { throw GLNetAuthError.challengeFailed }

        // 2. Unix crypt ($5$ SHA-256 or $1$ MD5) + MD5(username:cipher:nonce)
        let cipher: String
        if res1.alg == 1 {
            cipher = md5Crypt(password: password, salt: res1.salt)
        } else {
            cipher = sha256Crypt(password: password, salt: res1.salt)
        }
        let raw = "\(username):\(cipher):\(res1.nonce)"
        let hash: String
        if res1.hashMethod == "sha256" {
            hash = SHA256.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined()
        } else {
            hash = Insecure.MD5.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined()
        }

        // 3. Login
        let loginBody: [String: Any] = [
            "jsonrpc": "2.0",
            "id": 2,
            "method": "login",
            "params": [
                "username": username,
                "hash": hash
            ]
        ]
        var req2 = URLRequest(url: url)
        req2.httpMethod = "POST"
        req2.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req2.httpBody = try JSONSerialization.data(withJSONObject: loginBody)
        req2.timeoutInterval = 10

        let (data2, _) = try await URLSession.shared.data(for: req2)
        let lr = try JSONDecoder().decode(LoginResp.self, from: data2)
        if let sid = lr.result?.sid, !sid.isEmpty {
            return sid
        }
        throw GLNetAuthError.loginFailed(lr.error?.message ?? "Неверный пароль")
    }

    // MARK: - Pure Swift glibc $5$ SHA-256 crypt (default 5000 rounds)
    private static let b64Chars = Array("./0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz")

    private static func to64(_ v: Int, _ n: Int) -> String {
        var val = v
        var out = ""
        for _ in 0..<n {
            out.append(b64Chars[val & 0x3f])
            val >>= 6
        }
        return out
    }

    private static func sha256Bytes(_ data: Data) -> [UInt8] {
        Array(SHA256.hash(data: data))
    }

    private static func sha256Crypt(password: String, salt: String) -> String {
        let key = Array(password.utf8)
        let saltBytes = Array(salt.prefix(16).utf8)
        let keyLen = key.count
        let saltLen = saltBytes.count

        // Digest B
        var ctxB = SHA256()
        ctxB.update(data: key)
        ctxB.update(data: saltBytes)
        ctxB.update(data: key)
        let altResult = Array(ctxB.finalize())

        // Digest A
        var ctxA = SHA256()
        ctxA.update(data: key)
        ctxA.update(data: saltBytes)

        var cnt = keyLen
        while cnt > 32 {
            ctxA.update(data: altResult)
            cnt -= 32
        }
        ctxA.update(data: altResult.prefix(cnt))

        var k = keyLen
        while k > 0 {
            if (k & 1) != 0 {
                ctxA.update(data: altResult)
            } else {
                ctxA.update(data: key)
            }
            k >>= 1
        }
        var aResult = Array(ctxA.finalize())

        // DP
        var ctxDP = SHA256()
        for _ in 0..<keyLen { ctxDP.update(data: key) }
        let dpResult = Array(ctxDP.finalize())
        var pBytes = [UInt8]()
        pBytes.reserveCapacity(keyLen)
        var rem = keyLen
        while rem > 32 {
            pBytes.append(contentsOf: dpResult)
            rem -= 32
        }
        pBytes.append(contentsOf: dpResult.prefix(rem))

        // DS
        var ctxDS = SHA256()
        let dsIterations = 16 + Int(aResult[0])
        for _ in 0..<dsIterations { ctxDS.update(data: saltBytes) }
        let dsResult = Array(ctxDS.finalize())
        var sBytes = [UInt8]()
        sBytes.reserveCapacity(saltLen)
        rem = saltLen
        while rem > 32 {
            sBytes.append(contentsOf: dsResult)
            rem -= 32
        }
        sBytes.append(contentsOf: dsResult.prefix(rem))

        // 5000 rounds
        for r in 0..<5000 {
            var ctxC = SHA256()
            if (r & 1) != 0 { ctxC.update(data: pBytes) } else { ctxC.update(data: aResult) }
            if r % 3 != 0 { ctxC.update(data: sBytes) }
            if r % 7 != 0 { ctxC.update(data: pBytes) }
            if (r & 1) != 0 { ctxC.update(data: aResult) } else { ctxC.update(data: pBytes) }
            aResult = Array(ctxC.finalize())
        }

        func b64(_ b2: UInt8, _ b1: UInt8, _ b0: UInt8, _ n: Int) -> String {
            let v = (Int(b2) << 16) | (Int(b1) << 8) | Int(b0)
            return to64(v, n)
        }

        var encoded = "$5$\(String(bytes: saltBytes, encoding: .utf8) ?? salt)$"
        encoded += b64(aResult[0], aResult[10], aResult[20], 4)
        encoded += b64(aResult[21], aResult[1], aResult[11], 4)
        encoded += b64(aResult[12], aResult[22], aResult[2], 4)
        encoded += b64(aResult[3], aResult[13], aResult[23], 4)
        encoded += b64(aResult[24], aResult[4], aResult[14], 4)
        encoded += b64(aResult[15], aResult[25], aResult[5], 4)
        encoded += b64(aResult[6], aResult[16], aResult[26], 4)
        encoded += b64(aResult[27], aResult[7], aResult[17], 4)
        encoded += b64(aResult[18], aResult[28], aResult[8], 4)
        encoded += b64(aResult[9], aResult[19], aResult[29], 4)
        encoded += b64(0, aResult[31], aResult[30], 3)
        return encoded
    }

    // MARK: - Fallback $1$ MD5 crypt
    private static func md5Crypt(password: String, salt: String) -> String {
        let key = Array(password.utf8)
        let saltBytes = Array(salt.prefix(8).utf8)
        var ctx1 = Insecure.MD5()
        ctx1.update(data: key)
        ctx1.update(data: saltBytes)
        ctx1.update(data: key)
        let alt = Array(ctx1.finalize())

        var ctx = Insecure.MD5()
        ctx.update(data: key)
        ctx.update(data: Array("$1$".utf8))
        ctx.update(data: saltBytes)
        var plen = key.count
        while plen > 0 {
            ctx.update(data: alt.prefix(min(16, plen)))
            plen -= 16
        }
        var k = key.count
        while k > 0 {
            if (k & 1) != 0 { ctx.update(data: [0]) } else { ctx.update(data: [key[0]]) }
            k >>= 1
        }
        var res = Array(ctx.finalize())

        for i in 0..<1000 {
            var c = Insecure.MD5()
            if (i & 1) != 0 { c.update(data: key) } else { c.update(data: res) }
            if i % 3 != 0 { c.update(data: saltBytes) }
            if i % 7 != 0 { c.update(data: key) }
            if (i & 1) != 0 { c.update(data: res) } else { c.update(data: key) }
            res = Array(c.finalize())
        }

        func b64(_ b2: UInt8, _ b1: UInt8, _ b0: UInt8, _ n: Int) -> String {
            let v = (Int(b2) << 16) | (Int(b1) << 8) | Int(b0)
            return to64(v, n)
        }

        var out = "$1$\(String(bytes: saltBytes, encoding: .utf8) ?? salt)$"
        out += b64(res[0], res[6], res[12], 4)
        out += b64(res[1], res[7], res[13], 4)
        out += b64(res[2], res[8], res[14], 4)
        out += b64(res[3], res[9], res[15], 4)
        out += b64(res[4], res[10], res[5], 4)
        out += b64(0, 0, res[11], 2)
        return out
    }
}
