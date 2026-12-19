import Foundation

func masarJSONString(_ value: Any) -> String? {
    if JSONSerialization.isValidJSONObject(value) {
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: []) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }
    if let string = value as? String, let data = try? JSONEncoder().encode(string) {
        return String(data: data, encoding: .utf8)
    }
    return nil
}

func masarJSONLiteral(_ value: Any?) -> String {
    guard let value = value else { return "null" }
    if let string = value as? String {
        if let data = try? JSONEncoder().encode(string), let encoded = String(data: data, encoding: .utf8) {
            return encoded
        }
        return "\"\""
    }
    if JSONSerialization.isValidJSONObject(["v": value]),
       let data = try? JSONSerialization.data(withJSONObject: ["v": value], options: []),
       let encoded = String(data: data, encoding: .utf8),
       encoded.count >= 5 {
        // Strip the wrapping {"v": ...}
        let start = encoded.index(encoded.startIndex, offsetBy: 5)
        let end = encoded.index(encoded.endIndex, offsetBy: -1)
        return String(encoded[start..<end])
    }
    return "null"
}
