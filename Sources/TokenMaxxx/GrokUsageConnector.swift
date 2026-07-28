import Foundation

enum GrokUsageConnector {
    private static let endpoint = URL(string: "https://grok.com/grok_api_v2.GrokBuildBilling/GetGrokCreditsConfig")!

    static func fetch(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        session: URLSession = .shared
    ) async throws -> ProviderSnapshot {
        let authURL = homeDirectory
            .appendingPathComponent(".grok", isDirectory: true)
            .appendingPathComponent("auth.json")
        guard let data = try? Data(contentsOf: authURL),
              let token = accessToken(from: data) else {
            throw CLIUsageError.providerUnavailable("Grok CLI is not signed in; run `grok login`")
        }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.httpBody = Data([0, 0, 0, 0, 0])
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("https://grok.com", forHTTPHeaderField: "Origin")
        request.setValue("https://grok.com/?_s=usage", forHTTPHeaderField: "Referer")
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        request.setValue("application/grpc-web+proto", forHTTPHeaderField: "Content-Type")
        request.setValue("1", forHTTPHeaderField: "x-grpc-web")
        request.setValue("connect-es/2.1.1", forHTTPHeaderField: "x-user-agent")
        request.setValue("TokenMaxxx/1.0", forHTTPHeaderField: "User-Agent")

        let (responseData, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw CLIUsageError.providerUnavailable("Grok billing request failed (HTTP \(status)); run `grok login` if needed")
        }
        try validateTrailers(in: responseData)
        return try parse(responseData)
    }

    static func parse(_ data: Data, now: Date = Date()) throws -> ProviderSnapshot {
        var scan = ProtobufScan()
        let payloads = dataFrames(in: data)
        for payload in payloads.isEmpty ? [data] : payloads {
            scan.merge(scanProtobuf(payload, depth: 0, path: [], order: 0).scan)
        }

        let percent = scan.fixed32
            .filter { $0.path.last == 1 && $0.value.isFinite && $0.value >= 0 && $0.value <= 100 }
            .min { lhs, rhs in
                lhs.path.count == rhs.path.count ? lhs.order < rhs.order : lhs.path.count < rhs.path.count
            }
            .map { Double($0.value) }

        let futureDates = scan.varints.compactMap { field -> Date? in
            guard field.value >= 1_700_000_000, field.value <= 2_100_000_000 else { return nil }
            let value = Date(timeIntervalSince1970: TimeInterval(field.value))
            return value > now ? value : nil
        }
        let preferredReset = scan.varints.compactMap { field -> Date? in
            guard field.path == [1, 5, 1], field.value >= 1_700_000_000 else { return nil }
            let value = Date(timeIntervalSince1970: TimeInterval(field.value))
            return value > now ? value : nil
        }.min()
        guard let usedPercent = percent else {
            throw CLIUsageError.outputNotRecognized("Grok")
        }

        return ProviderSnapshot(
            provider: .grok,
            usedPercent: usedPercent,
            resetDate: preferredReset ?? futureDates.min() ?? now.addingTimeInterval(7 * 86_400),
            period: .weekly,
            accountLabel: "Grok",
            secondaryQuota: nil
        )
    }

    private static func accessToken(from data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let entries = root.compactMap { key, value -> (priority: Int, token: String)? in
            guard let item = value as? [String: Any],
                  let token = item["key"] as? String, !token.isEmpty else { return nil }
            let priority = key.hasPrefix("https://auth.x.ai::") ? 0 : (key.contains("/sign-in") ? 1 : 2)
            return (priority, token)
        }
        return entries.min(by: { $0.priority < $1.priority })?.token
    }

    private static func validateTrailers(in data: Data) throws {
        for field in trailerFields(in: data) where field.key == "grpc-status" && field.value != "0" {
            throw CLIUsageError.providerUnavailable("Grok billing service rejected the CLI session (gRPC \(field.value))")
        }
    }

    private static func dataFrames(in data: Data) -> [Data] {
        let bytes = [UInt8](data)
        var frames: [Data] = []
        var index = 0
        while index + 5 <= bytes.count {
            let flags = bytes[index]
            let length = (Int(bytes[index + 1]) << 24) | (Int(bytes[index + 2]) << 16)
                | (Int(bytes[index + 3]) << 8) | Int(bytes[index + 4])
            let start = index + 5
            let end = start + length
            guard end <= bytes.count else { return [] }
            if flags & 0x80 == 0 { frames.append(Data(bytes[start..<end])) }
            index = end
        }
        return frames
    }

    private static func trailerFields(in data: Data) -> [String: String] {
        let bytes = [UInt8](data)
        var fields: [String: String] = [:]
        var index = 0
        while index + 5 <= bytes.count {
            let flags = bytes[index]
            let length = (Int(bytes[index + 1]) << 24) | (Int(bytes[index + 2]) << 16)
                | (Int(bytes[index + 3]) << 8) | Int(bytes[index + 4])
            let start = index + 5
            let end = start + length
            guard end <= bytes.count else { break }
            if flags & 0x80 != 0, let text = String(data: Data(bytes[start..<end]), encoding: .utf8) {
                for line in text.split(whereSeparator: \Character.isNewline) {
                    guard let separator = line.firstIndex(of: ":") else { continue }
                    fields[String(line[..<separator]).lowercased()] = String(line[line.index(after: separator)...])
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
            index = end
        }
        return fields
    }

    private struct Fixed32Field { let path: [UInt64]; let value: Float; let order: Int }
    private struct VarintField { let path: [UInt64]; let value: UInt64 }
    private struct ProtobufScan {
        var fixed32: [Fixed32Field] = []
        var varints: [VarintField] = []
        mutating func merge(_ other: Self) {
            fixed32.append(contentsOf: other.fixed32)
            varints.append(contentsOf: other.varints)
        }
    }

    private static func scanProtobuf(
        _ data: Data,
        depth: Int,
        path: [UInt64],
        order: Int
    ) -> (scan: ProtobufScan, order: Int) {
        let bytes = [UInt8](data)
        var scan = ProtobufScan()
        var index = 0
        var nextOrder = order
        while index < bytes.count {
            let fieldStart = index
            guard let key = readVarint(bytes, index: &index), key != 0 else {
                index = fieldStart + 1
                continue
            }
            let fieldNumber = key >> 3
            let wireType = key & 7
            let fieldPath = path + [fieldNumber]
            switch wireType {
            case 0:
                if let value = readVarint(bytes, index: &index) {
                    scan.varints.append(VarintField(path: fieldPath, value: value))
                } else { index = fieldStart + 1 }
            case 1:
                guard index + 8 <= bytes.count else { return (scan, nextOrder) }
                index += 8
            case 2:
                guard let length = readVarint(bytes, index: &index), length <= UInt64(bytes.count - index) else {
                    index = fieldStart + 1
                    continue
                }
                let end = index + Int(length)
                if depth < 8 {
                    let nested = scanProtobuf(Data(bytes[index..<end]), depth: depth + 1, path: fieldPath, order: nextOrder)
                    scan.merge(nested.scan)
                    nextOrder = nested.order
                }
                index = end
            case 5:
                guard index + 4 <= bytes.count else { return (scan, nextOrder) }
                let bits = UInt32(bytes[index]) | (UInt32(bytes[index + 1]) << 8)
                    | (UInt32(bytes[index + 2]) << 16) | (UInt32(bytes[index + 3]) << 24)
                scan.fixed32.append(Fixed32Field(path: fieldPath, value: Float(bitPattern: bits), order: nextOrder))
                nextOrder += 1
                index += 4
            default:
                index = fieldStart + 1
            }
        }
        return (scan, nextOrder)
    }

    private static func readVarint(_ bytes: [UInt8], index: inout Int) -> UInt64? {
        var value: UInt64 = 0
        var shift: UInt64 = 0
        while index < bytes.count, shift < 64 {
            let byte = bytes[index]
            index += 1
            value |= UInt64(byte & 0x7f) << shift
            if byte & 0x80 == 0 { return value }
            shift += 7
        }
        return nil
    }
}
