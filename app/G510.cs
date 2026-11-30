using System;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;

class G510Settings
{
    public const int Static = 0, Breathe = 1, Cycle = 2, MinPeriod = 1000, MaxPeriod = 20000;
    public static readonly string[] Effects = { "Off", "Static", "Breathe", "Cycle" };

    public bool On = true;
    public int Color = 0xFFFFFF, Bright = 100, Effect = Static, Period = 5000;

    public G510Settings Clone() { return (G510Settings)MemberwiseClone(); }

    public bool Same(G510Settings other)
    {
        return other != null && On == other.On && Color == other.Color && Bright == other.Bright && Effect == other.Effect
            && (Effect == Static || Period == other.Period);
    }

    public string ToText()
    {
        return (On ? 1 : 0) + "," + Color.ToString("X6") + "," + Bright + (Effect == Static ? "" : "," + Effect + "," + Period);
    }

    public static G510Settings FromText(string text)
    {
        var parts = (text ?? "").Split(',');
        int color, bright, effect = Static, period = 5000;
        if (parts.Length < 3 || !int.TryParse(parts[1], NumberStyles.HexNumber, CultureInfo.InvariantCulture, out color)
            || !int.TryParse(parts[2], out bright))
            return null;
        if (parts.Length >= 5
            && (!int.TryParse(parts[3], out effect) || effect < Static || effect > Cycle || !int.TryParse(parts[4], out period)))
        {
            effect = Static;
            period = 5000;
        }
        return new G510Settings
        {
            On = parts[0] != "0", Color = color & 0xFFFFFF, Bright = Math.Max(1, Math.Min(100, bright)),
            Effect = effect, Period = Math.Max(MinPeriod, Math.Min(MaxPeriod, period))
        };
    }
}

// What differs between the keyboards G510Page drives. The G19 works like the G510 on its vendor collection, with other report ids:
// colour 07 and M key lights 05 (docs/G19.md, from G19Control's measurements, facts only).
class G510Model
{
    public string Layout;
    public byte Backlight, BankLights, KeysReport;
    public int GKeys;
    // Only the G510's Game mode switch is known to be in an input report (03).
    public bool ReadsGameSwitch;
    // The G19 types F1 to F12 along with its G keys (FunctionKeyGuard). Its unbound keys are left to do that, so their row says Default;
    // Disabled (G510Keys.Disabled) swallows the F key and sends nothing.
    public bool TypesFunctionKeys;
    public ButtonAction[] Actions;

    public static readonly G510Model G510 = new G510Model
    {
        Layout = "g510.json", Backlight = 0x05, BankLights = 0x04, KeysReport = G510Keys.KeysReport, GKeys = 18, ReadsGameSwitch = true,
        Actions = Bindings.KeyboardActions
    };
    public static readonly G510Model G19 = new G510Model
    {
        Layout = "g19.json", Backlight = 0x07, BankLights = 0x05, KeysReport = 0x02, GKeys = 12, TypesFunctionKeys = true,
        Actions = Bindings.KeyboardActions
            .SelectMany(action => action.Bytes.SequenceEqual(G510Keys.Unbound)
                ? new[] { new ButtonAction("Default", "80000000"), new ButtonAction("Disabled", "90000000") }
                : new[] { action }).ToArray()
    };

    public static G510Model For(FoundDevice found) { return found.IsG19 ? G19 : G510; }

    // Whether G-Lite takes a G key bound to this: to send it, or on the G19 to swallow its F key for Disabled.
    public bool Handles(byte[] binding)
    {
        return BindingInput.Acts(binding) || (TypesFunctionKeys && binding != null && binding.SequenceEqual(G510Keys.Disabled));
    }

    public string[] Names { get { return Enumerable.Range(1, GKeys).Select(number => "G" + number).ToArray(); } }

    // The G keys down and the M keys (M1 to M3) down in an input report, as bits; false for another report. The G510's report 03
    // (hid-lg-g15): G1–G16 in bytes 1 and 2, G17 and G18 byte 3 bits 0 and 1, M1–M3 byte 3 bits 4 to 6. The G19's report 02 (G19Control):
    // bytes 1 and 2 little endian, G1–G12 bits 0 to 11, M1–M3 bits 12 to 14.
    public bool Decode(byte[] report, int length, out int keys, out int banks)
    {
        keys = banks = 0;
        if (length < 4 || report[0] != KeysReport) return false;
        if (KeysReport == 0x02)
        {
            int value = report[1] | report[2] << 8;
            keys = value & 0xFFF;
            banks = value >> 12 & 7;
        }
        else
        {
            keys = report[1] | report[2] << 8 | (report[3] & 3) << 16;
            banks = report[3] >> 4 & 7;
        }
        return true;
    }
}

// The G510 and G510s backlight: one colour for the whole keyboard in feature report 0x05 (`05 R G B`; the G19's 0x07),
// with no brightness or effects of its own, so brightness scales the colour and G-Lite runs Breathe and Cycle
// by sending frames. From the Linux driver hid-lg-g15 (facts only) and its report (docs/G510.md).
static class G510Lighting
{
    public static int Read(Hidpp hidpp, G510Model model)
    {
        var report = hidpp.GetFeature(model.Backlight);
        return report[1] << 16 | report[2] << 8 | report[3];
    }

    static int Scale(int color, double factor)
    {
        return (int)((color >> 16 & 0xFF) * factor) << 16 | (int)((color >> 8 & 0xFF) * factor) << 8 | (int)((color & 0xFF) * factor);
    }

    public static int Frame(G510Settings settings, double milliseconds)
    {
        if (!settings.On) return 0;
        double brightness = settings.Bright / 100.0, phase = milliseconds % settings.Period / settings.Period;
        if (settings.Effect == G510Settings.Breathe) return Scale(settings.Color, brightness * (0.5 - 0.5 * Math.Cos(2 * Math.PI * phase)));
        if (settings.Effect == G510Settings.Cycle) return Scale(LitraProtocol.Hue(phase), brightness);
        return Scale(settings.Color, brightness);
    }

    public static void Set(Hidpp hidpp, G510Model model, int color, bool quiet = false)
    {
        var report = new[] { model.Backlight, (byte)(color >> 16), (byte)(color >> 8), (byte)color };
        if (quiet) hidpp.SetFeatureUnlogged(report); else hidpp.SetFeature(report);
    }
}

// The G510's G keys and Game mode switch. Input report 0x03 (hid-lg-g15, facts only): G1–G8 in byte 1, G9–G16 in byte 2, G17 and
// G18 bits 0 and 1 of byte 3, the Game mode switch bit 2 (the keyboard turns its Windows keys off itself), M1–M3 and MR bits 4 to 7.
// The keyboard keeps no bindings: G-Lite keeps three sets, one per M key, as `gkeys.<device>.m1` to `.m3`, a binding (Buttons.cs's
// four bytes) per key in hex, and sends them itself while it runs (GKeyListener, BindingInput).
static class G510Keys
{
    public const int Banks = 3;
    public const byte KeysReport = 0x03;
    public static readonly byte[] Unbound = { 0x80, 0x00, 0x00, 0x00 };
    // The G19's Disabled, apart from its Default (Unbound): G HUB's "no action" special, which Bindings.Describe already calls Disabled.
    public static readonly byte[] Disabled = { 0x90, 0x00, 0x00, 0x00 };

    public static byte[][] FromText(string text, int count)
    {
        var parts = (text ?? "").Split(new[] { ' ' }, StringSplitOptions.RemoveEmptyEntries);
        return Enumerable.Range(0, count).Select(i =>
        {
            uint value;
            return i < parts.Length && parts[i].Length == 8
                && uint.TryParse(parts[i], NumberStyles.HexNumber, CultureInfo.InvariantCulture, out value)
                ? new[] { (byte)(value >> 24), (byte)(value >> 16), (byte)(value >> 8), (byte)value }
                : (byte[])Unbound.Clone();
        }).ToArray();
    }

    public static string ToText(byte[][] bindings)
    {
        return string.Join(" ", bindings.Select(binding => string.Concat(binding.Select(part => part.ToString("X2")))));
    }

    // Feature 0x04 lights the M keys, one bit each: M1 0x80, M2 0x40, M3 0x20, MR 0x10 (hid-lg-g15; its report reads 80). The G19's
    // is 0x05, with the same bits.
    public static void LightBank(Hidpp hidpp, G510Model model, int bank) { hidpp.SetFeature(model.BankLights, (byte)(0x80 >> bank)); }

    // The M key lit, or fallback when none of M1 to M3 is.
    public static int LitBank(Hidpp hidpp, G510Model model, int fallback)
    {
        int mask = hidpp.GetFeature(model.BankLights)[1];
        for (int bank = 0; bank < Banks; bank++) if ((mask & 0x80 >> bank) != 0) return bank;
        return fallback;
    }

    // Asked for once (GET_REPORT), not listened to.
    public static bool GameMode(Hidpp hidpp)
    {
        var report = hidpp.GetInput(KeysReport);
        if (report.Length < 4) throw new System.IO.IOException("Input report " + KeysReport.ToString("X2") + " is too short");
        return (report[3] & 0x04) != 0;
    }
}

// Reads the G keys' input report while G-Lite runs (G510Model.Decode) and says what changed: a G key down or up, an M key pressed.
// Overlapped reads, so no thread waits between key presses; the callbacks run on a thread pool thread. It ends when the keyboard goes
// away.
class GKeyListener : IDisposable
{
    readonly FileStream stream;
    volatile bool done;

    public GKeyListener(string path, G510Model model, Action<int, bool> gKey, Action<int> mKey, Action<string> ended)
    {
        var handle = Devices.Open(path);
        if (handle.IsInvalid) throw new IOException("Can't listen to the G keys (error " + Marshal.GetLastWin32Error() + ")");
        // One report a read: a larger buffer gets every report queued since the last, and only the first would be decoded, so a quick
        // tap's release could be lost with its key left held.
        reportLength = Hidpp.InputLength(handle);
        stream = new FileStream(handle, FileAccess.ReadWrite, 1, true);
        Listen(model, gKey, mKey, ended);
    }

    readonly int reportLength;

    async void Listen(G510Model model, Action<int, bool> gKey, Action<int> mKey, Action<string> ended)
    {
        var buffer = new byte[Math.Max(4, reportLength)];
        int keysDown = 0, banksDown = 0;
        string why = "the keyboard stopped answering";
        while (!done)
        {
            int read, keys, banks;
            try { read = await stream.ReadAsync(buffer, 0, buffer.Length).ConfigureAwait(false); }
            catch (Exception ex) { why = ex.Message; break; }
            if (read <= 0) break;
            if (!model.Decode(buffer, read, out keys, out banks)) continue;
            try
            {
                for (int key = 0; key < model.GKeys; key++)
                    if (((keys ^ keysDown) >> key & 1) != 0) gKey(key, (keys >> key & 1) != 0);
                for (int bank = 0; bank < G510Keys.Banks; bank++)
                    if (((banks & ~banksDown) >> bank & 1) != 0) mKey(bank);
            }
            catch (Exception ex) { Log.Add("G keys", "error", ex.Message); }
            keysDown = keys;
            banksDown = banks;
        }
        // An exception leaving an async void would end G-Lite.
        try { if (!done) ended(why); }
        catch (Exception ex) { Log.Add("G keys", "error", ex.Message); }
    }

    public void Dispose() { done = true; stream.Dispose(); }
}

// Without Logitech software, the G19 types F1 to F12 on its keyboard collection along with G1 to G12. G19Control measured the G key's
// report 9 to 16 ms before its F key, and its release 8 to 9 ms before the F key's. A low-level hook can't tell which keyboard a key came
// from, so for a G key G-Lite acts on, its F key is swallowed: down and repeats while the G key is held, and down or up within 150 ms
// of its release. Keys sent with SendInput (injected, G-Lite's own bindings too) pass. Installed on the UI thread, whose message loop
// runs the hook; if that thread is too busy, Windows skips the hook and the F key gets through.
class FunctionKeyGuard : IDisposable
{
    delegate IntPtr HookProcedure(int code, IntPtr message, IntPtr data);
    [DllImport("user32.dll")] static extern IntPtr SetWindowsHookEx(int hookType, HookProcedure callback, IntPtr module, uint threadId);
    [DllImport("user32.dll")] static extern bool UnhookWindowsHookEx(IntPtr hookHandle);
    [DllImport("user32.dll")] static extern IntPtr CallNextHookEx(IntPtr hookHandle, int code, IntPtr message, IntPtr data);
    [DllImport("kernel32.dll")] static extern IntPtr GetModuleHandle(string name);

    const int KeyboardLowLevel = 13, KeyUp = 0x101, SystemKeyUp = 0x105, InjectedFlag = 0x10, FirstFunctionKey = 0x70, Count = 12;
    static readonly TimeSpan ReleaseWindow = TimeSpan.FromMilliseconds(150);
    readonly HookProcedure procedure;
    readonly bool[] held = new bool[Count];
    readonly DateTime[] releasedUntil = new DateTime[Count];
    IntPtr hook;

    public FunctionKeyGuard()
    {
        procedure = Hooked;
        hook = SetWindowsHookEx(KeyboardLowLevel, procedure, GetModuleHandle(null), 0);
    }

    public void Hold(int key) { lock (held) held[key] = true; }

    public void Let(int key)
    {
        lock (held)
        {
            held[key] = false;
            releasedUntil[key] = DateTime.UtcNow + ReleaseWindow;
        }
    }

    IntPtr Hooked(int code, IntPtr message, IntPtr data)
    {
        if (code >= 0 && (Marshal.ReadInt32(data, 8) & InjectedFlag) == 0)
        {
            int key = Marshal.ReadInt32(data, 0) - FirstFunctionKey;
            if (key >= 0 && key < Count)
                lock (held)
                    if (held[key] || DateTime.UtcNow < releasedUntil[key])
                    {
                        if (message == (IntPtr)KeyUp || message == (IntPtr)SystemKeyUp) releasedUntil[key] = DateTime.MinValue;
                        return (IntPtr)1;
                    }
        }
        return CallNextHookEx(hook, code, message, data);
    }

    public void Dispose()
    {
        if (hook != IntPtr.Zero) UnhookWindowsHookEx(hook);
        hook = IntPtr.Zero;
    }
}
