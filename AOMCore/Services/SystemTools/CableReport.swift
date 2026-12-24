import Foundation

/// 9.4 (D2): what a port says of itself, as macOS keeps it in its registry. The
/// names there are Apple's own and undocumented, so everything is read with
/// care: what is missing stays unsaid.
public struct PortNode {
    public var kind: String
    public var name: String
    public var values: [String: Any]
    public var children: [PortNode]

    public init(kind: String, name: String, values: [String: Any], children: [PortNode] = []) {
        (self.kind, self.name, self.values, self.children) = (kind, name, values, children)
    }

    func text(_ key: String) -> String? { (values[key] as? String).flatMap { $0.isEmpty || $0 == "None" ? nil : $0 } }
    func number(_ key: String) -> Int? { values[key] as? Int }
    func flag(_ key: String) -> Bool { values[key] as? Bool ?? false }
    func names(_ key: String) -> [String] { values[key] as? [String] ?? [] }
    func child(_ name: String) -> PortNode? { children.first { $0.name == name } }
    /// It and everything under it.
    var all: [PortNode] { [self] + children.flatMap(\.all) }

    /// Never read out of the registry: they name one device among all others.
    public static let unspoken: Set<String> = ["SerialNumber", "Serial Number", "EDID", "ConnectionUUID", "UUID", "SinkDeviceID", "kUSBSerialNumberString"]
}

/// A port in words, and what holds it back. Pure.
public struct PortReport: Identifiable, Equatable, Sendable {
    public struct Line: Equatable, Sendable {
        public var name: String
        public var value: String
    }

    /// What to do, or why it is so. `isWarning`: something could be better.
    public struct Advice: Equatable, Sendable {
        public var text: String
        public var isWarning: Bool
        /// Where accessories are allowed, in System Settings.
        public var opensPrivacy = false
    }

    public var id: String
    public var title: String
    public var isConnected: Bool
    /// "USB 10 Gbps · Display", for the row.
    public var summary: String
    public var lines: [Line] = []
    public var advice: [Advice] = []

    public static func reports(_ ports: [PortNode], battery: BatteryTelemetry? = nil) -> [PortReport] {
        var seen = Set<String>()
        return ports.map { report($0, battery: battery) }.filter { seen.insert($0.id).inserted }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    public static func report(_ port: PortNode, battery: BatteryTelemetry? = nil) -> PortReport {
        let kind = port.text("PortTypeDescription") ?? "USB-C"
        let title = "\(kind) port" + (port.number("PortNumber").map { " \($0)" } ?? "")
        let connected = port.flag("ConnectionActive")
        var report = PortReport(id: port.text("PortDescription") ?? port.name, title: title, isConnected: connected, summary: "Nothing connected")
        guard connected else { return report }
        var short: [String] = []
        func add(_ name: String, _ value: String) { report.lines.append(Line(name: name, value: value)) }

        // MARK: Data
        let active = Set(port.names("TransportsActive")), possible = Set(port.names("TransportsProvisioned")), able = Set(port.names("TransportsSupported"))
        let usb3 = port.child("USB3"), usb2 = port.child("USB2"), fast = port.child("CIO")
        if active.contains("CIO") || fast?.flag("Active") == true {
            let speed = fast.flatMap { $0.text("LinkRateDescription") ?? $0.text("DataRateDescription") }
            add("Data", ["Thunderbolt or USB4", speed].compactMap { $0 }.joined(separator: ", "))
            short.append("Thunderbolt")
        } else if active.contains("USB3") || usb3?.flag("Active") == true {
            let speed = usb3.flatMap { $0.text("DataRateDescription") ?? $0.text("SuperSpeedSignalingDescription") } ?? "USB 3"
            add("Data", speed)
            short.append(speed)
        } else if active.contains("USB2") || usb2?.flag("Active") == true {
            add("Data", usb2?.text("DataRateDescription") ?? "480 Mbps")
            short.append("USB 2")
            if let usb3, usb3.text("AuthorizationStatusDescription") == "Unauthorized" || usb3.flag("TRM_TransportRestricted") {
                report.advice.append(Advice(text: "macOS hasn’t allowed this accessory yet, so its fast connection stays off. Unlock the Mac, connect it again and choose Allow.",
                                            isWarning: true, opensPrivacy: true))
            } else if able.contains("USB3"), !possible.contains("USB3"), !possible.contains("CIO") {
                report.advice.append(Advice(text: "Only USB 2 comes through. Many charging cables carry no more; so do keyboards and mice, which need no more.", isWarning: false))
            }
        }
        if let product = usb2?.text("Product") ?? usb3?.text("Product") { add("Device", product) }

        // MARK: Picture
        for screen in port.children where screen.name.hasPrefix("DisplayPort") && screen.flag("Active") {
            let lanes = screen.number("LaneCount").map { "\($0) lane\($0 == 1 ? "" : "s")" }
            let link = [lanes, screen.text("LinkRateDescription")].compactMap { $0 }.joined(separator: " at ")
            add("Display", [screen.text("ProductName"), link.isEmpty ? nil : link].compactMap { $0 }.joined(separator: ", "))
            short.append("Display")
            if let now = screen.number("LaneCount"), let most = screen.number("MaxLaneCount"), now < most {
                report.advice.append(Advice(text: "The picture uses \(now) of \(most) lanes, which can hold back its size or rate. Another cable or adapter may give all of them.", isWarning: true))
            }
        }

        // MARK: Power
        let sources = port.child("Power In")?.children ?? []
        let winner = sources.compactMap { source -> (watts: Double, volts: Double, amps: Double, most: Double)? in
            guard let option = source.values["WinningPowerSourceOption"] as? [String: Any], let watts = watts(option), watts > 0 else { return nil }
            let offered = (source.values["PowerSourceOptions"] as? [[String: Any]])?.compactMap(Self.watts).max() ?? watts
            return (watts, Double(option["Voltage (mV)"] as? Int ?? 0) / 1000, Double(option["Max Current (mA)"] as? Int ?? 0) / 1000, offered)
        }.max { $0.watts < $1.watts }
        if let winner {
            add("Charging", "up to \(whole(winner.watts)) W (\(plain(winner.volts)) V, \(plain(winner.amps)) A)")
            short.append("\(whole(winner.watts)) W in")
            if winner.most > winner.watts + 1 {
                report.advice.append(Advice(text: "The charger could give \(whole(winner.most)) W, and \(whole(winner.watts)) W is used.", isWarning: false))
            }
        }
        if winner != nil, let battery { report.advice += charging(battery, watts: winner?.watts) }

        // MARK: Cable
        if let cable = port.all.first(where: { $0.name.hasPrefix("SOP'") || $0.kind.hasSuffix("SOPp") }).flatMap(cable) {
            add("Cable", [cable.watts.map { "up to \($0) W" }, cable.speed, port.flag("ActiveCable") ? "active" : nil, port.flag("OpticalCable") ? "optical" : nil]
                .compactMap { $0 }.joined(separator: ", "))
            if let most = battery?.adapterRating, let carries = cable.watts, most > carries, winner != nil {
                report.advice.append(Advice(text: "The charger gives \(most) W, and this cable carries \(carries) W. A 5 A cable lets it all through.", isWarning: true))
            }
        } else if let rating = battery?.adapterRating, rating > 60, let winner, winner.watts <= 61 {
            report.advice.append(Advice(text: "The charger is for \(rating) W, and the cable says nothing of itself, so it stays at 60 W. A 5 A cable lets it all through.", isWarning: true))
        } else if port.flag("ActiveCable") || port.flag("OpticalCable") {
            add("Cable", port.flag("OpticalCable") ? "optical" : "active")
        }
        report.summary = short.isEmpty ? "Connected" : short.joined(separator: " · ")
        return report
    }

    /// Why it charges slowly, or doesn't: only what the figures show.
    static func charging(_ battery: BatteryTelemetry, watts: Double?) -> [Advice] {
        guard battery.externalConnected else { return [] }
        var advice: [Advice] = []
        if !battery.isCharging, !battery.fullyCharged, let percent = battery.percent, percent >= 75 {
            advice.append(Advice(text: "Charging rests at \(percent)%, as the charge limit wants it. The Mac runs from the charger.", isWarning: false))
        } else if let flow = battery.batteryWatts, flow < -2, let rating = battery.adapterRating {
            advice.append(Advice(text: "The Mac uses more than the \(rating) W charger gives, so the battery helps out. A larger charger ends that.", isWarning: true))
        } else if let rating = battery.adapterRating, rating < 30, battery.isCharging {
            advice.append(Advice(text: "This is a \(rating) W charger. One with 30 W or more charges the Mac faster.", isWarning: true))
        }
        return advice
    }

    private static func watts(_ option: [String: Any]) -> Double? { (option["Max Power (mW)"] as? Int).map { Double($0) / 1000 } }
    private static func whole(_ value: Double) -> String { "\(Int(value.rounded()))" }
    private static func plain(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...2)).locale(Locale(identifier: "en_US"))) }

    /// What a cable's own chip says, from its answer to USB Power Delivery's
    /// question (USB PD 3.1, table "Passive Cable VDO"): the fourth word.
    static func cable(_ node: PortNode) -> (watts: Int?, speed: String?)? {
        let metadata = node.values["Metadata"] as? [String: Any]
        guard let words = (node.values["VDOs"] ?? metadata?["VDOs"]) as? [Data], words.count >= 4, words[3].count == 4 else { return nil }
        let word = words[3].enumerated().reduce(UInt32(0)) { $0 | UInt32($1.element) << (8 * UInt32($1.offset)) }
        guard word != 0 else { return nil }
        let watts: Int? = switch (word >> 5) & 3 {
        case 1: (word >> 9) & 3 == 3 ? 150 : 60
        case 2: (word >> 9) & 3 == 3 ? 240 : 100
        default: nil
        }
        let speed: String? = switch word & 7 {
        case 0: "USB 2 speed"
        case 1: "5 Gbps"
        case 2: "10 Gbps"
        case 3: "40 Gbps"
        case 4: "80 Gbps"
        default: nil
        }
        return (watts, speed)
    }
}

extension PortNode {
    /// A USB-C hub with a display, and a 45 W charger, as an M1 Mac keeps them;
    /// the numbers that tell devices apart are made up.
    public static let sample: [PortNode] = [
        PortNode(kind: "AppleTCControllerType10", name: "Port-USB-C@1", values: [
            "PortTypeDescription": "USB-C", "PortNumber": 1, "PortDescription": "Port-USB-C@1", "ConnectionActive": true,
            "ActiveCable": false, "OpticalCable": false, "TransportsSupported": ["CC", "USB2", "USB3", "CIO", "DisplayPort"],
            "TransportsProvisioned": ["CC", "USB3", "USB2", "DisplayPort"], "TransportsActive": ["CC", "USB2", "DisplayPort"],
        ], children: [
            PortNode(kind: "IOPortTransportStateCC", name: "CC", values: ["Active": true], children: [
                PortNode(kind: "IOPortTransportComponentCCUSBPDSOP", name: "SOP", values: ["Metadata": ["VDO Count": 4]]),
            ]),
            PortNode(kind: "IOPortFeaturePowerIn", name: "Power In", values: ["Active": false]),
            PortNode(kind: "IOPortTransportStateUSB3", name: "USB3", values: [
                "Active": false, "SuperSpeedSignalingDescription": "Gen 2", "DataRateDescription": "None",
                "AuthorizationStatusDescription": "Unauthorized", "TRM_TransportRestricted": true,
            ]),
            PortNode(kind: "IOPortTransportStateUSB2", name: "USB2", values: ["Active": true, "DataRateDescription": "480 Mbps (High Speed)", "Product": "USB2.0 HUB"]),
            PortNode(kind: "IOPortTransportStateDisplayPort", name: "DisplayPort", values: [
                "Active": true, "LaneCount": 2, "MaxLaneCount": 2, "LinkRateDescription": "5.4 Gbps (HBR2)", "ProductName": "LG TV",
            ]),
        ]),
        PortNode(kind: "AppleTCControllerType10", name: "Port-USB-C@2", values: [
            "PortTypeDescription": "USB-C", "PortNumber": 2, "PortDescription": "Port-USB-C@2", "ConnectionActive": true,
            "TransportsSupported": ["CC", "USB2", "USB3", "CIO", "DisplayPort"], "TransportsProvisioned": ["CC"], "TransportsActive": ["CC"],
        ], children: [
            PortNode(kind: "IOPortFeaturePowerIn", name: "Power In", values: ["Active": false], children: [
                PortNode(kind: "IOPortFeaturePowerSource", name: "USB-PD", values: [
                    "PowerSourceOptions": [["Max Current (mA)": 3000, "Max Power (mW)": 15000, "Voltage (mV)": 5000],
                                           ["Max Current (mA)": 2250, "Max Power (mW)": 45000, "Voltage (mV)": 20000]],
                    "WinningPowerSourceOption": ["Max Current (mA)": 2250, "Max Power (mW)": 45000, "Voltage (mV)": 20000],
                ]),
            ]),
        ]),
    ]
}
