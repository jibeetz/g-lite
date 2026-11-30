import AppKit

// The mouse screen (app/MousePage.cs): lighting and sensitivity sent live, Save to mouse writes the active onboard profile after a
// backup, and the Backups menu restores one or the factory profile. The Bindings view sets the buttons, saved with the profile; the
// mouse's own DPI button and profile changes are followed (0x8100 events). A mouse with two or more onboard profiles shows them as
// P1, P2… in the footer; one G HUB or LGS left in host mode goes back to its onboard profiles when the screen loads.
final class MousePage: DevicePage {
    private let mouse: MouseDriver
    private var current = MouseSettings(), stored: MouseSettings?, sent: MouseSettings?
    private var state: MouseProtocol.State?
    private var refreshing = false, dirty = false, lightSet = false, sequence = 0
    private var note = ""
    private var debounce: Timer?, watch: Timer?, ledRelease: Timer?
    // G HUB or LGS running the mouse in host mode (leaveHostMode), else nil.
    private var hostSoftware: [String]?
    // The profile whose edits a save found the mouse taken for (takenSinceRead), else -1.
    private var editsSector = -1

    private let effects = NSSegmentedControl(labels: MouseProtocol.effects.map { $0.name }, trackingMode: .selectOne, target: nil, action: nil)
    private let color = NSColorWell()
    private let bright = Ui.slider(), speed = Ui.slider(), dpi = Ui.slider()
    private let brightValue = Ui.value(), speedValue = Ui.value(), dpiValue = Ui.value()
    private var effectRow: RowView!, colorRow: RowView!, brightRow: RowView!, speedRow: RowView!, noteRow: RowView!
    private var stageRow: RowView!, rateRow: RowView!, invertRow: RowView!, ledRow: RowView!, startupRow: RowView!, demoRow: RowView!
    // Each LED: the LED the colour row edits, by its place in the state's leds.
    private let ledPicker = NSSegmentedControl(labels: ["–"], trackingMode: .selectOne, target: nil, action: nil)
    private var pickedLed = 0
    // The power-on settings the mouse has, as read (StartupEffect); nil before. Kept on the mouse, apart from Save to mouse.
    private var powerOn: [Int: Bool]?
    private let startupToggle = Ui.toggle(), demoToggle = Ui.toggle()
    private var lightingSection = NSView(), sensitivitySection = NSView()
    private let stages = NSSegmentedControl(labels: ["–"], trackingMode: .selectOne, target: nil, action: nil)
    private let rates = NSSegmentedControl(labels: ["–"], trackingMode: .selectOne, target: nil, action: nil)
    private let invert = Ui.toggle()
    private let save = NSButton(title: "Save to mouse", target: nil, action: nil)
    private let revert = NSButton(title: "Revert", target: nil, action: nil)
    private let backups = NSButton(title: "Backups", target: nil, action: nil)
    // The onboard profiles, like a keyboard's M1 to M3: the one picked runs on the mouse and is the one saved to.
    private let profilePicker = NSSegmentedControl(labels: [], trackingMode: .selectOne, target: nil, action: nil)

    // The Bindings view (app/MousePage.cs and app/Buttons.cs, ButtonRows): a row per button with what it does, Keystroke… recording
    // the next keys, and the button spy (0x8110) lighting the row of the button pressed.
    private let viewPick = NSSegmentedControl(labels: ["Settings", "Bindings"], trackingMode: .selectOne, target: nil, action: nil)
    private var bindingsSection = NSView()
    private let buttonRows = ButtonRows(actions: Bindings.mouseActions)
    private var pressedRow = -1
    private var pressedTimer: Timer?
    private var spy: (Port, Reader)?
    private var showingButtons = false
    private let picture = MousePicture()

    private var backupId: String { device.settingsKey }
    private var invertKey: String { "wheel.invert." + device.settingsKey }
    private var lightKey: String { "lighting." + device.settingsKey }

    init(device: FoundDevice, hidpp: (() throws -> Hidpp)?, mouse: MouseDriver) {
        self.mouse = mouse
        super.init(device: device, hidpp: hidpp)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        for control in [effects, stages, rates] as [NSControl] { control.target = self }
        effects.action = #selector(effectPicked)
        stages.action = #selector(stagePicked)
        rates.action = #selector(ratePicked)
        color.target = self; color.action = #selector(colorPicked)
        for (slider, action) in [(bright, #selector(brightMoved)), (speed, #selector(speedMoved)), (dpi, #selector(dpiMoved))] {
            slider.target = self; slider.action = action
        }
        invert.target = self; invert.action = #selector(invertToggled)
        save.target = self; save.action = #selector(saveClicked); save.keyEquivalent = "\r"
        revert.target = self; revert.action = #selector(revertClicked)
        backups.target = self; backups.action = #selector(showBackups)
        profilePicker.target = self; profilePicker.action = #selector(profilePicked)
        profilePicker.isHidden = true
        stageRow = Rows.row("DPI stage", "Switched by the DPI buttons", stages)
        rateRow = Rows.row("Report rate", "In Hz", rates)
        invertRow = Rows.row("Invert scrolling", "", invert)
        sensitivitySection = Rows.section("Sensitivity", [stageRow, Rows.row("DPI", "", Rows.slider(dpi, dpiValue)), rateRow, invertRow])
        noteRow = Rows.row("Lighting", "G-Lite can't set this mouse's lighting yet.", NSView())
        effectRow = Rows.row("Effect", "", effects)
        ledPicker.target = self; ledPicker.action = #selector(ledPicked)
        ledRow = Rows.row("LED", "The one the colour sets", ledPicker)
        colorRow = Rows.row("Color", "", color)
        brightRow = Rows.row("Brightness", "", Rows.slider(bright, brightValue))
        speedRow = Rows.row("Speed", "", Rows.slider(speed, speedValue))
        for toggle in [startupToggle, demoToggle] { toggle.target = self; toggle.action = #selector(powerOnChanged) }
        startupRow = Rows.row("Startup effect", "Plays when the mouse powers on; kept on the mouse", startupToggle)
        demoRow = Rows.row("Demo at startup", "Plays from power-on until an effect is set; kept on the mouse", demoToggle)
        lightingSection = Rows.section("Lighting", [noteRow, effectRow, ledRow, colorRow, brightRow, speedRow, startupRow, demoRow])
        let upper = device.name.uppercased()
        // Whole words: PRO, not the G102 Prodigy.
        picture.pro = upper.range(of: "\\bPRO\\b", options: .regularExpression) != nil
        picture.dex = upper.range(of: "\\bDEX\\b", options: .regularExpression) != nil
        picture.g502 = upper.contains("G502")
        picture.g305 = !picture.g502 && (upper.contains("G305") || upper.contains("G304"))
        picture.g203 = !picture.g502 && !picture.g305 && (upper.contains("G203") || upper.contains("G102"))
        viewPick.target = self; viewPick.action = #selector(viewPicked)
        viewPick.selectedSegment = 0
        buttonRows.assigned = { [weak self] row, binding in self?.assign(row, binding) }
        bindingsSection = Rows.section("Buttons", [buttonRows])
        bindingsSection.isHidden = true
        // Sensitivity first: DPI is what's changed most, and some mice have no lighting.
        view = Rows.page(header: header, sticky: picture, sections: [sensitivitySection, lightingSection, bindingsSection], status: status,
                         buttons: [backups, profilePicker, revert, save])
        header.show(device)
        // The mouse forgets inverted scrolling when it turns off, so it's checked every 5 s while kept on.
        watch = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.keepInverted() }
        refresh()
        load()
    }

    deinit { watch?.invalidate(); ledRelease?.invalidate() }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        stopSpy()
        buttonRows.stopRecording()
        ledRelease?.invalidate(); ledRelease = nil
        releaseLogo()
    }

    override func giveBack() {
        ledRelease?.invalidate(); ledRelease = nil
        guard let state = state, state.ledLogo >= 0 else { return }
        queue.sync { if let hidpp = try? self.connection() { try? self.mouse.releaseLight(hidpp) } }
    }

    // The logo's control (0x1300) goes back to the mouse a second after the light was set last (HidppMouse.setLight), or when the
    // screen is left: held, the DPI lights don't show the DPI. Queued after any send, so it comes after the light.
    private func releaseSoon(_ state: MouseProtocol.State) {
        guard state.ledLogo >= 0 else { return }
        ledRelease?.invalidate()
        ledRelease = Timer.scheduledTimer(withTimeInterval: 1, repeats: false) { [weak self] _ in
            self?.ledRelease = nil
            self?.releaseLogo()
        }
    }

    private func releaseLogo() {
        guard let state = state, state.ledLogo >= 0 else { return }
        queue.async { if let hidpp = try? self.connection() { try? self.mouse.releaseLight(hidpp) } }
    }

    // A light G-Lite keeps and sends again, the mouse keeping none in its profile: the G305's (0x8070) and a 0x1300 logo's, like the
    // original G502's, which is known before the mouse is read; and a mouse whose lights are 0x8071, known from its features.
    private var liveOnly: Bool {
        device.lightIsLiveOnly || device.isOriginalG502 || (device.has(0x8071) && !device.has(0x8070))
            || (state.map { $0.ledLogo >= 0 || !$0.clusters.isEmpty } ?? false)
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        if showingButtons { startSpy() }
    }

    // ---- the mouse's own buttons ----

    // 0x8100 event fn 0 is a new active profile (read it all again), fn 1 a new DPI stage from the mouse's DPI button (MyHUB,
    // docs/research/more-references.md). A G305 sends 0x1D4B (wireless device status) event 0 when it wakes up and wants its light
    // again, as Solaar re-applies its settings (app/MousePage.cs, Heard and Reconnected).
    override func heard(_ report: [UInt8]) {
        guard let state = state, report.count >= 4 else { return }
        let feature = report[2], fn = Int(report[3] >> 4)
        if liveOnly && fn == 0 && feature != state.profilesFeature { reconnected(feature); return }
        guard state.profilesFeature != 0, feature == state.profilesFeature else { return }
        if fn == 0 { load(); return }
        if fn != 1 { return }
        let startedAt = sequence
        var read: (Int, Int) = (0, -1)
        queue.async {
            guard let hidpp = try? self.connection(), let now = try? MouseProtocol.readDpiAndStage(hidpp, state) else { return }
            read = now
            DispatchQueue.main.async {
                guard startedAt == self.sequence, read.0 != 0 else { return }
                self.current.dpi = read.0; self.current.stage = read.1
                self.sent?.dpi = read.0; self.sent?.stage = read.1
                self.stored?.dpi = read.0; self.stored?.stage = read.1
                self.refresh()
            }
        }
    }

    // The index is looked up only now, so the mouse's read sends nothing more.
    private func reconnected(_ feature: UInt8) {
        guard let kept = keptLight(), let state = state, state.hasLight else { return }
        queue.async {
            guard let hidpp = try? self.connection(), (try? hidpp.featureIndex(0x1D4B)) == feature else { return }
            if let label = hidpp.deviceLabel { Log.add(label, "found", "woke up (wireless status event)") }
            try? self.mouse.setLight(hidpp, state, kept)
        }
    }

    // ---- bindings ----

    // At the right of the preset row, as on the keyboards.
    override var headerAccessory: NSView? { viewPick }

    @objc private func viewPicked() { showView(buttons: viewPick.selectedSegment == 1) }

    // For --snapshot.
    func showBindings() { showView(buttons: true) }

    private func showView(buttons: Bool) {
        showingButtons = buttons
        buttonRows.stopRecording()
        sensitivitySection.isHidden = buttons
        bindingsSection.isHidden = !buttons
        refresh()
        if buttons { startSpy() } else { stopSpy() }
        viewPick.selectedSegment = buttons ? 1 : 0
        syncButtons()
    }

    private var buttonCount: Int { min(state?.buttonCount ?? 0, current.buttons?.count ?? 0) }

    private func syncButtons() {
        let count = state?.buttons == nil ? 0 : buttonCount
        buttonRows.show(names: Bindings.names(device, count), bindings: (0..<count).map { current.buttons?[$0] },
                        editable: state?.savable == true, pressed: pressedRow,
                        note: spy != nil ? "Press a button on the mouse to find it." : state?.savable == true ? "" : "This mouse's buttons can't be saved.")
        viewPick.isHidden = count == 0
        if count == 0 && showingButtons { showView(buttons: false) }
    }

    private func assign(_ row: Int, _ binding: [UInt8]) {
        guard state != nil, current.buttons != nil, row < current.buttons!.count else { return }
        current.buttons![row] = binding
        dirty = true
        edited()
        refresh()
        showStatus()
    }

    // 0x8110: fn 1 starts, fn 2 stops; while on, the mouse sends event fn 0 with a big-endian bitmap, bit n = profile slot n (checked
    // on the G502 LIGHTSPEED). It only reports: the buttons keep working.
    private func startSpy() {
        guard spy == nil, device.has(0x8110), let port = device.port else { return }
        let index = device.index
        run({ hidpp in
            let feature = try hidpp.featureIndex(0x8110)
            try hidpp.call(feature, 1)
            DispatchQueue.main.async {
                guard self.showingButtons, self.spy == nil, let reader = try? port.reader() else { return }
                reader.heard = { [weak self] report in
                    guard report.count >= 6, report[1] == index, report[2] == feature, report[3] == 0x00 else { return }
                    let bits = Int(report[4]) << 8 | Int(report[5])
                    DispatchQueue.main.async { self?.pressed(bits) }
                }
                self.spy = (port, reader)
                self.syncButtons()
            }
        })
    }

    private func stopSpy() {
        guard let (port, reader) = spy else { return }
        port.remove(reader)
        spy = nil
        queue.async { if let hidpp = try? self.connection() { _ = try? hidpp.call(try hidpp.featureIndex(0x8110), 2) } }
    }

    private func pressed(_ bits: Int) {
        guard bits != 0, let first = (0..<16).first(where: { bits >> $0 & 1 != 0 }) else { return }
        pressedRow = first
        pressedTimer?.invalidate()
        pressedTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) { [weak self] _ in
            self?.pressedRow = -1
            self?.syncButtons()
        }
        syncButtons()
    }

    private var light: MouseLight {
        get { current.light ?? MouseLight() }
        set { current.light = newValue }
    }

    // ---- edits ----

    private var shownEffects: [EffectInfo] { state?.effects ?? mouse.effects }

    @objc private func effectPicked() {
        guard effects.selectedSegment >= 0, effects.selectedSegment < shownEffects.count else { return }
        let effect = shownEffects[effects.selectedSegment]
        var edited = light
        edited.effect = effect.id
        if effect.id == MouseProtocol.eachLed, let state = state, edited.leds?.count != state.leds.count {
            edited.leds = Array(repeating: edited.color, count: state.leds.count)
        }
        if effect.speed && (edited.period < effect.minPeriod || edited.period > effect.maxPeriod) { edited.period = effect.defaultPeriod }
        light = edited
        changed(now: true)
    }
    @objc private func colorPicked() {
        if eachLed(light) { light.leds![pickedLed] = color.color.rgb } else { light.color = color.color.rgb }
        changed(now: false)
    }
    @objc private func ledPicked() { pickedLed = max(0, ledPicker.selectedSegment); refresh() }

    // The light gives each LED its own colour, and pickedLed is one of them.
    private func eachLed(_ light: MouseLight) -> Bool {
        light.effect == MouseProtocol.eachLed && pickedLed < (light.leds?.count ?? 0)
    }

    // The G203 LIGHTSYNC's three, from left to right (g203-led); other counts by number.
    private static func ledNames(_ count: Int) -> [String] { count == 3 ? ["Left", "Middle", "Right"] : (1...max(1, count)).map { "\($0)" } }

    // Written to the mouse at once: it isn't part of a profile, so Save to mouse has nothing to do with it.
    @objc private func powerOnChanged(_ sender: NSSwitch) {
        let setting = sender == startupToggle ? StartupEffect.effect : StartupEffect.demo
        let on = sender.state == .on
        guard let was = powerOn?[setting], was != on else { return }
        let name = setting == StartupEffect.effect ? "Startup effect" : "Demo at startup"
        logAction(name + (on ? " on" : " off"))
        let device = self.device
        queue.async {
            do {
                try StartupEffect.set(try self.connection(), device, setting, on)
                DispatchQueue.main.async { self.powerOn?[setting] = on; self.refresh() }
            } catch {
                DispatchQueue.main.async {
                    self.status.show("The mouse didn't take \(name): \(error)", error: true)
                    self.refresh()
                }
            }
        }
    }
    @objc private func brightMoved() { light.bright = max(1, bright.integerValue); changed(now: false) }
    @objc private func speedMoved() {
        guard let effect = shownEffects.first(where: { $0.id == light.effect }), effect.speed else { return }
        light.period = effect.maxPeriod - Int((Double(effect.maxPeriod - effect.minPeriod) * speed.doubleValue / 100).rounded())
        changed(now: false)
    }
    @objc private func stagePicked() {
        guard let state = state, stages.selectedSegment >= 0, stages.selectedSegment < state.stages.count else { return }
        current.stage = stages.selectedSegment
        current.dpi = state.stages[current.stage]
        changed(now: true)
    }
    @objc private func dpiMoved() {
        guard let state = state, !state.dpis.isEmpty else { return }
        current.dpi = state.dpis[min(state.dpis.count - 1, dpi.integerValue)]
        changed(now: false)
    }
    @objc private func ratePicked() {
        guard let state = state, rates.selectedSegment >= 0, rates.selectedSegment < state.rates.count else { return }
        let hz = state.rates[rates.selectedSegment]
        current.rate = hz
        // Without onboard profiles the rate is set live; with them it waits for the save.
        if !state.onboard { run({ try self.mouse.setRate($0, hz) }, done: { self.load() }); return }
        changed(now: true)
    }
    @objc private func invertToggled() {
        guard state != nil else { return }
        let on = invert.state == .on
        Settings.set(invertKey, on ? "1" : "0")
        logAction(on ? "Invert scrolling" : "Normal scrolling")
        run({ try self.mouse.setInvert($0, on) }, done: { self.state?.inverted = on; self.refresh() })
    }

    private func changed(now: Bool) {
        if refreshing || state == nil || state!.readOnly { return }
        // A live-only light changed alone would turn Save on and the status to not saved until it's kept: they flickered while a slider
        // moved.
        if !liveOnly || !savedButLight { dirty = true }
        sequence += 1
        edited()
        refresh()
        showStatus()
        // While a slider moves, sent at most every 120 ms rather than once it stops.
        if now { debounce?.invalidate(); debounce = nil; send() }
        else if debounce == nil {
            debounce = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: false) { [weak self] _ in self?.debounce = nil; self?.send() }
        }
    }

    override func presetText() -> String? { current.toText() }

    // A preset's buttons fill in from the profile's, and without a Left click the first button gets it back; its DPI is the nearest the
    // mouse takes, at the stage that has it (app/MousePage.cs, ApplyPreset).
    override func applyPreset(_ text: String) {
        guard let state = state, !state.readOnly, var settings = MouseSettings.fromText(text) else { return }
        let saved = stored?.buttons ?? current.buttons
        if current.buttons == nil { settings.buttons = nil }
        else if settings.buttons == nil { settings.buttons = saved }
        else if let saved = saved { settings.buttons = saved.indices.map { $0 < settings.buttons!.count ? settings.buttons![$0] : saved[$0] } }
        if let buttons = settings.buttons, !Bindings.hasLeft(buttons, state.buttonCount), !buttons.isEmpty { settings.buttons![0] = Bindings.leftClick }
        if !state.dpis.isEmpty { settings.dpi = state.dpis[OtherDevice.nearest(state.dpis, settings.dpi)] }
        settings.stage = state.stages.firstIndex(of: settings.dpi) ?? current.stage
        current = settings
        changed(now: true)
    }

    override func revertWithoutPreset() { backToStored() }

    override var keepable: Bool {
        current.buttons == nil || Bindings.hasLeft(current.buttons, state?.buttonCount ?? 0) || !Bindings.hasLeft(stored?.buttons, state?.buttonCount ?? 0)
    }

    @objc private func revertClicked() {
        if revertToPreset() { return }
        backToStored()
    }

    private func backToStored() {
        guard let stored = stored else { return }
        current = stored
        changed(now: true)
        dirty = lightSet && stored.light == nil
        refresh()
        showStatus()
    }

    // ---- device ----

    // again: the kept light sent when the screen loads, which leaves the status as load put it (Saved to the mouse, after a save).
    private func send(again: Bool = false) {
        guard let state = state else { return }
        let want = current, before = sent, liveOnly = self.liveOnly
        sequence += 1
        let startedAt = sequence
        releaseSoon(state)
        run({ hidpp in
            if startedAt != self.sequence { return }
            try self.mouse.sendDpi(hidpp, state, want, before)
            if let light = want.light, state.hasLight, before?.light != light {
                try self.mouse.setLight(hidpp, state, light)
                self.lightSet = !liveOnly && light != state.light
            }
            self.sent = want
        }, done: {
            if startedAt != self.sequence { return }
            if liveOnly, let light = want.light { self.keep(light) }
            if !again { self.showStatus() }
        })
    }

    private func keepInverted() {
        guard Settings.get(invertKey) == "1", state?.canInvert == true else { return }
        queue.async { if let hidpp = try? self.connection() { try? MouseProtocol.setInvert(hidpp, true) } }
    }

    // A mouse that ignores the profile's lighting (the G305): G-Lite keeps it as lighting.<device>, and it's no change to save.
    private func keep(_ light: MouseLight) {
        if light != keptLight() { Settings.set(lightKey, light.toText()) }
        guard stored != nil else { return }
        stored!.light = light
        if savedButLight { dirty = false }
        refresh()
    }

    // Everything but the light is as saved: on a mouse whose light is live only, there's nothing to save.
    private var savedButLight: Bool {
        guard let stored = stored else { return false }
        return current.dpi == stored.dpi && current.stage == stored.stage && current.rate == stored.rate && current.buttons == stored.buttons
    }

    private static let notWritten = "Nothing changed on the mouse: it left its onboard profiles since it was read."

    // G HUB takes the mouse off its onboard profiles when it starts, which this screen only sees when it reads the mouse. Written then,
    // the profile would race G HUB's own writes, and the mouse refuses to load it (fn 3 error 02, a G Pro Wireless, 2026-11-29).
    private func takenSinceRead(_ hidpp: Hidpp, _ state: MouseProtocol.State) throws -> Bool {
        if state.profilesFeature == 0 { return false }
        if try hidpp.call(state.profilesFeature, 2)[0] == 1 { return false }
        Log.add(device.shortName, "found", "the mouse left its onboard profiles: nothing changed on it")
        return true
    }

    @objc private func profilePicked() {
        guard let state = state, profilePicker.selectedSegment >= 0, profilePicker.selectedSegment < state.profiles.count else { return }
        switchProfile(state.profiles[profilePicker.selectedSegment])
    }

    // Unsaved changes are dropped, as on a keyboard's M keys: the screen shows the picked profile as saved. A failed switch reads the
    // mouse again, with what went wrong.
    private func switchProfile(_ sector: Int) {
        guard let state = state, sector != state.sector else { return }
        logAction("Switch to P\(sector)")
        debounce?.invalidate(); debounce = nil
        sequence += 1
        dropPreset()
        lightSet = false
        dirty = false
        buttonRows.stopRecording()
        save.isEnabled = false
        status.show("Switching to P\(sector)…")
        queue.async {
            var outcome = ""
            do {
                let hidpp = try self.connection()
                // Turning a profile on writes the directory.
                if try self.takenSinceRead(hidpp, state) { outcome = MousePage.notWritten }
                else { try MouseProtocol.runProfile(hidpp, state, sector) }
            } catch { outcome = "\(error)" }
            DispatchQueue.main.async {
                if !outcome.isEmpty { self.note = outcome }
                self.load()
            }
        }
    }

    private func keptLight() -> MouseLight? { MouseLight.fromText(Settings.get(lightKey)) }

    @objc private func saveClicked() {
        guard let state = state else { return }
        var want = current
        if liveOnly { want.light = nil }
        debounce?.invalidate(); debounce = nil
        save.isEnabled = false
        status.show("Saving to the mouse…")
        logAction("Save to mouse")
        var taken = false
        run({ hidpp in
            taken = try self.takenSinceRead(hidpp, state)
            if taken { return }
            if state.fresh { try self.mouse.setup(hidpp, state, want); return }
            let now = try self.mouse.readProfile(hidpp, state)
            if !MousePage.intact(state, now) { throw GLiteError.refused("The profile on the mouse is damaged, not touching it") }
            try Backups.save(self.backupId, data: [state.key: now], who: self.device.shortName)
            try self.mouse.save(hidpp, state, now, want)
        }, done: {
            if taken { self.editsSector = state.sector; self.note = MousePage.notWritten; self.load(); return }
            self.lightSet = false
            self.note = "Saved to the mouse"
            self.load()
        })
    }

    private func restore(_ data: [UInt8]?, _ what: String) {
        guard let state = state, state.writable, !state.fresh else { return }
        debounce?.invalidate(); debounce = nil
        sequence += 1
        save.isEnabled = false
        status.show("Restoring \(what)…")
        logAction("Restore \(what)")
        var taken = false
        run({ hidpp in
            taken = try self.takenSinceRead(hidpp, state)
            if taken { return }
            let now = try self.mouse.readProfile(hidpp, state)
            try Backups.save(self.backupId, data: [state.key: now], who: self.device.shortName)
            try self.mouse.restore(hidpp, state, now, data)
        }, done: {
            self.lightSet = false
            self.note = taken ? MousePage.notWritten : "Restored \(what)"
            self.load()
        })
    }

    // A backup that can go back on this mouse: the same sector, the right size, a checksum that checks.
    private func usable(_ entry: Backups.Entry) -> [UInt8]? {
        guard let state = state, let data = entry.data[state.key] ?? nil else { return nil }
        return state.writable && data.count == state.sectorSize && MousePage.intact(state, data) ? data : nil
    }

    // A profile G-Lite may write over: one whose CRC checks, or on a mouse with nothing live (the G300's report, no CRC) one of the
    // right size.
    static func intact(_ state: MouseProtocol.State, _ data: [UInt8]) -> Bool {
        state.saveOnly ? data.count == state.sectorSize : MouseProtocol.valid(data)
    }

    // With the profiles in the footer, the menu names the one it restores and each backup's: a backup restores only the profile it
    // was taken from, running.
    private var namesProfiles: Bool { (state?.profiles.count ?? 0) > 1 }
    private var factoryName: String { "the factory profile" + (namesProfiles ? " to P\(state!.sector)" : "") }

    private func describe(_ entry: Backups.Entry) -> String {
        guard let state = state else { return "another profile" }
        if let data = entry.data[state.key] ?? nil { return (namesProfiles ? "P\(state.sector), " : "") + mouse.describe(data) }
        for sector in namesProfiles ? state.profiles : [] {
            if let data = entry.data[String(format: "%04X", sector)] ?? nil { return "P\(sector), " + mouse.describe(data) }
        }
        return "another profile"
    }

    @objc private func showBackups() {
        let menu = NSMenu()
        if let state = state, state.writable && !state.fresh && mouse.hasFactory {
            menu.addItem(withTitle: "Restore " + factoryName, action: #selector(restoreFactory), keyEquivalent: "").target = self
            menu.addItem(.separator())
        }
        let entries = Backups.list(backupId)
        if entries.isEmpty {
            menu.addItem(withTitle: "No backups yet: one is made before each save", action: nil, keyEquivalent: "").isEnabled = false
        }
        let format = DateFormatter()
        format.dateStyle = .medium
        format.timeStyle = .short
        for (index, entry) in entries.enumerated() {
            let item = NSMenuItem(title: format.string(from: entry.when) + ": " + describe(entry)
                                  + (entry.first ? " (the first)" : ""),
                                  action: usable(entry) != nil ? #selector(restoreBackup) : nil, keyEquivalent: "")
            item.tag = index
            item.target = self
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Show backups folder", action: #selector(showFolder), keyEquivalent: "").target = self
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: backups.bounds.height + 4), in: backups)
    }

    @objc private func restoreFactory() {
        let what = factoryName
        confirm("Restore \(what)?") { self.restore(nil, what) }
    }

    @objc private func restoreBackup(_ sender: NSMenuItem) {
        let entries = Backups.list(backupId)
        guard sender.tag < entries.count, let data = usable(entries[sender.tag]) else { return }
        let when = DateFormatter.localizedString(from: entries[sender.tag].when, dateStyle: .medium, timeStyle: .short)
        confirm("Restore the backup from \(when)?") { self.restore(data, "the backup from \(when)") }
    }

    @objc private func showFolder() {
        let folder = Backups.folder(backupId)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }

    private func confirm(_ question: String, _ then: @escaping () -> Void) {
        let alert = NSAlert()
        alert.messageText = question
        alert.informativeText = "The profile on the mouse is backed up first."
        alert.addButton(withTitle: "Restore")
        alert.addButton(withTitle: "Cancel")
        guard let window = view.window else { return }
        alert.beginSheetModal(for: window) { if $0 == .alertFirstButtonReturn { then() } }
    }

    private func load() {
        debounce?.invalidate(); debounce = nil
        status.show("Reading the mouse…")
        var read: MouseProtocol.State?
        var host: (switched: Bool, running: [String])?
        var powerOnRead: [Int: Bool]?
        let startedAt = sequence
        run({ hidpp in
            let first = try self.mouse.read(hidpp)
            read = first
            powerOnRead = try? StartupEffect.read(hidpp, self.device)
            guard first.host else { return }
            host = self.leaveHostMode(hidpp)
            if host!.switched { read = try self.mouse.read(hidpp) }
        }, done: {
            guard let read = read else { return }
            self.state = read
            self.powerOn = powerOnRead
            self.hostSoftware = host?.running.isEmpty == false ? host!.running : nil
            if let running = self.hostSoftware {
                Log.add(self.device.shortName, "found", "in host mode, run by " + running.joined(separator: " and "))
            }
            if host?.switched == true && !read.host && self.note.isEmpty { self.note = DevicePage.backOnboard }
            // Edits a save left unwritten stay while the mouse is off its profiles, and once back on the profile they were for.
            let keepEdits = self.editsSector >= 0 && (read.host || read.sector == self.editsSector)
            if !read.host { self.editsSector = -1 }
            let start = read.stage >= 0 ? read.stage
                : read.profile != nil && !read.stages.isEmpty ? min(self.mouse.defaultStage(read.profile!), read.stages.count - 1) : -1
            var stored = MouseSettings(dpi: read.dpi, rate: read.rate, stage: start, light: read.light, buttons: read.buttons)
            if startedAt == self.sequence && !keepEdits {
                self.current.dpi = read.dpi
                self.current.rate = read.rate
                self.current.stage = start
                self.current.buttons = read.buttons
                if !self.lightSet || self.current.light == nil { self.current.light = read.light }
                if !self.lightSet { self.dirty = false }
                let kept = self.liveOnly && read.hasLight ? self.keptLight() : nil
                if let kept = kept { self.current.light = kept; stored.light = kept }
                self.sent = MouseSettings(dpi: read.dpi, stage: start, light: self.lightSet ? self.current.light : read.light)
                if kept != nil { self.sent!.light = nil }
            }
            self.stored = stored
            self.refresh()
            self.showStatus()
            if self.note != "" { self.status.show(self.note); self.note = "" }
            if self.sent?.light == nil && self.current.light != nil && self.liveOnly { self.send(again: true) }
            self.loaded()
        })
    }

    // ---- showing ----

    private func showStatus() {
        guard let state = state else { status.show(""); return }
        if let running = hostSoftware { status.show(DevicePage.hostModeText(running, "mouse"), error: true); return }
        if state.host { status.show(DevicePage.stillHost, error: true); return }
        if !state.profileOk {
            status.show("The profile saved on the mouse is damaged. Restore a backup or the factory profile from Backups.", error: true)
            return
        }
        if state.readOnly { status.show("Read only: G-Lite shows this mouse's settings but can't change them yet"); return }
        if let buttons = current.buttons, !Bindings.hasLeft(buttons, state.buttonCount), Bindings.hasLeft(stored?.buttons, state.buttonCount) {
            status.show("No button is set to Left click. Set one to save.", error: true)
            return
        }
        let rate = stored != nil && state.onboard && current.rate > 0 && current.rate != stored!.rate
        // A format 6 to 8 mouse only takes its stages' DPI, so an edited stage waits for the save.
        // On a mouse with nothing live (the G300) everything does, the picked stage and the lighting too.
        let dpiWaits = (MouseProtocol.State.wideFormat(state.format) || state.saveOnly) && state.savable && current.stage >= 0
            && current.stage < state.stages.count
            && (current.dpi != state.stages[current.stage] || (state.saveOnly && current.stage != stored?.stage))
        let lightWaits = state.saveOnly && current.light != nil && current.light != stored?.light
        let buttons = stored != nil && current.buttons != stored!.buttons
        let waiting = (dpiWaits ? ["DPI"] : []) + (lightWaits ? ["lighting"] : []) + (buttons ? ["buttons"] : []) + (rate ? ["report rate"] : [])
        if dirty && !waiting.isEmpty {
            let text = waiting.joined(separator: " and ")
            status.show(text.prefix(1).uppercased() + text.dropFirst() + (waiting.count == 1 && !buttons ? " changes" : " change") + " when saved to the mouse")
            return
        }
        // Only formats 2 and 3 get their LED records written; on formats 1 and 4 to 8 a light set stays live.
        let liveLight = state.savable && !state.flash && !state.saveOnly && state.hasLight && !MouseProtocol.State.knownFormat(state.format)
            && stored != nil && current.light != nil && current.light != stored!.light
        status.show(!dirty ? "Matches the mouse"
                    : liveLight ? "Lighting applied to the mouse; Save to mouse doesn't keep it on this mouse"
                    : state.savable ? "Applied to the mouse, not saved on it yet" : "Applied to the mouse, not saved on it")
    }

    private func refresh() {
        refreshing = true
        defer { refreshing = false }
        syncButtons()
        let ready = state != nil
        let info = current.light.flatMap { light in shownEffects.first { $0.id == light.effect } }
        let lit = ready && state!.hasLight, known = lit && info != nil, live = ready && !state!.readOnly
        // The G300 (saveOnly) has no brightness: each colour is on or off.
        let hasColor = known && info!.color, hasSpeed = known && info!.speed, hasBrightness = known && light.effect != 0 && !state!.saveOnly
        let unsupported = ready && !lit && device.has(0x8071)
        let hasPowerOn = !(powerOn?.isEmpty ?? true)
        lightingSection.isHidden = showingButtons || ready && !lit && !unsupported && !hasPowerOn
        noteRow.isHidden = !unsupported
        for row in [effectRow, speedRow] as [RowView] { row.isHidden = ready && !lit }
        colorRow.isHidden = ready && (!lit || !shownEffects.contains { $0.color })
        // The G300 (saveOnly) has no brightness at all.
        brightRow.isHidden = ready && (!lit || state!.saveOnly)
        for (row, setting, toggle) in [(startupRow!, StartupEffect.effect, startupToggle), (demoRow!, StartupEffect.demo, demoToggle)] {
            row.isHidden = !ready || powerOn?[setting] == nil
            toggle.state = powerOn?[setting] == true ? .on : .off
        }
        let ledCount = state?.leds.count ?? 0
        ledRow.isHidden = !(ready && ledCount > 0 && current.light?.effect == MouseProtocol.eachLed)
        if ledCount > 0 {
            let names = MousePage.ledNames(ledCount)
            if pickedLed >= names.count { pickedLed = 0 }
            ledPicker.segmentCount = names.count
            for (index, name) in names.enumerated() { ledPicker.setLabel(name, forSegment: index); ledPicker.setWidth(0, forSegment: index) }
            ledPicker.selectedSegment = pickedLed
            ledPicker.isEnabled = live
        }
        // The light as saved on the mouse when there's no record of it shows no effect, so the row says why.
        effectRow.hint.stringValue = liveOnly ? "Live only: not saved to the mouse"
            : lit && current.light == nil ? "As saved on the mouse" : ""
        effects.segmentCount = shownEffects.count
        for (index, info) in shownEffects.enumerated() { effects.setLabel(info.name, forSegment: index); effects.setWidth(0, forSegment: index) }
        effects.isEnabled = lit && live
        effects.selectedSegment = known ? shownEffects.firstIndex { $0.id == light.effect } ?? -1 : -1
        colorRow.enable(hasColor)
        color.isEnabled = hasColor && live
        color.color = NSColor(rgb: eachLed(light) ? light.leds![pickedLed] : light.color)
        brightRow.enable(hasBrightness)
        bright.isEnabled = hasBrightness && live
        bright.integerValue = hasBrightness ? light.bright : 0
        brightValue.stringValue = hasBrightness ? "\(light.bright)%" : ""
        speedRow.enable(hasSpeed)
        speed.isEnabled = hasSpeed && live
        speed.doubleValue = hasSpeed ? (Double(info!.maxPeriod - light.period) * 100 / Double(info!.maxPeriod - info!.minPeriod)).rounded() : 0
        speedValue.stringValue = hasSpeed ? "\(speed.integerValue)%" : ""

        let hasStages = ready && !state!.stages.isEmpty
        let stage = !hasStages ? -1 : !state!.writable ? state!.stages.firstIndex(of: current.dpi) ?? -1
            : current.stage >= 0 && current.stage < state!.stages.count ? current.stage : -1
        var shown = hasStages ? state!.stages : []
        if stage >= 0 && state!.writable { shown[stage] = current.dpi }
        let labels = hasStages ? shown.map { "\($0)" } : ["–"]
        stages.segmentCount = labels.count
        for (index, label) in labels.enumerated() { stages.setLabel(label, forSegment: index); stages.setWidth(0, forSegment: index) }
        stages.isEnabled = hasStages && live
        stages.selectedSegment = stage
        stageRow.isHidden = ready && !hasStages
        dpi.isEnabled = live && !state!.dpis.isEmpty
        dpi.maxValue = Double(max(1, (state?.dpis.count ?? 2) - 1))
        dpi.integerValue = ready && !state!.dpis.isEmpty ? OtherDevice.nearest(state!.dpis, current.dpi) : 0
        dpiValue.stringValue = ready ? "\(current.dpi)" : ""
        let rateOn = live && !state!.rates.isEmpty && (!state!.onboard || state!.savable)
        let rate = ready ? (current.rate > 0 ? current.rate : state!.rate) : 0
        let rateLabels = ready && !state!.rates.isEmpty ? state!.rates.map { $0 >= 1000 ? "\($0 / 1000)k" : "\($0)" } : ["–"]
        rates.segmentCount = rateLabels.count
        for (index, label) in rateLabels.enumerated() { rates.setLabel(label, forSegment: index); rates.setWidth(0, forSegment: index) }
        rates.selectedSegment = ready ? state!.rates.firstIndex(of: rate) ?? -1 : -1
        rates.isEnabled = rateOn
        rateRow.isHidden = ready && state!.rates.isEmpty
        rateRow.enable(rateOn)
        rateRow.hint.stringValue = ready && state!.onboard && state!.savable ? "In Hz, on save"
            : ready && state!.onboard && !state!.readOnly ? "In Hz, from the profile" : "In Hz"
        invertRow.isHidden = !(ready && state!.canInvert)
        invert.state = ready && state!.inverted ? .on : .off
        let keepable = current.buttons == nil || Bindings.hasLeft(current.buttons, state?.buttonCount ?? 0)
            || !Bindings.hasLeft(stored?.buttons, state?.buttonCount ?? 0)
        save.isEnabled = ready && state!.savable && dirty && keepable
        save.isHidden = ready ? !state!.writable : false
        backups.isHidden = ready && !state!.writable && !mouse.hasFactory
        let picking = ready && live && state!.writable && state!.profiles.count > 1
        let profileNames = picking ? state!.profiles.map { "P\($0)" } : []
        profilePicker.segmentCount = profileNames.count
        for (index, name) in profileNames.enumerated() { profilePicker.setLabel(name, forSegment: index); profilePicker.setWidth(0, forSegment: index) }
        profilePicker.selectedSegment = picking ? state!.profiles.firstIndex(of: state!.sector) ?? -1 : -1
        profilePicker.isHidden = !picking
        save.title = picking && profilePicker.selectedSegment >= 0 ? "Save to P\(state!.sector)" : "Save to mouse"
        let stageText = stage >= 0 && ready ? "Stage \(stage + 1) of \(state!.stages.count)"
            + (current.dpi != state!.stages[stage] ? ", was \(state!.stages[stage])" : "") : ""
        let rateText = rate > 0 ? "\(rate) Hz report rate" + (ready && rate != state!.rate ? " after saving" : "") : ""
        picture.display(lit ? current.light : MouseLight(effect: 0), dpi: ready ? current.dpi : 0, stage: stageText, rate: rateText)
        revert.isEnabled = dirty
    }
}
