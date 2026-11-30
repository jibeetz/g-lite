using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text;

class OtherSettings
{
    // Away, Near and Powered are the backlight's fade delays in seconds: hands away from the keys, hands near them, on external power.
    // Effect is a 0x1982 effect id, Saver the backlight's battery saving, MediaKeys 0x40A3's state (1: F1–F12 are media keys) and
    // Disabled 0x4521's bits (1 Caps Lock, 2 Num Lock, 4 Scroll Lock, 8 Insert, 16 Windows). Crown is 1 for the crown's ratchet, 0 for
    // free spin, and Platform the layout 0x4531 has for this computer (an index into State.PlatformNames). WheelMode is 1 for the
    // wheel's ratchet, 0 for free spin, and Natural 0x6501's natural scrolling (the thumb wheel's direction).
    public const int Bright = 0, Dpi = 1, Shift = 2, Invert = 3, Thumb = 4, Light = 5, Auto = 6, Level = 7,
        Away = 8, Near = 9, Powered = 10, Effect = 11, Saver = 12, MediaKeys = 13, Disabled = 14, Crown = 15, Platform = 16,
        WheelMode = 17, Natural = 18, Count = 19;
    // Remap + a control id stands for that button in a list of settings, like Apply's refused ones.
    public const int Remap = Count;
    public static readonly int[] Delays = { Away, Near, Powered };
    static readonly string[] Keys =
    {
        "bright", "dpi", "shift", "invert", "thumb", "light", "auto", "level", "away", "near", "powered", "effect", "saver", "mediakeys",
        "disabled", "crown", "layout", "wheelmode", "natural"
    };

    // 0x1B04's remaps: a control id, and the control whose action it does (itself when it isn't remapped). Kept as button<id>:<action>,
    // both in hex.
    public readonly SortedDictionary<int, int> Buttons = new SortedDictionary<int, int>();

    // -1 is a setting the device doesn't have, or one this set leaves alone. Shift is SmartShift's threshold: 1–50, or 255 when it's off
    // (the wheel never switches to free spin).
    readonly int[] values = Enumerable.Repeat(-1, Count).ToArray();

    public int this[int setting] { get { return values[setting]; } set { values[setting] = value; } }

    public OtherSettings Clone()
    {
        var copy = new OtherSettings();
        values.CopyTo(copy.values, 0);
        foreach (var pair in Buttons) copy.Buttons[pair.Key] = pair.Value;
        return copy;
    }

    public void Merge(OtherSettings over)
    {
        for (int setting = 0; setting < Count; setting++) if (over[setting] >= 0) values[setting] = over[setting];
        foreach (var pair in over.Buttons) Buttons[pair.Key] = pair.Value;
    }

    // Back to what from has, for a setting the device refused; a button (Remap + its id) only that one.
    public void Restore(int setting, OtherSettings from)
    {
        if (setting < Remap) { values[setting] = from[setting]; return; }
        int action;
        if (from.Buttons.TryGetValue(setting - Remap, out action)) Buttons[setting - Remap] = action;
        else Buttons.Remove(setting - Remap);
    }

    public void Forget(int setting)
    {
        if (setting >= Remap) Buttons.Remove(setting - Remap);
        else values[setting] = -1;
    }

    public string ToText()
    {
        return string.Join(",", Enumerable.Range(0, Count)
            .Where(setting => values[setting] >= 0)
            .Select(setting => Keys[setting] + ":" + values[setting])
            .Concat(Buttons.Select(pair => "button" + pair.Key.ToString("X4") + ":" + pair.Value.ToString("X4"))));
    }

    public static OtherSettings FromText(string text)
    {
        var set = new OtherSettings();
        foreach (var part in (text ?? "").Split(','))
        {
            var pair = part.Split(':');
            int number, setting = pair.Length == 2 ? Array.IndexOf(Keys, pair[0]) : -1;
            if (setting >= 0 && int.TryParse(pair[1], out number) && number >= 0) set[setting] = number;
            int control, action;
            if (pair.Length == 2 && pair[0].StartsWith("button")
                && int.TryParse(pair[0].Substring(6), NumberStyles.HexNumber, CultureInfo.InvariantCulture, out control)
                && int.TryParse(pair[1], NumberStyles.HexNumber, CultureInfo.InvariantCulture, out action))
                set.Buttons[control] = action;
        }
        return set;
    }

    public bool Same(OtherSettings other) { return ToText() == other.ToText(); }
}

// The settings of Logitech devices that aren't G devices. Bytes from Solaar's settings, OpenLogi's captures of an MX Master 3S
// and MX Keys S, and the reports of an MX Creative Keypad and an MX Mechanical Mini. See docs/other-devices.md.
static class OtherDevice
{
    // 0x1814 alone doesn't get the screen: a device with only Easy-Switch has nothing else to set.
    public static readonly int[] Features = { 0x8040, 0x2201, 0x2110, 0x2111, 0x2121, 0x2150, 0x1982, 0x40A3, 0x4521, 0x4600, 0x4531 };

    // The MX Master's 0x1B04 controls (docs/reports/mxmaster-4069.txt) and the Craft's 0x1C00 keys (docs/reports/craft-4066.txt), named
    // after what they do, from Solaar's table of control ids and its dump of a Craft.
    static readonly Dictionary<int, string> ButtonNames = new Dictionary<int, string>
    {
        { 0x0050, "Left click" }, { 0x0051, "Right click" }, { 0x0052, "Middle click" }, { 0x0053, "Back" }, { 0x0056, "Forward" },
        { 0x00C3, "Gesture button" }, { 0x00C4, "Mode shift button" },
        { 0x00C7, "Screen brightness down" }, { 0x00C8, "Screen brightness up" }, { 0x00E0, "Task View" }, { 0x00E1, "Action Center" },
        { 0x006E, "Show desktop" }, { 0x00E2, "Backlight down" }, { 0x00E3, "Backlight up" }, { 0x00E4, "Previous track" },
        { 0x00E5, "Play or pause" }, { 0x00E6, "Next track" }, { 0x00E7, "Mute" }, { 0x00E8, "Volume down" }, { 0x00E9, "Volume up" },
        { 0x000A, "Calculator" }, { 0x00BF, "Print Screen" }, { 0x00EA, "Context menu" }, { 0x006F, "Lock" },
    };

    // What a 0x1C00 key can be given, as bindings (Bindings): its own action, media keys, Windows shortcuts (Keystroke… can't record
    // the Windows key), Task Manager and nothing. No mouse buttons: whether the Craft takes them, and how it counts them, isn't known.
    public static readonly ButtonAction[] KeyActions =
    {
        new ButtonAction("Default", "FF000000"),
        new ButtonAction("Play or pause", "800300CD"), new ButtonAction("Next track", "800300B5"),
        new ButtonAction("Previous track", "800300B6"), new ButtonAction("Volume up", "800300E9"),
        new ButtonAction("Volume down", "800300EA"), new ButtonAction("Mute", "800300E2"),
        new ButtonAction("Calculator", "80030192"), new ButtonAction("Print Screen", "80020046"),
        new ButtonAction("Show desktop", "80020807"), new ButtonAction("Task View", "8002082B"), new ButtonAction("Lock the PC", "8002080F"),
        new ButtonAction("Task Manager", "80020329"), new ButtonAction("Disabled", "80000000"),
    };

    public static string ButtonName(int control)
    {
        string name;
        return ButtonNames.TryGetValue(control, out name) ? name : "Control " + control.ToString("X4");
    }

    // 0x1982's effects, in Logi Options+'s order; 1 (none) isn't offered.
    public static readonly int[] EffectIds = { 0, 3, 2, 6, 4, 5 };
    public static readonly string[] EffectNames = { "Static", "Contrast", "Breathing", "Waves", "Reaction", "Random" };

    public static readonly int[] DisableBits = { 1, 2, 4, 8, 16 };
    public static readonly string[] DisableNames = { "Caps Lock", "Num Lock", "Scroll Lock", "Insert", "Windows key" };

    // Devices with 0x40A0 and a coarse battery (the K295) keep the info page and its media keys toggle.
    public static bool Supports(FoundDevice found) { return !found.MediaKeys && Features.Any(found.Has); }

    // The keyboards drawn on their screen, matched by name; the layout comes from a photo. The Mac version has the same keys. The
    // Craft's are the MX Keys S's, with its crown above Esc.
    public static string Picture(FoundDevice found)
    {
        if (found.ShortName.StartsWith("MX Mechanical Mini", StringComparison.OrdinalIgnoreCase)) return "mx-mechanical-mini.json";
        if (found.ShortName.StartsWith("Craft", StringComparison.OrdinalIgnoreCase)) return "craft.json";
        return found.ShortName.StartsWith("MX Keys S", StringComparison.OrdinalIgnoreCase) ? "mx-keys-s.json" : null;
    }

    public class State
    {
        public OtherSettings Set = new OtherSettings();
        public int BrightMax = 100, ShiftDefault = 10, ShiftFeature, Levels, Hosts, Host = -1;
        // 0x1982's effect bits (bit n is effect n) and 0x4521's keys that can be disabled.
        public int Effects, Disableable;
        // The backlight's level lit now (0x1982 fn 2 b1), on a keyboard whose level software can't set (the Craft, v0): shown, not sent.
        public int LevelNow = -1;
        // The computer 0x40A3 is read and set for: this one's Easy-Switch index, read before any switch.
        public byte FnKeysHost = 0xFF;
        public int[] Dpis = new int[0];
        public string[] Names = new string[0];
        public bool[] Paired = new bool[0];
        public bool PairedKnown;
        // 0x4540's layout code, read only for a keyboard with a picture (KeyLayout.IsIso).
        public int LayoutCode = -1;
        // 0x4531's layouts, by platform index, and the computer it's read and set for: the one in use, as 0x4531 counts them.
        public string[] PlatformNames = new string[0];
        public byte PlatformHost;
        // 0x6501's natural scrolling: its byte and bit in fn 1 and fn 2.
        public byte NaturalOffset, NaturalMask;
        // A mouse's 0x1B04 controls that have a group, in the device's order; Groups are those it can be remapped to (0: none).
        public List<Button> Buttons = new List<Button>();
        // 0x1C00's keys, each with fn 3's reply for it (control, computer, action, code, modifiers, status), and the computer they're
        // read and set for: this one's Easy-Switch index, as for 0x40A3.
        public int[] Keys = new int[0];
        public byte[][] Assigned = new byte[0][];
        public byte KeysHost = 0xFF;

        public class Button { public int Id, Group, Groups; }

        // The controls a button can do the action of: those in its groups, and itself.
        public int[] ActionsOf(int control)
        {
            var button = Buttons.FirstOrDefault(other => other.Id == control);
            if (button == null) return new int[0];
            return Buttons.Where(other => other == button || (button.Groups >> (other.Group - 1) & 1) != 0).Select(other => other.Id).ToArray();
        }
    }

    class Gesture { public int Id, Flags, EnableIndex = -1, DivertIndex = -1; }

    // 0x6501 fn 0 `<field hi> <field lo>` lists 8 two-byte fields from there. A field whose first byte has 0x80 is a gesture: flags
    // (0x01 can be turned on and off, 0x02 diverted, 0x10 persistent, 0x20 on by default), then its id; 01 ends the list. Its bit in
    // fn 1 and 2 counts the gestures that can be turned on or are on by default, its bit in fn 3 and 4 the divertable ones (Solaar's
    // Gestures; OpenLogi's gestures2.rs).
    static List<Gesture> Gestures(Func<byte, byte, byte[]> fields)
    {
        var list = new List<Gesture>();
        int enable = 0, divert = 0;
        for (int field = 0; field < 64; field += 8)
        {
            var page = fields((byte)(field >> 8), (byte)field);
            if (page == null) break;
            for (int i = 0; i < 8; i++)
            {
                int high = page[2 * i], low = page[2 * i + 1];
                if (high == 0x01) return list;
                if ((high & 0x80) == 0) continue;
                var gesture = new Gesture { Id = low, Flags = high };
                if ((high & 0x21) != 0) gesture.EnableIndex = enable++;
                if ((high & 0x02) != 0) gesture.DivertIndex = divert++;
                list.Add(gesture);
            }
        }
        return list;
    }

    // A 0x4531 descriptor's systems (b2–3, big-endian; OpenLogi's multi_platform.rs), named after the first one Logi Options+ would.
    static string SystemName(int systems)
    {
        var names = new[]
        {
            new { Bit = 0x0100, Name = "Windows" }, new { Bit = 0x2000, Name = "macOS" }, new { Bit = 0x4000, Name = "iOS" },
            new { Bit = 0x0400, Name = "Linux" }, new { Bit = 0x0800, Name = "ChromeOS" }, new { Bit = 0x1000, Name = "Android" },
            new { Bit = 0x8000, Name = "webOS" }, new { Bit = 0x0200, Name = "Windows Embedded" }, new { Bit = 0x0001, Name = "Tizen" },
        };
        var first = names.FirstOrDefault(system => (systems & system.Bit) != 0);
        return first == null ? "Other" : first.Name;
    }

    static int ReadUInt16BigEndian(byte[] bytes, int offset) { return bytes[offset] << 8 | bytes[offset + 1]; }

    static byte[] Try(Hidpp device, int feature, int fn, params byte[] parameters)
    {
        try { return device.Call(device.FeatureIndex(feature), fn, parameters); }
        catch (HidppError) { return null; }
        catch (NotSupportedException) { return null; }
    }

    public static State Read(Hidpp device, FoundDevice found)
    {
        var state = new State();
        var set = state.Set;
        if (found.Has(0x8040))
        {
            var info = Try(device, 0x8040, 0);
            var now = Try(device, 0x8040, 1);
            if (info != null && ReadUInt16BigEndian(info, 0) > 0) state.BrightMax = ReadUInt16BigEndian(info, 0);
            if (now != null) set[OtherSettings.Bright] = Math.Min(state.BrightMax, ReadUInt16BigEndian(now, 0));
        }
        if (found.Has(0x2201))
        {
            var list = Try(device, 0x2201, 1, 0);
            var now = Try(device, 0x2201, 2, 0);
            if (list != null) state.Dpis = MouseProtocol.DpiList(list);
            int dpi = now == null ? 0 : ReadUInt16BigEndian(now, 1) != 0 ? ReadUInt16BigEndian(now, 1) : ReadUInt16BigEndian(now, 3);
            if (dpi > 0 && state.Dpis.Length > 0) set[OtherSettings.Dpi] = dpi;
        }
        if (found.Has(0x2111))
        {
            var capabilities = Try(device, 0x2111, 0);
            var now = Try(device, 0x2111, 1);
            if (capabilities != null && capabilities[1] > 0) state.ShiftDefault = capabilities[1];
            if (now != null) state.ShiftFeature = 0x2111;
            if (now != null && now[1] > 0) set[OtherSettings.Shift] = now[1];
            if (now != null && (now[0] == 1 || now[0] == 2)) set[OtherSettings.WheelMode] = now[0] == 2 ? 1 : 0;
        }
        else if (found.Has(0x2110))
        {
            var now = Try(device, 0x2110, 0);
            // The default is what G-Lite last wrote (it survives a reset); FF is SmartShift off, not a threshold to start the slider at.
            if (now != null && now[2] > 0 && now[2] < 0xFF) state.ShiftDefault = now[2];
            if (now != null) state.ShiftFeature = 0x2110;
            if (now != null && now[1] > 0) set[OtherSettings.Shift] = now[1];
            // b0 the wheel's mode now: 1 free spin, 2 ratchet (spec x2110; Solaar's Scroll Wheel Ratcheted).
            if (now != null && (now[0] == 1 || now[0] == 2)) set[OtherSettings.WheelMode] = now[0] == 2 ? 1 : 0;
        }
        state.ShiftDefault = Math.Max(1, Math.Min(50, state.ShiftDefault));
        if (found.Has(0x2121))
        {
            var capabilities = Try(device, 0x2121, 0);
            var mode = Try(device, 0x2121, 1);
            if (capabilities != null && (capabilities[1] & 0x08) != 0 && mode != null)
                set[OtherSettings.Invert] = (mode[0] & 0x04) != 0 ? 1 : 0;
        }
        if (found.Has(0x2150))
        {
            var now = Try(device, 0x2150, 1);
            if (now != null) set[OtherSettings.Thumb] = now[1] & 1;
        }
        // Natural scrolling is gesture 45, offered only beside gesture 46, the thumb wheel, whose direction it turns (it affects the wheel
        // reports gestures make, per Solaar's constants; the MX Master's thumb wheel is gesture 46, per OpenLogi).
        if (found.Has(0x6501))
        {
            var gestures = Gestures((high, low) => Try(device, 0x6501, 0, high, low));
            var natural = gestures.FirstOrDefault(gesture => gesture.Id == 45);
            if (natural != null && (natural.Flags & 0x01) != 0 && gestures.Any(gesture => gesture.Id == 46))
            {
                state.NaturalOffset = (byte)(natural.EnableIndex >> 3);
                state.NaturalMask = (byte)(1 << natural.EnableIndex % 8);
                var now = Try(device, 0x6501, 1, state.NaturalOffset, 1, state.NaturalMask);
                if (now != null) set[OtherSettings.Natural] = (now[0] & state.NaturalMask) != 0 ? 1 : 0;
            }
        }
        // 0x1B04 (docs/mx-key-bindings.md): fn 1 b6 a control's group, b7 the groups it can be remapped to (bit n: group n + 1), only
        // when it's reprogrammable (b4 0x10); fn 2 b3–4 the control it's remapped to (0: itself). Read on mice only: a keyboard's
        // controls are all group 0 (an MX Mechanical Mini, a Craft).
        if (found.Has(0x1B04) && found.Kind == "mouse")
        {
            var count = Try(device, 0x1B04, 0);
            for (int index = 0; count != null && index < Math.Min((int)count[0], 48); index++)
            {
                var info = Try(device, 0x1B04, 1, (byte)index);
                if (info != null && info[6] > 0 && info[6] <= 8)
                    state.Buttons.Add(new State.Button { Id = ReadUInt16BigEndian(info, 0), Group = info[6], Groups = (info[4] & 0x10) != 0 ? info[7] : 0 });
            }
            foreach (var button in state.Buttons.Where(button => button.Groups != 0))
            {
                var reporting = Try(device, 0x1B04, 2, (byte)(button.Id >> 8), (byte)button.Id);
                if (reporting == null) { button.Groups = 0; continue; }
                int action = ReadUInt16BigEndian(reporting, 3);
                set.Buttons[button.Id] = action == 0 ? button.Id : action;
            }
        }
        if (found.Has(0x1982))
        {
            var config = Try(device, 0x1982, 0);
            if (config != null)
            {
                set[OtherSettings.Light] = config[0] & 1;
                // Mode 2 (temporary manual) is automatic nudged with the keys: the keyboard goes back to automatic at the next power-on
                // (spec x1982 v3).
                int mode = config[1] >> 3 & 3;
                if ((config[2] & 0x08) != 0 && (config[2] & 0x20) != 0) set[OtherSettings.Auto] = mode == 1 || mode == 2 ? 1 : 0;
                // b2 bit 2: battery saving is supported, b1 bit 2 it's on (off below 10%, Logi Options+); b3–4 the effects, a bit
                // each (OpenLogi's notes on x1982 v3). Only Static and None (the MX Keys S) is no choice.
                if ((config[2] & 0x04) != 0) set[OtherSettings.Saver] = (config[1] & 0x04) != 0 ? 1 : 0;
                state.Effects = config[3] | config[4] << 8;
                bool effects = (state.Effects & ~3) != 0;
                var info = Try(device, 0x1982, 2);
                // fn 2 b3 is the effect shown now. One the list doesn't have (None, maybe, while the backlight is off) reads as FF:
                // the row stays, with nothing picked, and fn 1 takes FF as unchanged.
                if (effects && info != null)
                    set[OtherSettings.Effect] = info[3] < 16 && (state.Effects >> info[3] & 1) != 0 && Array.IndexOf(EffectIds, (int)info[3]) >= 0 ? info[3] : 0xFF;
                // In mode 3 the level is fn 0's b5, the stored setting, like Solaar. Outside it b5 reads 0 (spec x1982 v3),
                // so the slider shows fn 2's b1, the level lit now (it fades when idle).
                if ((config[2] & 0x20) != 0 && info != null && info[0] > 1)
                {
                    state.Levels = info[0];
                    set[OtherSettings.Level] = Math.Min(info[0] - 1, mode == 3 ? config[5] : info[1]);
                    // Faded, it reads 0, which turning Automatic off would store as off.
                    if (mode != 3 && set[OtherSettings.Level] == 0) set[OtherSettings.Level] = Math.Max(1, (info[0] - 1) / 2);
                }
                // Without the mode bits there's no level to set (Solaar's maintainer, issue #2795: the Craft's is only on and off), but fn 2
                // still says the levels and the one lit (the Craft's report: 16, 9 lit), which its own backlight keys change.
                else if (info != null && info[0] > 1)
                {
                    state.Levels = info[0];
                    state.LevelNow = Math.Min(info[0] - 1, (int)info[1]);
                }
                // Bytes 6–11: the fade delays, little-endian, in units of 5 s (spec x1982 v3, named by Solaar).
                // Offered only when all three read, since an older version of the feature may not have them.
                var delays = OtherSettings.Delays.Select((setting, index) => config[6 + 2 * index] | config[7 + 2 * index] << 8).ToArray();
                if (delays.All(units => units > 0))
                    for (int index = 0; index < delays.Length; index++) set[OtherSettings.Delays[index]] = delays[index] * 5;
            }
        }
        if (found.Has(0x1814))
        {
            var info = Try(device, 0x1814, 0);
            if (info != null && info[0] > 1 && info[1] < info[0]) { state.Hosts = Math.Min(6, (int)info[0]); state.Host = info[1]; }
            state.Names = new string[state.Hosts];
            state.Paired = Enumerable.Repeat(true, state.Hosts).ToArray();
            // The names are only shown, so a computer that doesn't answer for them doesn't stop the screen.
            if (state.Hosts > 0 && found.Has(0x1815))
                try { ReadNames(device, state); }
                catch (TimeoutException) { state.PairedKnown = false; }
        }
        // fn 0 `<host>` asks for a computer's: host, state (1: F1–F12 are media keys, as Logi Options+ shows it), default,
        // capabilities (an MX Mechanical Mini answers `FF 01 01 01`; OpenLogi's notes); fn 1 `<host> <state> 00` sets it.
        // The MX Keys S takes FF but ignores it, and reads 00 for it (2026-11-26): the computer's Easy-Switch index works on it and on
        // the Mini, so FF is only for a device that doesn't say it.
        if (found.Has(0x40A3))
        {
            state.FnKeysHost = state.Host >= 0 ? (byte)state.Host : (byte)0xFF;
            var fnKeys = Try(device, 0x40A3, 0, state.FnKeysHost, 0, 0);
            if (fnKeys != null) set[OtherSettings.MediaKeys] = fnKeys[1] & 1;
        }
        if (found.Has(0x1C00))
        {
            state.KeysHost = state.Host >= 0 ? (byte)state.Host : (byte)0xFF;
            var count = Try(device, 0x1C00, 1);
            var keys = new List<int>();
            var actions = new List<byte[]>();
            for (int index = 0; count != null && index < Math.Min((int)count[0], 32); index++)
            {
                var control = Try(device, 0x1C00, 2, (byte)index, state.KeysHost);
                var action = control == null ? null : Try(device, 0x1C00, 3, control[0], control[1], state.KeysHost);
                if (action == null) continue;
                keys.Add(ReadUInt16BigEndian(control, 0));
                actions.Add(action.Take(8).ToArray());
            }
            state.Keys = keys.ToArray();
            state.Assigned = actions.ToArray();
        }
        // fn 0 the keys that can be disabled, fn 1 those that are (OpenLogi's notes; the MX Mechanical Mini answers 1D: no Num Lock).
        if (found.Has(0x4521))
        {
            var keys = Try(device, 0x4521, 0);
            var disabled = keys != null && (keys[0] & 0x1F) != 0 ? Try(device, 0x4521, 1) : null;
            if (disabled != null) { state.Disableable = keys[0] & 0x1F; set[OtherSettings.Disabled] = disabled[0] & state.Disableable; }
        }
        // 0x4600 fn 1: b0 how the crown reports (1 natively, 2 diverted to software), b1 its ratchet (1 free spin, 2 ratchet); OpenLogi's
        // crown.rs. Logi Options+ offers the ratchet as the Craft's Crown mode.
        if (found.Has(0x4600))
        {
            var mode = Try(device, 0x4600, 1);
            if (mode != null && (mode[1] == 1 || mode[1] == 2)) set[OtherSettings.Crown] = mode[1] == 2 ? 1 : 0;
        }
        // 0x4531 (OpenLogi's multi_platform.rs): fn 0 b0–1 what it can do (0x0200: software sets the layout), b2 the layouts, b3 the
        // descriptors, b5 the computer in use; fn 1 `<descriptor>` b0 its layout, b2–3 the systems; fn 2 `<computer>` b2 its layout.
        if (found.Has(0x4531))
        {
            var info = Try(device, 0x4531, 0);
            if (info != null && (ReadUInt16BigEndian(info, 0) & 0x0200) != 0 && info[2] > 1)
            {
                var names = new string[Math.Min(8, (int)info[2])];
                for (int descriptor = 0; descriptor < Math.Min(16, (int)info[3]); descriptor++)
                {
                    var row = Try(device, 0x4531, 1, (byte)descriptor);
                    if (row != null && row[0] < names.Length && names[row[0]] == null) names[row[0]] = SystemName(ReadUInt16BigEndian(row, 2));
                }
                var now = names.All(name => name != null) ? Try(device, 0x4531, 2, info[5]) : null;
                if (now != null && now[2] < names.Length)
                {
                    state.PlatformNames = names;
                    state.PlatformHost = info[5];
                    set[OtherSettings.Platform] = now[2];
                }
            }
        }
        if (Picture(found) != null && found.Has(0x4540))
        {
            var layout = Try(device, 0x4540, 0);
            if (layout != null) state.LayoutCode = layout[0];
        }
        return state;
    }

    static void ReadNames(Hidpp device, State state)
    {
        var capabilities = Try(device, 0x1815, 0);
        if (capabilities == null) return;
        state.PairedKnown = true;
        for (int host = 0; host < state.Hosts; host++)
        {
            var info = Try(device, 0x1815, 1, (byte)host);
            if (info == null) { state.PairedKnown = false; continue; }
            state.Paired[host] = info[1] == 1 || host == state.Host;
            if (!state.Paired[host] || (capabilities[0] & 1) == 0 || info[4] == 0) continue;
            var bytes = new List<byte>();
            while (bytes.Count < info[4])
            {
                var part = Try(device, 0x1815, 3, (byte)host, (byte)bytes.Count);
                if (part == null) break;
                bytes.AddRange(part.Skip(2).Take(Math.Min(14, info[4] - bytes.Count)));
            }
            if (bytes.Count > 0) state.Names[host] = Encoding.UTF8.GetString(bytes.ToArray()).TrimEnd('\0').Trim();
        }
    }

    public static string Name(int setting)
    {
        if (setting >= OtherSettings.Remap) return "button change";
        return new[]
        {
            "brightness", "pointer speed", "SmartShift", "invert scrolling", "thumb wheel",
            "backlight", "backlight", "backlight", "backlight", "backlight", "backlight", "backlight", "backlight",
            "F1–F12 setting", "disabled keys", "crown mode", "layout", "wheel mode", "thumb wheel's direction"
        }[setting];
    }

    // Each setting is sent on its own, so one the device refuses doesn't stop the others. Returns the refused settings.
    public static List<int> Apply(Hidpp device, State state, OtherSettings want, OtherSettings sent)
    {
        var refused = new List<int>();
        Action<int, Action> send = (setting, write) =>
        {
            if (want[setting] < 0 || want[setting] == sent[setting]) return;
            try { write(); }
            catch (HidppError) { refused.Add(setting); }
        };
        send(OtherSettings.Bright, () => device.Call(device.FeatureIndex(0x8040), 2,
            (byte)(want[OtherSettings.Bright] >> 8), (byte)want[OtherSettings.Bright]));
        send(OtherSettings.Dpi, () => device.Call(device.FeatureIndex(0x2201), 3,
            0, (byte)(want[OtherSettings.Dpi] >> 8), (byte)want[OtherSettings.Dpi]));
        // 0 in a SmartShift byte leaves it, so the wheel's mode, set with its button, isn't touched. 0x2110 goes back to its third byte
        // (autoDisengageDefault) at each reset, so it gets the threshold too; 0x2111 keeps its settings and its third byte is the torque
        // (specs x2110, x2111).
        send(OtherSettings.Shift, () => device.Call(device.FeatureIndex(state.ShiftFeature), state.ShiftFeature == 0x2111 ? 2 : 1,
            0, (byte)want[OtherSettings.Shift], state.ShiftFeature == 0x2111 ? (byte)0 : (byte)want[OtherSettings.Shift]));
        send(OtherSettings.WheelMode, () => device.Call(device.FeatureIndex(state.ShiftFeature), state.ShiftFeature == 0x2111 ? 2 : 1,
            (byte)(want[OtherSettings.WheelMode] == 1 ? 2 : 1), 0, 0));
        send(OtherSettings.Natural, () => device.Call(device.FeatureIndex(0x6501), 2,
            state.NaturalOffset, 1, state.NaturalMask, want[OtherSettings.Natural] == 1 ? state.NaturalMask : (byte)0));
        // fn 3 with no flag's valid bit changes only the remap, so a diversion stays as it is; remapped to itself, a control does its own
        // action again. The mouse forgets it when it resets (spec x1B04), so the screen sends it again.
        foreach (var pair in want.Buttons)
        {
            int before;
            if (sent.Buttons.TryGetValue(pair.Key, out before) && before == pair.Value) continue;
            try { device.Call(device.FeatureIndex(0x1B04), 3, (byte)(pair.Key >> 8), (byte)pair.Key, 0, (byte)(pair.Value >> 8), (byte)pair.Value); }
            catch (HidppError) { refused.Add(OtherSettings.Remap + pair.Key); }
        }
        // Read just before writing: Logi Options+ may have diverted the wheel since (bit 0). Only bit 2 changes.
        // Bit 1 (high resolution) makes Windows scroll many times too fast.
        send(OtherSettings.Invert, () =>
        {
            var mode = device.Call(device.FeatureIndex(0x2121), 1);
            device.Call(device.FeatureIndex(0x2121), 2,
                (byte)(mode[0] & ~0x04 | (want[OtherSettings.Invert] == 1 ? 0x04 : 0)), mode[1], mode[2]);
        });
        send(OtherSettings.Thumb, () =>
        {
            var now = device.Call(device.FeatureIndex(0x2150), 1);
            device.Call(device.FeatureIndex(0x2150), 2, now[0], (byte)want[OtherSettings.Thumb], 0);
        });
        send(OtherSettings.MediaKeys, () => device.Call(device.FeatureIndex(0x40A3), 1, state.FnKeysHost, (byte)want[OtherSettings.MediaKeys], 0));
        send(OtherSettings.Disabled, () => device.Call(device.FeatureIndex(0x4521), 2, (byte)want[OtherSettings.Disabled]));
        // 0 in a byte leaves it, so only the ratchet changes, not how the crown reports.
        send(OtherSettings.Crown, () => device.Call(device.FeatureIndex(0x4600), 2, 0, (byte)(want[OtherSettings.Crown] == 1 ? 2 : 1), 0, 0, 0));
        send(OtherSettings.Platform, () => device.Call(device.FeatureIndex(0x4531), 3, state.PlatformHost, (byte)want[OtherSettings.Platform], 0));
        var lightSettings = new[] { OtherSettings.Light, OtherSettings.Auto, OtherSettings.Level, OtherSettings.Effect, OtherSettings.Saver }
            .Concat(OtherSettings.Delays).ToArray();
        bool backlight = lightSettings.Any(setting => want[setting] >= 0 && want[setting] != sent[setting]);
        if (backlight)
        {
            try
            {
                // The keyboard stores this write. Delays not picked go back as read; the level is sent only in mode 3, else 0, like Solaar.
                // Mode 2 can't be set (spec x1982 v3), so a keyboard in it is written back as automatic.
                // Outside mode 3 the stored level reads 0, which is off, so going to mode 3 without a level picked takes the one the
                // screen shows (0 too), else the level lit now (fn 2 byte 1). Not fn 2 first: in automatic it's the room's level, and
                // the screen still shows the one picked before (seen on an MX Mechanical Mini, 2026-11-26).
                var config = device.Call(device.FeatureIndex(0x1982), 0);
                int now = config[1] >> 3 & 3;
                int mode;
                if (want[OtherSettings.Auto] == 1) mode = 1;
                else if (want[OtherSettings.Auto] == 0
                    || (want[OtherSettings.Level] >= 0 && want[OtherSettings.Level] != sent[OtherSettings.Level]))
                    mode = 3;
                else if (now == 2) mode = 1;
                else mode = now;
                byte options = (byte)(config[1] & ~0x18 | mode << 3);
                if (want[OtherSettings.Saver] >= 0) options = (byte)(options & ~0x04 | (want[OtherSettings.Saver] == 1 ? 0x04 : 0));
                // FF leaves the effect as it is.
                bool effect = want[OtherSettings.Effect] >= 0 && want[OtherSettings.Effect] != sent[OtherSettings.Effect];
                // Already in mode 3, a level not picked is the stored one, which the keyboard's own keys may have changed since.
                bool picked = want[OtherSettings.Level] >= 0 && want[OtherSettings.Level] != sent[OtherSettings.Level];
                bool fromLitNow = mode == 3 && !picked && now != 3 && want[OtherSettings.Level] < 0;
                int level = mode != 3 ? 0
                    : picked ? want[OtherSettings.Level]
                    : now == 3 ? config[5]
                    : !fromLitNow ? want[OtherSettings.Level]
                    : device.Call(device.FeatureIndex(0x1982), 2)[1];
                // A level the screen doesn't show that reads 0 (faded, or never set) would store the backlight off: take the middle one.
                if (fromLitNow && level == 0) level = Math.Max(1, (state.Levels - 1) / 2);
                bool on = want[OtherSettings.Light] >= 0 ? want[OtherSettings.Light] == 1 : (config[0] & 1) != 0;
                var delays = new byte[6];
                for (int index = 0; index < OtherSettings.Delays.Length; index++)
                {
                    int setting = OtherSettings.Delays[index];
                    int units = want[setting] > 0 ? want[setting] / 5 : config[6 + 2 * index] | config[7 + 2 * index] << 8;
                    delays[2 * index] = (byte)units;
                    delays[2 * index + 1] = (byte)(units >> 8);
                }
                device.Call(device.FeatureIndex(0x1982), 1,
                    new byte[] { (byte)(on ? 1 : 0), options, effect ? (byte)want[OtherSettings.Effect] : (byte)0xFF, (byte)level }
                    .Concat(delays)
                    .Concat(new byte[] { 0, 0 })
                    .ToArray());
            }
            catch (HidppError) { refused.AddRange(lightSettings.Where(setting => want[setting] >= 0)); }
        }
        return refused;
    }

    public static void Switch(Hidpp device, int host) { device.SendWithoutReply(device.FeatureIndex(0x1814), 1, (byte)host); }

    // 0x40A0 fn 1 (Fn inversion): on, F1–F12 send media actions; off, the default, they type F1–F12 (docs/K295.md).
    public static void SetFnInversion(Hidpp hidpp, bool on) { hidpp.Call(hidpp.FeatureIndex(0x40A0), 1, (byte)(on ? 1 : 0)); }

    // Keys an app like Logi Options+ diverted to itself (0x1B04) do nothing while it isn't running, until the device reconnects
    // (docs/mx-key-bindings.md). This gives them back: fn 3 with the valid bit (one above) of each diversion flag that's on (diverted
    // 0x01, persistently 0x04, raw XY 0x10, force raw XY 0x40) and the flag off, remap 0 (unchanged). It never diverts. Returns how many.
    public static int ReleaseDiverted(Hidpp device)
    {
        byte feature = device.FeatureIndex(0x1B04);
        int count = device.CallUnlogged(feature, 0)[0], released = 0;
        for (int index = 0; index < Math.Min(count, 48); index++)
            // A control the device refuses doesn't keep the others diverted.
            try
            {
                var info = device.CallUnlogged(feature, 1, (byte)index);
                // Neither divertable (0x20, 0x40) nor raw XY (0x100, 0x200): nothing can have diverted it.
                if ((info[4] & 0x60) == 0 && (info[8] & 0x03) == 0) continue;
                var reporting = device.CallUnlogged(feature, 2, info[0], info[1]);
                int clear = new[] { 0x01, 0x04, 0x10, 0x40 }.Where(flag => (reporting[2] & flag) != 0).Sum(flag => flag << 1);
                if (clear == 0) continue;
                device.Call(feature, 3, info[0], info[1], (byte)clear, 0, 0);
                released++;
            }
            catch (HidppError) { }
        return released;
    }

    // A crown diverted to software (0x4600 fn 1 b0 2) turns nothing without Logi Options+: 1 gives it back, 0 leaves the rest.
    public static bool ReleaseCrown(Hidpp device)
    {
        byte crown = device.FeatureIndex(0x4600);
        if (device.CallUnlogged(crown, 1)[0] != 2) return false;
        device.Call(crown, 2, 1, 0, 0, 0, 0);
        return true;
    }

    // A gesture diverted to software (fn 3) does nothing without Logi Options+: fn 4 with its bit and 00 gives it back. Never diverts.
    // Returns the gestures given back.
    public static List<int> ReleaseGestures(Hidpp device)
    {
        byte feature = device.FeatureIndex(0x6501);
        var released = new List<int>();
        foreach (var gesture in Gestures((high, low) => device.CallUnlogged(feature, 0, high, low)).Where(gesture => gesture.DivertIndex >= 0))
        {
            byte offset = (byte)(gesture.DivertIndex >> 3), mask = (byte)(1 << gesture.DivertIndex % 8);
            if ((device.CallUnlogged(feature, 3, offset, 1, mask)[0] & mask) == 0) continue;
            device.Call(feature, 4, offset, 1, mask, 0);
            released.Add(gesture.Id);
        }
        return released;
    }

    // 0x1C00 (OpenLogi's persistent_remappable_action.rs; Solaar's Persistent Remappable Action): fn 1 b0 the keys, fn 2
    // `<index> <computer>` a key's control id, fn 3 `<control> <computer>` what it does: b3 the action (0 nothing, 1 a key, usage
    // page 7; 2 a mouse button; 7 a consumer code, usage page 12; 8 the keyboard's own function), b4–5 its code, b6 the modifiers
    // (bit 0 left Ctrl, 1 Shift, 2 Alt, 3 Windows, 4–7 the right ones), b7 bit 0 set once it's changed. fn 4 `<control> <computer>
    // <action> <code> <modifiers>` stores one, fn 5 `<control> <computer>` gives a key its own action back; both write the keyboard's
    // memory.

    // A key's fn 3 reply as a binding the rows show: Default when it does its own action, else 80 02 <modifiers> <usage> for a key,
    // 80 03 <code> for a consumer code, 80 01 <code> for a mouse button, 80 00 for nothing, and A0 <action> <code> for another action.
    public static byte[] KeyBinding(byte[] action)
    {
        if ((action[7] & 1) == 0) return (byte[])KeyActions[0].Bytes.Clone();
        switch (action[3])
        {
            case 0: return new byte[] { 0x80, 0x00, 0, 0 };
            case 1: return new byte[] { 0x80, 0x02, action[6], action[5] };
            // A button number (usage page 9), shown as the bit the G mice's bindings use.
            case 2:
                int button = action[4] << 8 | action[5];
                int bit = button >= 1 && button <= 16 ? 1 << (button - 1) : 0;
                return new byte[] { 0x80, 0x01, (byte)(bit >> 8), (byte)bit };
            case 7: return new byte[] { 0x80, 0x03, action[4], action[5] };
            default: return new byte[] { 0xA0, action[3], action[4], action[5] };
        }
    }

    // The fn 3 reply a binding stores, changed (b7 1); Default gives the key its own action back (b7 0).
    public static byte[] KeyAction(State state, int control, byte[] binding)
    {
        var action = new byte[] { (byte)(control >> 8), (byte)control, state.KeysHost, 0, 0, 0, 0, 1 };
        if (binding[0] == 0xFF) { action[7] = 0; return action; }
        action[3] = binding[1] == 0x02 ? (byte)1 : binding[1] == 0x03 ? (byte)7 : binding[1] == 0x01 ? (byte)2 : (byte)0;
        if (action[3] == 1) { action[5] = binding[3]; action[6] = binding[2]; }
        if (action[3] == 7) { action[4] = binding[2]; action[5] = binding[3]; }
        if (action[3] == 2)
        {
            int bits = binding[2] << 8 | binding[3], button = 1;
            while (bits > 1) { bits >>= 1; button++; }
            action[5] = (byte)(bits == 1 ? button : 0);
        }
        return action;
    }

    public static byte[] ReadKey(Hidpp device, State state, int control)
    {
        return device.CallUnlogged(device.FeatureIndex(0x1C00), 3, (byte)(control >> 8), (byte)control, state.KeysHost).Take(8).ToArray();
    }

    // What each key does now, by control id in hex (a backup's names).
    public static Dictionary<string, byte[]> ReadKeys(Hidpp device, State state)
    {
        return state.Keys.ToDictionary(control => control.ToString("X4"), control => ReadKey(device, state, control));
    }

    // Stores want (a KeyAction, or a backup's line) unless the key does it already: now is what ReadKeys read. Returns whether it wrote.
    public static bool StoreKey(Hidpp device, State state, int control, byte[] want, byte[] now)
    {
        bool changed = (want[7] & 1) != 0;
        if (now != null && (now[7] & 1) == (want[7] & 1) && (!changed || now.Skip(3).Take(4).SequenceEqual(want.Skip(3).Take(4))))
            return false;
        byte feature = device.FeatureIndex(0x1C00);
        if (!changed) device.Call(feature, 5, (byte)(control >> 8), (byte)control, state.KeysHost);
        else device.Call(feature, 4, (byte)(control >> 8), (byte)control, state.KeysHost, want[3], want[4], want[5], want[6]);
        return true;
    }

    // Keeps only what this device has, in its ranges, so a preset or remembered setting from elsewhere can't send something it lacks.
    public static OtherSettings KeepSupported(OtherSettings over, State state)
    {
        var limited = new OtherSettings();
        for (int setting = 0; setting < OtherSettings.Count; setting++)
        {
            int value = over[setting];
            if (value < 0 || state.Set[setting] < 0) continue;
            switch (setting)
            {
                case OtherSettings.Bright: value = Math.Min(state.BrightMax, value); break;
                case OtherSettings.Dpi: value = state.Dpis[Nearest(state.Dpis, value)]; break;
                case OtherSettings.Shift: if (value > 50 && value != 255) value = -1; break;
                case OtherSettings.Level: value = Math.Min(state.Levels - 1, value); break;
                case OtherSettings.Effect: if (value > 15 || (state.Effects >> value & 1) == 0) value = -1; break;
                case OtherSettings.Disabled: value &= state.Disableable; break;
                case OtherSettings.Platform: if (value >= state.PlatformNames.Length) value = -1; break;
                // Up to 2 hours (Solaar's note on the spec), in steps of 5 s.
                case OtherSettings.Away:
                case OtherSettings.Near:
                case OtherSettings.Powered: value = Math.Max(5, Math.Min(7200, value / 5 * 5)); break;
                default: value = value == 1 ? 1 : 0; break;
            }
            limited[setting] = value;
        }
        foreach (var pair in over.Buttons)
            if (state.Set.Buttons.ContainsKey(pair.Key) && state.ActionsOf(pair.Key).Contains(pair.Value)) limited.Buttons[pair.Key] = pair.Value;
        return limited;
    }

    public static int Nearest(int[] list, int value)
    {
        int best = 0;
        for (int index = 1; index < list.Length; index++) if (Math.Abs(list[index] - value) < Math.Abs(list[best] - value)) best = index;
        return best;
    }
}
