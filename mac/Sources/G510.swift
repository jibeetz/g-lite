import CoreGraphics
import Foundation

// The G510 and G510s backlight (app/G510.cs, docs/G510.md): one colour for the whole keyboard in feature report 0x05 (`05 R G B`; the G19's 0x07),
// with no brightness or effects of its own, so brightness scales the colour and G-Lite runs Breathe and Cycle by sending frames.
// From the Linux driver hid-lg-g15 (facts only) and an owner's report.
struct G510Settings: Equatable {
    static let staticEffect = 0, breathe = 1, cycle = 2, minPeriod = 1000, maxPeriod = 20000
    static let effects = ["Off", "Static", "Breathe", "Cycle"]
    var on = true
    var color = 0xFFFFFF, bright = 100, effect = 0, period = 5000

    // Static ignores the period.
    func same(_ other: G510Settings?) -> Bool {
        guard let other = other else { return false }
        return on == other.on && color == other.color && bright == other.bright && effect == other.effect
            && (effect == G510Settings.staticEffect || period == other.period)
    }

    func toText() -> String {
        "\(on ? 1 : 0)," + String(format: "%06X", color) + ",\(bright)" + (effect == G510Settings.staticEffect ? "" : ",\(effect),\(period)")
    }

    static func fromText(_ text: String) -> G510Settings? {
        let parts = text.components(separatedBy: ",")
        guard parts.count >= 3, let color = Int(parts[1], radix: 16), let bright = Int(parts[2]) else { return nil }
        var effect = staticEffect, period = 5000
        if parts.count >= 5, let readEffect = Int(parts[3]), readEffect >= staticEffect, readEffect <= cycle, let readPeriod = Int(parts[4]) {
            effect = readEffect; period = readPeriod
        }
        return G510Settings(on: parts[0] != "0", color: color & 0xFFFFFF, bright: max(1, min(100, bright)), effect: effect,
                            period: max(minPeriod, min(maxPeriod, period)))
    }
}

// What differs between the keyboards G510Page drives (app/G510.cs, G510Model). The G19 works like the G510 on its vendor collection,
// with other report ids: colour 07 and M key lights 05 (docs/G19.md, from G19Control's measurements, facts only).
struct G510Model {
    let layout: String
    let backlight: UInt8, bankLights: UInt8, keysReport: UInt8
    let gKeys: Int
    // Only the G510's Game mode switch is known to be in an input report (03).
    let readsGameSwitch: Bool
    // The G19 types F1 to F12 along with its G keys (FunctionKeyGuard). Its unbound keys are left to do that, so their row says Default;
    // Disabled (G510Keys.disabled) swallows the F key and sends nothing.
    let typesFunctionKeys: Bool
    let actions: [ButtonAction]

    static let g510 = G510Model(layout: "g510.json", backlight: 0x05, bankLights: 0x04, keysReport: G510Keys.keysReport, gKeys: 18,
                                readsGameSwitch: true, typesFunctionKeys: false, actions: Bindings.keyboardActions)
    static let g19 = G510Model(layout: "g19.json", backlight: 0x07, bankLights: 0x05, keysReport: 0x02, gKeys: 12,
                               readsGameSwitch: false, typesFunctionKeys: true,
                               actions: Bindings.keyboardActions.flatMap { action in
                                   action.bytes == G510Keys.unbound
                                       ? [ButtonAction("Default", "80000000"), ButtonAction("Disabled", "90000000")] : [action]
                               })

    static func of(_ device: FoundDevice) -> G510Model { device.isG19 ? .g19 : .g510 }

    // Whether G-Lite takes a G key bound to this: to send it, or on the G19 to swallow its F key for Disabled.
    func handles(_ binding: [UInt8]?) -> Bool {
        BindingInput.acts(binding) || (typesFunctionKeys && binding == G510Keys.disabled)
    }

    var names: [String] { (1...gKeys).map { "G\($0)" } }

    // The G keys down and the M keys (M1 to M3) down in an input report, as bits; nil for another report. The G510's report 03
    // (hid-lg-g15): G1–G16 in bytes 1 and 2, G17 and G18 byte 3 bits 0 and 1, M1–M3 byte 3 bits 4 to 6. The G19's report 02 (G19Control):
    // bytes 1 and 2 little endian, G1–G12 bits 0 to 11, M1–M3 bits 12 to 14.
    func decode(_ report: [UInt8]) -> (keys: Int, banks: Int)? {
        guard report.count >= 4, report[0] == keysReport else { return nil }
        if keysReport == 0x02 {
            let value = Int(report[1]) | Int(report[2]) << 8
            return (value & 0xFFF, value >> 12 & 7)
        }
        return (Int(report[1]) | Int(report[2]) << 8 | Int(report[3] & 3) << 16, Int(report[3]) >> 4 & 7)
    }
}

enum G510Lighting {
    static func read(_ hidpp: Hidpp, _ model: G510Model) throws -> Int {
        let report = try hidpp.getFeature(model.backlight)
        guard report.count >= 4 else { throw GLiteError.io("The keyboard's backlight report is too short") }
        return Int(report[1]) << 16 | Int(report[2]) << 8 | Int(report[3])
    }

    static func scale(_ color: Int, _ factor: Double) -> Int {
        Int(Double(color >> 16 & 0xFF) * factor) << 16 | Int(Double(color >> 8 & 0xFF) * factor) << 8 | Int(Double(color & 0xFF) * factor)
    }

    static func frame(_ settings: G510Settings, _ milliseconds: Double) -> Int {
        if !settings.on { return 0 }
        let brightness = Double(settings.bright) / 100
        let phase = milliseconds.truncatingRemainder(dividingBy: Double(settings.period)) / Double(settings.period)
        if settings.effect == G510Settings.breathe { return scale(settings.color, brightness * (0.5 - 0.5 * cos(2 * Double.pi * phase))) }
        if settings.effect == G510Settings.cycle { return scale(LitraProtocol.hue(phase), brightness) }
        return scale(settings.color, brightness)
    }

    static func set(_ hidpp: Hidpp, _ model: G510Model, _ color: Int, quiet: Bool = false) throws {
        try hidpp.setFeature([model.backlight, UInt8(color >> 16 & 0xFF), UInt8(color >> 8 & 0xFF), UInt8(color & 0xFF)], quiet: quiet)
    }
}

// The G510's G keys and Game mode switch. Input report 0x03 (hid-lg-g15, facts only): G1–G8 in byte 1, G9–G16 in byte 2, G17 and
// G18 bits 0 and 1 of byte 3, the Game mode switch bit 2 (the keyboard turns its Windows keys off itself), M1–M3 and MR bits 4 to 7.
// The keyboard keeps no bindings: G-Lite keeps three sets, one per M key, as `gkeys.<device>.m1` to `.m3`, a binding (Buttons.cs's
// four bytes) per key in hex, and sends them itself while it runs (GKeyListener, BindingInput).
enum G510Keys {
    static let banks = 3
    static let keysReport: UInt8 = 0x03
    static let unbound: [UInt8] = [0x80, 0x00, 0x00, 0x00]
    // The G19's Disabled, apart from its Default (unbound): G HUB's "no action" special, which Bindings.describe already calls Disabled.
    static let disabled: [UInt8] = [0x90, 0x00, 0x00, 0x00]

    static func fromText(_ text: String, _ count: Int) -> [[UInt8]] {
        let parts = text.split(separator: " ")
        return (0..<count).map { i in
            guard i < parts.count, parts[i].count == 8, let value = UInt32(parts[i], radix: 16) else { return unbound }
            return [UInt8(value >> 24), UInt8(value >> 16 & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)]
        }
    }

    static func toText(_ bindings: [[UInt8]]) -> String {
        bindings.map { $0.map { String(format: "%02X", $0) }.joined() }.joined(separator: " ")
    }

    // Feature 0x04 lights the M keys, one bit each: M1 0x80, M2 0x40, M3 0x20, MR 0x10 (hid-lg-g15; an owner's report reads 80). The
    // G19's is 0x05, with the same bits.
    static func lightBank(_ hidpp: Hidpp, _ model: G510Model, _ bank: Int) throws {
        try hidpp.setFeature([model.bankLights, UInt8(0x80 >> bank)])
    }

    // The M key lit, or fallback when none of M1 to M3 is.
    static func litBank(_ hidpp: Hidpp, _ model: G510Model, _ fallback: Int) throws -> Int {
        let mask = Int(try hidpp.getFeature(model.bankLights)[1])
        return (0..<banks).first { mask & 0x80 >> $0 != 0 } ?? fallback
    }

    // Asked for once (GET_REPORT), not listened to.
    static func gameMode(_ hidpp: Hidpp) throws -> Bool {
        let report = try hidpp.getInput(keysReport)
        if report.count < 4 { throw GLiteError.io(String(format: "Input report %02X is too short", keysReport)) }
        return report[3] & 0x04 != 0
    }
}

// Hears the G keys' input report on the port (G510Model.decode) and says what changed, on the main queue: a G key down or up, an M key
// pressed. IOKit hands each report to its own callback, so none is lost to a buffer holding several (app/G510.cs, GKeyListener).
final class GKeyListener {
    private let port: Port
    private var reader: Reader?

    init(port listened: Port, model: G510Model, gKey: @escaping (Int, Bool) -> Void, mKey: @escaping (Int) -> Void) throws {
        port = listened
        var keysDown = 0, banksDown = 0
        reader = try port.reader(heardAll: { report in
            guard let (keys, banks) = model.decode(report) else { return }
            let changed = keys ^ keysDown, pressed = banks & ~banksDown
            keysDown = keys
            banksDown = banks
            DispatchQueue.main.async {
                for key in 0..<model.gKeys where changed >> key & 1 != 0 { gKey(key, keys >> key & 1 != 0) }
                for bank in 0..<G510Keys.banks where pressed >> bank & 1 != 0 { mKey(bank) }
            }
        })
    }

    func stop() {
        if let reader = reader { port.remove(reader) }
        reader = nil
    }
}

// Without Logitech software, the G19 types F1 to F12 on its keyboard collection along with G1 to G12 (docs/G19.md: the G key's report
// 9 to 16 ms before its F key, its release 8 to 9 ms before the F key's). An event tap can't tell which keyboard a key came from, so for
// a G key G-Lite acts on, its F key is swallowed: down and repeats while the G key is held, and down or up within 150 ms of its release
// (app/G510.cs, FunctionKeyGuard). Keys G-Lite posts itself (BindingInput.marker) pass. An active tap needs the Accessibility
// permission: init fails without it. On the main run loop, like the G keys' handling, so a G key is held before its F key comes.
final class FunctionKeyGuard {
    // kVK_F1 to kVK_F12.
    private static let functionKeys: [Int64] = [0x7A, 0x78, 0x63, 0x76, 0x60, 0x61, 0x62, 0x64, 0x65, 0x6D, 0x67, 0x6F]
    private var held = [Bool](repeating: false, count: 12)
    private var releasedUntil = [Date](repeating: .distantPast, count: 12)
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?

    init?() {
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue | 1 << CGEventType.keyUp.rawValue)
        guard let made = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                           eventsOfInterest: mask, callback: { _, type, event, context in
            guard let context = context else { return Unmanaged.passUnretained(event) }
            let guarding = Unmanaged<FunctionKeyGuard>.fromOpaque(context).takeUnretainedValue()
            return guarding.swallows(type, event) ? nil : Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return nil }
        tap = made
        source = CFMachPortCreateRunLoopSource(nil, made, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    func hold(_ key: Int) { if key < held.count { held[key] = true } }

    func release(_ key: Int) {
        guard key < held.count else { return }
        held[key] = false
        releasedUntil[key] = Date().addingTimeInterval(0.15)
    }

    private func swallows(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        guard event.getIntegerValueField(.eventSourceUserData) != BindingInput.marker,
              let key = FunctionKeyGuard.functionKeys.firstIndex(of: event.getIntegerValueField(.keyboardEventKeycode)),
              held[key] || Date() < releasedUntil[key] else { return false }
        if type == .keyUp { releasedUntil[key] = .distantPast }
        return true
    }

    func stop() {
        if let source = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap = tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        tap = nil
        source = nil
    }
}
