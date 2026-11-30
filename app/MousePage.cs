using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Linq;
using System.Windows.Forms;

class MousePicture : DrawnControl
{
    const float TextGap = 70, TextWidth = 220;
    readonly Stopwatch clock = Stopwatch.StartNew();
    readonly Timer timer = new Timer { Interval = 33 };
    MouseLight light;
    int dpi;
    string stage = "", rate = "";
    // The mouse's own shape (MouseShape.For), drawn with its light.
    public MouseShape Shape = new PlainShape();

    public MousePicture()
    {
        Cursor = Cursors.Default;
        TabStop = false;
        AccessibleRole = AccessibleRole.Graphic;
        AccessibleName = "Mouse";
        timer.Tick += (s, e) => { if (Visible) Invalidate(); };
        VisibleChanged += (s, e) => timer.Enabled = Visible;
    }

    public void Display(MouseLight newLight, int newDpi, string newStage, string newRate)
    {
        light = newLight;
        dpi = newDpi;
        stage = newStage;
        rate = newRate;
        Invalidate();
    }

    Color Glow(double seconds)
    {
        if (light == null) return KeyboardView.Hsv(seconds / 8, 1, 1);
        var color = Color.FromArgb(light.Color >> 16 & 0xFF, light.Color >> 8 & 0xFF, light.Color & 0xFF);
        double brightness = light.Bright / 100.0, period = Math.Max(1, light.Period / 1000.0);
        switch (light.Effect)
        {
            case 0x01: return KeyboardView.Scale(color, brightness);
            case 0x0A: return KeyboardView.Scale(color, brightness * (0.5 - 0.5 * Math.Cos(2 * Math.PI * seconds / period)));
            case 0x03: return KeyboardView.Scale(KeyboardView.Hsv(seconds / period, 1, 1), brightness);
            // One colour stands for them all: the first LED's.
            case MouseProtocol.EachLed:
                int first = light.Leds != null && light.Leds.Length > 0 ? light.Leds[0] : light.Color;
                return KeyboardView.Scale(Color.FromArgb(first >> 16 & 0xFF, first >> 8 & 0xFF, first & 0xFF), brightness);
            default: return Color.Black;
        }
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        var graphics = Begin(e);
        // The mouse and its text centred together, the text counted at a fixed width so the picture doesn't move as the DPI does.
        float height = Height - 16 * DpiScale, width = height * Shape.Aspect, y = 8 * DpiScale;
        float x = Math.Max(8 * DpiScale, (Width - width - TextGap * DpiScale - TextWidth * DpiScale) / 2);
        var body = new RectangleF(x, y, width, height);
        Shape.Draw(graphics, body);

        var color = Glow(clock.Elapsed.TotalSeconds);
        int max = Math.Max(color.R, Math.Max(color.G, color.B));
        float radius = width * Shape.LightRadius, centerX = x + width * Shape.LightAt.X, centerY = y + height * Shape.LightAt.Y;
        var fill = Shape.Unlit;
        if (max > 0)
        {
            var full = Color.FromArgb(color.R * 255 / max, color.G * 255 / max, color.B * 255 / max);
            fill = Ui.Mix(Theme.PictureBackground, full, max / 255.0);
            using (var glowPath = new GraphicsPath())
            {
                float reach = radius * Shape.GlowReach;
                glowPath.AddEllipse(centerX - reach, centerY - reach, 2 * reach, 2 * reach);
                using (var glowBrush = new PathGradientBrush(glowPath)
                {
                    CenterColor = Color.FromArgb((int)(110 * max / 255.0), full),
                    SurroundColors = new[] { Color.FromArgb(0, full) }
                })
                {
                    using (var clip = Shape.Outline(body)) graphics.SetClip(clip);
                    graphics.FillPath(glowBrush, glowPath);
                    graphics.ResetClip();
                }
            }
        }
        Shape.DrawLight(graphics, body, new RectangleF(centerX - radius, centerY - radius, 2 * radius, 2 * radius), fill);

        float textX = x + width + TextGap * DpiScale, top = Height / 2f - 46 * DpiScale;
        var bigFont = Ui.Get(27f, Ui.Semibold);
        var text = dpi > 0 ? dpi.ToString() : "–";
        Ui.Draw(graphics, text, bigFont, new RectangleF(textX, top, Width - textX, 48 * DpiScale),
            Theme.Text, TextFormatFlags.Left | TextFormatFlags.Bottom);
        float dpiWidth = TextRenderer.MeasureText(graphics, text, bigFont, Size.Empty, TextFormatFlags.NoPadding).Width;
        Ui.Draw(graphics, "DPI", Ui.Get(11f, Ui.Semibold),
            new RectangleF(textX + dpiWidth + 8 * DpiScale, top, 80 * DpiScale, 44 * DpiScale),
            Theme.Dim, TextFormatFlags.Left | TextFormatFlags.Bottom);
        var small = Ui.Get(9.75f, Ui.Regular);
        Ui.Draw(graphics, stage, small, new RectangleF(textX, top + 58 * DpiScale, Width - textX, 20 * DpiScale),
            Theme.Dim, TextFormatFlags.Left);
        Ui.Draw(graphics, rate, small, new RectangleF(textX, top + 80 * DpiScale, Width - textX, 20 * DpiScale),
            Theme.Dim, TextFormatFlags.Left);
    }
}

class MousePage : DevicePage
{
    MouseSettings current = new MouseSettings(), stored, sent;
    MouseProtocol.State state;
    bool loading, dirty, lightSet;
    int sequence;
    readonly Timer debounce = new Timer { Interval = 120 }, watch = new Timer { Interval = 5000 },
        ledRelease = new Timer { Interval = 1000 };
    readonly Toggle invert, startupToggle, demoToggle;
    // The power-on settings the mouse has, as read (StartupEffect); null before. Kept on the mouse, apart from Save to mouse.
    Dictionary<int, bool> powerOn;
    readonly SegmentedPicker viewPick;
    // Settings' sections and the rows a mouse may not have, in design units; the Bindings view's buttons, one row each.
    readonly RowLayout layout;
    readonly RoundedBox sensitivity, lighting, buttonsBox;
    readonly int stageRow, rateRow, invertRow, noteRow, effectRowY, ledRow, colorRow, brightRow, speedRow, startupRow, demoRow;
    readonly RowText stageText, rateText, effectText, colorText, brightText, speedText;
    readonly Label buttonsHeading;
    const int PictureHeight = 168, PickerWidth = 336, NotePadding = 14;
    const string UnsupportedLight = "G-Lite can't set this mouse's lighting yet.";
    readonly ButtonRows buttonRows;
    readonly Timer pressedTimer = new Timer { Interval = 1500 };
    bool showingButtons, spying;
    ButtonSpy spy;

    internal override bool Busy { get { return debounce.Enabled || base.Busy; } }

    // G HUB or LGS running the mouse in host mode (LeaveHostMode), else null.
    List<LogitechSoftware> hostSoftware;
    // The profile whose edits a save found the mouse taken for (TakenSinceRead), else -1.
    int editsSector = -1;

    readonly Label speedValue, brightValue, dpiValue;
    readonly SegmentedPicker stages, rates, profilePicker, ledPicker;
    // Each LED: the LED the colour row edits, by its place in the state's Leds.
    int pickedLed;
    readonly Dropdown effects;
    readonly ColorRow colors;
    readonly Slider speed, bright, dpi;
    readonly MousePicture picture;
    readonly FlatButton saveButton, backupsButton;
    Backups.Entry fix;
    readonly IMouse mouse;

    public MousePage(FoundDevice found, Hidpp fake, IMouse mouse)
        : base(found, fake, found.ShortName, "mouse", "profile." + found.SettingsKey + ".")
    {
        this.mouse = mouse;
        debounce.Tick += (s, e) => { debounce.Stop(); Send(); };
        ledRelease.Tick += (s, e) => { ledRelease.Stop(); ReleaseLogo(); };
        backupsButton = BackupsButton("mouse's profile");
        backupsButton.Click += (s, e) => ShowBackups();

        // The picture stays above the rows, which scroll under it.
        picture = Ui.Add(this, new MousePicture(), 20, BodyTop, Rows.Width, PictureHeight);
        picture.Shape = MouseShape.For(found.Name);
        var sheet = UseBody(BodyTop + PictureHeight + PictureGap).Sheet;
        layout = new RowLayout(sheet);

        // Sensitivity first: DPI is what's changed most, and some mice have no lighting. Rows a mouse doesn't have go once it's read.
        Label heading;
        sensitivity = layout.Section("Sensitivity", out heading);
        stageRow = layout.Row(sensitivity);
        stageText = Rows.Row(sensitivity, stageRow, "DPI stage", "Switched by the DPI buttons");
        stages = Rows.Picker(sensitivity, stageRow, "DPI stage", new string[0], PickerWidth);
        stages.Picked += index => { current.Stage = index; current.Dpi = state.Stages[index]; Changed(true); };
        int dpiRow = layout.Row(sensitivity);
        Rows.Row(sensitivity, dpiRow, "DPI", "");
        dpi = Rows.Slider(sensitivity, dpiRow, "DPI", out dpiValue);
        dpi.Step = 1;
        // DPI always applies: off only on a read-only mouse, which shows its value.
        dpi.ZeroWhenOff = false;
        dpi.Changed += (s, e) => { if (state != null && state.Dpis.Length > 0) { current.Dpi = state.Dpis[dpi.Value]; Changed(false); } };
        rateRow = layout.Row(sensitivity);
        rateText = Rows.Row(sensitivity, rateRow, "Report rate", "");
        rates = Rows.Picker(sensitivity, rateRow, "Report rate", new string[0], PickerWidth);
        rates.Picked += index =>
        {
            if (!state.Onboard) { current.Rate = state.Rates[index]; Edited(); SendRate(state.Rates[index]); return; }
            current.Rate = state.Rates[index];
            Changed(true);
        };
        invertRow = layout.Row(sensitivity);
        Rows.Row(sensitivity, invertRow, "Invert scrolling", "");
        invert = Rows.Toggle(sensitivity, invertRow, "Invert scrolling");
        invert.Changed += () => SetInvert(invert.Checked);

        lighting = layout.Section("Lighting", out heading);
        noteRow = layout.Row(lighting, Rows.NoteHeight(UnsupportedLight) + 2 * NotePadding);
        Rows.Note(lighting, noteRow + NotePadding, UnsupportedLight);
        int effectRow = layout.Row(lighting);
        effectText = Rows.Row(lighting, effectRow, "Effect", "");
        effects = Rows.Dropdown(lighting, effectRow, "Effect");
        effects.Items.AddRange(mouse.Effects.Select(effect => effect.Name));
        effects.Picked += index =>
        {
            var effect = Effects[index];
            var edited = Light();
            edited.Effect = effect.Id;
            if (effect.Id == MouseProtocol.EachLed && state != null && (edited.Leds == null || edited.Leds.Length != state.Leds.Length))
                edited.Leds = Enumerable.Repeat(edited.Color, state.Leds.Length).ToArray();
            if (effect.Speed && (edited.Period < effect.MinPeriod || edited.Period > effect.MaxPeriod))
                edited.Period = effect.DefaultPeriod;
            Changed(true);
        };
        ledRow = layout.Row(lighting);
        Rows.Row(lighting, ledRow, "LED", "The one the colour sets");
        ledPicker = Rows.Picker(lighting, ledRow, "LED", new[] { "–" });
        ledPicker.Picked += index => { pickedLed = Math.Max(0, index); RefreshControls(); };
        colorRow = layout.Row(lighting);
        colorText = Rows.Row(lighting, colorRow, "Color", "");
        colors = new ColorRow(lighting, Rows.Width - Rows.Inset - ColorRow.Widest, colorRow + (Ui.RowHeight - ColorRow.Size) / 2, true);
        colors.Picked += color =>
        {
            var edited = Light();
            if (EachLed(edited)) edited.Leds[pickedLed] = color; else edited.Color = color;
            Changed(true);
        };
        brightRow = layout.Row(lighting);
        brightText = Rows.Row(lighting, brightRow, "Brightness", "");
        bright = Rows.Slider(lighting, brightRow, "Brightness", out brightValue);
        bright.Changed += (s, e) => { Light().Bright = Math.Max(1, bright.Value); Changed(false); };
        speedRow = layout.Row(lighting);
        speedText = Rows.Row(lighting, speedRow, "Speed", "");
        speed = Rows.Slider(lighting, speedRow, "Speed", out speedValue);
        speed.Changed += (s, e) =>
        {
            var edited = Light();
            var effect = Effects.FirstOrDefault(info => info.Id == edited.Effect);
            if (effect == null || !effect.Speed) return;
            edited.Period = SpeedScale.Period(speed.Value, effect.MinPeriod, effect.MaxPeriod);
            Changed(false);
        };
        startupRow = layout.Row(lighting);
        Rows.Row(lighting, startupRow, "Startup effect", "Plays when the mouse powers on; kept on the mouse");
        startupToggle = Rows.Toggle(lighting, startupRow, "Startup effect");
        startupToggle.Changed += () => SetPowerOn(StartupEffect.Effect, startupToggle.Checked);
        demoRow = layout.Row(lighting);
        Rows.Row(lighting, demoRow, "Demo at startup", "Plays from power-on until an effect is set; kept on the mouse");
        demoToggle = Rows.Toggle(lighting, demoRow, "Demo at startup");
        demoToggle.Changed += () => SetPowerOn(StartupEffect.Demo, demoToggle.Checked);
        effectRowY = effectRow;
        watch.Tick += (s, e) => Watch();
        if (!Manual) watch.Start();

        viewPick = Ui.Add(this, new SegmentedPicker { Items = new[] { "Settings", "Bindings" }, AccessibleName = "View", Visible = false },
            440, 72, 196, 32);
        viewPick.Picked += index => ShowView(index == 1);
        int buttonsTop = 0;
        buttonsBox = Rows.Section(sheet, "Buttons", ref buttonsTop, new RoundedBox(), 0, out buttonsHeading);
        // The hint (the button to press while finding one) on the title's line, at its right.
        buttonRows = new ButtonRows(buttonsBox, Bindings.MouseActions, Value(sheet, 220, 0, Rows.Width - 200));
        buttonRows.Assigned += (row, binding) => { if (!loading && state != null && current.Buttons != null) Assign(row, binding); };
        pressedTimer.Tick += (s, e) => { pressedTimer.Stop(); buttonRows.Pressed = -1; SyncButtons(); };

        saveButton = Ui.Add(this, new FlatButton { Style = ButtonStyle.Primary, Text = "Save to mouse" }, 496, 685, 140, 32);
        saveButton.Click += (s, e) => Save();
        InFooter(saveButton);
        // The onboard profiles, like a keyboard's M1 to M3: the one picked runs on the mouse and is the one saved to.
        profilePicker = Ui.Add(this, new SegmentedPicker { AccessibleName = "Onboard profile", Visible = false }, 264, 685, 144, 32);
        profilePicker.Picked += index =>
        {
            if (!loading && state != null && index >= 0 && index < state.Profiles.Length) SwitchProfile(state.Profiles[index]);
        };
        FooterPicker = profilePicker;
        InFooter(profilePicker);

        RefreshControls();
    }

    EffectInfo[] Effects { get { return state != null ? state.Effects : mouse.Effects; } }

    // The light gives each LED its own colour, and pickedLed is one of them.
    bool EachLed(MouseLight light)
    {
        return light != null && light.Effect == MouseProtocol.EachLed && light.Leds != null && pickedLed < light.Leds.Length;
    }

    // The G203 LIGHTSYNC's three, from left to right (g203-led); other counts by number.
    static string[] LedNames(int count)
    {
        return count == 3 ? new[] { "Left", "Middle", "Right" } : Enumerable.Range(1, count).Select(number => number.ToString()).ToArray();
    }

    MouseLight Light()
    {
        if (current.Light == null) current.Light = new MouseLight();
        return current.Light;
    }

    public override void Restyle() { RefreshControls(); }

    protected override bool Unsaved { get { return dirty; } }

    protected override bool Damaged { get { return state != null && !state.ProfileOk; } }

    protected override string Current() { return current.ToText(); }

    protected override void ApplyPreset(string text)
    {
        if (state != null && state.ReadOnly) return;
        var settings = MouseSettings.FromText(text);
        var saved = stored != null && stored.Buttons != null ? stored.Buttons : current.Buttons;
        if (current.Buttons == null) settings.Buttons = null;
        else if (settings.Buttons == null) settings.Buttons = Bindings.Copy(saved);
        else settings.Buttons = Enumerable.Range(0, current.Buttons.Length)
            .Select(i => i < settings.Buttons.Length ? settings.Buttons[i] : (byte[])saved[i].Clone())
            .ToArray();
        if (settings.Buttons != null && !Bindings.HasLeft(settings.Buttons, ButtonCount))
            settings.Buttons[0] = (byte[])Bindings.MouseActions[0].Bytes.Clone();
        if (state != null && state.Dpis.Length > 0) settings.Dpi = state.Dpis[Nearest(state.Dpis, settings.Dpi)];
        settings.Stage = state != null && Array.IndexOf(state.Stages, settings.Dpi) >= 0
            ? Array.IndexOf(state.Stages, settings.Dpi)
            : current.Stage;
        current = settings;
        Changed(true);
    }

    protected override void Revert()
    {
        if (stored == null) return;
        buttonRows.Recording = -1;
        current = stored.Clone();
        Changed(true);
        dirty = lightSet && stored.Light == null;
        RefreshControls();
        ClearStatus();
    }

    static int Nearest(int[] values, int value)
    {
        int best = 0;
        for (int i = 0; i < values.Length; i++) if (Math.Abs(values[i] - value) < Math.Abs(values[best] - value)) best = i;
        return best;
    }

    void RefreshControls()
    {
        loading = true;
        bool ready = state != null;
        var light = current.Light;
        var effect = light == null ? null : Effects.FirstOrDefault(info => info.Id == light.Effect);
        bool lit = ready && state.HasLight, known = lit && effect != null, live = ready && !state.ReadOnly;
        // The G300 (SaveOnly) has no brightness: each colour is on or off.
        bool color = known && effect.Color, hasSpeed = known && effect.Speed,
            hasBrightness = known && light.Effect != 0x00 && !state.SaveOnly;
        bool hasStages = ready && state.Stages.Length > 0;
        // Before the mouse is read every row it may have shows, but Invert scrolling, which few have.
        bool unsupported = ready && !lit && found.Has(0x8071), lightRows = !ready || lit;
        layout.ShowRow(sensitivity, stageRow, !ready || hasStages);
        layout.ShowRow(sensitivity, rateRow, !ready || state.Rates.Length > 0);
        layout.ShowRow(sensitivity, invertRow, ready && state.CanInvert);
        layout.ShowSection(lighting, lightRows || unsupported || (ready && powerOn != null && powerOn.Count > 0));
        layout.ShowRow(lighting, noteRow, unsupported);
        foreach (int row in new[] { effectRowY, speedRow }) layout.ShowRow(lighting, row, lightRows);
        layout.ShowRow(lighting, ledRow, ready && state.Leds.Length > 0 && light != null && light.Effect == MouseProtocol.EachLed);
        layout.ShowRow(lighting, colorRow, lightRows && (!ready || Effects.Any(info => info.Color)));
        // The G300 (SaveOnly) has no brightness at all.
        layout.ShowRow(lighting, brightRow, lightRows && !(ready && state.SaveOnly));
        ShowPowerOn(StartupEffect.Effect, startupRow, startupToggle);
        ShowPowerOn(StartupEffect.Demo, demoRow, demoToggle);
        bool canBind = ready && state.ButtonCount > 0 && state.Buttons != null;
        if (!canBind && showingButtons) ShowView(false);
        PlaceView();
        // The light as saved on the mouse when there's no record of it shows no effect, so the row says why.
        effectText.Hint.Text = LiveOnly ? "Live only: not saved to the mouse"
            : lit && light == null ? "As saved on the mouse"
            : "";
        var effectNames = Effects.Select(info => info.Name).ToList();
        if (!effectNames.SequenceEqual(effects.Items)) { effects.Items.Clear(); effects.Items.AddRange(effectNames); }
        effects.Enabled = lit && live;
        effects.Index = known ? Array.FindIndex(Effects, info => info.Id == light.Effect) : -1;
        effects.Invalidate();
        colorText.Enable(color);
        colors.RefreshControls(light == null ? 0xFFFFFF : EachLed(light) ? light.Leds[pickedLed] : light.Color, color, live);
        if (ready && state.Leds.Length > 0)
        {
            var names = LedNames(state.Leds.Length);
            if (!names.SequenceEqual(ledPicker.Items)) ledPicker.Items = names;
            if (pickedLed >= names.Length) pickedLed = 0;
            ledPicker.Index = pickedLed;
            ledPicker.Enabled = live;
            ledPicker.Invalidate();
        }
        brightText.Enable(hasBrightness);
        bright.Enabled = hasBrightness && live;
        // At 0 only when it doesn't apply, its value blank then; a read-only mouse's shows its value.
        bright.ZeroWhenOff = !hasBrightness;
        bright.Value = light == null ? 100 : light.Bright;
        brightValue.Text = hasBrightness ? light.Bright + "%" : "";
        bright.Invalidate();
        speedText.Enable(hasSpeed);
        speed.Enabled = hasSpeed && live;
        speed.ZeroWhenOff = !hasSpeed;
        if (hasSpeed) speed.Value = SpeedScale.Percent(light.Period, effect.MinPeriod, effect.MaxPeriod);
        speedValue.Text = hasSpeed ? speed.Value + "%" : "";
        speed.Invalidate();

        int stage = !hasStages ? -1
            : !state.Writable ? Array.IndexOf(state.Stages, current.Dpi)
            : current.Stage >= 0 && current.Stage < state.Stages.Length ? current.Stage
            : -1;
        var view = hasStages ? (int[])state.Stages.Clone() : new int[0];
        if (stage >= 0 && state.Writable) view[stage] = current.Dpi;
        stages.Items = hasStages ? view.Select(stageDpi => stageDpi.ToString()).ToArray() : new[] { "–" };
        stages.Enabled = hasStages && live;
        stages.Index = stage;
        stageText.Enable(hasStages);
        dpi.Enabled = live && state.Dpis.Length > 0;
        dpi.Max = Math.Max(1, ready ? state.Dpis.Length - 1 : 1);
        dpi.Value = ready && state.Dpis.Length > 0 ? Nearest(state.Dpis, current.Dpi) : 0;
        dpi.Invalidate();
        dpiValue.Text = ready ? current.Dpi.ToString() : "";
        bool rateOn = live && state.Rates.Length > 0 && (!state.Onboard || state.Savable);
        int rate = ready ? (current.Rate > 0 ? current.Rate : state.Rate) : 0;
        rates.Items = ready && state.Rates.Length > 0
            ? state.Rates.Select(hz => hz >= 1000 ? hz / 1000 + "k" : hz.ToString()).ToArray()
            : new[] { "–" };
        rates.Index = ready ? Array.IndexOf(state.Rates, rate) : -1;
        rates.Enabled = rateOn;
        rates.Invalidate();
        rateText.Enable(rateOn);
        rateText.Hint.Text = ready && state.Onboard && state.Savable ? "In Hz, on save"
            : ready && state.Onboard && !state.ReadOnly ? "In Hz, from the profile"
            : "In Hz";
        invert.Checked = ready && state.Inverted;
        viewPick.Visible = canBind;
        viewPick.Index = showingButtons ? 1 : 0;
        SyncButtons();
        saveButton.Enabled = ready && state.Savable && dirty && Keepable;
        saveButton.Visible = ready ? state.Writable : mouse.HasFactory;
        bool picking = ready && live && state.Writable && state.Profiles.Length > 1;
        var profileNames = picking ? state.Profiles.Select(sector => "P" + sector).ToArray() : new string[0];
        if (!profileNames.SequenceEqual(profilePicker.Items))
        {
            profilePicker.Items = profileNames;
            // Five at 48 left the status line too little room ("Applied to the mouse, not saved on it yet" was cut).
            profilePicker.Width = (int)Math.Round((profileNames.Length > 3 ? 36 : 48) * Math.Max(1, profileNames.Length) * Ui.DpiScale);
            PerformLayout();
        }
        profilePicker.Index = picking ? Array.IndexOf(state.Profiles, state.Sector) : -1;
        profilePicker.Visible = picking;
        FooterPickerShown = picking;
        profilePicker.Invalidate();
        saveButton.Text = picking && profilePicker.Index >= 0 ? "Save to P" + state.Sector : "Save to mouse";
        backupsButton.Visible = mouse.HasFactory || (ready && state.Writable);

        picture.Display(lit ? light : new MouseLight { Effect = 0 }, ready ? current.Dpi : 0,
            !ready ? ""
                : stage >= 0 ? "Stage " + (stage + 1) + " of " + state.Stages.Length
                    + (current.Dpi != state.Stages[stage] ? ", was " + state.Stages[stage] : "")
                : "",
            rate > 0 ? rate + " Hz report rate" + (ready && rate != state.Rate ? " after saving" : "") : "");
        loading = false;
    }

    void Changed(bool now)
    {
        if (loading || state == null) return;
        // A live-only light changed alone would turn Save on and the status to not saved until it's kept: they flickered while a
        // slider moved.
        if (!LiveOnly || !SavedButLight) dirty = true;
        sequence++;
        Edited();
        RefreshControls();
        ClearStatus();
        // While a slider moves, sent at most every 120 ms rather than once it stops: restarting the timer on each move sent nothing
        // during a drag.
        if (now) { debounce.Stop(); Send(); }
        else if (!debounce.Enabled) debounce.Start();
    }

    protected override void ClearStatus()
    {
        if (state == null) { ShowStatus(""); return; }
        if (hostSoftware != null) { ShowHostMode(hostSoftware, "mouse"); return; }
        if (state.Host) { ShowStatus(StillHost, true); return; }
        if (!state.ProfileOk) { ShowBroken(); return; }
        if (state.ReadOnly) { ShowStatus("Read only: G-Lite shows this mouse's settings but can't change them yet"); return; }
        if (!Keepable) { ShowStatus("No button is set to Left click. Set one to save.", true); return; }
        bool buttons = stored != null && !Bindings.Same(current.Buttons, stored.Buttons);
        bool rate = stored != null && state.Onboard && current.Rate > 0 && current.Rate != stored.Rate;
        // A format 6 to 8 mouse only takes its stages' DPI, so an edited stage waits for the save (HidppMouse.SendDpi). On a mouse
        // with nothing live (the G300, SaveOnly) everything does, the picked stage and the lighting too.
        bool dpiWaits = (MouseProtocol.State.WideFormat(state.Format) || state.SaveOnly) && state.Savable && current.Stage >= 0
            && current.Stage < state.Stages.Length
            && (current.Dpi != state.Stages[current.Stage] || (state.SaveOnly && stored != null && current.Stage != stored.Stage));
        bool lightingWaits = state.SaveOnly && stored != null && current.Light != null && !current.Light.Same(stored.Light);
        var waiting = new List<string>();
        if (dpiWaits) waiting.Add("DPI");
        if (lightingWaits) waiting.Add("lighting");
        if (buttons) waiting.Add("buttons");
        if (rate) waiting.Add("report rate");
        if (dirty && waiting.Count > 0)
        {
            var text = waiting.Count == 1 ? waiting[0] : string.Join(", ", waiting.Take(waiting.Count - 1)) + " and " + waiting.Last();
            ShowStatus(char.ToUpper(text[0]) + text.Substring(1) + (waiting.Count == 1 && !buttons ? " changes" : " change")
                + " when saved to the mouse");
            return;
        }
        // Only formats 2 and 3 (and the G9x pages) get their LED records written; on formats 1 and 4 to 8 a light set stays live.
        bool liveLight = state.Savable && !state.Flash && !state.SaveOnly && state.HasLight
            && !MouseProtocol.State.KnownFormat(state.Format)
            && stored != null && current.Light != null && !current.Light.Same(stored.Light);
        ShowStatus(!dirty ? "Matches the mouse"
            : liveLight ? "Lighting applied to the mouse; Save to mouse doesn't keep it on this mouse"
            : state.Savable ? "Applied to the mouse, not saved on it yet"
            : "Applied to the mouse, not saved on it");
    }

    string BackupId { get { return found.SettingsKey; } }

    byte[] Usable(Backups.Entry entry)
    {
        var data = state == null ? null : entry.Get(state.Key);
        return data != null && state.Writable && data.Length == state.SectorSize && Intact(state, data) ? data : null;
    }

    // A profile G-Lite may write over: a sector whose CRC checks, or on a mouse with nothing live (the G300's report, no CRC) one of
    // the right size.
    static bool Intact(MouseProtocol.State profileState, byte[] data)
    {
        return profileState.SaveOnly ? data != null && data.Length == profileState.SectorSize : MouseProtocol.Valid(data);
    }

    void ShowBroken()
    {
        const string bad = "The profile saved on the mouse is damaged.";
        if (fix != null)
            ShowStatus(bad + " Last good backup: " + When(fix) + ".", true,
                () => Restore(Usable(fix), "the backup from " + When(fix)), "Restore backup");
        else if (state.Writable && mouse.HasFactory)
            ShowStatus(bad, true, () => Restore(null, "the factory profile"), "Restore factory profile");
        else ShowStatus(bad + " G-Lite can't repair it on this mouse.", true);
    }

    // With the profiles in the footer, the menu names the one it restores and each backup's: a backup restores only the profile it
    // was taken from, running.
    void ShowBackups()
    {
        bool canRestore = state != null && state.Writable && !state.Fresh && mouse.HasFactory;
        bool named = state != null && state.Profiles.Length > 1;
        string factory = "the factory profile" + (named ? " to P" + state.Sector : "");
        BackupMenu(backupsButton, BackupId, canRestore ? "Restore " + factory : null, () => Restore(null, factory),
            entry =>
            {
                var data = entry.Get(state == null ? "" : state.Key);
                if (data != null) return (named ? "P" + state.Sector + ", " : "") + mouse.Describe(data);
                int sector = named ? state.Profiles.FirstOrDefault(profile => entry.Get(profile.ToString("X4")) != null) : 0;
                return sector > 0 ? "P" + sector + ", " + mouse.Describe(entry.Get(sector.ToString("X4"))) : "another profile";
            },
            entry => Usable(entry) != null, entry => Restore(Usable(entry), "the backup from " + When(entry)));
    }

    void Save()
    {
        var want = current.Clone();
        if (LiveOnly) want.Light = null;
        var deviceState = state;
        debounce.Stop();
        saveButton.Enabled = false;
        ShowStatus("Saving to the mouse…");
        LogUserAction("Save to mouse");
        bool taken = false;
        RunOnDevice(hidpp =>
        {
            taken = TakenSinceRead(hidpp, deviceState);
            if (taken) return;
            if (deviceState.Fresh) { mouse.Setup(hidpp, deviceState, want); return; }
            var now = mouse.ReadProfile(hidpp, deviceState);
            if (!Intact(deviceState, now)) throw new RefusedException("The profile on the mouse is damaged, not touching it");
            Backups.Save(BackupId, new Dictionary<string, byte[]> { { deviceState.Key, now } }, DeviceLabel);
            mouse.Save(hidpp, deviceState, now, want);
        }, () =>
        {
            if (taken) { editsSector = deviceState.Sector; Note = NotWritten; Load(); return; }
            lightSet = false;
            Note = "Saved to the mouse";
            Load();
        });
    }

    const string NotWritten = "Nothing changed on the mouse: it left its onboard profiles since it was read.";

    // G HUB takes the mouse off its onboard profiles when it starts, which this screen only sees when it reads the mouse. Written
    // then, the profile would race G HUB's own writes, and the mouse refuses to load it (fn 3 error 02, a G Pro Wireless, 2026-11-29).
    bool TakenSinceRead(Hidpp hidpp, MouseProtocol.State deviceState)
    {
        if (deviceState.ProfilesFeature == 0 || hidpp.Call(deviceState.ProfilesFeature, 2)[0] == 1) return false;
        Log.Add(DeviceLabel, "found", "the mouse left its onboard profiles: nothing changed on it");
        return true;
    }

    // Unsaved changes are dropped, as on a keyboard's M keys: the screen shows the picked profile as saved.
    void SwitchProfile(int sector)
    {
        if (state == null || sector == state.Sector) return;
        LogUserAction("Switch to P" + sector);
        debounce.Stop();
        sequence++;
        DropPreset();
        lightSet = false;
        dirty = false;
        buttonRows.Recording = -1;
        saveButton.Enabled = false;
        var deviceState = state;
        ShowStatus("Switching to P" + sector + "…");
        bool taken = false;
        RunOnDevice(hidpp =>
        {
            // Turning a profile on writes the directory.
            taken = TakenSinceRead(hidpp, deviceState);
            if (!taken) MouseProtocol.RunProfile(hidpp, deviceState, sector);
        }, () =>
        {
            if (taken) Note = NotWritten;
            Load();
        }, message =>
        {
            ShowStatus(message, true);
            Load();
        });
    }

    void Restore(byte[] data, string what)
    {
        var deviceState = state;
        if (deviceState == null || !deviceState.Writable || deviceState.Fresh) return;
        debounce.Stop();
        sequence++;
        saveButton.Enabled = false;
        ShowStatus("Restoring " + what + "…");
        LogUserAction("Restore " + what);
        bool taken = false;
        RunOnDevice(hidpp =>
        {
            taken = TakenSinceRead(hidpp, deviceState);
            if (taken) return;
            var now = mouse.ReadProfile(hidpp, deviceState);
            Backups.Save(BackupId, new Dictionary<string, byte[]> { { deviceState.Key, now } }, DeviceLabel);
            mouse.Restore(hidpp, deviceState, now, data);
        }, () =>
        {
            lightSet = false;
            Note = taken ? NotWritten : "Restored " + what;
            Load();
        });
    }

    // again: the kept light sent when the screen loads, which leaves the status as Load put it (Saved to the mouse, after a save).
    void Send(bool again = false)
    {
        var want = current.Clone();
        var deviceState = state;
        int startedAt = ++sequence;
        RunOnDevice(hidpp =>
        {
            if (startedAt != sequence) return;
            mouse.SendDpi(hidpp, deviceState, want, sent);
            if (!deviceState.Onboard && want.Rate > 0 && want.Rate != deviceState.Rate && (sent == null || sent.Rate != want.Rate)
                && deviceState.Rates.Contains(want.Rate))
                mouse.SetRate(hidpp, want.Rate);
            if (want.Light != null && deviceState.HasLight && (sent == null || !want.Light.Same(sent.Light)))
            {
                mouse.SetLight(hidpp, deviceState, want.Light);
                lightSet = !LiveOnly && !want.Light.Same(deviceState.Light);
            }
            sent = want;
        }, () =>
        {
            ReleaseSoon(deviceState);
            if (startedAt != sequence) return;
            if (LiveOnly && want.Light != null) Keep(want.Light);
            if (!again) ClearStatus();
        }, message =>
        {
            ReleaseSoon(deviceState);
            ShowStatus(message, true);
        });
    }

    void ShowView(bool buttons)
    {
        showingButtons = buttons;
        buttonRows.Recording = -1;
        if (buttons) StartSpy(); else StopSpy();
        viewPick.Index = buttons ? 1 : 0;
        SyncButtons();
        PlaceView();
    }

    // Settings' sections with the rows this mouse has, or the Bindings view's buttons, a row each.
    void PlaceView()
    {
        buttonsHeading.Visible = buttonsBox.Visible = buttonRows.Hint.Visible = showingButtons;
        int height = layout.Place(Scaled, !showingButtons);
        if (showingButtons)
        {
            buttonsBox.Height = Scaled(ButtonCount * Ui.RowHeight);
            height = Rows.TitleGap + ButtonCount * Ui.RowHeight + Rows.SectionGap;
        }
        FitBody(height);
    }

    void SyncButtons()
    {
        int count = state == null || state.Buttons == null || current.Buttons == null
            ? 0
            : Math.Min(state.ButtonCount, current.Buttons.Length);
        buttonRows.Show(Bindings.Names(found, count), current.Buttons, state != null && state.Savable,
            spying ? "Press a button on the mouse to find it." : "");
    }

    protected override bool Keepable
    {
        get
        {
            if (state != null && state.ReadOnly) return false;
            return current.Buttons == null || Bindings.HasLeft(current.Buttons, ButtonCount)
                || stored == null || !Bindings.HasLeft(stored.Buttons, ButtonCount);
        }
    }

    int ButtonCount { get { return state == null || current.Buttons == null ? 0 : Math.Min(state.ButtonCount, current.Buttons.Length); } }

    void Assign(int row, byte[] binding)
    {
        current.Buttons[row] = binding;
        ButtonsEdited();
    }

    internal void Recorded(Keys keys) { buttonRows.Recorded(keys); }

    void ButtonsEdited()
    {
        if (state == null) return;
        dirty = true;
        Edited();
        RefreshControls();
        ClearStatus();
    }

    void StartSpy()
    {
        if (spying || found.Path == null || !found.Has(0x8110)) return;
        spying = true;
        byte feature = 0;
        RunOnDevice(hidpp => feature = MouseProtocol.StartButtonSpy(hidpp), () =>
        {
            if (!spying || spy != null) return;
            try
            {
                spy = new ButtonSpy(found.Path, found.Index, feature, bits =>
                {
                    if (IsHandleCreated) BeginInvoke((Action)(() => Pressed(bits)));
                });
            }
            catch (IOException) { }
            SyncButtons();
        });
    }

    void StopSpy()
    {
        if (!spying) return;
        spying = false;
        if (spy != null) { spy.Dispose(); spy = null; }
        RunOnDevice(hidpp => { try { MouseProtocol.StopButtonSpy(hidpp); } catch (HidppError) { } });
    }

    internal void Pressed(int bits)
    {
        if (bits == 0) return;
        buttonRows.Pressed = Enumerable.Range(0, 16).First(i => (bits >> i & 1) != 0);
        pressedTimer.Stop();
        pressedTimer.Start();
        SyncButtons();
    }

    public override void Shown()
    {
        // A mouse with nothing live (the G300) has its unsaved changes only here, so coming back to it keeps them.
        if (state != null && state.SaveOnly && dirty) ClearStatus();
        else base.Shown();
        if (showingButtons) StartSpy();
    }

    // The logo's control goes back to the mouse a second after the light was set last (HidppMouse.SetLight), or when the screen
    // is left or closed. Queued after any send, so it comes after the light; ReleaseLight does nothing when control isn't held.
    void ReleaseSoon(MouseProtocol.State deviceState)
    {
        if (deviceState.LedLogo < 0) return;
        ledRelease.Stop();
        ledRelease.Start();
    }

    void ReleaseLogo()
    {
        if (state == null || state.LedLogo < 0) return;
        RunOnDevice(hidpp => mouse.ReleaseLight(hidpp), null, message => { });
    }

    public override void Hidden()
    {
        ledRelease.Stop();
        ReleaseLogo();
        StopSpy();
        base.Hidden();
    }

    string InvertKey { get { return "wheel.invert." + found.SettingsKey; } }

    void ShowPowerOn(int setting, int row, Toggle toggle)
    {
        bool has = state != null && powerOn != null && powerOn.ContainsKey(setting);
        layout.ShowRow(lighting, row, has);
        toggle.Checked = has && powerOn[setting];
    }

    // Written to the mouse at once: it isn't part of a profile, so Save to mouse has nothing to do with it.
    void SetPowerOn(int setting, bool on)
    {
        bool was;
        if (loading || powerOn == null || !powerOn.TryGetValue(setting, out was) || was == on) return;
        string name = setting == StartupEffect.Effect ? "Startup effect" : "Demo at startup";
        LogUserAction(name + (on ? " on" : " off"));
        RunOnDevice(hidpp => StartupEffect.Set(hidpp, found, setting, on), () =>
        {
            powerOn[setting] = on;
            RefreshControls();
        }, message =>
        {
            ShowStatus("The mouse didn't take " + name + ": " + message, true);
            RefreshControls();
        });
    }

    void SetInvert(bool on)
    {
        if (state == null) return;
        Settings.Set(InvertKey, on ? "1" : "0");
        LogUserAction(on ? "Invert scrolling" : "Normal scrolling");
        RunOnDevice(hidpp => mouse.SetInvert(hidpp, on), () => { state.Inverted = on; RefreshControls(); });
    }

    internal void Watch()
    {
        if (Settings.Get(InvertKey) != "1") return;
        RunOnDevice(hidpp =>
        {
            try { mouse.SetInvert(hidpp, true); }
            catch (NotSupportedException) { }
            catch (HidppError) { }
            catch (TimeoutException) { }
            catch (RefusedException) { }
        });
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing)
        {
            watch.Dispose();
            ledRelease.Stop();
            ledRelease.Dispose();
            ReleaseLogo();
            pressedTimer.Dispose();
            if (spy != null) spy.Dispose();
        }
        base.Dispose(disposing);
    }

    // The mouse's own buttons: 0x8100 event fn 0 is a new active profile, fn 1 a new DPI stage (MyHUB, docs/research/more-references.md).
    public void Heard(byte feature, int fn)
    {
        if (state == null) return;
        if (LiveOnly && fn == 0 && feature != state.ProfilesFeature) { Reconnected(feature); return; }
        if (state.ProfilesFeature == 0 || feature != state.ProfilesFeature) return;
        if (fn == 0) { Load(); return; }
        if (fn != 1) return;
        int dpi = 0, stage = -1, startedAt = sequence;
        RunOnDevice(hidpp => MouseProtocol.ReadDpiAndStage(hidpp, state, out dpi, out stage), () =>
        {
            if (startedAt != sequence || dpi == 0) return;
            foreach (var set in new[] { current, sent, stored })
                if (set != null) { set.Dpi = dpi; set.Stage = stage; }
            RefreshControls();
        }, message => { });
    }

    // A wireless device sends 0x1D4B (wireless device status) event 0 when it reconnects, after a sleep, and wants its software
    // settings again; Solaar re-applies its settings on it. The index is looked up only then, so the mouse's read sends nothing more.
    void Reconnected(byte feature)
    {
        var kept = KeptLight();
        var deviceState = state;
        RunOnDevice(hidpp =>
        {
            try { if (hidpp.FeatureIndex(0x1D4B) != feature) return; }
            catch (NotSupportedException) { return; }
            Log.Add(DeviceLabel, "found", "woke up (wireless status event)");
            if (kept != null && deviceState.HasLight) mouse.SetLight(hidpp, deviceState, kept);
        }, null, message => { });
    }

    string LightKey { get { return "lighting." + found.SettingsKey; } }

    // A G305 loses its live light when switched off, and a scan remakes its screen: the new one reads the mouse to send it again.
    protected override bool SendsAgain { get { return base.SendsAgain || (LiveOnly && KeptLight() != null); } }

    // A light G-Lite keeps and sends again, the mouse keeping none in its profile: the G305's (0x8070) and a 0x1300 logo's, like the
    // original G502's, which is known before the mouse is read.
    // And a mouse whose lights are 0x8071 (MouseProtocol.SetRgbLight): known from its features before it's read.
    bool LiveOnly
    {
        get
        {
            return found.LightIsLiveOnly || found.IsOriginalG502 || (found.Has(0x8071) && !found.Has(0x8070))
                || (state != null && (state.LedLogo >= 0 || state.Clusters.Count > 0));
        }
    }

    MouseLight KeptLight()
    {
        var text = Settings.Get(LightKey);
        if (text == "") return null;
        try { return MouseLight.FromText(text); }
        catch (FormatException) { return null; }
        catch (IndexOutOfRangeException) { return null; }
    }

    // A mouse that ignores the profile's lighting: G-Lite keeps it, and it's no change to save.
    void Keep(MouseLight light)
    {
        if (!light.Same(KeptLight())) Settings.Set(LightKey, light.ToText());
        if (stored == null) return;
        stored.Light = light.Clone();
        if (SavedButLight) dirty = false;
        RefreshControls();
    }

    // Everything but the light is as saved: on a mouse whose light is live only, there's nothing to save.
    bool SavedButLight
    {
        get
        {
            return stored != null && current.Dpi == stored.Dpi && current.Stage == stored.Stage && current.Rate == stored.Rate
                && Bindings.Same(current.Buttons, stored.Buttons);
        }
    }

    void SendRate(int hz)
    {
        RunOnDevice(hidpp => mouse.SetRate(hidpp, hz), () => Load());
    }

    protected override void HostSoftwareStopped()
    {
        if (hostSoftware == null && (state == null || !state.Host)) return;
        hostSoftware = null;
        Load();
    }

    public override void Load()
    {
        debounce.Stop();
        ShowStatus("Reading the mouse…");
        MouseProtocol.State read = null;
        List<LogitechSoftware> software = null;
        int startedAt = sequence;
        bool switched = false;
        Dictionary<int, bool> powerOnRead = null;
        RunOnDevice(hidpp =>
        {
            read = mouse.Read(hidpp);
            try { powerOnRead = StartupEffect.Read(hidpp, found); }
            catch (HidppError) { }
            catch (NotSupportedException) { }
            catch (TimeoutException) { }
            if (!read.Host) return;
            switched = LeaveHostMode(hidpp, out software);
            if (switched) read = mouse.Read(hidpp);
        }, () =>
        {
            state = read;
            powerOn = powerOnRead;
            hostSoftware = software != null && software.Count > 0 ? software : null;
            if (hostSoftware != null) Log.Add(DeviceLabel, "found", "in host mode, run by " + Names(hostSoftware));
            if (switched && !read.Host && Note == null) Note = BackOnboard;
            // Edits a save left unwritten stay while the mouse is off its profiles, and once back on the profile they were for.
            bool keepEdits = editsSector >= 0 && (read.Host || read.Sector == editsSector);
            if (!read.Host) editsSector = -1;
            fix = read.ProfileOk ? null : Backups.List(BackupId).FirstOrDefault(entry => Usable(entry) != null);
            int start = read.Stage >= 0 ? read.Stage
                : read.Profile != null && read.Stages.Length > 0 ? Math.Min(mouse.DefaultStage(read.Profile), read.Stages.Length - 1)
                : -1;
            stored = new MouseSettings
            {
                Dpi = read.Dpi, Rate = read.Rate, Light = read.Light, Stage = start,
                Buttons = Bindings.Copy(read.Buttons)
            };
            if (startedAt == sequence && !keepEdits)
            {
                current.Dpi = read.Dpi;
                current.Rate = read.Rate;
                current.Stage = start;
                current.Buttons = Bindings.Copy(read.Buttons);
                buttonRows.Recording = -1;
                if (!lightSet || current.Light == null) current.Light = read.Light == null ? null : read.Light.Clone();
                if (!lightSet) dirty = false;
                var kept = LiveOnly && read.HasLight ? KeptLight() : null;
                if (kept != null)
                {
                    current.Light = kept;
                    stored.Light = kept.Clone();
                }
                sent = new MouseSettings
                {
                    Dpi = read.Dpi, Stage = start,
                    Light = lightSet && current.Light != null ? current.Light.Clone() : read.Light
                };
                if (kept != null) Send(true);
            }
            RefreshControls();
            Loaded();
        });
    }
}
