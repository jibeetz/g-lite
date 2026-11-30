import Foundation

// A set of settings of a Logitech device that isn't a G device, in the Windows text (app/OtherDevice.cs, OtherSettings).
struct OtherSettings: Equatable {
    // Away, Near and Powered are the backlight's fade delays in seconds: hands away from the keys, hands near them, on external power.
    // Effect is a 0x1982 effect id, Saver the backlight's battery saving, MediaKeys 0x40A3's state (1: F1–F12 are media keys) and
    // Disabled 0x4521's bits (1 Caps Lock, 2 Num Lock, 4 Scroll Lock, 8 Insert, 16 Windows). Crown is 1 for the crown's ratchet, 0 for
    // free spin, and Platform the layout 0x4531 has for this computer (an index into State.platformNames). WheelMode is 1 for the
    // wheel's ratchet, 0 for free spin, and Natural 0x6501's natural scrolling (the thumb wheel's direction).
    static let bright = 0, dpi = 1, shift = 2, invert = 3, thumb = 4, light = 5, auto = 6, level = 7, away = 8, near = 9, powered = 10
    static let effect = 11, saver = 12, mediaKeys = 13, disabled = 14, crown = 15, platform = 16, wheelMode = 17, natural = 18
    static let count = 19
    // remap + a control id stands for that button in a list of settings, like apply's refused ones.
    static let remap = count
    static let delays = [away, near, powered]
    static let keys = ["bright", "dpi", "shift", "invert", "thumb", "light", "auto", "level", "away", "near", "powered", "effect", "saver",
                       "mediakeys", "disabled", "crown", "layout", "wheelmode", "natural"]

    // 0x1B04's remaps: a control id, and the control whose action it does (itself when it isn't remapped). Kept as button<id>:<action>,
    // both in hex.
    var buttons: [Int: Int] = [:]

    // -1 is a setting the device doesn't have, or one this set leaves alone. Shift is SmartShift's threshold: 1–50, or 255 when it's
    // off (the wheel never switches to free spin).
    private var values = [Int](repeating: -1, count: OtherSettings.count)

    subscript(setting: Int) -> Int {
        get { values[setting] }
        set { values[setting] = newValue }
    }

    mutating func merge(_ over: OtherSettings) {
        for setting in 0..<OtherSettings.count where over[setting] >= 0 { values[setting] = over[setting] }
        buttons.merge(over.buttons) { _, new in new }
    }

    // Back to what from has, for a setting the device refused; a button (remap + its id) only that one.
    mutating func restore(_ setting: Int, _ from: OtherSettings) {
        if setting < OtherSettings.remap { values[setting] = from[setting]; return }
        buttons[setting - OtherSettings.remap] = from.buttons[setting - OtherSettings.remap]
    }

    mutating func forget(_ setting: Int) {
        if setting >= OtherSettings.remap { buttons[setting - OtherSettings.remap] = nil } else { values[setting] = -1 }
    }

    func toText() -> String {
        ((0..<OtherSettings.count).filter { values[$0] >= 0 }.map { OtherSettings.keys[$0] + ":\(values[$0])" }
            + buttons.keys.sorted().map { String(format: "button%04X:%04X", $0, buttons[$0]!) }).joined(separator: ",")
    }

    static func fromText(_ text: String) -> OtherSettings {
        var set = OtherSettings()
        for part in text.components(separatedBy: ",") {
            let pair = part.components(separatedBy: ":")
            if pair.count == 2 && pair[0].hasPrefix("button"), let control = Int(pair[0].dropFirst(6), radix: 16),
               let action = Int(pair[1], radix: 16) {
                set.buttons[control] = action
            }
            guard pair.count == 2, let setting = keys.firstIndex(of: pair[0]), let number = Int(pair[1]), number >= 0 else { continue }
            set[setting] = number
        }
        return set
    }
}

// The settings of Logitech devices that aren't G devices (app/OtherDevice.cs). Bytes from Solaar's settings, OpenLogi's captures of
// an MX Master 3S and MX Keys S, and the reports of an MX Creative Keypad and an MX Mechanical Mini. See docs/other-devices.md.
enum OtherDevice {
    // 0x1814 alone doesn't get the screen: a device with only Easy-Switch has nothing else to set.
    static let features = [0x8040, 0x2201, 0x2110, 0x2111, 0x2121, 0x2150, 0x1982, 0x40A3, 0x4521, 0x4600, 0x4531]

    // The MX Master's 0x1B04 controls (docs/reports/mxmaster-4069.txt) and the Craft's 0x1C00 keys (docs/reports/craft-4066.txt), named
    // after what they do, from Solaar's table of control ids and its dump of a Craft.
    static let buttonNames: [Int: String] = [
        0x0050: "Left click", 0x0051: "Right click", 0x0052: "Middle click", 0x0053: "Back", 0x0056: "Forward",
        0x00C3: "Gesture button", 0x00C4: "Mode shift button",
        0x00C7: "Screen brightness down", 0x00C8: "Screen brightness up", 0x00E0: "Task View", 0x00E1: "Action Center",
        0x006E: "Show desktop", 0x00E2: "Backlight down", 0x00E3: "Backlight up", 0x00E4: "Previous track",
        0x00E5: "Play or pause", 0x00E6: "Next track", 0x00E7: "Mute", 0x00E8: "Volume down", 0x00E9: "Volume up",
        0x000A: "Calculator", 0x00BF: "Print Screen", 0x00EA: "Context menu", 0x006F: "Lock",
    ]

    // What a 0x1C00 key can be given, as bindings (Bindings): its own action, media keys, Mac shortcuts, Disabled, or Keystroke…. The
    // Windows version offers Calculator, Print Screen and Windows shortcuts (Win+D, Win+Tab, Win+L, Ctrl+Shift+Esc), which do nothing
    // or something else on a Mac, so here the Mac's own default shortcuts take their place; a key Windows set still shows by its keys
    // (Win + L). Its bytes are the same either way, so what one stores the other reads.
    static let keyActions = [
        ButtonAction("Default", "FF000000"),
        ButtonAction("Play or pause", "800300CD"), ButtonAction("Next track", "800300B5"), ButtonAction("Previous track", "800300B6"),
        ButtonAction("Volume up", "800300E9"), ButtonAction("Volume down", "800300EA"), ButtonAction("Mute", "800300E2"),
        // Cmd+Shift+3, F11, Ctrl+Up, Ctrl+Cmd+Q and Cmd+Option+Esc: macOS's defaults.
        ButtonAction("Screenshot", "80020A20"), ButtonAction("Show desktop", "80020044"), ButtonAction("Mission Control", "80020152"),
        ButtonAction("Lock screen", "80020914"), ButtonAction("Force Quit", "80020C29"),
        ButtonAction("Disabled", "80000000"),
    ]

    static func buttonName(_ control: Int) -> String { buttonNames[control] ?? String(format: "Control %04X", control) }

    // 0x1982's effects, in Logi Options+'s order; 1 (none) isn't offered.
    static let effectIds = [0, 3, 2, 6, 4, 5]
    static let effectNames = ["Static", "Contrast", "Breathing", "Waves", "Reaction", "Random"]

    static let disableBits = [1, 2, 4, 8, 16]
    static let disableNames = ["Caps Lock", "Num Lock", "Scroll Lock", "Insert", "Windows key"]

    // The keyboards drawn on their screen, matched by name; the layout comes from a photo. The Craft's are the MX Keys S's, with its
    // crown above Esc.
    static func picture(_ found: FoundDevice) -> String? {
        let name = found.shortName.lowercased()
        return name.hasPrefix("mx mechanical mini") ? "mx-mechanical-mini.json" : name.hasPrefix("craft") ? "craft.json"
            : name.hasPrefix("mx keys s") ? "mx-keys-s.json" : nil
    }

    // shortcut: the Windows version keeps the info page for a device with 0x40A0 and a coarse battery (the K295) and offers its media
    // keys there; the Mac scan doesn't know coarse batteries yet, so such a device gets this screen with what it has.
    static func supports(_ found: FoundDevice) -> Bool { !found.isG && features.contains(where: found.has) }

    struct State {
        var set = OtherSettings()
        var brightMax = 100, shiftDefault = 10, shiftFeature = 0, levels = 0, hosts = 0, host = -1
        var dpis: [Int] = []
        var names: [String?] = []
        var paired: [Bool] = []
        var pairedKnown = false
        // 0x1982's effect bits (bit n is effect n) and 0x4521's keys that can be disabled.
        var effects = 0, disableable = 0
        // The computer 0x40A3 is read and set for: this one's Easy-Switch index, read before any switch.
        var fnKeysHost: UInt8 = 0xFF
        // 0x4540's layout code, read only for a keyboard with a picture (KeyLayout.isIso).
        var layoutCode = -1
        // The backlight's level lit now (0x1982 fn 2 b1), on a keyboard whose level software can't set (the Craft, v0): shown, not sent.
        var levelNow = -1
        // 0x4531's layouts, by platform index, and the computer it's read and set for: the one in use, as 0x4531 counts them.
        var platformNames: [String] = []
        var platformHost: UInt8 = 0
        // 0x6501's natural scrolling: its byte and bit in fn 1 and fn 2.
        var naturalOffset: UInt8 = 0, naturalMask: UInt8 = 0
        // A mouse's 0x1B04 controls that have a group, in the device's order; groups are those it can be remapped to (0: none).
        var buttons: [Button] = []
        // 0x1C00's keys, each with fn 3's reply for it (control, computer, action, code, modifiers, status), and the computer they're
        // read and set for: this one's Easy-Switch index, as for 0x40A3.
        var keys: [Int] = []
        var assigned: [[UInt8]] = []
        var keysHost: UInt8 = 0xFF

        struct Button { var id: Int, group: Int, groups: Int }

        // The controls a button can do the action of: those in its groups, and itself.
        func actionsOf(_ control: Int) -> [Int] {
            guard let button = buttons.first(where: { $0.id == control }) else { return [] }
            return buttons.filter { $0.id == control || button.groups >> ($0.group - 1) & 1 != 0 }.map { $0.id }
        }
    }

    struct Gesture { var id: Int, flags: Int, enableIndex = -1, divertIndex = -1 }

    // 0x6501 fn 0 `<field hi> <field lo>` lists 8 two-byte fields from there. A field whose first byte has 0x80 is a gesture: flags
    // (0x01 can be turned on and off, 0x02 diverted, 0x10 persistent, 0x20 on by default), then its id; 01 ends the list. Its bit in
    // fn 1 and 2 counts the gestures that can be turned on or are on by default, its bit in fn 3 and 4 the divertable ones (Solaar's
    // Gestures; OpenLogi's gestures2.rs).
    static func gestures(_ fields: (UInt8, UInt8) throws -> [UInt8]?) rethrows -> [Gesture] {
        var list: [Gesture] = []
        var enable = 0, divert = 0
        for field in stride(from: 0, to: 64, by: 8) {
            guard let page = try fields(UInt8(field >> 8), UInt8(field & 0xFF)) else { break }
            for i in 0..<8 {
                let high = Int(page[2 * i]), low = Int(page[2 * i + 1])
                if high == 0x01 { return list }
                if high & 0x80 == 0 { continue }
                var gesture = Gesture(id: low, flags: high)
                if high & 0x21 != 0 { gesture.enableIndex = enable; enable += 1 }
                if high & 0x02 != 0 { gesture.divertIndex = divert; divert += 1 }
                list.append(gesture)
            }
        }
        return list
    }

    // A 0x4531 descriptor's systems (b2–3, big-endian; OpenLogi's multi_platform.rs), named after the first one Logi Options+ would.
    static func systemName(_ systems: Int) -> String {
        let names: [(Int, String)] = [(0x0100, "Windows"), (0x2000, "macOS"), (0x4000, "iOS"), (0x0400, "Linux"), (0x0800, "ChromeOS"),
                                      (0x1000, "Android"), (0x8000, "webOS"), (0x0200, "Windows Embedded"), (0x0001, "Tizen")]
        return names.first { systems & $0.0 != 0 }?.1 ?? "Other"
    }

    static func get16(_ bytes: [UInt8], _ at: Int) -> Int { Int(bytes[at]) << 8 | Int(bytes[at + 1]) }

    static func attempt(_ device: Hidpp, _ feature: Int, _ fn: Int, _ parameters: [UInt8] = []) throws -> [UInt8]? {
        do { return try device.call(try device.featureIndex(feature), fn, parameters) } catch let error as GLiteError {
            switch error {
            case .hidpp, .notSupported: return nil
            default: throw error
            }
        }
    }

    static func read(_ device: Hidpp, _ found: FoundDevice) throws -> State {
        var state = State()
        if found.has(0x8040) {
            let info = try attempt(device, 0x8040, 0), now = try attempt(device, 0x8040, 1)
            if let info = info, get16(info, 0) > 0 { state.brightMax = get16(info, 0) }
            if let now = now { state.set[OtherSettings.bright] = min(state.brightMax, get16(now, 0)) }
        }
        if found.has(0x2201) {
            let list = try attempt(device, 0x2201, 1, [0]), now = try attempt(device, 0x2201, 2, [0])
            if let list = list { state.dpis = MouseProtocol.dpiList(list) }
            let dpi = now.map { get16($0, 1) != 0 ? get16($0, 1) : get16($0, 3) } ?? 0
            if dpi > 0 && !state.dpis.isEmpty { state.set[OtherSettings.dpi] = dpi }
        }
        if found.has(0x2111) {
            let capabilities = try attempt(device, 0x2111, 0), now = try attempt(device, 0x2111, 1)
            if let capabilities = capabilities, capabilities[1] > 0 { state.shiftDefault = Int(capabilities[1]) }
            if let now = now {
                state.shiftFeature = 0x2111
                if now[1] > 0 { state.set[OtherSettings.shift] = Int(now[1]) }
                if now[0] == 1 || now[0] == 2 { state.set[OtherSettings.wheelMode] = now[0] == 2 ? 1 : 0 }
            }
        } else if found.has(0x2110) {
            // The default is what G-Lite last wrote (it survives a reset); FF is SmartShift off, not a threshold to start the slider at.
            if let now = try attempt(device, 0x2110, 0) {
                if now[2] > 0 && now[2] < 0xFF { state.shiftDefault = Int(now[2]) }
                state.shiftFeature = 0x2110
                if now[1] > 0 { state.set[OtherSettings.shift] = Int(now[1]) }
                // b0 the wheel's mode now: 1 free spin, 2 ratchet (spec x2110; Solaar's Scroll Wheel Ratcheted).
                if now[0] == 1 || now[0] == 2 { state.set[OtherSettings.wheelMode] = now[0] == 2 ? 1 : 0 }
            }
        }
        state.shiftDefault = max(1, min(50, state.shiftDefault))
        if found.has(0x2121) {
            let capabilities = try attempt(device, 0x2121, 0), mode = try attempt(device, 0x2121, 1)
            if let capabilities = capabilities, capabilities[1] & 0x08 != 0, let mode = mode {
                state.set[OtherSettings.invert] = mode[0] & 0x04 != 0 ? 1 : 0
            }
        }
        if found.has(0x2150), let now = try attempt(device, 0x2150, 1) { state.set[OtherSettings.thumb] = Int(now[1] & 1) }
        // Natural scrolling is gesture 45, offered only beside gesture 46, the thumb wheel, whose direction it turns (it affects the
        // wheel reports gestures make, per Solaar's constants; the MX Master's thumb wheel is gesture 46, per OpenLogi).
        if found.has(0x6501) {
            let gestures = try OtherDevice.gestures { try attempt(device, 0x6501, 0, [$0, $1]) }
            if let natural = gestures.first(where: { $0.id == 45 }), natural.flags & 0x01 != 0, gestures.contains(where: { $0.id == 46 }) {
                state.naturalOffset = UInt8(natural.enableIndex >> 3)
                state.naturalMask = UInt8(1 << (natural.enableIndex % 8))
                if let now = try attempt(device, 0x6501, 1, [state.naturalOffset, 1, state.naturalMask]) {
                    state.set[OtherSettings.natural] = now[0] & state.naturalMask != 0 ? 1 : 0
                }
            }
        }
        // 0x1B04 (docs/mx-key-bindings.md): fn 1 b6 a control's group, b7 the groups it can be remapped to (bit n: group n + 1), only
        // when it's reprogrammable (b4 0x10); fn 2 b3–4 the control it's remapped to (0: itself). Read on mice only: a keyboard's
        // controls are all group 0 (an MX Mechanical Mini, a Craft).
        if found.has(0x1B04) && found.kind == "mouse", let count = try attempt(device, 0x1B04, 0) {
            for index in 0..<min(Int(count[0]), 48) {
                if let info = try attempt(device, 0x1B04, 1, [UInt8(index)]), info[6] > 0 && info[6] <= 8 {
                    state.buttons.append(State.Button(id: get16(info, 0), group: Int(info[6]), groups: info[4] & 0x10 != 0 ? Int(info[7]) : 0))
                }
            }
            for index in state.buttons.indices where state.buttons[index].groups != 0 {
                let id = state.buttons[index].id
                guard let reporting = try attempt(device, 0x1B04, 2, [UInt8(id >> 8), UInt8(id & 0xFF)]) else {
                    state.buttons[index].groups = 0
                    continue
                }
                let action = get16(reporting, 3)
                state.set.buttons[id] = action == 0 ? id : action
            }
        }
        if found.has(0x1982), let config = try attempt(device, 0x1982, 0) {
            state.set[OtherSettings.light] = Int(config[0] & 1)
            // Mode 2 (temporary manual) is automatic nudged with the keys: the keyboard goes back to automatic at the next power-on
            // (spec x1982 v3).
            let mode = Int(config[1] >> 3 & 3)
            if config[2] & 0x08 != 0 && config[2] & 0x20 != 0 { state.set[OtherSettings.auto] = mode == 1 || mode == 2 ? 1 : 0 }
            // In mode 3 the level is fn 0's b5, the stored setting, like Solaar. Outside it b5 reads 0 (spec x1982 v3), so the slider
            // shows fn 2's b1, the level lit now (it fades when idle).
            // b2 bit 2: battery saving is supported, b1 bit 2 it's on (off below 10%, Logi Options+); b3–4 the effects, a bit each
            // (OpenLogi's notes on x1982 v3). Only Static and None (the MX Keys S) is no choice.
            if config[2] & 0x04 != 0 { state.set[OtherSettings.saver] = config[1] & 0x04 != 0 ? 1 : 0 }
            state.effects = Int(config[3]) | Int(config[4]) << 8
            let effects = state.effects & ~3 != 0
            let info = try attempt(device, 0x1982, 2)
            // fn 2 b3 is the effect shown now. One the list doesn't have (None, maybe, while the backlight is off) reads as FF: the row
            // stays, with nothing picked, and fn 1 takes FF as unchanged.
            if effects, let info = info {
                let shown = Int(info[3])
                state.set[OtherSettings.effect] = shown < 16 && state.effects >> shown & 1 != 0 && effectIds.contains(shown) ? shown : 0xFF
            }
            if config[2] & 0x20 != 0, let info = info, info[0] > 1 {
                state.levels = Int(info[0])
                state.set[OtherSettings.level] = min(Int(info[0]) - 1, Int(mode == 3 ? config[5] : info[1]))
                // Faded, it reads 0, which turning Automatic off would store as off.
                if mode != 3 && state.set[OtherSettings.level] == 0 { state.set[OtherSettings.level] = max(1, (Int(info[0]) - 1) / 2) }
            } else if let info = info, info[0] > 1 {
                // Without the mode bits there's no level to set (Solaar's maintainer, issue #2795: the Craft's is only on and off), but
                // fn 2 still says the levels and the one lit (the Craft's report: 16, 9 lit), which its own backlight keys change.
                state.levels = Int(info[0])
                state.levelNow = min(Int(info[0]) - 1, Int(info[1]))
            }
            // Bytes 6–11: the fade delays, little-endian, in units of 5 s (spec x1982 v3, named by Solaar). Offered only when all three
            // read, since an older version of the feature may not have them.
            let delays: [Int] = (0..<3).map { (index: Int) -> Int in Int(config[6 + 2 * index]) | Int(config[7 + 2 * index]) << 8 }
            if delays.allSatisfy({ $0 > 0 }) {
                for (index, setting) in OtherSettings.delays.enumerated() { state.set[setting] = delays[index] * 5 }
            }
        }
        if found.has(0x1814) {
            if let info = try attempt(device, 0x1814, 0), info[0] > 1, info[1] < info[0] {
                state.hosts = min(6, Int(info[0])); state.host = Int(info[1])
            }
            state.names = [String?](repeating: nil, count: state.hosts)
            state.paired = [Bool](repeating: true, count: state.hosts)
            // The names are only shown, so a computer that doesn't answer for them doesn't stop the screen.
            if state.hosts > 0 && found.has(0x1815) {
                do { try readNames(device, &state) } catch GLiteError.timeout { state.pairedKnown = false }
            }
        }
        // fn 0 `<host>` asks for a computer's: host, state (1: F1–F12 are media keys, as Logi Options+ shows it), default, capabilities
        // (an MX Mechanical Mini answers `FF 01 01 01`; OpenLogi's notes); fn 1 `<host> <state> 00` sets it. The MX Keys S takes FF but
        // ignores it, and reads 00 for it (2026-11-26): the computer's Easy-Switch index works on it and on the Mini, so FF is only for
        // a device that doesn't say it.
        if found.has(0x40A3) {
            state.fnKeysHost = state.host >= 0 ? UInt8(state.host) : 0xFF
            if let fnKeys = try attempt(device, 0x40A3, 0, [state.fnKeysHost, 0, 0]) { state.set[OtherSettings.mediaKeys] = Int(fnKeys[1] & 1) }
        }
        if found.has(0x1C00) {
            state.keysHost = state.host >= 0 ? UInt8(state.host) : 0xFF
            let count = try attempt(device, 0x1C00, 1)
            for index in 0..<min(Int(count?[0] ?? 0), 32) {
                guard let control = try attempt(device, 0x1C00, 2, [UInt8(index), state.keysHost]),
                      let action = try attempt(device, 0x1C00, 3, [control[0], control[1], state.keysHost]) else { continue }
                state.keys.append(get16(control, 0))
                state.assigned.append(Array(action.prefix(8)))
            }
        }
        // fn 0 the keys that can be disabled, fn 1 those that are (OpenLogi's notes; the MX Mechanical Mini answers 1D: no Num Lock).
        if found.has(0x4521), let keys = try attempt(device, 0x4521, 0), keys[0] & 0x1F != 0, let disabled = try attempt(device, 0x4521, 1) {
            state.disableable = Int(keys[0] & 0x1F)
            state.set[OtherSettings.disabled] = Int(disabled[0]) & state.disableable
        }
        // 0x4600 fn 1: b0 how the crown reports (1 natively, 2 diverted to software), b1 its ratchet (1 free spin, 2 ratchet); OpenLogi's
        // crown.rs. Logi Options+ offers the ratchet as the Craft's Crown mode.
        if found.has(0x4600), let mode = try attempt(device, 0x4600, 1), mode[1] == 1 || mode[1] == 2 {
            state.set[OtherSettings.crown] = mode[1] == 2 ? 1 : 0
        }
        // 0x4531 (OpenLogi's multi_platform.rs): fn 0 b0–1 what it can do (0x0200: software sets the layout), b2 the layouts, b3 the
        // descriptors, b5 the computer in use; fn 1 `<descriptor>` b0 its layout, b2–3 the systems; fn 2 `<computer>` b2 its layout.
        if found.has(0x4531), let info = try attempt(device, 0x4531, 0), get16(info, 0) & 0x0200 != 0 && info[2] > 1 {
            var names = [String?](repeating: nil, count: min(8, Int(info[2])))
            for descriptor in 0..<min(16, Int(info[3])) {
                if let row = try attempt(device, 0x4531, 1, [UInt8(descriptor)]), Int(row[0]) < names.count, names[Int(row[0])] == nil {
                    names[Int(row[0])] = systemName(get16(row, 2))
                }
            }
            if names.allSatisfy({ $0 != nil }), let now = try attempt(device, 0x4531, 2, [info[5]]), Int(now[2]) < names.count {
                state.platformNames = names.map { $0! }
                state.platformHost = info[5]
                state.set[OtherSettings.platform] = Int(now[2])
            }
        }
        if picture(found) != nil && found.has(0x4540), let layout = try attempt(device, 0x4540, 0) { state.layoutCode = Int(layout[0]) }
        return state
    }

    static func readNames(_ device: Hidpp, _ state: inout State) throws {
        guard let capabilities = try attempt(device, 0x1815, 0) else { return }
        state.pairedKnown = true
        for host in 0..<state.hosts {
            guard let info = try attempt(device, 0x1815, 1, [UInt8(host)]) else { state.pairedKnown = false; continue }
            state.paired[host] = info[1] == 1 || host == state.host
            if !state.paired[host] || capabilities[0] & 1 == 0 || info[4] == 0 { continue }
            var bytes: [UInt8] = []
            while bytes.count < info[4] {
                guard let part = try attempt(device, 0x1815, 3, [UInt8(host), UInt8(bytes.count)]) else { break }
                bytes += part.dropFirst(2).prefix(min(14, Int(info[4]) - bytes.count))
            }
            if !bytes.isEmpty {
                state.names[host] = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: CharacterSet(charactersIn: "\0 "))
            }
        }
    }

    static func name(_ setting: Int) -> String {
        if setting >= OtherSettings.remap { return "button change" }
        return ["brightness", "pointer speed", "SmartShift", "invert scrolling", "thumb wheel", "backlight", "backlight", "backlight",
                "backlight", "backlight", "backlight", "backlight", "backlight", "F1–F12 setting", "disabled keys", "crown mode", "layout",
                "wheel mode", "thumb wheel's direction"][setting]
    }

    // Each setting is sent on its own, so one the device refuses doesn't stop the others. Returns the refused settings.
    static func apply(_ device: Hidpp, _ state: State, _ want: OtherSettings, _ sent: OtherSettings) throws -> [Int] {
        var refused: [Int] = []
        func send(_ setting: Int, _ write: () throws -> Void) throws {
            if want[setting] < 0 || want[setting] == sent[setting] { return }
            do { try write() } catch GLiteError.hidpp { refused.append(setting) }
        }
        func index(_ feature: Int) throws -> UInt8 { try device.featureIndex(feature) }
        try send(OtherSettings.bright) {
            try device.call(index(0x8040), 2, [UInt8(want[OtherSettings.bright] >> 8 & 0xFF), UInt8(want[OtherSettings.bright] & 0xFF)])
        }
        try send(OtherSettings.dpi) {
            try device.call(index(0x2201), 3, [0, UInt8(want[OtherSettings.dpi] >> 8 & 0xFF), UInt8(want[OtherSettings.dpi] & 0xFF)])
        }
        // 0 in a SmartShift byte leaves it, so the wheel's mode, set with its button, isn't touched. 0x2110 goes back to its third byte
        // (autoDisengageDefault) at each reset, so it gets the threshold too; 0x2111 keeps its settings and its third byte is the
        // torque (specs x2110, x2111).
        try send(OtherSettings.shift) {
            let threshold = UInt8(want[OtherSettings.shift] & 0xFF), v2 = state.shiftFeature == 0x2111
            try device.call(index(state.shiftFeature), v2 ? 2 : 1, [0, threshold, v2 ? 0 : threshold])
        }
        try send(OtherSettings.wheelMode) {
            try device.call(index(state.shiftFeature), state.shiftFeature == 0x2111 ? 2 : 1, [want[OtherSettings.wheelMode] == 1 ? 2 : 1, 0, 0])
        }
        try send(OtherSettings.natural) {
            try device.call(index(0x6501), 2, [state.naturalOffset, 1, state.naturalMask, want[OtherSettings.natural] == 1 ? state.naturalMask : 0])
        }
        // fn 3 with no flag's valid bit changes only the remap, so a diversion stays as it is; remapped to itself, a control does its own
        // action again. The mouse forgets it when it resets (spec x1B04), so the screen sends it again.
        for (control, action) in want.buttons.sorted(by: { $0.key < $1.key }) where sent.buttons[control] != action {
            do {
                try device.call(index(0x1B04), 3, [UInt8(control >> 8), UInt8(control & 0xFF), 0, UInt8(action >> 8), UInt8(action & 0xFF)])
            } catch GLiteError.hidpp { refused.append(OtherSettings.remap + control) }
        }
        // Read just before writing: Logi Options+ may have diverted the wheel since (bit 0). Only bit 2 changes. Bit 1 (high
        // resolution) makes Windows scroll many times too fast.
        try send(OtherSettings.invert) {
            let mode = try device.call(index(0x2121), 1)
            try device.call(index(0x2121), 2, [mode[0] & ~0x04 | (want[OtherSettings.invert] == 1 ? 0x04 : 0), mode[1], mode[2]])
        }
        try send(OtherSettings.thumb) {
            let now = try device.call(index(0x2150), 1)
            try device.call(index(0x2150), 2, [now[0], UInt8(want[OtherSettings.thumb]), 0])
        }
        try send(OtherSettings.mediaKeys) {
            try device.call(index(0x40A3), 1, [state.fnKeysHost, UInt8(want[OtherSettings.mediaKeys] & 0xFF), 0])
        }
        try send(OtherSettings.disabled) { try device.call(index(0x4521), 2, [UInt8(want[OtherSettings.disabled] & 0xFF)]) }
        // 0 in a byte leaves it, so only the ratchet changes, not how the crown reports.
        try send(OtherSettings.crown) { try device.call(index(0x4600), 2, [0, want[OtherSettings.crown] == 1 ? 2 : 1, 0, 0, 0]) }
        try send(OtherSettings.platform) {
            try device.call(index(0x4531), 3, [state.platformHost, UInt8(want[OtherSettings.platform] & 0xFF), 0])
        }
        let lightSettings = [OtherSettings.light, OtherSettings.auto, OtherSettings.level, OtherSettings.effect, OtherSettings.saver]
            + OtherSettings.delays
        if lightSettings.contains(where: { want[$0] >= 0 && want[$0] != sent[$0] }) {
            do {
                // The keyboard stores this write. Delays not picked go back as read; the level is sent only in mode 3, else 0, like
                // Solaar. Mode 2 can't be set (spec x1982 v3), so a keyboard in it is written back as automatic. Outside mode 3 the
                // stored level reads 0, which is off, so going to mode 3 without a level picked takes the one the screen shows, else
                // the level lit now (fn 2 byte 1). Not fn 2 first: in automatic it's the room's level, and the screen still shows the
                // one picked before (seen on an MX Mechanical Mini, 2026-11-26).
                let config = try device.call(index(0x1982), 0)
                let now = Int(config[1] >> 3 & 3)
                let picked = want[OtherSettings.level] >= 0 && want[OtherSettings.level] != sent[OtherSettings.level]
                let mode = want[OtherSettings.auto] == 1 ? 1 : want[OtherSettings.auto] == 0 || picked ? 3 : now == 2 ? 1 : now
                var options = config[1] & ~0x18 | UInt8(mode << 3)
                if want[OtherSettings.saver] >= 0 { options = options & ~0x04 | (want[OtherSettings.saver] == 1 ? 0x04 : 0) }
                // FF leaves the effect as it is.
                let effect = want[OtherSettings.effect] >= 0 && want[OtherSettings.effect] != sent[OtherSettings.effect]
                // Already in mode 3, a level not picked is the stored one, which the keyboard's own keys may have changed since.
                let fromLitNow = mode == 3 && !picked && now != 3 && want[OtherSettings.level] < 0
                let on = want[OtherSettings.light] >= 0 ? want[OtherSettings.light] == 1 : config[0] & 1 != 0
                var level = mode != 3 ? 0 : picked ? want[OtherSettings.level] : now == 3 ? Int(config[5])
                    : !fromLitNow ? want[OtherSettings.level] : Int(try device.call(index(0x1982), 2)[1])
                // A level the screen doesn't show that reads 0 (faded, or never set) would store the backlight off: the middle one.
                if fromLitNow && level == 0 { level = max(1, (state.levels - 1) / 2) }
                // Turned off, the MX Mechanical Mini reads its stored level as 0 (seen on one, 2026-11-26), so turning it on again kept
                // it dark: the level the screen shows instead, else the middle one.
                if mode == 3 && !picked && now == 3 && level == 0 && on && config[0] & 1 == 0 {
                    level = want[OtherSettings.level] > 0 ? want[OtherSettings.level] : max(1, (state.levels - 1) / 2)
                }
                var delays: [UInt8] = []
                for (index, setting) in OtherSettings.delays.enumerated() {
                    let units = want[setting] > 0 ? want[setting] / 5 : Int(config[6 + 2 * index]) | Int(config[7 + 2 * index]) << 8
                    delays += [UInt8(units & 0xFF), UInt8(units >> 8 & 0xFF)]
                }
                try device.call(index(0x1982), 1, [on ? 1 : 0, options, effect ? UInt8(want[OtherSettings.effect] & 0xFF) : 0xFF,
                                                   UInt8(level & 0xFF)] + delays + [0, 0])
            } catch GLiteError.hidpp { refused += lightSettings.filter { want[$0] >= 0 } }
        }
        return refused
    }

    static func switchTo(_ device: Hidpp, _ host: Int) throws {
        try device.sendWithoutReply(try device.featureIndex(0x1814), 1, [UInt8(host)])
    }

    // Keys an app like Logi Options+ diverted to itself (0x1B04) do nothing while it isn't running, until the device reconnects
    // (docs/mx-key-bindings.md). This gives them back: fn 3 with the valid bit (one above) of each diversion flag that's on (diverted
    // 0x01, persistently 0x04, raw XY 0x10, force raw XY 0x40) and the flag off, remap 0 (unchanged). It never diverts. Returns how many.
    static func releaseDiverted(_ device: Hidpp) throws -> Int {
        let feature = try device.featureIndex(0x1B04)
        let count = Int(try device.callUnlogged(feature, 0)[0])
        var released = 0
        for index in 0..<min(count, 48) {
            // A control the device refuses doesn't keep the others diverted.
            do {
                let info = try device.callUnlogged(feature, 1, [UInt8(index)])
                // Neither divertable (0x20, 0x40) nor raw XY (0x100, 0x200): nothing can have diverted it.
                if info[4] & 0x60 == 0 && info[8] & 0x03 == 0 { continue }
                let reporting = try device.callUnlogged(feature, 2, [info[0], info[1]])
                let clear = [0x01, 0x04, 0x10, 0x40].filter { Int(reporting[2]) & $0 != 0 }.reduce(0) { $0 + ($1 << 1) }
                if clear == 0 { continue }
                try device.call(feature, 3, [info[0], info[1], UInt8(clear), 0, 0])
                released += 1
            } catch GLiteError.hidpp {}
        }
        return released
    }

    // A crown diverted to software (0x4600 fn 1 b0 2) turns nothing without Logi Options+: 1 gives it back, 0 leaves the rest.
    static func releaseCrown(_ device: Hidpp) throws -> Bool {
        let crown = try device.featureIndex(0x4600)
        if try device.callUnlogged(crown, 1)[0] != 2 { return false }
        try device.call(crown, 2, [1, 0, 0, 0, 0])
        return true
    }

    // A gesture diverted to software (fn 3) does nothing without Logi Options+: fn 4 with its bit and 00 gives it back. Never diverts.
    // Returns the gestures given back.
    static func releaseGestures(_ device: Hidpp) throws -> [Int] {
        let feature = try device.featureIndex(0x6501)
        var released: [Int] = []
        for gesture in try gestures({ try device.callUnlogged(feature, 0, [$0, $1]) }) where gesture.divertIndex >= 0 {
            let offset = UInt8(gesture.divertIndex >> 3), mask = UInt8(1 << (gesture.divertIndex % 8))
            if try device.callUnlogged(feature, 3, [offset, 1, mask])[0] & mask == 0 { continue }
            try device.call(feature, 4, [offset, 1, mask, 0])
            released.append(gesture.id)
        }
        return released
    }

    // 0x1C00 (OpenLogi's persistent_remappable_action.rs; Solaar's Persistent Remappable Action): fn 1 b0 the keys, fn 2
    // `<index> <computer>` a key's control id, fn 3 `<control> <computer>` what it does: b3 the action (0 nothing, 1 a key, usage
    // page 7; 2 a mouse button; 7 a consumer code, usage page 12; 8 the keyboard's own function), b4–5 its code, b6 the modifiers
    // (bit 0 left Ctrl, 1 Shift, 2 Alt, 3 Windows, 4–7 the right ones), b7 bit 0 set once it's changed. fn 4 `<control> <computer>
    // <action> <code> <modifiers>` stores one, fn 5 `<control> <computer>` gives a key its own action back; both write the keyboard's
    // memory.

    // A key's fn 3 reply as a binding the rows show: Default when it does its own action, else 80 02 <modifiers> <usage> for a key,
    // 80 03 <code> for a consumer code, 80 01 <code> for a mouse button, 80 00 for nothing, and A0 <action> <code> for another action.
    static func keyBinding(_ action: [UInt8]) -> [UInt8] {
        if action[7] & 1 == 0 { return keyActions[0].bytes }
        switch action[3] {
        case 0: return [0x80, 0x00, 0, 0]
        case 1: return [0x80, 0x02, action[6], action[5]]
        // A button number (usage page 9), shown as the bit the G mice's bindings use.
        case 2:
            let button = Int(action[4]) << 8 | Int(action[5])
            let bit = button >= 1 && button <= 16 ? 1 << (button - 1) : 0
            return [0x80, 0x01, UInt8(bit >> 8), UInt8(bit & 0xFF)]
        case 7: return [0x80, 0x03, action[4], action[5]]
        default: return [0xA0, action[3], action[4], action[5]]
        }
    }

    // The fn 3 reply a binding stores, changed (b7 1); Default gives the key its own action back (b7 0).
    static func keyAction(_ state: State, _ control: Int, _ binding: [UInt8]) -> [UInt8] {
        var action: [UInt8] = [UInt8(control >> 8), UInt8(control & 0xFF), state.keysHost, 0, 0, 0, 0, 1]
        if binding[0] == 0xFF { action[7] = 0; return action }
        action[3] = binding[1] == 0x02 ? 1 : binding[1] == 0x03 ? 7 : binding[1] == 0x01 ? 2 : 0
        if action[3] == 1 { action[5] = binding[3]; action[6] = binding[2] }
        if action[3] == 7 { action[4] = binding[2]; action[5] = binding[3] }
        if action[3] == 2 {
            var bits = Int(binding[2]) << 8 | Int(binding[3]), button = 1
            while bits > 1 { bits >>= 1; button += 1 }
            action[5] = bits == 1 ? UInt8(button) : 0
        }
        return action
    }

    static func readKey(_ device: Hidpp, _ state: State, _ control: Int) throws -> [UInt8] {
        Array(try device.callUnlogged(try device.featureIndex(0x1C00), 3, [UInt8(control >> 8), UInt8(control & 0xFF), state.keysHost]).prefix(8))
    }

    // What each key does now, by control id in hex (a backup's names).
    static func readKeys(_ device: Hidpp, _ state: State) throws -> [String: [UInt8]?] {
        var keys: [String: [UInt8]?] = [:]
        for control in state.keys { keys[String(format: "%04X", control)] = try readKey(device, state, control) }
        return keys
    }

    // Stores want (a keyAction, or a backup's line) unless the key does it already: now is what readKeys read. Returns whether it wrote.
    @discardableResult
    static func storeKey(_ device: Hidpp, _ state: State, _ control: Int, _ want: [UInt8], _ now: [UInt8]?) throws -> Bool {
        let changed = want[7] & 1 != 0
        if let now = now, now[7] & 1 == want[7] & 1 && (!changed || now[3..<7] == want[3..<7]) { return false }
        let feature = try device.featureIndex(0x1C00)
        if !changed { try device.call(feature, 5, [UInt8(control >> 8), UInt8(control & 0xFF), state.keysHost]) }
        else { try device.call(feature, 4, [UInt8(control >> 8), UInt8(control & 0xFF), state.keysHost, want[3], want[4], want[5], want[6]]) }
        return true
    }

    // Keeps only what this device has, in its ranges, so a preset or remembered setting from elsewhere can't send something it lacks.
    static func keepSupported(_ over: OtherSettings, _ state: State) -> OtherSettings {
        var limited = OtherSettings()
        for setting in 0..<OtherSettings.count {
            var value = over[setting]
            if value < 0 || state.set[setting] < 0 { continue }
            switch setting {
            case OtherSettings.bright: value = min(state.brightMax, value)
            case OtherSettings.dpi: value = state.dpis[nearest(state.dpis, value)]
            case OtherSettings.shift: if value > 50 && value != 255 { value = -1 }
            case OtherSettings.level: value = min(state.levels - 1, value)
            case OtherSettings.effect: if value > 15 || state.effects >> value & 1 == 0 { value = -1 }
            case OtherSettings.disabled: value &= state.disableable
            case OtherSettings.platform: if value >= state.platformNames.count { value = -1 }
            // Up to 2 hours (Solaar's note on the spec), in steps of 5 s.
            case OtherSettings.away, OtherSettings.near, OtherSettings.powered: value = max(5, min(7200, value / 5 * 5))
            default: value = value == 1 ? 1 : 0
            }
            if value < 0 { continue }
            limited[setting] = value
        }
        for (control, action) in over.buttons where state.set.buttons[control] != nil && state.actionsOf(control).contains(action) {
            limited.buttons[control] = action
        }
        return limited
    }

    static func nearest(_ list: [Int], _ value: Int) -> Int {
        var best = 0
        for index in 1..<max(1, list.count) where abs(list[index] - value) < abs(list[best] - value) { best = index }
        return best
    }
}
