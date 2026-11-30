import AppKit

// The screen for Logitech devices that aren't G devices (app/OtherDevicePage.cs): a section of rows per feature the device has, sent
// live; Easy-Switch is left out with one computer.
// current is on the screen, sent is on the device, stored is what was read at load, and remembered holds only what the user changed:
// it's kept as device.<device> and sent again at each load.
final class OtherPage: DevicePage {
    private var current = OtherSettings(), stored: OtherSettings?, sent = OtherSettings()
    private var remembered: OtherSettings, rememberedAtLoad: OtherSettings
    private var state: OtherDevice.State?
    private var refreshing = false, dirty = false, sequence = 0
    private var debounce: Timer?

    private var bright: NSSlider?, dpi: NSSlider?, shift: NSSlider?, level: NSSlider?
    private var brightValue = Ui.value(), dpiValue = Ui.value(), shiftValue = Ui.value(), levelValue = Ui.value()
    private var shiftRow: RowView?, autoRow: RowView?, levelRow: RowView?, delayRows: [RowView] = []
    private var effectRow: RowView?, saverRow: RowView?, mediaKeysRow: RowView?, disableRows: [RowView?] = []
    private var shiftOn: NSSwitch?, invert: NSSwitch?, thumb: NSSwitch?, light: NSSwitch?, auto: NSSwitch?, saver: NSSwitch?, mediaKeys: NSSwitch?
    private var disableToggles: [NSSwitch?] = []
    private var delays: [NSPopUpButton] = []
    private let effect = NSPopUpButton()
    private var keysSection: NSView?
    // An MX keyboard's picture, showing its backlight (OtherDevice.picture); the ISO one once 0x4540 says so.
    private lazy var picture: KeyPicture? = OtherDevice.picture(device).flatMap(KeyLayout.load).map(KeyPicture.init)
    private lazy var isoModel = OtherDevice.picture(device).flatMap(KeyLayout.load)?.iso()
    private lazy var backlightPicture = picture.map(BacklightPicture.init)
    private var isoShown = false, pageShown = false
    // Keys a stopped Logi Options+ left diverted are given back at the first read; what came of it shows on the status line.
    private var releasePending = false, releasedNote: String?
    // Set by an Easy-Switch, so the device's return reads it again.
    private var switched = false
    private var hosts: NSSegmentedControl?, hostsBox: NSView?
    private let revert = NSButton(title: "Revert", target: nil, action: nil)
    private var wheelMode: NSSegmentedControl?, wheelModeRow: RowView?
    private var natural: NSSwitch?, naturalRow: RowView?, thumbRow: RowView?, thumbSection: NSView?
    private var crown: NSSegmentedControl?, crownSection: NSView?
    private var platform: NSSegmentedControl?, platformRow: RowView?
    // The Bindings view: the mouse's buttons (0x1B04) or the keyboard's keys (0x1C00), as on the G mice; Settings is the rest.
    private lazy var viewPick = NSSegmentedControl(labels: ["Settings", "Bindings"], trackingMode: .selectOne, target: self,
                                                   action: #selector(viewPicked))
    private var showingBindings = false
    private var settingsGroup: NSView?, bindingsGroup: NSView?
    // A row for each of the mouse's buttons that can be remapped, filled once it's read.
    private static let maxButtons = 8
    private var buttonPopups: [NSPopUpButton] = [], buttonRows: [RowView] = [], buttonsSection: NSView?
    private var keyAssignments: ButtonRows?, keyAssignmentsSection: NSView?
    private var storingKeys = false
    private let backups = NSButton(title: "Backups", target: nil, action: nil)
    // Loads queued and not yet read: a scan while one is queued needs no other.
    private var loadsQueued = 0
    // Shown once the next load is read (what a restore came to).
    private var loadNote: String?
    private var hasBindings: Bool { device.has(0x1C00) || (device.has(0x1B04) && device.kind == "mouse") }

    private var rememberedKey: String { "device." + device.settingsKey }
    private var noun: String { device.kind == "mouse" || device.kind == "keyboard" ? device.kind : "device" }

    override init(device: FoundDevice, hidpp: (() throws -> Hidpp)? = nil) {
        remembered = OtherSettings.fromText(Settings.get("device." + device.settingsKey))
        rememberedAtLoad = remembered
        super.init(device: device, hidpp: hidpp)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        var sections: [NSView] = []
        if device.has(0x8040) { sections.append(brightnessSection()) }
        if device.has(0x2201) { sections.append(pointerSection()) }
        if device.has(0x2110) || device.has(0x2111) || device.has(0x2121) { sections.append(wheelSection()) }
        if device.has(0x2150) || (device.has(0x6501) && device.kind == "mouse") {
            let section = thumbSectionView(); thumbSection = section; sections.append(section)
        }
        if device.has(0x1982) { sections.append(backlightSection()) }
        if device.has(0x4600) { let section = crownSectionView(); crownSection = section; sections.append(section) }
        if device.has(0x40A3) || device.has(0x4521) || device.has(0x4531) {
            let section = keysSectionView(); keysSection = section; sections.append(section)
        }
        if device.has(0x1814) { let section = easySwitchSection(); hostsBox = section; sections.append(section) }
        var bindingSections: [NSView] = []
        if device.has(0x1B04) && device.kind == "mouse" { let section = buttonsSectionView(); buttonsSection = section; bindingSections.append(section) }
        if device.has(0x1C00) {
            let rows = ButtonRows(actions: OtherDevice.keyActions)
            rows.assigned = { [weak self] row, binding in self?.assignKey(row, binding) }
            keyAssignments = rows
            let section = Rows.section("Keys", [rows])
            keyAssignmentsSection = section
            bindingSections.append(section)
            backups.target = self
            backups.action = #selector(showBackups)
        }
        releasePending = device.has(0x1B04)
        revert.target = self
        revert.action = #selector(revertClicked)
        if hasBindings {
            settingsGroup = OtherPage.group(sections)
            bindingsGroup = OtherPage.group(bindingSections)
            sections = [settingsGroup!, bindingsGroup!]
        }
        view = Rows.page(header: header, sticky: picture, sections: sections, status: status,
                         buttons: device.has(0x1C00) ? [backups, revert] : [revert])
        header.show(device)
        refresh()
        load()
    }

    // ---- sections ----

    // A view's sections, stacked as the page stacks them, so the view picker shows one group or the other.
    private static func group(_ sections: [NSView]) -> NSView {
        let stack = NSStackView(views: sections)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 20
        for section in sections { section.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        return stack
    }

    override var headerAccessory: NSView? { hasBindings ? viewPick : nil }

    @objc private func viewPicked() {
        showingBindings = viewPick.selectedSegment == 1
        keyAssignments?.stopRecording()
        refresh()
    }

    // For --snapshot.
    func showBindings() { showingBindings = true; refresh() }

    private func brightnessSection() -> NSView {
        let slider = Ui.slider(self, #selector(brightChanged))
        bright = slider
        return Rows.section(device.kind == "device" ? "Screens" : "Brightness", [
            Rows.row("Brightness", device.kind == "device" ? "Key screens; Logi Options+ may set it again"
                     : "Logi Options+ may set it again", Rows.slider(slider, brightValue))])
    }

    private func pointerSection() -> NSView {
        let slider = Ui.slider(self, #selector(dpiChanged))
        dpi = slider
        return Rows.section("Pointer", [Rows.row("Speed", "", Rows.slider(slider, dpiValue))])
    }

    private func wheelSection() -> NSView {
        var rows: [NSView] = []
        if device.has(0x2110) || device.has(0x2111) {
            let picker = NSSegmentedControl(labels: ["Ratchet", "Free spin"], trackingMode: .selectOne, target: self, action: #selector(wheelModePicked))
            picker.setAccessibilityLabel("Wheel mode")
            wheelMode = picker
            wheelModeRow = Rows.row("Mode", "The mode shift button switches it too", picker)
            rows.append(wheelModeRow!)
            let toggle = Ui.toggle(self, #selector(shiftToggled))
            shiftOn = toggle
            rows.append(Rows.row("SmartShift", "Ratchet to free spin when you scroll fast", toggle))
            let slider = Ui.slider(self, #selector(shiftChanged))
            slider.maxValue = 49
            shift = slider
            let row = Rows.row("Switch to free spin at", "Turns a second", Rows.slider(slider, shiftValue))
            shiftRow = row
            rows.append(row)
        }
        if device.has(0x2121) {
            let toggle = Ui.toggle(self, #selector(invertToggled))
            invert = toggle
            rows.append(Rows.row("Invert scrolling", "", toggle))
        }
        return Rows.section("Scroll wheel", rows)
    }

    // 0x2150's invert (the MX Master 3S), or 0x6501's natural scrolling (the MX Master, whose thumb wheel is a gesture).
    private func thumbSectionView() -> NSView {
        var rows: [NSView] = []
        if device.has(0x2150) {
            let toggle = Ui.toggle(self, #selector(thumbToggled))
            thumb = toggle
            thumbRow = Rows.row("Invert", "", toggle)
            rows.append(thumbRow!)
        }
        if device.has(0x6501) {
            let toggle = Ui.toggle(self, #selector(naturalToggled))
            natural = toggle
            naturalRow = Rows.row("Natural scrolling", "Turns its direction around", toggle)
            rows.append(naturalRow!)
        }
        return Rows.section("Thumb wheel", rows)
    }

    // What each button does, among the buttons the mouse lets it take the action of (0x1B04's groups). Done by the mouse, not by
    // software, so only these.
    private func buttonsSectionView() -> NSView {
        for index in 0..<OtherPage.maxButtons {
            let popup = NSPopUpButton()
            popup.tag = index
            popup.target = self
            popup.action = #selector(buttonPicked)
            popup.widthAnchor.constraint(equalToConstant: Rows.controlWidth).isActive = true
            buttonPopups.append(popup)
            buttonRows.append(Rows.row("", index == 0 ? "Sent again each time the mouse connects" : "", popup))
        }
        return Rows.section("Buttons", buttonRows)
    }

    private var remappableButtons: [Int] {
        guard let state = state else { return [] }
        return Array(state.buttons.map { $0.id }.filter { current.buttons[$0] != nil }.prefix(OtherPage.maxButtons))
    }

    // Logi Options+'s Crown mode; what a turn does, Options+ decides on the computer.
    private func crownSectionView() -> NSView {
        let picker = NSSegmentedControl(labels: ["Ratchet", "Free spin"], trackingMode: .selectOne, target: self, action: #selector(crownPicked))
        picker.setAccessibilityLabel("Crown mode")
        crown = picker
        return Rows.section("Crown", [Rows.row("Mode", "", picker)])
    }

    private func backlightSection() -> NSView {
        let lightToggle = Ui.toggle(self, #selector(lightToggled)), autoToggle = Ui.toggle(self, #selector(autoToggled))
        light = lightToggle
        auto = autoToggle
        let slider = Ui.slider(self, #selector(levelChanged))
        level = slider
        // Plugged in, the MX Keys S's hand sensor seems off: turned on, it stays dark until a key is pressed. On battery it lights at
        // once (an owner, 2026-11).
        var rows: [NSView] = [Rows.row("Backlight", "Plugged in, lights up at the next key", lightToggle)]
        autoRow = Rows.row("Automatic", "Follows the room's light", autoToggle)
        levelRow = Rows.row("Level", "When not automatic", Rows.slider(slider, levelValue))
        effect.target = self; effect.action = #selector(effectPicked)
        effect.widthAnchor.constraint(equalToConstant: Rows.controlWidth).isActive = true
        effectRow = Rows.row("Effect", "Fn and the light key switch it too", effect)
        rows += [autoRow!, levelRow!, effectRow!]
                for (index, name) in ["Hands away", "Hands near", "Plugged in"].enumerated() {
            let popup = NSPopUpButton()
            popup.tag = index
            popup.target = self
            popup.action = #selector(delayPicked)
            popup.widthAnchor.constraint(equalToConstant: Rows.controlWidth).isActive = true
            popup.setAccessibilityLabel("Fades after, " + name.lowercased())
            delays.append(popup)
            let row = Rows.row(name, "Fades after", popup)
            delayRows.append(row)
            rows.append(row)
        }
        let saverToggle = Ui.toggle(self, #selector(saverToggled))
        saver = saverToggle
        saverRow = Rows.row("Battery saving", "Backlight off below 10%", saverToggle)
        rows.append(saverRow!)
        return Rows.section("Backlight", rows)
    }

    private func keysSectionView() -> NSView {
        var rows: [NSView] = []
        if device.has(0x4531) {
            let picker = NSSegmentedControl(labels: ["Windows", "macOS"], trackingMode: .selectOne, target: self, action: #selector(platformPicked))
            picker.setAccessibilityLabel("Layout")
            platform = picker
            platformRow = Rows.row("Layout", "For this computer", picker)
            rows.append(platformRow!)
        }
        if device.has(0x40A3) {
            let toggle = Ui.toggle(self, #selector(mediaKeysToggled))
            mediaKeys = toggle
            mediaKeysRow = Rows.row("F1–F12 as media keys", "Fn and Esc switch it too", toggle)
            rows.append(mediaKeysRow!)
        }
        if device.has(0x4521) {
            for (index, name) in OtherDevice.disableNames.enumerated() {
                let toggle = Ui.toggle(self, #selector(disableToggled))
                toggle.tag = index
                toggle.setAccessibilityLabel("Disable " + name)
                let row = Rows.row("Disable " + name, "", toggle)
                disableToggles.append(toggle)
                disableRows.append(row)
                rows.append(row)
            }
        }
        return Rows.section("Keys", rows)
    }

    private var effectChoices: [Int] { OtherDevice.effectIds.filter { id in state.map { $0.effects >> id & 1 != 0 } ?? true } }

    // The keyboard's own numbers, as Logi Options+ shows them: 0 is off (an MX Mechanical Mini, 2026-11-26).
    static func levelText(_ value: Int, _ levels: Int) -> String { "\(value) of \(levels - 1)" }

    override func viewWillAppear() { super.viewWillAppear(); pageShown = true; refresh() }
    override func viewDidDisappear() { super.viewDidDisappear(); pageShown = false; refresh() }

    // After an Easy-Switch, the device's return (a scan that finds it again) reads it again; and buttons remapped here, which the
    // mouse forgets when it resets, are sent again each time it connects (a scan follows the receiver's notice), unless a load is
    // queued already.
    override func scanned() {
        if switched || (!remembered.buttons.isEmpty && state != nil && loadsQueued == 0) { switched = false; load() }
    }

    private func easySwitchSection() -> NSView {
        let picker = NSSegmentedControl(labels: ["1", "2", "3"], trackingMode: .selectOne, target: self, action: #selector(hostPicked))
        hosts = picker
        return Rows.section("Easy-Switch", [Rows.row("Computer", "Switching sends the \(noun) there", picker)])
    }

    // ---- changes ----

    @objc private func brightChanged() { change(OtherSettings.bright, bright!.integerValue) }
    @objc private func dpiChanged() {
        if let state = state, dpi!.integerValue < state.dpis.count { change(OtherSettings.dpi, state.dpis[dpi!.integerValue]) }
    }
    @objc private func shiftToggled() { change(OtherSettings.shift, shiftOn!.state == .on ? shift!.integerValue + 1 : 255) }
    @objc private func shiftChanged() { change(OtherSettings.shift, shift!.integerValue + 1) }
    @objc private func invertToggled() { change(OtherSettings.invert, invert!.state == .on ? 1 : 0) }
    @objc private func thumbToggled() { change(OtherSettings.thumb, thumb!.state == .on ? 1 : 0) }
    @objc private func naturalToggled() { change(OtherSettings.natural, natural!.state == .on ? 1 : 0) }
    @objc private func wheelModePicked() { change(OtherSettings.wheelMode, wheelMode!.selectedSegment == 0 ? 1 : 0) }
    @objc private func crownPicked() { change(OtherSettings.crown, crown!.selectedSegment == 0 ? 1 : 0) }
    @objc private func platformPicked() { if platform!.selectedSegment >= 0 { change(OtherSettings.platform, platform!.selectedSegment) } }
    @objc private func buttonPicked(_ sender: NSPopUpButton) {
        let buttons = remappableButtons
        guard let state = state, sender.tag < buttons.count, !refreshing, current.buttons[buttons[sender.tag]] != nil else { return }
        let control = buttons[sender.tag], actions = state.actionsOf(control)
        guard sender.indexOfSelectedItem >= 0 && sender.indexOfSelectedItem < actions.count else { return }
        let action = actions[sender.indexOfSelectedItem]
        current.buttons[control] = action
        remembered.buttons[control] = action == control ? nil : action
        releasedNote = nil
        changed()
    }
    @objc private func lightToggled() { change(OtherSettings.light, light!.state == .on ? 1 : 0) }
    @objc private func autoToggled() { change(OtherSettings.auto, auto!.state == .on ? 1 : 0) }
    @objc private func effectPicked() {
        let choices = effectChoices
        if effect.indexOfSelectedItem >= 0 && effect.indexOfSelectedItem < choices.count { change(OtherSettings.effect, choices[effect.indexOfSelectedItem]) }
    }
    @objc private func saverToggled() { change(OtherSettings.saver, saver!.state == .on ? 1 : 0) }
    @objc private func mediaKeysToggled() { change(OtherSettings.mediaKeys, mediaKeys!.state == .on ? 1 : 0) }
    @objc private func disableToggled(_ sender: NSSwitch) {
        let bit = OtherDevice.disableBits[sender.tag]
        change(OtherSettings.disabled, sender.state == .on ? current[OtherSettings.disabled] | bit : current[OtherSettings.disabled] & ~bit)
    }
    @objc private func levelChanged() { change(OtherSettings.level, level!.integerValue) }
    @objc private func delayPicked(_ sender: NSPopUpButton) {
        let setting = OtherSettings.delays[sender.tag]
        change(setting, OtherPage.delayChoices(current[setting])[sender.indexOfSelectedItem])
    }

    private func change(_ setting: Int, _ value: Int) {
        if refreshing || state == nil || current[setting] < 0 { return }
        current[setting] = value
        if OtherPage.remembers(setting) { remembered[setting] = value }
        releasedNote = nil
        changed()
    }

    private func changed() {
        dirty = true
        sequence += 1
        edited()
        refresh()
        showApplied()
        // While a slider moves, sent at most every 120 ms rather than once it stops.
        if debounce == nil {
            debounce = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: false) { [weak self] _ in
                self?.debounce = nil
                self?.send()
            }
        }
    }

    // The keyboard keeps these and changes them with its own keys (Fn and Esc, Fn and the light key), and the mouse its wheel mode
    // with its button: sent again at each load, they would undo a change made there.
    static func remembers(_ setting: Int) -> Bool {
        ![OtherSettings.effect, OtherSettings.mediaKeys, OtherSettings.platform, OtherSettings.wheelMode].contains(setting)
    }

    private func showApplied() { status.show(state != nil && dirty ? "Applied to the \(noun)." : releasedNote ?? "") }

    @objc private func hostPicked() {
        guard let state = state, let hosts = hosts else { return }
        let host = hosts.selectedSegment
        hosts.selectedSegment = state.host
        if host == state.host || host < 0 { return }
        if !state.paired[host] {
            status.show("Nothing is paired on computer \(host + 1) yet. Pair it with the Easy-Switch button first.")
            return
        }
        let alert = NSAlert()
        alert.messageText = "Switch the \(noun) to \(state.names[host] ?? "computer \(host + 1)")?"
        alert.informativeText = "It leaves this Mac until you switch back"
            + (state.pairedKnown ? "." : ". If nothing is paired there, press its Easy-Switch button to come back.")
        alert.addButton(withTitle: "Switch")
        alert.addButton(withTitle: "Cancel")
        guard let window = view.window else { return }
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            self.logAction("Switch to computer \(host + 1)")
            self.run({ try OtherDevice.switchTo($0, host) }, done: {
                // The picker shows where the device is now, until it comes back (scanned) or is read again.
                self.switched = true
                self.state?.host = host
                self.hosts?.selectedSegment = host
                self.status.show("Switched to computer \(host + 1). Press the Easy-Switch button to come back.")
            })
        }
    }

    override func presetText() -> String? { current.toText() }

    // Only what this device has, in its ranges; what the preset changes is remembered, as a change made by hand (app/OtherDevicePage.cs).
    override func applyPreset(_ text: String) {
        guard let state = state else { return }
        let preset = OtherDevice.keepSupported(OtherSettings.fromText(text), state)
        for setting in 0..<OtherSettings.count where preset[setting] >= 0 && preset[setting] != current[setting] && OtherPage.remembers(setting) {
            remembered[setting] = preset[setting]
        }
        for (control, action) in preset.buttons { remembered.buttons[control] = control == action ? nil : action }
        current.merge(preset)
        changed()
    }

    override func revertWithoutPreset() { backToLoad() }

    @objc private func revertClicked() {
        if revertToPreset() { return }
        backToLoad()
    }

    private func backToLoad() {
        guard let stored = stored else { return }
        current = stored
        remembered = rememberedAtLoad
        changed()
        dirty = false
        showApplied()
        refresh()
    }

    // ---- the keyboard's keys (0x1C00) ----
    // Stored on the keyboard for this computer, so neither remembered nor sent again; a key Logi Options+ takes over (0x1B04) does
    // what Options+ says instead (OpenLogi's notes).

    private var backupId: String { device.settingsKey }

    // Each key is stored at once, after a backup of them all (Backups skips one that matches the last).
    private func assignKey(_ row: Int, _ binding: [UInt8]) {
        guard !refreshing, !storingKeys, let at = state, row < at.keys.count else { return }
        let control = at.keys[row]
        let want = OtherDevice.keyAction(at, control, binding), previous = at.assigned[row]
        let picked = Bindings.find(OtherDevice.keyActions, binding)
        logAction(OtherDevice.buttonName(control) + ": " + (picked >= 0 ? OtherDevice.keyActions[picked].name : Bindings.describe(binding)))
        storingKeys = true
        state?.assigned[row] = want
        refresh()
        status.show("Storing on the keyboard…")
        var readBack: [UInt8]?
        run({ device in
            do {
                let now = try OtherDevice.readKeys(device, at)
                try Backups.save(self.backupId, data: now, who: self.device.shortName)
                try OtherDevice.storeKey(device, at, control, want, now[String(format: "%04X", control)] ?? nil)
                readBack = try OtherDevice.readKey(device, at, control)
            } catch {
                DispatchQueue.main.async { self.storingKeys = false; self.setAssigned(control, previous); self.refresh() }
                throw error
            }
        }, done: {
            self.storingKeys = false
            if let readBack = readBack { self.setAssigned(control, readBack) }
            self.refresh()
            self.status.show("Stored on the keyboard.")
        })
    }

    // In the state shown now: a load queued before the write may have replaced the one the write started from.
    private func setAssigned(_ control: Int, _ action: [UInt8]) {
        if let index = state?.keys.firstIndex(of: control) { state?.assigned[index] = action }
    }

    @objc private func showBackups() {
        let ready = state.map { !$0.keys.isEmpty } == true && !storingKeys
        let menu = NSMenu()
        let factory = menu.addItem(withTitle: "Restore the factory key assignments", action: ready ? #selector(restoreFactory) : nil, keyEquivalent: "")
        factory.target = self
        factory.isEnabled = ready
        menu.addItem(.separator())
        let entries = Backups.list(backupId)
        if entries.isEmpty {
            menu.addItem(withTitle: "No backups yet: one is made before each change", action: nil, keyEquivalent: "").isEnabled = false
        }
        for (index, entry) in entries.enumerated() {
            let changed = entry.data.values.filter { action in action.map { $0.count >= 8 && $0[7] & 1 != 0 } ?? false }.count
            let usable = ready && state!.keys.allSatisfy { (entry.data[String(format: "%04X", $0)] ?? nil).map { $0.count >= 8 } ?? false }
            let text = changed == 0 ? "every key its own" : "\(changed) " + (changed == 1 ? "key changed" : "keys changed")
            let item = NSMenuItem(title: DateFormatter.localizedString(from: entry.when, dateStyle: .medium, timeStyle: .short) + ": " + text
                                  + (entry.first ? " (the first)" : ""), action: usable ? #selector(restoreBackup) : nil, keyEquivalent: "")
            item.tag = index
            item.target = self
            item.isEnabled = usable
            menu.addItem(item)
        }
        menu.autoenablesItems = false
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: backups.bounds.height + 4), in: backups)
    }

    @objc private func restoreFactory() { confirmRestore("Restore the factory key assignments?") { self.restoreKeys(nil, "the factory key assignments") } }

    @objc private func restoreBackup(_ sender: NSMenuItem) {
        let entries = Backups.list(backupId)
        guard sender.tag < entries.count else { return }
        let entry = entries[sender.tag]
        let when = DateFormatter.localizedString(from: entry.when, dateStyle: .medium, timeStyle: .short)
        confirmRestore("Restore this backup?") { self.restoreKeys(entry, "the backup from \(when)") }
    }

    private func confirmRestore(_ question: String, _ then: @escaping () -> Void) {
        let alert = NSAlert()
        alert.messageText = question
        alert.informativeText = "The keyboard's key assignments are backed up first."
        alert.addButton(withTitle: "Restore")
        alert.addButton(withTitle: "Cancel")
        guard let window = view.window else { return }
        alert.beginSheetModal(for: window) { if $0 == .alertFirstButtonReturn { then() } }
    }

    // A nil backup gives each key its own action back. The rows are off while it runs; stopped partway, the keyboard is read again,
    // since some keys may be restored already.
    private func restoreKeys(_ entry: Backups.Entry?, _ what: String) {
        guard let at = state, !storingKeys else { return }
        storingKeys = true
        refresh()
        logAction("Restore " + what)
        status.show("Restoring \(what)…")
        run({ device in
            do {
                let now = try OtherDevice.readKeys(device, at)
                try Backups.save(self.backupId, data: now, who: self.device.shortName)
                for control in at.keys {
                    let name = String(format: "%04X", control)
                    let backedUp: [UInt8]? = entry.flatMap { $0.data[name] ?? nil }
                    guard let want = entry == nil ? OtherDevice.keyAction(at, control, OtherDevice.keyActions[0].bytes) : backedUp,
                          want.count >= 8 else { continue }
                    try OtherDevice.storeKey(device, at, control, want, now[name] ?? nil)
                }
                DispatchQueue.main.async { self.storingKeys = false; self.loadNote = "Restored " + what; self.load() }
            } catch {
                DispatchQueue.main.async { self.storingKeys = false; self.loadNote = "Restoring stopped: \(error)"; self.load() }
            }
        })
    }

    // ---- device ----

    private func send() {
        guard let state = state else { return }
        let want = current, before = sent
        sequence += 1
        let startedAt = sequence
        var refused: [Int] = []
        run({ device in
            if startedAt != self.sequence { return }
            // What the device has now, not the snapshot: a send still running when this one was queued changes it.
            refused = try OtherDevice.apply(device, state, want, self.sent)
            var now = want
            for setting in refused { now.restore(setting, before) }
            self.sent = now
        }, done: { if startedAt == self.sequence { self.refused(refused, before) } })
    }

    // A refused setting goes back to what the device has, and isn't remembered or sent again.
    private func refused(_ refused: [Int], _ device: OtherSettings) {
        for setting in refused { current.restore(setting, device); remembered.forget(setting) }
        Settings.set(rememberedKey, remembered.toText())
        if refused.isEmpty { showApplied(); return }
        refresh()
        status.show("The \(noun) refused the " + Array(Set(refused.map(OtherDevice.name))).sorted().joined(separator: " and the ") + ".",
                    error: true)
    }

    private func load() {
        status.show("Reading the \(noun)…")
        let keep = remembered, found = device
        var read: OtherDevice.State?, before = OtherSettings(), refused: [Int] = []
        let startedAt = sequence
        let release = releasePending
        releasePending = false
        loadsQueued += 1
        run({ device in
            defer { DispatchQueue.main.async { self.loadsQueued -= 1 } }
            if release { self.releaseIfStopped(device) }
            var state = try OtherDevice.read(device, found)
            before = state.set
            var want = state.set
            want.merge(OtherDevice.keepSupported(keep, state))
            // With Automatic on, the level follows the room's light, so the one remembered from manual mode isn't sent.
            if want[OtherSettings.auto] == 1 { want[OtherSettings.level] = state.set[OtherSettings.level] }
            if want != state.set {
                refused = try OtherDevice.apply(device, state, want, state.set)
                for setting in refused { want.restore(setting, before) }
                state.set = want
            }
            read = state
        }, done: {
            guard let read = read else { return }
            self.state = read
            self.stored = read.set
            if startedAt == self.sequence {
                self.current = read.set
                self.sent = read.set
                self.dirty = false
            }
            self.refresh()
            self.status.show(self.loadNote ?? self.releasedNote ?? "")
            self.loadNote = nil
            if !refused.isEmpty { self.refused(refused, before) }
            self.rememberedAtLoad = self.remembered
            self.loaded()
        })
    }

    // Logi Options+ installed but not running: keys it diverted are dead until the device reconnects. Off in the demo.
    // shortcut: looks for the app in /Applications and its processes by name (logioptionsplus); Windows asks its service manager.
    static var optionsPlusStopped: () -> Bool = {
        guard FileManager.default.fileExists(atPath: "/Applications/logioptionsplus.app") else { return false }
        let check = Process()
        check.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        check.arguments = ["-i", "logioptionsplus"]
        check.standardOutput = FileHandle.nullDevice
        guard (try? check.run()) != nil else { return false }
        check.waitUntilExit()
        return check.terminationStatus != 0
    }

    // On the device's queue, since the check runs a process.
    private func releaseIfStopped(_ device: Hidpp) {
        if self.device.key.hasPrefix("demo|") || !OtherPage.optionsPlusStopped() { return }
        let released = (try? OtherDevice.releaseDiverted(device)) ?? 0
        let crownReleased = self.device.has(0x4600) && (try? OtherDevice.releaseCrown(device)) == true
        let gestures = self.device.has(0x6501) ? (try? OtherDevice.releaseGestures(device)) ?? [] : []
        var parts: [String] = []
        if crownReleased { parts.append("The crown") }
        if gestures.contains(46) { parts.append("The thumb wheel") }
        let otherGestures = gestures.filter { $0 != 46 }.count
        if otherGestures > 0 { parts.append("\(otherGestures) " + (otherGestures == 1 ? "gesture" : "gestures")) }
        let key = self.device.kind == "mouse" ? "button" : "key"
        if released > 0 { parts.append("\(released) " + key + (released == 1 ? "" : "s")) }
        if parts.isEmpty { return }
        for index in 1..<parts.count { parts[index] = parts[index].replacingOccurrences(of: "The ", with: "the ") }
        let note = parts.joined(separator: " and ") + " Logi Options+ had taken over work again."
        DispatchQueue.main.async { self.releasedNote = note }
    }

    // ---- showing ----

    private func refresh() {
        refreshing = true
        defer { refreshing = false }
        let ready = state != nil
        if let bright = bright {
            let on = ready && current[OtherSettings.bright] >= 0
            bright.isEnabled = on
            bright.maxValue = Double(state?.brightMax ?? 100)
            bright.integerValue = max(0, current[OtherSettings.bright])
            brightValue.stringValue = !on ? "" : state!.brightMax == 100 ? "\(current[OtherSettings.bright])%"
                : "\(current[OtherSettings.bright]) of \(state!.brightMax)"
        }
        if let dpi = dpi {
            let on = ready && current[OtherSettings.dpi] > 0
            dpi.isEnabled = on && state!.dpis.count > 1
            dpi.maxValue = on ? Double(max(1, state!.dpis.count - 1)) : 100
            dpi.numberOfTickMarks = 0
            dpi.integerValue = on ? OtherDevice.nearest(state!.dpis, current[OtherSettings.dpi]) : 0
            dpiValue.stringValue = on ? "\(current[OtherSettings.dpi]) DPI" : ""
        }
        if let shiftOn = shiftOn, let shift = shift {
            let threshold = current[OtherSettings.shift]
            let has = ready && threshold >= 0, on = has && threshold < 255
            shiftOn.isEnabled = has
            shiftOn.state = on ? .on : .off
            shift.isEnabled = on
            shift.integerValue = max(0, min(49, (on ? threshold : state?.shiftDefault ?? 10) - 1))
            shiftRow?.enable(on)
            shiftValue.stringValue = on ? Ui.number(Double(threshold) / 4) + " turns a second" : ""
        }
        if let wheelMode = wheelMode {
            wheelMode.isEnabled = ready && current[OtherSettings.wheelMode] >= 0
            wheelMode.selectedSegment = current[OtherSettings.wheelMode] == 1 ? 0 : current[OtherSettings.wheelMode] == 0 ? 1 : -1
            wheelModeRow?.isHidden = ready && current[OtherSettings.wheelMode] < 0
        }
        if let invert = invert {
            invert.isEnabled = ready && current[OtherSettings.invert] >= 0
            invert.state = current[OtherSettings.invert] == 1 ? .on : .off
        }
        if let thumb = thumb {
            thumb.isEnabled = ready && current[OtherSettings.thumb] >= 0
            thumb.state = current[OtherSettings.thumb] == 1 ? .on : .off
            thumbRow?.isHidden = ready && current[OtherSettings.thumb] < 0
        }
        if let natural = natural {
            natural.isEnabled = ready && current[OtherSettings.natural] >= 0
            natural.state = current[OtherSettings.natural] == 1 ? .on : .off
            naturalRow?.isHidden = ready && current[OtherSettings.natural] < 0
        }
        thumbSection?.isHidden = ready && current[OtherSettings.thumb] < 0 && current[OtherSettings.natural] < 0
        if let buttonsSection = buttonsSection {
            let buttons = remappableButtons
            for (index, popup) in buttonPopups.enumerated() {
                buttonRows[index].isHidden = index >= buttons.count
                if index >= buttons.count { continue }
                let actions = state!.actionsOf(buttons[index]), name = OtherDevice.buttonName(buttons[index])
                buttonRows[index].title.stringValue = name
                popup.setAccessibilityLabel(name)
                popup.removeAllItems()
                popup.addItems(withTitles: actions.map(OtherDevice.buttonName))
                popup.selectItem(at: actions.firstIndex(of: current.buttons[buttons[index]] ?? -1) ?? -1)
            }
            buttonsSection.isHidden = buttons.isEmpty
        }
        if let light = light, let auto = auto, let level = level {
            let lit = current[OtherSettings.light] == 1
            light.isEnabled = ready && current[OtherSettings.light] >= 0
            light.state = lit ? .on : .off
            auto.isEnabled = ready && current[OtherSettings.auto] >= 0 && lit
            autoRow?.enable(auto.isEnabled)
            auto.state = lit && current[OtherSettings.auto] == 1 ? .on : .off
            let manual = ready && current[OtherSettings.level] >= 0 && lit && current[OtherSettings.auto] != 1
            // A level only the keyboard's keys set is shown as read, the slider off.
            let readOnly = ready && current[OtherSettings.level] < 0 && state!.levelNow >= 0
            let shownLevel = readOnly ? state!.levelNow : current[OtherSettings.level]
            level.isEnabled = manual
            level.maxValue = Double(ready && state!.levels > 1 ? state!.levels - 1 : 1)
            level.integerValue = max(0, shownLevel)
            levelRow?.enable(manual || (readOnly && lit))
            levelRow?.hint.stringValue = readOnly ? "Set with the keyboard's backlight keys" : "When not automatic"
            levelValue.stringValue = ready && shownLevel >= 0 ? OtherPage.levelText(shownLevel, state!.levels) : ""
            let choices = effectChoices, hasEffect = ready && current[OtherSettings.effect] >= 0
            effect.removeAllItems()
            effect.addItems(withTitles: choices.map { OtherDevice.effectNames[OtherDevice.effectIds.firstIndex(of: $0)!] })
            effect.selectItem(at: choices.firstIndex(of: current[OtherSettings.effect]) ?? -1)
            effect.isEnabled = hasEffect && lit
            effectRow?.enable(hasEffect && lit)
            saver?.isEnabled = ready && current[OtherSettings.saver] >= 0
            saver?.state = current[OtherSettings.saver] == 1 ? .on : .off
            // Once read, the rows the keyboard doesn't have go: on its first firmware, the MX Mechanical Mini's backlight is only on or off.
            effectRow?.isHidden = ready && !hasEffect
            saverRow?.isHidden = ready && current[OtherSettings.saver] < 0
            autoRow?.isHidden = ready && current[OtherSettings.auto] < 0
            levelRow?.isHidden = ready && shownLevel < 0
            for row in delayRows { row.isHidden = ready && current[OtherSettings.away] <= 0 }
            let fades = ready && current[OtherSettings.away] > 0 && lit
            for (index, popup) in delays.enumerated() {
                let seconds = current[OtherSettings.delays[index]]
                let choices = OtherPage.delayChoices(seconds)
                popup.removeAllItems()
                popup.addItems(withTitles: choices.map(OtherPage.delayText))
                popup.selectItem(at: choices.firstIndex(of: seconds) ?? -1)
                popup.isEnabled = fades
                delayRows[index].enable(fades)
            }
        }
        if let mediaKeys = mediaKeys {
            mediaKeys.isEnabled = ready && current[OtherSettings.mediaKeys] >= 0
            mediaKeys.state = current[OtherSettings.mediaKeys] == 1 ? .on : .off
            mediaKeysRow?.isHidden = ready && current[OtherSettings.mediaKeys] < 0
        }
        for (index, toggle) in disableToggles.enumerated() {
            let can = ready && current[OtherSettings.disabled] >= 0 && state!.disableable & OtherDevice.disableBits[index] != 0
            toggle?.isEnabled = can
            toggle?.state = can && current[OtherSettings.disabled] & OtherDevice.disableBits[index] != 0 ? .on : .off
            disableRows[index]?.isHidden = ready && !can
        }
        if let crown = crown {
            crown.isEnabled = ready && current[OtherSettings.crown] >= 0
            crown.selectedSegment = current[OtherSettings.crown] == 1 ? 0 : current[OtherSettings.crown] == 0 ? 1 : -1
            crownSection?.isHidden = ready && current[OtherSettings.crown] < 0
        }
        if let platform = platform {
            let has = ready && current[OtherSettings.platform] >= 0
            let labels = has ? state!.platformNames : ["Windows", "macOS"]
            platform.segmentCount = labels.count
            for (index, label) in labels.enumerated() { platform.setLabel(label, forSegment: index); platform.setWidth(0, forSegment: index) }
            platform.isEnabled = has
            platform.selectedSegment = has ? current[OtherSettings.platform] : -1
            platformRow?.isHidden = ready && !has
        }
        keysSection?.isHidden = ready && current[OtherSettings.mediaKeys] < 0 && current[OtherSettings.disabled] < 0
            && current[OtherSettings.platform] < 0
        if let picture = picture {
            if !isoShown, let iso = isoModel, ready, KeyLayout.isIso(state!.layoutCode) {
                isoShown = true
                picture.setLayout(iso)
            }
            // As bright as the level (0 is off); full when the keyboard has no levels.
            let shownLevel = current[OtherSettings.level] >= 0 || !ready ? current[OtherSettings.level] : state!.levelNow
            let brightness = ready && shownLevel >= 0 && state!.levels > 1 ? Double(shownLevel) / Double(state!.levels - 1) : 1
            backlightPicture?.show(on: ready && current[OtherSettings.light] == 1, level: brightness, effect: current[OtherSettings.effect],
                                   shown: pageShown)
        }
        if let hosts = hosts {
            let count = state?.hosts ?? 0
            hostsBox?.isHidden = ready && count <= 1
            let labels = count > 1 ? (0..<count).map(hostName) : ["1", "2", "3"]
            hosts.segmentCount = labels.count
            for (index, label) in labels.enumerated() { hosts.setLabel(label, forSegment: index); hosts.setWidth(0, forSegment: index) }
            hosts.isEnabled = count > 1
            hosts.selectedSegment = count > 1 ? state!.host : -1
        }
        if let keyAssignments = keyAssignments {
            keyAssignmentsSection?.isHidden = !ready || state!.keys.isEmpty
            keyAssignments.show(names: ready ? state!.keys.map(OtherDevice.buttonName) : [],
                                bindings: ready ? state!.assigned.map(OtherDevice.keyBinding) : [], editable: ready && !storingKeys,
                                note: "Stored on the keyboard, for this computer")
        }
        // Bindings is offered once the device has read with something to bind; until then, and without, the screen shows Settings.
        let bindable = ready && (!remappableButtons.isEmpty || (keyAssignments != nil && !state!.keys.isEmpty))
        if !bindable && showingBindings { showingBindings = false; keyAssignments?.stopRecording() }
        if hasBindings {
            viewPick.setEnabled(bindable, forSegment: 1)
            viewPick.selectedSegment = showingBindings ? 1 : 0
            settingsGroup?.isHidden = showingBindings
            bindingsGroup?.isHidden = !showingBindings
        }
        backups.isEnabled = ready && !storingKeys
        revert.isEnabled = dirty
    }

    private func hostName(_ host: Int) -> String {
        guard let state = state else { return "\(host + 1)" }
        if host < state.paired.count && !state.paired[host] { return "\(host + 1): –" }
        if host < state.names.count, let name = state.names[host] { return "\(host + 1): \(name)" }
        return "\(host + 1)"
    }

    static let delaySteps = [5, 10, 15, 30, 60, 120, 300, 600, 1800, 3600]

    // The usual delays, with the keyboard's own when it isn't one of them.
    static func delayChoices(_ seconds: Int) -> [Int] {
        seconds <= 0 || delaySteps.contains(seconds) ? delaySteps : (delaySteps + [seconds]).sorted()
    }

    static func delayText(_ seconds: Int) -> String {
        seconds % 3600 == 0 ? "\(seconds / 3600) h" : seconds % 60 == 0 ? "\(seconds / 60) min" : "\(seconds) s"
    }
}

// An MX keyboard's backlight on its picture (app/OtherDevicePage.cs, BacklightPicture): white, as bright as the level, with the
// keyboard's effect, as seen on an MX Mechanical Mini (2026-11-26): Contrast dims the letters, digits, F1–F4, F9–F12 and the arrows,
// Breathing fades all the keys in and out, Waves sweep from left to right, Reaction lights a key when it's pressed, Random lights keys
// at random. The speeds are guesses. Only while the screen is shown: Reaction's key presses come from an event tap, stopped with it.
final class BacklightPicture {
    private static let contrast = 3, breathing = 2, waves = 6, reaction = 4, random = 5
    private static let breathSeconds = 4.0, waveSeconds = 3.0, fadeSeconds = 1.0, twinkleSeconds = 1.5, contrastDim = 0.35, tick = 0.04
    private let picture: KeyPicture
    private var timer: Timer?
    private var presses: KeyPresses?
    private let clock = Date()
    // When each key last lit up, for Reaction and Random.
    private var litAt: [Double] = []
    private var lit = false, brightness = 0.0, effect = 0

    init(_ picture: KeyPicture) { self.picture = picture }

    deinit { timer?.invalidate(); presses?.stop() }

    func show(on: Bool, level: Double, effect newEffect: Int, shown: Bool) {
        lit = on
        brightness = level
        effect = newEffect
        let moving = shown && on && [BacklightPicture.breathing, BacklightPicture.waves, BacklightPicture.reaction, BacklightPicture.random].contains(effect)
        if moving && timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: BacklightPicture.tick, repeats: true) { [weak self] _ in self?.draw() }
        }
        if !moving { timer?.invalidate(); timer = nil }
        if moving && effect == BacklightPicture.reaction && presses == nil { presses = KeyPresses() }
        if !(moving && effect == BacklightPicture.reaction) { presses?.stop(); presses = nil }
        draw()
    }

    private func draw() {
        let seconds = Date().timeIntervalSince(clock)
        if litAt.count != picture.count { litAt = [Double](repeating: -1000, count: picture.count) }
        for usage in presses?.take() ?? [] {
            var key = keyOf(usage)
            // Scan code 2B is \ on ANSI keyboards and # on ISO ones (as Echo does).
            if key < 0 && usage == 0x31 { key = keyOf(0x32) }
            if key >= 0 { litAt[key] = seconds }
        }
        // A key without a lighting id (the Craft's crown) has no light.
        picture.show((0..<picture.count).map { key in
            let value = Int(255 * (lit && picture.idOf(key) >= 0 ? brightness * max(0, min(1, factor(key, seconds))) : 0))
            return value << 16 | value << 8 | value
        })
    }

    private func keyOf(_ usage: Int) -> Int {
        let id = KeyPresses.lightingId(usage)
        return id < 0 ? -1 : (0..<picture.count).first { picture.idOf($0) == id } ?? -1
    }

    // The key's share of the level, 0 to 1.
    private func factor(_ key: Int, _ seconds: Double) -> Double {
        switch effect {
        case BacklightPicture.contrast:
            let id = picture.idOf(key)
            // Dim, as on the Mini: letters and digits (lighting ids 01–24), the punctuation among them (2A–35 but `, and ISO's <>, 61),
            // F1–F4 and F9–F12 (37–3A, 3F–42) and the arrows (4C–4F).
            let dim = (0x01...0x24).contains(id) || ((0x2A...0x35).contains(id) && id != 0x32) || id == 0x61
                || (0x37...0x3A).contains(id) || (0x3F...0x42).contains(id) || (0x4C...0x4F).contains(id)
            return dim ? BacklightPicture.contrastDim : 1
        case BacklightPicture.breathing: return 0.5 - 0.5 * cos(2 * Double.pi * seconds / BacklightPicture.breathSeconds)
        case BacklightPicture.waves: return 0.5 + 0.5 * cos(2 * Double.pi * (picture.xOf(key) - seconds / BacklightPicture.waveSeconds))
        case BacklightPicture.reaction: return 1 - (seconds - litAt[key]) / BacklightPicture.fadeSeconds
        case BacklightPicture.random:
            var age = seconds - litAt[key]
            // About one key in six lit at a time.
            if age >= BacklightPicture.twinkleSeconds && Double.random(in: 0..<1) < BacklightPicture.tick / BacklightPicture.twinkleSeconds / 5 {
                litAt[key] = seconds
                age = 0
            }
            return age < BacklightPicture.twinkleSeconds ? sin(Double.pi * age / BacklightPicture.twinkleSeconds) : 0
        default: return 1
        }
    }
}
