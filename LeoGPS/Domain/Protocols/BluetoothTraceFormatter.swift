import CoreBluetooth
import Foundation

enum BluetoothTraceFormatter {
    static func properties(_ properties: CBCharacteristicProperties) -> String {
        let values: [(CBCharacteristicProperties, String)] = [
            (.read, "read"),
            (.write, "write-response"),
            (.writeWithoutResponse, "write-no-response"),
            (.notify, "notify"),
            (.indicate, "indicate"),
            (.authenticatedSignedWrites, "signed-write"),
            (.extendedProperties, "extended")
        ]
        let found = values.compactMap { properties.contains($0.0) ? $0.1 : nil }
        return found.isEmpty ? "none" : found.joined(separator: ",")
    }

    static func error(_ error: Error?) -> String {
        guard let error else { return "" }
        let value = error as NSError
        return "\(value.localizedDescription) [\(value.domain) code=\(value.code)]"
    }

    static func hex(_ data: Data, limit: Int = 24) -> String {
        let prefix = data.prefix(limit).map { String(format: "%02X", $0) }.joined(separator: " ")
        return data.count > limit ? "\(prefix) … (+\(data.count - limit) bytes)" : prefix
    }
}
