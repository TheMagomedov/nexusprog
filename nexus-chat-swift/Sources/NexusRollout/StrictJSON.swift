import Foundation

indirect enum NexusStrictJSONValue: Equatable {
    case object([String: NexusStrictJSONValue])
    case array([NexusStrictJSONValue])
    case string(String)
    case number(String)
    case boolean(Bool)
    case null
}

struct NexusStrictJSONParser {
    private let bytes: [UInt8]
    private var index = 0

    init(data: Data) throws {
        guard String(data: data, encoding: .utf8) != nil else {
            throw NexusRolloutRejection.invalidUTF8
        }
        bytes = Array(data)
    }

    mutating func parse() throws -> NexusStrictJSONValue {
        skipWhitespace()
        let value = try parseValue(depth: 0)
        skipWhitespace()
        guard index == bytes.count else {
            throw NexusRolloutRejection.malformedJSON
        }
        return value
    }

    private mutating func parseValue(
        depth: Int
    ) throws -> NexusStrictJSONValue {
        guard index < bytes.count else {
            throw NexusRolloutRejection.malformedJSON
        }
        switch bytes[index] {
        case 0x7B: // {
            return try parseObject(depth: depth)
        case 0x5B: // [
            return try parseArray(depth: depth)
        case 0x22: // "
            return .string(try parseString())
        case 0x74: // true
            try consumeLiteral(Array("true".utf8))
            return .boolean(true)
        case 0x66: // false
            try consumeLiteral(Array("false".utf8))
            return .boolean(false)
        case 0x6E: // null
            try consumeLiteral(Array("null".utf8))
            return .null
        case 0x2D, 0x30 ... 0x39:
            return .number(try parseNumber())
        default:
            throw NexusRolloutRejection.malformedJSON
        }
    }

    private mutating func parseObject(
        depth: Int
    ) throws -> NexusStrictJSONValue {
        guard depth < NexusRolloutLimits.maximumJSONNestingDepth else {
            throw NexusRolloutRejection.nestingLimitExceeded
        }
        index += 1
        skipWhitespace()
        if consume(0x7D) { return .object([:]) }

        var result: [String: NexusStrictJSONValue] = [:]
        while true {
            guard index < bytes.count, bytes[index] == 0x22 else {
                throw NexusRolloutRejection.malformedJSON
            }
            let key = try parseString()
            guard result[key] == nil else {
                throw NexusRolloutRejection.duplicateField
            }
            skipWhitespace()
            guard consume(0x3A) else {
                throw NexusRolloutRejection.malformedJSON
            }
            skipWhitespace()
            result[key] = try parseValue(depth: depth + 1)
            skipWhitespace()
            if consume(0x7D) { break }
            guard consume(0x2C) else {
                throw NexusRolloutRejection.malformedJSON
            }
            skipWhitespace()
        }
        return .object(result)
    }

    private mutating func parseArray(
        depth: Int
    ) throws -> NexusStrictJSONValue {
        guard depth < NexusRolloutLimits.maximumJSONNestingDepth else {
            throw NexusRolloutRejection.nestingLimitExceeded
        }
        index += 1
        skipWhitespace()
        if consume(0x5D) { return .array([]) }

        var result: [NexusStrictJSONValue] = []
        while true {
            result.append(try parseValue(depth: depth + 1))
            skipWhitespace()
            if consume(0x5D) { break }
            guard consume(0x2C) else {
                throw NexusRolloutRejection.malformedJSON
            }
            skipWhitespace()
        }
        return .array(result)
    }

    private mutating func parseString() throws -> String {
        guard consume(0x22) else {
            throw NexusRolloutRejection.malformedJSON
        }
        var decoded: [UInt8] = []
        while index < bytes.count {
            let byte = bytes[index]
            index += 1
            switch byte {
            case 0x22:
                guard let result = String(bytes: decoded, encoding: .utf8) else {
                    throw NexusRolloutRejection.invalidUTF8
                }
                return result
            case 0x5C:
                try appendEscape(to: &decoded)
            case 0x00 ... 0x1F:
                throw NexusRolloutRejection.malformedJSON
            default:
                decoded.append(byte)
            }
        }
        throw NexusRolloutRejection.malformedJSON
    }

    private mutating func appendEscape(to decoded: inout [UInt8]) throws {
        guard index < bytes.count else {
            throw NexusRolloutRejection.malformedJSON
        }
        let escape = bytes[index]
        index += 1
        switch escape {
        case 0x22, 0x2F, 0x5C:
            decoded.append(escape)
        case 0x62:
            decoded.append(0x08)
        case 0x66:
            decoded.append(0x0C)
        case 0x6E:
            decoded.append(0x0A)
        case 0x72:
            decoded.append(0x0D)
        case 0x74:
            decoded.append(0x09)
        case 0x75:
            let first = try parseHexCodeUnit()
            let scalar: UInt32
            if (0xD800 ... 0xDBFF).contains(first) {
                guard index + 1 < bytes.count,
                      bytes[index] == 0x5C,
                      bytes[index + 1] == 0x75
                else {
                    throw NexusRolloutRejection.malformedJSON
                }
                index += 2
                let second = try parseHexCodeUnit()
                guard (0xDC00 ... 0xDFFF).contains(second) else {
                    throw NexusRolloutRejection.malformedJSON
                }
                scalar = 0x10000
                    + (UInt32(first - 0xD800) << 10)
                    + UInt32(second - 0xDC00)
            } else {
                guard !(0xDC00 ... 0xDFFF).contains(first) else {
                    throw NexusRolloutRejection.malformedJSON
                }
                scalar = UInt32(first)
            }
            guard let unicodeScalar = Unicode.Scalar(scalar) else {
                throw NexusRolloutRejection.malformedJSON
            }
            decoded.append(contentsOf: String(unicodeScalar).utf8)
        default:
            throw NexusRolloutRejection.malformedJSON
        }
    }

    private mutating func parseHexCodeUnit() throws -> UInt16 {
        guard index + 4 <= bytes.count else {
            throw NexusRolloutRejection.malformedJSON
        }
        var value: UInt16 = 0
        for _ in 0 ..< 4 {
            let digit: UInt16
            switch bytes[index] {
            case 0x30 ... 0x39:
                digit = UInt16(bytes[index] - 0x30)
            case 0x41 ... 0x46:
                digit = UInt16(bytes[index] - 0x41 + 10)
            case 0x61 ... 0x66:
                digit = UInt16(bytes[index] - 0x61 + 10)
            default:
                throw NexusRolloutRejection.malformedJSON
            }
            value = value * 16 + digit
            index += 1
        }
        return value
    }

    private mutating func parseNumber() throws -> String {
        let start = index
        _ = consume(0x2D)
        guard index < bytes.count else {
            throw NexusRolloutRejection.malformedJSON
        }

        if consume(0x30) {
            guard index == bytes.count || !(0x30 ... 0x39).contains(bytes[index])
            else {
                throw NexusRolloutRejection.malformedJSON
            }
        } else {
            guard index < bytes.count,
                  (0x31 ... 0x39).contains(bytes[index])
            else {
                throw NexusRolloutRejection.malformedJSON
            }
            index += 1
            while index < bytes.count,
                  (0x30 ... 0x39).contains(bytes[index])
            {
                index += 1
            }
        }

        if consume(0x2E) {
            try consumeDigits()
        }
        if index < bytes.count,
           (bytes[index] == 0x65 || bytes[index] == 0x45)
        {
            index += 1
            if index < bytes.count,
               (bytes[index] == 0x2B || bytes[index] == 0x2D)
            {
                index += 1
            }
            try consumeDigits()
        }
        return String(decoding: bytes[start ..< index], as: UTF8.self)
    }

    private mutating func consumeDigits() throws {
        let start = index
        while index < bytes.count,
              (0x30 ... 0x39).contains(bytes[index])
        {
            index += 1
        }
        guard index > start else {
            throw NexusRolloutRejection.malformedJSON
        }
    }

    private mutating func consumeLiteral(_ literal: [UInt8]) throws {
        guard index + literal.count <= bytes.count,
              Array(bytes[index ..< index + literal.count]) == literal
        else {
            throw NexusRolloutRejection.malformedJSON
        }
        index += literal.count
    }

    private mutating func skipWhitespace() {
        while index < bytes.count {
            switch bytes[index] {
            case 0x20, 0x09, 0x0A, 0x0D:
                index += 1
            default:
                return
            }
        }
    }

    private mutating func consume(_ expected: UInt8) -> Bool {
        guard index < bytes.count, bytes[index] == expected else {
            return false
        }
        index += 1
        return true
    }
}

extension NexusStrictJSONValue {
    func exactObject(
        fields expectedFields: Set<String>
    ) throws -> [String: NexusStrictJSONValue] {
        guard case let .object(object) = self else {
            throw NexusRolloutRejection.invalidFieldType
        }
        let actualFields = Set(object.keys)
        guard actualFields.isSubset(of: expectedFields) else {
            throw NexusRolloutRejection.unknownField
        }
        guard expectedFields.isSubset(of: actualFields) else {
            throw NexusRolloutRejection.missingField
        }
        return object
    }

    func stringValue() throws -> String {
        guard case let .string(value) = self else {
            throw NexusRolloutRejection.invalidFieldType
        }
        return value
    }

    func arrayValue() throws -> [NexusStrictJSONValue] {
        guard case let .array(value) = self else {
            throw NexusRolloutRejection.invalidFieldType
        }
        return value
    }
}
