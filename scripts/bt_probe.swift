import IOBluetooth

guard let paired = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] else { exit(1) }
for d in paired {
    var parts: [String] = []
    for key in ["batteryPercentSingle", "batteryPercentLeft", "batteryPercentRight",
                "batteryPercentCase", "batteryPercentCombined", "isMultiBatteryDevice"] {
        if d.responds(to: Selector(key)), let v = d.value(forKey: key) {
            parts.append("\(key.replacingOccurrences(of: "batteryPercent", with: "bP"))=\(v)")
        }
    }
    print("\(d.name ?? "?") [\(d.addressString ?? "?")] conn=\(d.isConnected()) | \(parts.joined(separator: " "))")
}
