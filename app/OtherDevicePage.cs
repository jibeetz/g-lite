using System;
using System.Collections.Generic;
using System.Drawing;
using System.Globalization;
using System.Linq;
using System.Windows.Forms;

class OtherDevicePage : DevicePage
{
    // current is on the screen, sent is on the device, stored is what was read at load, and remembered holds only what the user changed:
    // it's sent again at each load.
    OtherSettings current = new OtherSettings(), stored, sent, remembered, rememberedAtLoad;
    OtherDevice.State state;
    bool loading, dirty;
    volatile bool releasePending;
    // What the keys given back (ReleaseIfStopped) came to, set on the work queue: the status line until the next change, so the
    // screen's own read doesn't clear it.
    volatile string releasedNote;
    // Set by an Easy-Switch, so the device's return reads it again.
    volatile bool switched;
    // Buttons remapped here, which the mouse forgets when it resets: each time it connects again, the screen reads it, which sends
    // them again. Loaded is set after the first read, which opened the connection itself.
    volatile bool keepsButtons, loaded;
    // Loads queued and not yet read: a connection one of them opens (or work queued before it) needs no other load, which would
    // open the connection again, and again, while the mouse is away.
    int loadsQueued;
    int sequence;
    readonly Timer debounce = new Timer { Interval = 120 };

    // A section for each feature the device has, a setting per row; Easy-Switch is left out once read with one computer. The Bindings
    // view has its own (bindingRows): the mouse's buttons or the keyboard's keys, as on the G mice.
    readonly RowLayout rows, bindingRows;
    readonly SegmentedPicker viewPick;
    bool showingBindings;
    Slider bright, dpi, shift, level;
    Label brightValue, dpiValue, shiftValue, levelValue;
    RowText shiftText, autoText, levelText, effectText;
    Toggle shiftOn, invert, thumb, natural, light, auto, saver, mediaKeys;
    Dropdown effect;
    readonly Toggle[] disableToggles = new Toggle[OtherDevice.DisableBits.Length];
    readonly int[] disableRows = new int[OtherDevice.DisableBits.Length];
    int effectRow, saverRow, mediaKeysRow;
    readonly RowText[] delayTexts = new RowText[3];
    readonly Dropdown[] delayDropdowns = new Dropdown[3];
    SegmentedPicker hosts, crown, platform, wheelMode;
    RoundedBox hostsBox, backlightBox, keysBox, crownBox, wheelBox, thumbBox, buttonsBox;
    int platformRow, wheelModeRow, thumbRow, naturalRow;
    // A row for each of the mouse's buttons that can be remapped, filled once it's read.
    const int MaxButtons = 8;
    readonly RowText[] buttonTexts = new RowText[MaxButtons];
    readonly Dropdown[] buttonDropdowns = new Dropdown[MaxButtons];
    readonly int[] buttonRows = new int[MaxButtons];
    // The keys 0x1C00 lets be changed, a row each (ButtonRows has up to 20), the rows shown once read; the hint on the heading's line.
    const int MaxKeys = 20;
    readonly int[] keyRows = new int[MaxKeys];
    ButtonRows keyAssignments;
    RoundedBox keyAssignmentsBox;
    Label keyAssignmentsHeading, keyAssignmentsHint;
    bool storingKeys;
    readonly FlatButton backupsButton;
    readonly Control sheet;
    int autoRow, levelRow;
    readonly int[] delayRows = new int[3];
    readonly KeyPicture picture;
    readonly BacklightPicture backlightPicture;
    KeyLayout isoModel;
    bool isoShown, pageShown;
    const int HostsWidth = 336, PictureHeight = 168;

    internal override bool Busy { get { return debounce.Enabled; } }

    protected override bool ReopensWhenFound { get { return switched || keepsButtons; } }

    // From the work queue, when the connection opens or the receiver says the device is back.
    protected override void Opened(Hidpp hidpp)
    {
        bool reload = switched || (keepsButtons && loaded && System.Threading.Thread.VolatileRead(ref loadsQueued) == 0);
        if (reload && IsHandleCreated) BeginInvoke((Action)(() => { switched = false; Load(); }));
    }

    // The picture's effect moves only while the screen is shown.
    public override void Shown() { pageShown = true; base.Shown(); RefreshControls(); }

    public override void Hidden() { pageShown = false; base.Hidden(); RefreshControls(); }

    protected override void Dispose(bool disposing)
    {
        if (disposing && backlightPicture != null) backlightPicture.Dispose();
        base.Dispose(disposing);
    }

    string Remembered { get { return "device." + found.SettingsKey; } }

    string Noun { get { return found.Kind == "mouse" || found.Kind == "keyboard" ? found.Kind : "device"; } }

    public OtherDevicePage(FoundDevice found, Hidpp fake)
        : base(found, fake, found.ShortName, "device", "profile." + found.SettingsKey + ".")
    {
        debounce.Tick += (sender, e) => { debounce.Stop(); Send(); };
        remembered = OtherSettings.FromText(Settings.Get(Remembered));
        rememberedAtLoad = remembered.Clone();
        keepsButtons = remembered.Buttons.Count > 0;
        var model = OtherDevice.Picture(found);
        // The picture stays above the rows, which scroll under it. It only shows the backlight, so it takes no clicks.
        if (model != null)
        {
            var ansi = KeyLayout.Load(model);
            isoModel = ansi.Iso();
            picture = Ui.Add(this, new KeyPicture(ansi) { Live = true, Enabled = false }, 20, BodyTop, Rows.Width, PictureHeight);
            backlightPicture = new BacklightPicture(picture);
        }
        sheet = (picture != null ? UseBody(BodyTop + PictureHeight + PictureGap) : UseBody()).Sheet;
        rows = new RowLayout(sheet);
        bindingRows = new RowLayout(sheet);
        if (found.Has(0x1C00) || (found.Has(0x1B04) && found.Kind == "mouse"))
        {
            viewPick = Ui.Add(this, new SegmentedPicker { Items = new[] { "Settings", "Bindings" }, AccessibleName = "View", Visible = false },
                440, 72, 196, 32);
            viewPick.Picked += index => ShowView(index == 1);
        }
        if (found.Has(0x8040)) Brightness();
        if (found.Has(0x2201)) Pointer();
        if (found.Has(0x2110) || found.Has(0x2111) || found.Has(0x2121)) Wheel();
        if (found.Has(0x2150) || (found.Has(0x6501) && found.Kind == "mouse")) ThumbWheel();
        if (found.Has(0x1B04) && found.Kind == "mouse") Buttons();
        if (found.Has(0x1982)) Backlight();
        if (found.Has(0x4600)) Crown();
        if (found.Has(0x40A3) || found.Has(0x4521) || found.Has(0x4531)) KeySettings();
        if (found.Has(0x1C00))
        {
            KeyAssignments();
            backupsButton = BackupsButton("keyboard's key assignments");
            backupsButton.Click += (s, e) => ShowBackups();
        }
        if (found.Has(0x1814)) EasySwitch();
        RefreshControls();
        // Keys a stopped Logi Options+ left diverted are given back at the first read, which a screen not shown also makes
        // (SendsAgain), so the preset it sends again isn't skipped.
        releasePending = found.Has(0x1B04);
        if (remembered.ToText() != "") Load();
    }

    protected override bool SendsAgain { get { return base.SendsAgain || releasePending; } }

    // Logi Options+ installed but not running: keys it diverted are dead until the device reconnects. Off in the demo; the traces
    // replace it.
    public static Func<bool> OptionsPlusStopped = () => LogitechSoftware.ByIds(new[] { "optionsplus" })[0]
        .State(LogitechSoftware.RunningProcesses()) == SoftwareState.Stopped;

    // On the work queue. The check lists the PC's processes, so it stays off the UI thread.
    void ReleaseIfStopped(Hidpp device)
    {
        bool stopped;
        try { stopped = OptionsPlusStopped(); }
        catch (Exception ex) { Log.Add(DeviceLabel, "error", "Couldn't look for Logi Options+: " + ex.Message); stopped = false; }
        if (!stopped) return;
        int released = OtherDevice.ReleaseDiverted(device);
        bool crownReleased = false;
        if (found.Has(0x4600))
            try { crownReleased = OtherDevice.ReleaseCrown(device); }
            catch (HidppError) { }
        var gestures = new List<int>();
        if (found.Has(0x6501))
            try { gestures = OtherDevice.ReleaseGestures(device); }
            catch (HidppError) { }
        var parts = new List<string>();
        if (crownReleased) parts.Add("The crown");
        if (gestures.Contains(46)) parts.Add("The thumb wheel");
        int otherGestures = gestures.Count(id => id != 46);
        if (otherGestures > 0) parts.Add(otherGestures + (otherGestures == 1 ? " gesture" : " gestures"));
        string key = found.Kind == "mouse" ? " button" : " key";
        if (released > 0) parts.Add(released + key + (released == 1 ? "" : "s"));
        for (int index = 1; index < parts.Count; index++) parts[index] = parts[index].Replace("The ", "the ");
        if (parts.Count > 0) releasedNote = string.Join(" and ", parts) + " Logi Options+ had taken over work again.";
    }

    // When Settings stops Logi Options+. A device that's away (switched, asleep) fails quietly: it gets its keys back when it
    // reconnects anyway.
    public void ReleaseKeys()
    {
        if (!found.Has(0x1B04) || switched) return;
        RunOnDevice(ReleaseIfStopped, () => { if (releasedNote != null) ShowStatus(releasedNote); }, message => { });
    }

    void Brightness()
    {
        Label heading;
        var box = rows.Section(found.Kind == "device" ? "Screens" : "Brightness", out heading);
        int y = rows.Row(box);
        Rows.Row(box, y, "Brightness", found.Kind == "device" ? "Key screens; Logi Options+ may set it again" : "Logi Options+ may set it again");
        bright = Rows.Slider(box, y, "Brightness", out brightValue);
        bright.Changed += (sender, e) => Change(OtherSettings.Bright, bright.Value);
    }

    void Pointer()
    {
        Label heading;
        var box = rows.Section("Pointer", out heading);
        int y = rows.Row(box);
        Rows.Row(box, y, "Speed", "");
        dpi = Rows.Slider(box, y, "Speed", out dpiValue);
        dpi.Step = 1;
        // A mouse with one DPI shows it, read-only.
        dpi.ZeroWhenOff = false;
        dpi.Changed += (sender, e) =>
        {
            if (state != null && dpi.Value < state.Dpis.Length) Change(OtherSettings.Dpi, state.Dpis[dpi.Value]);
        };
    }

    void Wheel()
    {
        Label heading;
        var box = wheelBox = rows.Section("Scroll wheel", out heading);
        if (found.Has(0x2110) || found.Has(0x2111))
        {
            int y = wheelModeRow = rows.Row(box);
            Rows.Row(box, y, "Mode", "The mode shift button switches it too");
            wheelMode = Rows.Picker(box, y, "Wheel mode", new[] { "Ratchet", "Free spin" });
            wheelMode.Picked += picked => Change(OtherSettings.WheelMode, picked == 0 ? 1 : 0);
            y = rows.Row(box);
            Rows.Row(box, y, "SmartShift", "Ratchet to free spin when you scroll fast");
            shiftOn = Rows.Toggle(box, y, "SmartShift");
            shiftOn.Changed += () => Change(OtherSettings.Shift, shiftOn.Checked ? shift.Value + 1 : 255);
            y = rows.Row(box);
            shiftText = Rows.Row(box, y, "Switch to free spin at", "Turns a second");
            shift = Rows.Slider(box, y, "Switch to free spin at", out shiftValue);
            shift.Max = 49;
            shift.Step = 1;
            shift.Changed += (sender, e) => Change(OtherSettings.Shift, shift.Value + 1);
        }
        if (found.Has(0x2121))
        {
            int y = rows.Row(box);
            Rows.Row(box, y, "Invert scrolling", "");
            invert = Rows.Toggle(box, y, "Invert scrolling");
            invert.Changed += () => Change(OtherSettings.Invert, invert.Checked ? 1 : 0);
        }
    }

    // 0x2150's invert (the MX Master 3S), or 0x6501's natural scrolling (the MX Master, whose thumb wheel is a gesture).
    void ThumbWheel()
    {
        Label heading;
        var box = thumbBox = rows.Section("Thumb wheel", out heading);
        if (found.Has(0x2150))
        {
            int y = thumbRow = rows.Row(box);
            Rows.Row(box, y, "Invert", "");
            thumb = Rows.Toggle(box, y, "Invert the thumb wheel");
            thumb.Changed += () => Change(OtherSettings.Thumb, thumb.Checked ? 1 : 0);
        }
        if (found.Has(0x6501))
        {
            int y = naturalRow = rows.Row(box);
            Rows.Row(box, y, "Natural scrolling", "Turns its direction around");
            natural = Rows.Toggle(box, y, "Natural scrolling");
            natural.Changed += () => Change(OtherSettings.Natural, natural.Checked ? 1 : 0);
        }
    }

    // What each button does, among the buttons the mouse lets it take the action of (0x1B04's groups). Done by the mouse, not by
    // software, so only these.
    void Buttons()
    {
        Label heading;
        buttonsBox = bindingRows.Section("Buttons", out heading);
        for (int index = 0; index < MaxButtons; index++)
        {
            int slot = index;
            int y = buttonRows[index] = bindingRows.Row(buttonsBox);
            buttonTexts[index] = Rows.Row(buttonsBox, y, "", index == 0 ? "Sent again each time the mouse connects" : "");
            buttonDropdowns[index] = Rows.Dropdown(buttonsBox, y, "Button " + (index + 1));
            buttonDropdowns[index].Picked += picked =>
            {
                var buttons = RemappableButtons();
                if (slot < buttons.Length) ChangeButton(buttons[slot], state.ActionsOf(buttons[slot])[picked]);
            };
        }
    }

    int[] RemappableButtons()
    {
        if (state == null) return new int[0];
        return state.Buttons.Select(button => button.Id).Where(current.Buttons.ContainsKey).Take(MaxButtons).ToArray();
    }

    void ChangeButton(int control, int action)
    {
        if (loading || state == null || !current.Buttons.ContainsKey(control)) return;
        current.Buttons[control] = action;
        if (action == control) remembered.Buttons.Remove(control);
        else remembered.Buttons[control] = action;
        Changed();
    }

    void Backlight()
    {
        Label heading;
        var box = backlightBox = rows.Section("Backlight", out heading);
        // Plugged in, the MX Keys S's hand sensor seems off: turned on, it stays dark until a key is pressed.
        // On battery it lights at once (tried on a real one, 2026-11). The MX Mechanical Mini does the same plugged in (tried on a real one, 2026-11-26).
        int y = rows.Row(box);
        Rows.Row(box, y, "Backlight", "Plugged in, lights up at the next key");
        light = Rows.Toggle(box, y, "Backlight");
        light.Changed += () => Change(OtherSettings.Light, light.Checked ? 1 : 0);
        y = autoRow = rows.Row(box);
        autoText = Rows.Row(box, y, "Automatic", "Follows the room's light");
        auto = Rows.Toggle(box, y, "Automatic");
        auto.Changed += () => Change(OtherSettings.Auto, auto.Checked ? 1 : 0);
        y = levelRow = rows.Row(box);
        levelText = Rows.Row(box, y, "Level", "When not automatic");
        level = Rows.Slider(box, y, "Level", out levelValue);
        level.Step = 1;
        // Its level shows while Automatic sets it.
        level.ZeroWhenOff = false;
        level.Changed += (sender, e) => Change(OtherSettings.Level, level.Value);
        y = effectRow = rows.Row(box);
        effectText = Rows.Row(box, y, "Effect", "Fn and the light key switch it too");
        effect = Rows.Dropdown(box, y, "Effect");
        effect.Picked += picked => Change(OtherSettings.Effect, EffectChoices()[picked]);
        string[] names = { "Hands away", "Hands near", "Plugged in" };
        for (int index = 0; index < names.Length; index++)
        {
            int setting = OtherSettings.Delays[index];
            y = delayRows[index] = rows.Row(box);
            delayTexts[index] = Rows.Row(box, y, names[index], "Fades after");
            delayDropdowns[index] = Rows.Dropdown(box, y, "Fades after, " + names[index].ToLowerInvariant());
            delayDropdowns[index].Picked += picked => Change(setting, DelayChoices(current[setting])[picked]);
        }
        y = saverRow = rows.Row(box);
        Rows.Row(box, y, "Battery saving", "Backlight off below 10%");
        saver = Rows.Toggle(box, y, "Battery saving");
        saver.Changed += () => Change(OtherSettings.Saver, saver.Checked ? 1 : 0);
    }

    // The keyboard's own numbers, as Logi Options+ shows them: 0 is off (an MX Mechanical Mini, 2026-11-26).
    static string LevelText(int value, int levels) { return value + " of " + (levels - 1); }

    int[] EffectChoices()
    {
        return OtherDevice.EffectIds.Where(id => state == null || (state.Effects >> id & 1) != 0).ToArray();
    }

    // Logi Options+'s Crown mode; what a turn does, Options+ decides on the PC.
    void Crown()
    {
        Label heading;
        var box = crownBox = rows.Section("Crown", out heading);
        int y = rows.Row(box);
        Rows.Row(box, y, "Mode", "");
        crown = Rows.Picker(box, y, "Crown mode", new[] { "Ratchet", "Free spin" });
        crown.Picked += picked => Change(OtherSettings.Crown, picked == 0 ? 1 : 0);
    }

    void KeySettings()
    {
        Label heading;
        keysBox = rows.Section("Keys", out heading);
        if (found.Has(0x4531))
        {
            int y = platformRow = rows.Row(keysBox);
            Rows.Row(keysBox, y, "Layout", "For this computer");
            platform = Rows.Picker(keysBox, y, "Layout", new string[0]);
            platform.Picked += picked => Change(OtherSettings.Platform, picked);
        }
        if (found.Has(0x40A3))
        {
            int y = mediaKeysRow = rows.Row(keysBox);
            Rows.Row(keysBox, y, "F1–F12 as media keys", "Fn and Esc switch it too");
            mediaKeys = Rows.Toggle(keysBox, y, "F1–F12 as media keys");
            mediaKeys.Changed += () => Change(OtherSettings.MediaKeys, mediaKeys.Checked ? 1 : 0);
        }
        if (!found.Has(0x4521)) return;
        for (int index = 0; index < OtherDevice.DisableBits.Length; index++)
        {
            int bit = OtherDevice.DisableBits[index];
            string name = "Disable " + OtherDevice.DisableNames[index];
            int y = disableRows[index] = rows.Row(keysBox);
            Rows.Row(keysBox, y, name, "");
            var toggle = disableToggles[index] = Rows.Toggle(keysBox, y, name);
            toggle.Changed += () => Change(OtherSettings.Disabled,
                toggle.Checked ? current[OtherSettings.Disabled] | bit : current[OtherSettings.Disabled] & ~bit);
        }
    }

    // What each key the keyboard lets be changed does (0x1C00). Stored on the keyboard for this computer, so neither remembered nor
    // sent again; a key Logi Options+ takes over (0x1B04) does what Options+ says instead (OpenLogi's notes).
    void KeyAssignments()
    {
        keyAssignmentsBox = bindingRows.Section("Keys", out keyAssignmentsHeading);
        for (int index = 0; index < MaxKeys; index++) keyRows[index] = bindingRows.Row(keyAssignmentsBox);
        // At the right of the heading's line, like the G keys' (KeyboardPage); RefreshControls keeps it there.
        keyAssignmentsHint = Value(sheet, 220, 0, Rows.Width - 200);
        keyAssignments = new ButtonRows(keyAssignmentsBox, OtherDevice.KeyActions, keyAssignmentsHint);
        keyAssignments.Assigned += AssignKey;
    }

    internal void RecordedKeys(Keys keys) { if (keyAssignments != null) keyAssignments.Recorded(keys); }

    void ShowView(bool bindings)
    {
        showingBindings = bindings;
        if (keyAssignments != null) keyAssignments.Recording = -1;
        RefreshControls();
    }

    string BackupId { get { return found.SettingsKey; } }

    // Each key is stored at once, after a backup of them all (Backups skips one that matches the last).
    void AssignKey(int row, byte[] binding)
    {
        if (loading || storingKeys || state == null || row >= state.Keys.Length) return;
        var at = state;
        int control = at.Keys[row];
        var want = OtherDevice.KeyAction(at, control, binding);
        var previous = at.Assigned[row];
        int picked = Bindings.Find(OtherDevice.KeyActions, binding);
        LogUserAction(OtherDevice.ButtonName(control) + ": " + (picked >= 0 ? OtherDevice.KeyActions[picked].Name : Bindings.Describe(binding)));
        storingKeys = true;
        at.Assigned[row] = want;
        RefreshControls();
        ShowStatus("Storing on the keyboard…");
        byte[] readBack = null;
        RunOnDevice(device =>
        {
            var now = OtherDevice.ReadKeys(device, at);
            Backups.Save(BackupId, now, DeviceLabel);
            OtherDevice.StoreKey(device, at, control, want, now[control.ToString("X4")]);
            readBack = OtherDevice.ReadKey(device, at, control);
        }, () =>
        {
            storingKeys = false;
            SetAssigned(control, readBack);
            RefreshControls();
            ShowStatus("Stored on the keyboard.");
        }, message =>
        {
            storingKeys = false;
            SetAssigned(control, previous);
            RefreshControls();
            ShowStatus(message, true);
        });
    }

    // In the state shown now: a load queued before the write may have replaced the one the write started from.
    void SetAssigned(int control, byte[] action)
    {
        int index = state == null ? -1 : Array.IndexOf(state.Keys, control);
        if (index >= 0) state.Assigned[index] = action;
    }

    void ShowBackups()
    {
        bool ready = state != null && state.Keys.Length > 0 && !storingKeys;
        BackupMenu(backupsButton, BackupId, ready ? "Restore the factory key assignments" : null,
            () => RestoreKeys(null, "the factory key assignments"),
            entry =>
            {
                int changed = entry.Data.Values.Count(action => action != null && action.Length >= 8 && (action[7] & 1) != 0);
                return changed == 0 ? "every key its own" : changed + (changed == 1 ? " key changed" : " keys changed");
            },
            entry => ready && state.Keys.All(control => entry.Get(control.ToString("X4")) != null && entry.Get(control.ToString("X4")).Length >= 8),
            entry => RestoreKeys(entry, "the backup from " + When(entry)));
    }

    // A null backup gives each key its own action back.
    void RestoreKeys(Backups.Entry entry, string what)
    {
        var at = state;
        if (at == null || storingKeys) return;
        storingKeys = true;
        RefreshControls();
        LogUserAction("Restore " + what);
        ShowStatus("Restoring " + what + "…");
        RunOnDevice(device =>
        {
            var now = OtherDevice.ReadKeys(device, at);
            Backups.Save(BackupId, now, DeviceLabel);
            foreach (int control in at.Keys)
            {
                string name = control.ToString("X4");
                var want = entry == null ? OtherDevice.KeyAction(at, control, OtherDevice.KeyActions[0].Bytes) : entry.Get(name);
                OtherDevice.StoreKey(device, at, control, want, now[name]);
            }
        }, () =>
        {
            storingKeys = false;
            Note = "Restored " + what;
            Load();
        }, message =>
        {
            // Some keys may be restored already: the screen reads them all again.
            storingKeys = false;
            Note = "Restoring stopped: " + message;
            Load();
        });
    }

    void EasySwitch()
    {
        Label heading;
        hostsBox = rows.Section("Easy-Switch", out heading);
        int y = rows.Row(hostsBox);
        Rows.Row(hostsBox, y, "Computer", "Switching sends the " + Noun + " there");
        hosts = Rows.Picker(hostsBox, y, "Computer", new string[0], HostsWidth);
        hosts.Picked += AskSwitch;
    }

    string HostName(int host)
    {
        var name = state != null && host < state.Names.Length ? state.Names[host] : null;
        return (host + 1)
            + (state != null && host < state.Paired.Length && !state.Paired[host] ? ": –" : name == null ? "" : ": " + name);
    }

    void AskSwitch(int host)
    {
        if (state == null || host == state.Host) return;
        hosts.Index = state.Host;
        hosts.Invalidate();
        if (!state.Paired[host])
        {
            ShowStatus("Nothing is paired on computer " + (host + 1) + " yet. Pair it with the Easy-Switch button first.");
            return;
        }
        var name = state.Names[host] ?? "computer " + (host + 1);
        ShowStatus("Switch the " + Noun + " to " + name + "? It leaves this PC until you switch back"
                + (state.PairedKnown ? "." : ". If nothing is paired there, press its Easy-Switch button to come back."),
            false, () => Switch(host), "Switch");
    }

    void Switch(int host)
    {
        LogUserAction("Switch to computer " + (host + 1));
        RunOnDevice(device => OtherDevice.Switch(device, host), () =>
        {
            // The picker shows where the device is now, until it comes back (Opened) or the page is shown again.
            switched = true;
            state.Host = host;
            hosts.Index = host;
            hosts.Invalidate();
            ShowStatus("Switched to computer " + (host + 1) + ". Press the Easy-Switch button to come back.");
        });
    }

    void Change(int setting, int value)
    {
        if (loading || state == null || current[setting] < 0) return;
        current[setting] = value;
        if (Remembers(setting)) remembered[setting] = value;
        Changed();
    }

    // The keyboard keeps these and changes them with its own keys (Fn and Esc, Fn and the light key), and the mouse its wheel mode
    // with its button: sent again at each load, they would undo a change made there.
    static bool Remembers(int setting)
    {
        return setting != OtherSettings.Effect && setting != OtherSettings.MediaKeys && setting != OtherSettings.Platform
            && setting != OtherSettings.WheelMode;
    }

    void Changed()
    {
        keepsButtons = remembered.Buttons.Count > 0;
        dirty = true;
        releasedNote = null;
        sequence++;
        Edited();
        RefreshControls();
        ClearStatus();
        // While a slider moves, sent at most every 120 ms rather than once it stops.
        if (!debounce.Enabled) debounce.Start();
    }

    void RefreshControls()
    {
        loading = true;
        bool ready = state != null;
        if (bright != null)
        {
            bool on = ready && current[OtherSettings.Bright] >= 0;
            bright.Enabled = on;
            bright.Max = ready ? state.BrightMax : 100;
            bright.Value = Math.Max(0, current[OtherSettings.Bright]);
            brightValue.Text = !on ? ""
                : state.BrightMax == 100 ? current[OtherSettings.Bright] + "%"
                : current[OtherSettings.Bright] + " of " + state.BrightMax;
        }
        if (dpi != null)
        {
            bool on = ready && current[OtherSettings.Dpi] > 0;
            dpi.Enabled = on && state.Dpis.Length > 1;
            dpi.Max = on ? Math.Max(1, state.Dpis.Length - 1) : 100;
            dpi.Value = on ? OtherDevice.Nearest(state.Dpis, current[OtherSettings.Dpi]) : 0;
            dpiValue.Text = on ? current[OtherSettings.Dpi] + " DPI" : "";
        }
        if (shiftOn != null)
        {
            int threshold = current[OtherSettings.Shift];
            bool has = ready && threshold >= 0, on = has && threshold < 255;
            shiftOn.Enabled = has;
            shiftOn.Checked = on;
            shift.Enabled = on;
            shift.Value = Math.Max(0, Math.Min(49, (on ? threshold : ready ? state.ShiftDefault : 10) - 1));
            shiftText.Enable(on);
            shiftValue.Text = on ? (threshold / 4.0).ToString("0.##", CultureInfo.InvariantCulture) + "/s" : "";
        }
        if (wheelMode != null)
        {
            wheelMode.Enabled = ready && current[OtherSettings.WheelMode] >= 0;
            wheelMode.Index = current[OtherSettings.WheelMode] == 1 ? 0 : current[OtherSettings.WheelMode] == 0 ? 1 : -1;
            wheelMode.Invalidate();
            rows.ShowRow(wheelBox, wheelModeRow, !ready || current[OtherSettings.WheelMode] >= 0);
        }
        if (invert != null)
        {
            invert.Enabled = ready && current[OtherSettings.Invert] >= 0;
            invert.Checked = current[OtherSettings.Invert] == 1;
        }
        if (thumb != null)
        {
            thumb.Enabled = ready && current[OtherSettings.Thumb] >= 0;
            thumb.Checked = current[OtherSettings.Thumb] == 1;
            rows.ShowRow(thumbBox, thumbRow, !ready || current[OtherSettings.Thumb] >= 0);
        }
        if (natural != null)
        {
            natural.Enabled = ready && current[OtherSettings.Natural] >= 0;
            natural.Checked = current[OtherSettings.Natural] == 1;
            rows.ShowRow(thumbBox, naturalRow, !ready || current[OtherSettings.Natural] >= 0);
        }
        if (thumbBox != null) rows.ShowSection(thumbBox, !ready || current[OtherSettings.Thumb] >= 0 || current[OtherSettings.Natural] >= 0);
        if (buttonsBox != null)
        {
            var buttons = RemappableButtons();
            for (int index = 0; index < MaxButtons; index++)
            {
                bool has = index < buttons.Length;
                bindingRows.ShowRow(buttonsBox, buttonRows[index], has);
                if (!has) continue;
                var actions = state.ActionsOf(buttons[index]);
                string name = OtherDevice.ButtonName(buttons[index]);
                buttonTexts[index].Title.Text = name;
                buttonDropdowns[index].AccessibleName = name;
                buttonDropdowns[index].Items.Clear();
                buttonDropdowns[index].Items.AddRange(actions.Select(OtherDevice.ButtonName));
                buttonDropdowns[index].Index = Array.IndexOf(actions, current.Buttons[buttons[index]]);
            }
            bindingRows.ShowSection(buttonsBox, buttons.Length > 0);
        }
        if (light != null)
        {
            bool lit = current[OtherSettings.Light] == 1;
            light.Enabled = ready && current[OtherSettings.Light] >= 0;
            light.Checked = lit;
            auto.Enabled = ready && current[OtherSettings.Auto] >= 0 && lit;
            autoText.Enable(auto.Enabled);
            auto.Checked = lit && current[OtherSettings.Auto] == 1;
            bool manual = ready && current[OtherSettings.Level] >= 0 && lit && current[OtherSettings.Auto] != 1;
            // A level only the keyboard's keys set is shown as read, the slider off.
            bool readOnly = ready && current[OtherSettings.Level] < 0 && state.LevelNow >= 0;
            int shownLevel = readOnly ? state.LevelNow : current[OtherSettings.Level];
            level.Enabled = manual;
            level.Max = ready && state.Levels > 1 ? state.Levels - 1 : 1;
            level.Value = Math.Max(0, shownLevel);
            levelText.Enable(manual || (readOnly && lit));
            levelText.Hint.Text = readOnly ? "Set with the keyboard's backlight keys" : "When not automatic";
            levelValue.Text = ready && shownLevel >= 0 ? LevelText(shownLevel, state.Levels) : "";
            bool delays = ready && current[OtherSettings.Away] > 0 && lit;
            for (int index = 0; index < delayDropdowns.Length; index++)
            {
                int seconds = current[OtherSettings.Delays[index]];
                var choices = DelayChoices(seconds);
                delayDropdowns[index].Items.Clear();
                delayDropdowns[index].Items.AddRange(choices.Select(DelayText));
                delayDropdowns[index].Index = Array.IndexOf(choices, seconds);
                delayDropdowns[index].Enabled = delays;
                delayTexts[index].Enable(delays);
            }
            var effects = EffectChoices();
            bool hasEffect = ready && current[OtherSettings.Effect] >= 0;
            effect.Items.Clear();
            effect.Items.AddRange(effects.Select(id => OtherDevice.EffectNames[Array.IndexOf(OtherDevice.EffectIds, id)]));
            effect.Index = Array.IndexOf(effects, current[OtherSettings.Effect]);
            effect.Enabled = hasEffect && lit;
            effectText.Enable(hasEffect && lit);
            saver.Enabled = ready && current[OtherSettings.Saver] >= 0;
            saver.Checked = current[OtherSettings.Saver] == 1;
            // Once read, the rows the keyboard doesn't have go: on its first firmware, the MX Mechanical Mini's backlight is only on or off.
            rows.ShowRow(backlightBox, effectRow, !ready || hasEffect);
            rows.ShowRow(backlightBox, saverRow, !ready || current[OtherSettings.Saver] >= 0);
            rows.ShowRow(backlightBox, autoRow, !ready || current[OtherSettings.Auto] >= 0);
            rows.ShowRow(backlightBox, levelRow, !ready || shownLevel >= 0);
            foreach (int row in delayRows) rows.ShowRow(backlightBox, row, !ready || current[OtherSettings.Away] > 0);
        }
        if (crown != null)
        {
            crown.Enabled = ready && current[OtherSettings.Crown] >= 0;
            crown.Index = current[OtherSettings.Crown] == 1 ? 0 : current[OtherSettings.Crown] == 0 ? 1 : -1;
            crown.Invalidate();
            rows.ShowSection(crownBox, !ready || current[OtherSettings.Crown] >= 0);
        }
        if (keysBox != null)
        {
            if (platform != null)
            {
                bool has = ready && current[OtherSettings.Platform] >= 0;
                platform.Items = has ? state.PlatformNames : new[] { "Windows", "macOS" };
                platform.Enabled = has;
                platform.Index = has ? current[OtherSettings.Platform] : -1;
                platform.Invalidate();
                rows.ShowRow(keysBox, platformRow, !ready || has);
            }
            if (mediaKeys != null)
            {
                mediaKeys.Enabled = ready && current[OtherSettings.MediaKeys] >= 0;
                mediaKeys.Checked = current[OtherSettings.MediaKeys] == 1;
                rows.ShowRow(keysBox, mediaKeysRow, !ready || current[OtherSettings.MediaKeys] >= 0);
            }
            for (int index = 0; index < disableToggles.Length; index++)
            {
                if (disableToggles[index] == null) continue;
                bool can = ready && current[OtherSettings.Disabled] >= 0 && (state.Disableable & OtherDevice.DisableBits[index]) != 0;
                disableToggles[index].Enabled = can;
                disableToggles[index].Checked = can && (current[OtherSettings.Disabled] & OtherDevice.DisableBits[index]) != 0;
                rows.ShowRow(keysBox, disableRows[index], !ready || can);
            }
            rows.ShowSection(keysBox, !ready || current[OtherSettings.MediaKeys] >= 0 || current[OtherSettings.Disabled] >= 0
                || current[OtherSettings.Platform] >= 0);
        }
        if (picture != null)
        {
            if (!isoShown && isoModel != null && ready && KeyLayout.IsIso(state.LayoutCode))
            {
                isoShown = true;
                picture.SetModel(isoModel);
            }
            // As bright as the level (0 is off); full when the keyboard has no levels.
            int pictureLevel = current[OtherSettings.Level] >= 0 || !ready ? current[OtherSettings.Level] : state.LevelNow;
            double brightness = ready && pictureLevel >= 0 && state.Levels > 1 ? pictureLevel / (double)(state.Levels - 1) : 1;
            backlightPicture.Show(ready && current[OtherSettings.Light] == 1, brightness, current[OtherSettings.Effect], pageShown);
        }
        if (hosts != null)
        {
            int count = ready ? state.Hosts : 0;
            rows.ShowSection(hostsBox, !ready || count > 1);
            hosts.Items = count > 1 ? Enumerable.Range(0, count).Select(HostName).ToArray() : new[] { "1", "2", "3" };
            hosts.Enabled = count > 1;
            hosts.Index = count > 1 ? state.Host : -1;
            hosts.Invalidate();
        }
        if (keyAssignments != null)
        {
            int count = ready ? Math.Min(MaxKeys, state.Keys.Length) : 0;
            for (int index = 0; index < MaxKeys; index++) bindingRows.ShowRow(keyAssignmentsBox, keyRows[index], index < count);
            bindingRows.ShowSection(keyAssignmentsBox, count > 0);
        }
        foreach (var control in new Control[] { bright, dpi, shift, level }) if (control != null) control.Invalidate();
        // Bindings is offered once the device has read with something to bind; until then, and without, the screen shows Settings.
        bool bindable = ready && (RemappableButtons().Length > 0 || (keyAssignments != null && state.Keys.Length > 0));
        if (!bindable && showingBindings) { showingBindings = false; if (keyAssignments != null) keyAssignments.Recording = -1; }
        if (viewPick != null)
        {
            viewPick.Visible = bindable;
            viewPick.Index = showingBindings ? 1 : 0;
            viewPick.Invalidate();
        }
        int settingsHeight = rows.Place(Scaled, !showingBindings), bindingsHeight = bindingRows.Place(Scaled, showingBindings);
        FitBody(showingBindings ? bindingsHeight : settingsHeight);
        // After the rows are placed: the row a key is recorded in moves its key field there.
        if (keyAssignments != null)
        {
            keyAssignmentsHint.Top = keyAssignmentsHeading.Top;
            keyAssignmentsHint.Visible = keyAssignmentsHeading.Visible;
            keyAssignments.Show(ready ? state.Keys.Select(OtherDevice.ButtonName).ToArray() : new string[0],
                ready ? state.Assigned.Select(OtherDevice.KeyBinding).ToArray() : null, ready && !storingKeys,
                "Stored on the keyboard, for this computer");
        }
        loading = false;
    }

    static readonly int[] DelaySteps = { 5, 10, 15, 30, 60, 120, 300, 600, 1800, 3600 };

    // The usual delays, with the keyboard's own when it isn't one of them.
    static int[] DelayChoices(int seconds)
    {
        return seconds <= 0 || DelaySteps.Contains(seconds)
            ? DelaySteps
            : DelaySteps.Concat(new[] { seconds }).OrderBy(step => step).ToArray();
    }

    static string DelayText(int seconds)
    {
        if (seconds % 3600 == 0) return seconds / 3600 + " h";
        if (seconds % 60 == 0) return seconds / 60 + " min";
        return seconds + " s";
    }

    public override void Restyle() { RefreshControls(); }

    protected override bool Unsaved { get { return dirty; } }

    protected override string Current() { return current.ToText(); }

    protected override void ApplyPreset(string text)
    {
        if (state == null) return;
        var preset = OtherDevice.KeepSupported(OtherSettings.FromText(text), state);
        for (int setting = 0; setting < OtherSettings.Count; setting++)
            if (preset[setting] >= 0 && preset[setting] != current[setting] && Remembers(setting)) remembered[setting] = preset[setting];
        foreach (var pair in preset.Buttons)
            if (pair.Key == pair.Value) remembered.Buttons.Remove(pair.Key);
            else remembered.Buttons[pair.Key] = pair.Value;
        current.Merge(preset);
        Changed();
    }

    protected override void Revert()
    {
        if (stored == null) return;
        current = stored.Clone();
        remembered = rememberedAtLoad.Clone();
        Changed();
        dirty = false;
        ClearStatus();
    }

    protected override void ClearStatus()
    {
        ShowStatus(state != null && dirty ? "Applied to the " + Noun + "." : releasedNote ?? "");
    }

    // A refused setting goes back to what the device has, and isn't remembered or sent again.
    void Refused(List<int> refused, OtherSettings device)
    {
        foreach (var setting in refused) { current.Restore(setting, device); remembered.Forget(setting); }
        keepsButtons = remembered.Buttons.Count > 0;
        Settings.Set(Remembered, remembered.ToText());
        if (refused.Count == 0) { ClearStatus(); return; }
        RefreshControls();
        ShowStatus("The " + Noun + " refused the " + string.Join(" and the ", refused.Select(OtherDevice.Name).Distinct()) + ".", true);
    }

    void Send()
    {
        var want = current.Clone();
        var before = sent.Clone();
        var at = state;
        int startedAt = ++sequence;
        List<int> refused = null;
        RunOnDevice(device =>
        {
            if (startedAt != sequence) return;
            refused = OtherDevice.Apply(device, at, want, sent);
            foreach (var setting in refused) want.Restore(setting, before);
            sent = want;
        }, () => { if (startedAt == sequence && refused != null) Refused(refused, before); });
    }

    public override void Load()
    {
        if (debounce.Enabled) { debounce.Stop(); Send(); }
        ShowStatus("Reading the " + Noun + "…");
        OtherDevice.State read = null;
        var keep = remembered.Clone();
        List<int> refused = null;
        OtherSettings before = null;
        int startedAt = sequence;
        System.Threading.Interlocked.Increment(ref loadsQueued);
        RunOnDevice(device =>
        {
            try
            {
                if (releasePending) { releasePending = false; ReleaseIfStopped(device); }
                read = OtherDevice.Read(device, found);
                before = read.Set.Clone();
                var want = read.Set.Clone();
                want.Merge(OtherDevice.KeepSupported(keep, read));
                // With Automatic on, the level follows the room's light, so the one remembered from manual mode isn't sent.
                if (want[OtherSettings.Auto] == 1) want[OtherSettings.Level] = read.Set[OtherSettings.Level];
                if (want.Same(read.Set)) return;
                refused = OtherDevice.Apply(device, read, want, read.Set);
                foreach (var setting in refused) want.Restore(setting, before);
                read.Set = want;
            }
            finally { System.Threading.Interlocked.Decrement(ref loadsQueued); }
        }, () =>
        {
            state = read;
            stored = read.Set.Clone();
            if (startedAt == sequence)
            {
                current = read.Set.Clone();
                sent = read.Set.Clone();
                dirty = false;
            }
            loaded = true;
            RefreshControls();
            Loaded();
            if (refused != null && refused.Count > 0) Refused(refused, before);
            rememberedAtLoad = remembered.Clone();
        });
    }
}

// An MX keyboard's backlight on its picture: white, as bright as the level, with the keyboard's effect, as seen on an MX Mechanical
// Mini (2026-11-26): Contrast dims the letters, digits, F1–F4, F9–F12 and the arrows, Breathing fades all the keys in and out, Waves sweep from left to right,
// Reaction lights a key when it's pressed, Random lights keys at random. The speeds are guesses. Only while the screen is shown:
// Reaction's key presses come from a hook (KeyPresses) that's removed when it stops.
class BacklightPicture : IDisposable
{
    const int Contrast = 3, Breathing = 2, Waves = 6, Reaction = 4, Random = 5;
    const double BreathSeconds = 4, WaveSeconds = 3, FadeSeconds = 1, TwinkleSeconds = 1.5, ContrastDim = 0.35;
    readonly KeyPicture picture;
    readonly Timer timer = new Timer { Interval = 40 };
    readonly System.Random random = new System.Random();
    readonly System.Diagnostics.Stopwatch clock = System.Diagnostics.Stopwatch.StartNew();
    KeyPresses presses;
    // When each key last lit up, for Reaction and Random.
    double[] litAt = new double[0];
    bool lit;
    double brightness;
    int effect;

    public BacklightPicture(KeyPicture picture)
    {
        this.picture = picture;
        timer.Tick += (s, e) => Tick();
    }

    // Minimizing doesn't hide the screen (Hidden), so the ticks idle meanwhile, and Reaction's hook goes until it's back.
    void Tick()
    {
        var form = picture.FindForm();
        bool minimized = form != null && form.WindowState == FormWindowState.Minimized;
        if (minimized && presses != null) { presses.Dispose(); presses = null; }
        if (minimized) return;
        if (effect == Reaction && presses == null) presses = new KeyPresses();
        Draw();
    }

    public void Show(bool on, double level, int newEffect, bool shown)
    {
        lit = on;
        brightness = level;
        effect = newEffect;
        bool moving = shown && on && (effect == Breathing || effect == Waves || effect == Reaction || effect == Random);
        if (moving && !timer.Enabled) timer.Start();
        if (!moving) timer.Stop();
        if (moving && effect == Reaction && presses == null) presses = new KeyPresses();
        if (!(moving && effect == Reaction) && presses != null) { presses.Dispose(); presses = null; }
        Draw();
    }

    void Draw()
    {
        double seconds = clock.Elapsed.TotalSeconds;
        if (litAt.Length != picture.Count) litAt = Enumerable.Repeat(-1000.0, picture.Count).ToArray();
        if (presses != null)
            foreach (int usage in presses.Take())
            {
                int key = KeyOf(usage);
                // Scan code 2B is \ on ANSI keyboards and # on ISO ones (as Echo does).
                if (key < 0 && usage == 0x31) key = KeyOf(0x32);
                if (key >= 0) litAt[key] = seconds;
            }
        var colors = new Color[picture.Count];
        // A key without a lighting id (the Craft's crown) has no light.
        for (int key = 0; key < colors.Length; key++)
            colors[key] = Ui.Mix(Theme.KeyOff, Color.White,
                lit && picture.IdOf(key) >= 0 ? brightness * Math.Max(0, Math.Min(1, Factor(key, seconds))) : 0);
        picture.ShowLive(colors, new bool[colors.Length]);
    }

    int KeyOf(int usage)
    {
        int id = GameModeKeys.LightingId(usage);
        for (int key = 0; key < picture.Count; key++) if (id >= 0 && picture.IdOf(key) == id) return key;
        return -1;
    }

    // The key's share of the level, 0 to 1.
    double Factor(int key, double seconds)
    {
        switch (effect)
        {
            case Contrast:
                int id = picture.IdOf(key);
                // Dim, as on the Mini: letters and digits (lighting ids 01–24), the punctuation among them (2A–35 but `, and ISO's <>,
                // 61), F1–F4 and F9–F12 (37–3A, 3F–42) and the arrows (4C–4F).
                bool dim = (id >= 0x01 && id <= 0x24) || (id >= 0x2A && id <= 0x35 && id != 0x32) || id == 0x61
                    || (id >= 0x37 && id <= 0x3A) || (id >= 0x3F && id <= 0x42) || (id >= 0x4C && id <= 0x4F);
                return dim ? ContrastDim : 1;
            case Breathing:
                return 0.5 - 0.5 * Math.Cos(2 * Math.PI * seconds / BreathSeconds);
            case Waves:
                return 0.5 + 0.5 * Math.Cos(2 * Math.PI * (picture.XOf(key) - seconds / WaveSeconds));
            case Reaction:
                return 1 - (seconds - litAt[key]) / FadeSeconds;
            case Random:
                double age = seconds - litAt[key];
                // About one key in six lit at a time.
                if (age >= TwinkleSeconds && random.NextDouble() < timer.Interval / 1000.0 / TwinkleSeconds / 5)
                {
                    litAt[key] = seconds;
                    age = 0;
                }
                return age < TwinkleSeconds ? Math.Sin(Math.PI * age / TwinkleSeconds) : 0;
            default:
                return 1;
        }
    }

    public void Dispose()
    {
        timer.Dispose();
        if (presses != null) presses.Dispose();
    }
}
