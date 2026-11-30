import AppKit

// A row per button or G key with what it does (app/Buttons.cs, ButtonRows), for the mice's Bindings view and the keyboards' G keys:
// the actions' list, a binding the list lacks shown by its name first, and Keystroke… recording the next keys pressed in the window,
// with Ctrl, Shift, Alt (Option) and Win (Command); Esc cancels. A row each (Rows), the hint above them, for a section of its own.
final class ButtonRows: NSStackView {
    private let hint = Ui.hint("")
    private let hintHolder = NSView()
    private let actions: [ButtonAction]
    private var popups: [NSPopUpButton] = [], rows: [RowView] = [], described: [Bool] = []
    private var names: [String] = [], bindings: [[UInt8]?] = [], editable = false, pressed = -1, note = ""
    private var keyMonitor: Any?
    private(set) var recording = -1
    var assigned: ((Int, [UInt8]) -> Void)?

    init(actions: [ButtonAction]) {
        self.actions = actions
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 0
        hint.translatesAutoresizingMaskIntoConstraints = false
        hintHolder.addSubview(hint)
        NSLayoutConstraint.activate([
            hint.topAnchor.constraint(equalTo: hintHolder.topAnchor, constant: 14),
            hint.bottomAnchor.constraint(equalTo: hintHolder.bottomAnchor, constant: -10),
            hint.leadingAnchor.constraint(equalTo: hintHolder.leadingAnchor, constant: Rows.inset),
            hint.trailingAnchor.constraint(equalTo: hintHolder.trailingAnchor, constant: -Rows.inset),
        ])
        addArrangedSubview(hintHolder)
        hintHolder.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
    }

    required init?(coder: NSCoder) { fatalError() }

    // pressed: the row shown in bold (the mouse's button spy); note: the hint while nothing is recorded.
    func show(names newNames: [String], bindings newBindings: [[UInt8]?], editable canEdit: Bool, pressed pressedRow: Int = -1, note text: String = "") {
        names = newNames; bindings = newBindings; editable = canEdit; pressed = pressedRow; note = text
        if recording >= names.count || !editable { stopRecording() }
        let count = names.count
        if popups.count != count {
            for row in rows { row.removeFromSuperview() }
            popups = (0..<count).map { index in
                let popup = NSPopUpButton()
                popup.tag = index
                popup.target = self
                popup.action = #selector(picked)
                popup.widthAnchor.constraint(equalToConstant: Rows.controlWidth).isActive = true
                return popup
            }
            rows = (0..<count).map { Rows.row(names[$0], "", popups[$0]) }
            for row in rows {
                addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
            }
            described = [Bool](repeating: false, count: count)
        }
        for index in 0..<count {
            let binding = index < bindings.count ? bindings[index] : nil
            let action = Bindings.find(actions, binding)
            let popup = popups[index]
            popup.removeAllItems()
            described[index] = action < 0
            if action < 0 { popup.addItem(withTitle: Bindings.describe(binding)) }
            popup.addItems(withTitles: actions.map { $0.name } + ["Keystroke…"])
            popup.selectItem(at: action < 0 ? 0 : action)
            popup.isEnabled = editable && recording < 0
            rows[index].title.stringValue = names[index]
            rows[index].title.textColor = index == pressed ? .controlAccentColor : .labelColor
            rows[index].title.font = .systemFont(ofSize: NSFont.systemFontSize, weight: index == pressed ? .bold : .regular)
        }
        hint.stringValue = recording >= 0 ? "Press the keys for \(names[recording]), or Esc to cancel." : note
        hintHolder.isHidden = hint.stringValue.isEmpty
    }

    private func redraw() { show(names: names, bindings: bindings, editable: editable, pressed: pressed, note: note) }

    @objc private func picked(_ sender: NSPopUpButton) {
        let row = sender.tag
        let index = sender.indexOfSelectedItem - (described[row] ? 1 : 0)
        if index < 0 { return }
        if index >= actions.count { startRecording(row); return }
        assigned?(row, actions[index].bytes)
    }

    private func startRecording(_ row: Int) {
        stopRecording()
        recording = row
        redraw()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self, self.recording >= 0 else { return event }
            if event.keyCode == 0x35 { self.stopRecording(); self.redraw(); return nil }
            guard let usage = KeyPresses.usages[Int(event.keyCode)] else { return nil }
            let flags = event.modifierFlags
            let modifiers = (flags.contains(.control) ? 1 : 0) | (flags.contains(.shift) ? 2 : 0) | (flags.contains(.option) ? 4 : 0)
                | (flags.contains(.command) ? 8 : 0)
            let row = self.recording
            self.stopRecording()
            self.assigned?(row, Bindings.key(modifiers, usage))
            self.redraw()
            return nil
        }
    }

    func stopRecording() {
        if let monitor = keyMonitor { NSEvent.removeMonitor(monitor) }
        keyMonitor = nil
        recording = -1
    }
}

// Sends a binding as input, for keys the device can't act on itself (the G510's and G19's G keys; app/Buttons.cs, BindingInput): down
// when the key goes down, up when it comes up. Clicks, keystrokes (with Ctrl, Shift, Alt as Option and Win as Command) and the media
// keys; anything else does nothing (acts is false). Posting needs the Accessibility permission: without it macOS drops the events.
enum BindingInput {
    // In the events' source user data, so FunctionKeyGuard lets G-Lite's own keys pass.
    static let marker: Int64 = 0x474C
    // Ctrl, Shift, Alt and Win (the binding's modifier bits; the right-hand ones are bits 4 to 7) as kVK_ codes and flags.
    private static let modifierKeys: [CGKeyCode] = [0x3B, 0x38, 0x3A, 0x37]
    private static let modifierFlags: [CGEventFlags] = [.maskControl, .maskShift, .maskAlternate, .maskCommand]
    // The media keys' consumer usages and their NX_KEYTYPE codes: play, next, previous, volume up and down, mute.
    private static let mediaKeys: [Int: Int] = [0xCD: 16, 0xB5: 17, 0xB6: 18, 0xE9: 0, 0xEA: 1, 0xE2: 7]
    private static let keyCodes = Dictionary(KeyPresses.usages.map { ($0.value, $0.key) }, uniquingKeysWith: { first, _ in first })

    static func acts(_ binding: [UInt8]?) -> Bool {
        guard let binding = binding, binding.count >= 4, binding[0] == 0x80 else { return false }
        if binding[1] == 0x01 { return binding[3] & 0x1F != 0 }
        if binding[1] == 0x02 { return keyCodes[Int(binding[3])] != nil || (binding[3] == 0 && binding[2] != 0) }
        return binding[1] == 0x03 && mediaKeys[Int(binding[2]) << 8 | Int(binding[3])] != nil
    }

    // Whether macOS lets G-Lite post events; prompt asks for the permission (System Settings opens on it).
    static func allowed(prompt: Bool) -> Bool {
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary)
    }

    static func press(_ binding: [UInt8]) { send(binding, down: true) }

    static func release(_ binding: [UInt8]) { send(binding, down: false) }

    private static func send(_ binding: [UInt8], down: Bool) {
        guard acts(binding) else { return }
        let source = CGEventSource(stateID: .hidSystemState)
        source?.userData = marker
        if binding[1] == 0x01 {
            let location = CGEvent(source: nil)?.location ?? .zero
            for bit in 0..<5 where binding[3] >> bit & 1 != 0 {
                // Left, right and middle, then Back and Forward as buttons 3 and 4.
                let type: CGEventType = bit == 0 ? (down ? .leftMouseDown : .leftMouseUp) : bit == 1 ? (down ? .rightMouseDown : .rightMouseUp)
                    : (down ? .otherMouseDown : .otherMouseUp)
                let button = CGMouseButton(rawValue: UInt32(bit)) ?? .left
                let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: location, mouseButton: button)
                event?.setIntegerValueField(.mouseEventButtonNumber, value: Int64(button.rawValue))
                event?.post(tap: .cghidEventTap)
            }
        } else if binding[1] == 0x02 {
            let bits = Int(binding[2] | binding[2] >> 4)
            let held = (0..<4).filter { bits >> $0 & 1 != 0 }
            var keys = held.map { (modifierKeys[$0], $0) as (CGKeyCode, Int?) }
            if let code = keyCodes[Int(binding[3])] { keys.append((CGKeyCode(code), nil)) }
            if !down { keys.reverse() }
            // Each key carries the modifiers held with it, so an app reads Ctrl + C and not a C.
            var flags = CGEventFlags(rawValue: down ? 0 : held.reduce(0) { $0 | modifierFlags[$1].rawValue })
            for (code, modifier) in keys {
                if let modifier = modifier { if down { flags.insert(modifierFlags[modifier]) } else { flags.remove(modifierFlags[modifier]) } }
                let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
                event?.flags = flags
                event?.post(tap: .cghidEventTap)
            }
        } else if let key = mediaKeys[Int(binding[2]) << 8 | Int(binding[3])] {
            // A system-defined event of subtype 8, the way the media keys of a Mac keyboard come.
            let state = down ? 0xA : 0xB
            let event = NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state << 8)),
                                           timestamp: 0, windowNumber: 0, context: nil, subtype: 8, data1: key << 16 | state << 8, data2: -1)
            event?.cgEvent?.post(tap: .cghidEventTap)
        }
    }
}
