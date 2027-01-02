// Embedded Swift does not include Foundation. Keep numbers in their original
// spelling so that integer validation remains the service's responsibility.
enum JSONValue {
    case object([(String, JSONValue)])
    case array([JSONValue])
    case string(String)
    case literal(String)

    subscript(_ key: String) -> JSONValue? {
        guard case .object(let fields) = self else { return nil }
        return fields.first { matches($0.0, key) }?.1
    }

    var string: String? {
        guard case .string(let value) = self else { return nil }
        return value
    }

    var encoded: String {
        switch self {
        case .object(let fields):
            return "{" + fields.map { quoted($0.0) + ":" + $0.1.encoded }.joined(separator: ",") + "}"
        case .array(let elements):
            return "[" + elements.map { $0.encoded }.joined(separator: ",") + "]"
        case .string(let value): return quoted(value)
        case .literal(let value): return value
        }
    }
}

func parseJSON(_ text: String) -> JSONValue? {
    var reader = JSONReader(bytes: Array(text.utf8))
    guard let value = reader.value(depth: 0) else { return nil }
    reader.skipSpace()
    return reader.cursor == reader.bytes.count ? value : nil
}

private struct JSONReader {
    let bytes: [UInt8]
    var cursor = 0
    var next: UInt8? { cursor < bytes.count ? bytes[cursor] : nil }

    mutating func take(_ byte: UInt8) -> Bool {
        guard next == byte else { return false }
        cursor += 1
        return true
    }

    mutating func skipSpace() {
        while next == 32 || next == 9 || next == 10 || next == 13 { cursor += 1 }
    }

    mutating func value(depth: Int) -> JSONValue? {
        guard depth < 64 else { return nil }
        skipSpace()
        if take(123) {
            var fields: [(String, JSONValue)] = []
            skipSpace()
            if take(125) { return .object(fields) }
            repeat {
                skipSpace()
                guard let key = string() else { return nil }
                skipSpace()
                guard take(58), let child = value(depth: depth + 1) else { return nil }
                fields.append((key, child))
                skipSpace()
            } while take(44)
            return take(125) ? .object(fields) : nil
        }
        if take(91) {
            var items: [JSONValue] = []
            skipSpace()
            if take(93) { return .array(items) }
            repeat {
                guard let child = value(depth: depth + 1) else { return nil }
                items.append(child)
                skipSpace()
            } while take(44)
            return take(93) ? .array(items) : nil
        }
        if next == 34 { return string().map { .string($0) } }
        for literal in ["true", "false", "null"] where bytes[cursor...].starts(with: literal.utf8) {
            cursor += literal.utf8.count
            return .literal(literal)
        }
        let start = cursor
        _ = take(45)
        guard take(48) || digits() else { return nil }
        if take(46), !digits() { return nil }
        if take(69) || take(101) {
            _ = take(43) || take(45)
            guard digits() else { return nil }
        }
        return .literal(String(decoding: bytes[start..<cursor], as: UTF8.self))
    }

    mutating func digits() -> Bool {
        let start = cursor
        while let byte = next, (48...57).contains(byte) { cursor += 1 }
        return cursor != start
    }

    mutating func string() -> String? {
        guard take(34) else { return nil }
        var result: [UInt8] = []
        while let byte = next {
            cursor += 1
            if byte == 34 { return String(validating: result, as: UTF8.self) }
            guard byte >= 32 else { return nil }
            if byte != 92 { result.append(byte); continue }
            guard let escaped = next else { return nil }
            cursor += 1
            switch escaped {
            case 34, 47, 92: result.append(escaped)
            case 98: result.append(8)
            case 102: result.append(12)
            case 110: result.append(10)
            case 114: result.append(13)
            case 116: result.append(9)
            case 117:
                guard var code = hexQuad() else { return nil }
                if (0xd800...0xdbff).contains(code) {
                    guard take(92), take(117), let low = hexQuad(), (0xdc00...0xdfff).contains(low) else {
                        return nil
                    }
                    code = 0x10000 + ((code - 0xd800) << 10) + (low - 0xdc00)
                }
                guard let scalar = Unicode.Scalar(code) else { return nil }
                result.append(contentsOf: String(scalar).utf8)
            default: return nil
            }
        }
        return nil
    }

    mutating func hexQuad() -> UInt32? {
        var value: UInt32 = 0
        for _ in 0..<4 {
            guard let byte = next else { return nil }
            cursor += 1
            let digit: UInt8
            switch byte {
            case 48...57: digit = byte - 48
            case 65...70: digit = byte - 55
            case 97...102: digit = byte - 87
            default: return nil
            }
            value = value * 16 + UInt32(digit)
        }
        return value
    }
}
