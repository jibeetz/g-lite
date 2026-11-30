using System;
using System.Globalization;
using System.Linq;

class MouseLight
{
    public byte Effect = 0x01;
    public int Color = 0xFFFFFF, Period = 5000, Bright = 100, Direction = 6;
    // Each LED's colour for MouseProtocol.EachLed, in the order of 0x8081's ids; null otherwise.
    public int[] Leds;

    public MouseLight Clone()
    {
        var copy = (MouseLight)MemberwiseClone();
        if (Leds != null) copy.Leds = (int[])Leds.Clone();
        return copy;
    }

    // The LEDs' colours after the others, space-separated, only when there are some, so older text stays the same.
    public string ToText()
    {
        return string.Join(",", Effect, Color.ToString("X6"), Period, Bright) + (Leds == null ? "" : "," + LedsText(Leds));
    }

    public static MouseLight FromText(string text)
    {
        var parts = text.Split(',');
        return new MouseLight
        {
            Effect = byte.Parse(parts[0]), Color = int.Parse(parts[1], NumberStyles.HexNumber),
            Period = int.Parse(parts[2]), Bright = int.Parse(parts[3]), Leds = parts.Length > 4 ? LedsFrom(parts[4]) : null
        };
    }

    public static string LedsText(int[] leds) { return string.Join(" ", leds.Select(color => color.ToString("X6"))); }

    public static int[] LedsFrom(string text)
    {
        var colors = text.Split(new[] { ' ' }, StringSplitOptions.RemoveEmptyEntries);
        return colors.Length == 0 ? null : colors.Select(color => int.Parse(color, NumberStyles.HexNumber) & 0xFFFFFF).ToArray();
    }

    public bool Same(MouseLight other)
    {
        return other != null && Effect == other.Effect && Color == other.Color && Period == other.Period && Bright == other.Bright
            && (Effect != 0x04 || Direction == other.Direction)
            && (Effect != MouseProtocol.EachLed
                || (Leds == null ? other.Leds == null : other.Leds != null && Leds.SequenceEqual(other.Leds)));
    }
}

class MouseSettings
{
    public int Dpi = 800, Rate, Stage = -1;
    public MouseLight Light;
    public byte[][] Buttons;

    public MouseSettings Clone()
    {
        return new MouseSettings
        {
            Dpi = Dpi, Rate = Rate, Stage = Stage,
            Light = Light == null ? null : Light.Clone(),
            Buttons = Bindings.Copy(Buttons)
        };
    }

    // Each LED's colours (MouseLight.Leds) after the buttons, which are left empty when there are none.
    public string ToText()
    {
        var light = Light ?? new MouseLight();
        var text = string.Join(",", Dpi, light.Effect, light.Color.ToString("X6"), light.Period, light.Bright, Rate);
        if (Buttons != null || light.Leds != null)
            text += "," + (Buttons == null ? "" : string.Concat(Buttons.Select(binding => BitConverter.ToString(binding).Replace("-", ""))));
        if (light.Leds != null) text += "," + MouseLight.LedsText(light.Leds);
        return text;
    }

    public static MouseSettings FromText(string text)
    {
        var parts = text.Split(',');
        return new MouseSettings
        {
            Dpi = int.Parse(parts[0]),
            Light = new MouseLight
            {
                Effect = byte.Parse(parts[1]), Color = int.Parse(parts[2], NumberStyles.HexNumber),
                Period = int.Parse(parts[3]), Bright = int.Parse(parts[4]), Leds = parts.Length > 7 ? MouseLight.LedsFrom(parts[7]) : null
            },
            Rate = parts.Length > 5 ? int.Parse(parts[5]) : 0,
            Buttons = parts.Length > 6 && parts[6].Length % 8 == 0 && parts[6].Length > 0
                ? Enumerable.Range(0, parts[6].Length / 8)
                    .Select(i => Enumerable.Range(0, 4)
                        .Select(byteIndex => Convert.ToByte(parts[6].Substring(i * 8 + byteIndex * 2, 2), 16))
                        .ToArray())
                    .ToArray()
                : null,
        };
    }
}

interface IMouse
{
    EffectInfo[] Effects { get; }
    bool HasFactory { get; }
    MouseProtocol.State Read(Hidpp hidpp);
    void SendDpi(Hidpp hidpp, MouseProtocol.State state, MouseSettings want, MouseSettings sent);
    void SetLight(Hidpp hidpp, MouseProtocol.State state, MouseLight light);
    // Gives back a light control SetLight kept (the original G502's 0x1300); nothing on the others.
    void ReleaseLight(Hidpp hidpp);
    void SetRate(Hidpp hidpp, int hz);
    void SetInvert(Hidpp hidpp, bool on);
    byte[] ReadProfile(Hidpp hidpp, MouseProtocol.State state);
    void Setup(Hidpp hidpp, MouseProtocol.State state, MouseSettings want);
    void Save(Hidpp hidpp, MouseProtocol.State state, byte[] now, MouseSettings want);
    void Restore(Hidpp hidpp, MouseProtocol.State state, byte[] now, byte[] data);
    string Describe(byte[] profile);
    int DefaultStage(byte[] profile);
}

class HidppMouse : IMouse
{
    // The last profile format and factory profile count read: formats 6 to 8 have their own layout.
    int format, factoryProfiles = -1;
    bool Wide { get { return MouseProtocol.State.WideFormat(format); } }

    public EffectInfo[] Effects { get { return MouseProtocol.Effects; } }
    public bool HasFactory { get { return factoryProfiles != 0; } }
    public MouseProtocol.State Read(Hidpp hidpp)
    {
        var state = MouseProtocol.Read(hidpp);
        format = state.Format;
        factoryProfiles = state.FactoryProfiles;
        return state;
    }

    // A format 7 mouse refuses a DPI that isn't one of its stages while it runs its profile (logi-cli, OpenGMice), and 6 and 8 are
    // taken to do the same: an edited stage goes on the mouse when saved, so only the stage is picked.
    public void SendDpi(Hidpp hidpp, MouseProtocol.State state, MouseSettings want, MouseSettings sent)
    {
        if (sent != null && want.Dpi == sent.Dpi && want.Stage == sent.Stage) return;
        bool staged = state.Onboard && want.Stage >= 0 && want.Stage < state.Stages.Length;
        bool saved = staged && state.Stages[want.Stage] == want.Dpi;
        if (saved) MouseProtocol.SetStage(hidpp, want.Stage);
        else if (Wide && state.Savable) { if (staged && (sent == null || sent.Stage != want.Stage)) MouseProtocol.SetStage(hidpp, want.Stage); }
        else MouseProtocol.SetDpi(hidpp, want.Dpi);
    }

    // Whether G-Lite holds 0x1300's software control: here rather than in the State each load replaces, which forgot it was held.
    // Only the page's work queue touches it.
    bool ledsHeld;

    public void SetLight(Hidpp hidpp, MouseProtocol.State state, MouseLight light)
    {
        if (state.LedLogo < 0) { MouseProtocol.SetLight(hidpp, state, light); return; }
        if (!ledsHeld) { MouseProtocol.TakeLeds(hidpp); ledsHeld = true; }
        MouseProtocol.SetLogo(hidpp, state.LedLogo, light);
    }

    public void ReleaseLight(Hidpp hidpp)
    {
        if (!ledsHeld) return;
        MouseProtocol.ReleaseLeds(hidpp);
        ledsHeld = false;
    }
    public void SetRate(Hidpp hidpp, int hz) { MouseProtocol.SetRate(hidpp, hz); }
    public void SetInvert(Hidpp hidpp, bool on) { MouseProtocol.SetInvert(hidpp, on); }
    public byte[] ReadProfile(Hidpp hidpp, MouseProtocol.State state)
    {
        return MouseProtocol.ReadSector(hidpp, state.Sector, state.SectorSize);
    }
    // The LED records of formats 4 and 5 aren't checked (format 1 has none), so they're kept: a zone count of 0 leaves them.
    byte[] Build(byte[] now, MouseSettings want, MouseProtocol.State state)
    {
        if (Wide) return MouseProtocol.BuildWide(now, want, state.Wired);
        return MouseProtocol.Build(now, want, MouseProtocol.State.KnownFormat(format) ? state.Zones.Count : 0);
    }

    public void Setup(Hidpp hidpp, MouseProtocol.State state, MouseSettings want)
    {
        MouseProtocol.Setup(hidpp, state,
            MouseProtocol.Build(MouseProtocol.ReadSector(hidpp, state.Sector, state.SectorSize), want, state.Zones.Count));
    }
    public void Save(Hidpp hidpp, MouseProtocol.State state, byte[] now, MouseSettings want)
    {
        MouseProtocol.Store(hidpp, state, Build(now, want, state));
    }
    // Reloading the active profile (fn 3) leaves a G305's DPI as it was set live, so the restored default stage is set too. Live
    // changes the restored profile doesn't hold (a light, a DPI) stay too: leaving onboard mode and coming back drops them (fn 1
    // `02` then `01`, tried by PeriHub on a G502 HERO), done only when the mouse runs its onboard profiles.
    public void Restore(Hidpp hidpp, MouseProtocol.State state, byte[] now, byte[] data)
    {
        var restored = data ?? MouseProtocol.Factory(MouseProtocol.ReadSector(hidpp, MouseProtocol.FactorySector(state), state.SectorSize), now, state);
        MouseProtocol.Store(hidpp, state, restored);
        if (state.Onboard)
        {
            byte profiles = hidpp.FeatureIndex(0x8100);
            bool refused = false;
            // `01` follows unless `02` was refused, even when `02` timed out and may have been taken: tried twice and not swallowed,
            // since a mouse left out of onboard mode would ignore its profiles.
            try { hidpp.Call(profiles, 1, 0x02); }
            catch (HidppError) { refused = true; }
            finally
            {
                if (!refused)
                    try { hidpp.Call(profiles, 1, 0x01); }
                    catch (HidppError) { hidpp.Call(profiles, 1, 0x01); }
            }
        }
        int stage = DefaultStage(restored);
        if (stage < (Wide ? MouseProtocol.WideStagesOf(restored) : MouseProtocol.StagesOf(restored)).Length)
            try { MouseProtocol.SetStage(hidpp, stage); }
            catch (HidppError) { }
    }
    public string Describe(byte[] profile) { return Wide ? MouseProtocol.DescribeWide(profile) : MouseProtocol.Describe(profile); }
    public int DefaultStage(byte[] profile) { return profile[Wide ? MouseProtocol.WideDefaultStageAt : MouseProtocol.DefaultStageAt]; }
}
