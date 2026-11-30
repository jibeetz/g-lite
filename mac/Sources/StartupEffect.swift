import Foundation

// What a device's lights do at power-on, kept in the device apart from its onboard profiles (app/StartupEffect.cs): the startup effect
// (G HUB's "Device startup effect") and the demo at startup. From Logitech's 0x8070 and 0x8071 descriptions (logirgb's research, MIT):
// fn 0's nvCapabilities bits say which a device has (0x8070 bytes 1-2, 0x8071 bytes 3-4 of `FF FF 00`); a setting's state is 1 on,
// 2 off, 0 unchanged (on). 0x8070 reads one with fn 4 `<setting BE16>` and sets it with fn 5 `<setting> <state>` (tried on a G413).
// 0x8071 reads it with fn 3 `00 <setting>` and sets it with fn 3 `01 <setting> <state>`, then the six parameter bytes (the startup
// effect's two colours) sent back as read. See docs/startup-effect.md.
enum StartupEffect {
    static let effect = 0x0001, demo = 0x0004
    private static let offered = [effect, demo]

    // The settings the device advertises, each on or off; empty when it has none.
    static func read(_ hidpp: Hidpp, _ device: FoundDevice) throws -> [Int: Bool] {
        var read: [Int: Bool] = [:]
        if let (feature, advertised) = try rgb(hidpp, device) {
            for setting in offered where advertised & setting != 0 {
                read[setting] = try hidpp.call(feature, 3, [0x00, UInt8(setting >> 8), UInt8(setting & 0xFF)])[3] != 2
            }
        } else if let (feature, advertised) = try led(hidpp, device) {
            for setting in offered where advertised & setting != 0 {
                read[setting] = try hidpp.call(feature, 4, [UInt8(setting >> 8), UInt8(setting & 0xFF)])[2] != 2
            }
        }
        return read
    }

    static func set(_ hidpp: Hidpp, _ device: FoundDevice, _ setting: Int, _ on: Bool) throws {
        let state: UInt8 = on ? 1 : 2, high = UInt8(setting >> 8), low = UInt8(setting & 0xFF)
        if let (feature, advertised) = try rgb(hidpp, device), advertised & setting != 0 {
            let read = try hidpp.call(feature, 3, [0x00, high, low])
            try hidpp.call(feature, 3, [0x01, high, low, state] + read[4..<10])
        } else if let (feature, advertised) = try led(hidpp, device), advertised & setting != 0 {
            try hidpp.call(feature, 5, [high, low, state])
        } else {
            throw GLiteError.notSupported("The device doesn't have this setting")
        }
    }

    // 0x8071 when it advertises one of the settings, else nil for 0x8070.
    private static func rgb(_ hidpp: Hidpp, _ device: FoundDevice) throws -> (UInt8, Int)? {
        guard device.has(0x8071) else { return nil }
        let feature = try hidpp.featureIndex(0x8071)
        // A 0x8071 that refuses the device's info leaves 0x8070 to try.
        guard let reply = try? hidpp.call(feature, 0, [0xFF, 0xFF, 0x00]) else { return nil }
        let advertised = Int(reply[3]) << 8 | Int(reply[4])
        return offered.contains { advertised & $0 != 0 } ? (feature, advertised) : nil
    }

    // Not a 0x8070 the device flags hidden and internal, like the PRO X SUPERLIGHT's status light.
    private static func led(_ hidpp: Hidpp, _ device: FoundDevice) throws -> (UInt8, Int)? {
        guard device.has(0x8070) else { return nil }
        let feature = try hidpp.featureIndex(0x8070)
        if hidpp.hidden(0x8070) { return nil }
        let reply = try hidpp.call(feature, 0)
        let advertised = Int(reply[1]) << 8 | Int(reply[2])
        return offered.contains { advertised & $0 != 0 } ? (feature, advertised) : nil
    }
}
