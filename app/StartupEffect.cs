using System;
using System.Collections.Generic;
using System.Linq;

// What a device's lights do at power-on, kept in the device apart from its onboard profiles, so it holds at every boot without G-Lite
// or G HUB running: the startup effect (G HUB's "Device startup effect") and the demo at startup ("plays on start-up, stops as soon as
// an effect is set"; Logitech marks it unused). From Logitech's 0x8070 and 0x8071 descriptions (logirgb's research, MIT): fn 0's
// nvCapabilities bits say which a device has (0x8070 bytes 1-2, 0x8071 bytes 3-4 of `FF FF 00`); a setting's state is 1 on, 2 off,
// 0 unchanged (on). 0x8070 reads one with fn 4 `<setting BE16>` and sets it with fn 5 `<setting> <state>` (the startup effect tried on
// a G413, docs/G413.md). 0x8071 reads it with fn 3 `00 <setting>` and sets it with fn 3 `01 <setting> <state>`, then the six parameter
// bytes (the startup effect's two colours), sent back as read (Solaar writes the same; a G502 X PLUS and a G515 honour it). Untried on
// a mouse. See docs/startup-effect.md.
static class StartupEffect
{
    public const int Effect = 0x0001, Demo = 0x0004;
    static readonly int[] Offered = { Effect, Demo };

    // The settings the device advertises, each on or off; empty when it has none.
    public static Dictionary<int, bool> Read(Hidpp hidpp, FoundDevice found)
    {
        var read = new Dictionary<int, bool>();
        byte feature;
        int advertised;
        if (Rgb(hidpp, found, out feature, out advertised))
            foreach (int setting in Offered.Where(setting => (advertised & setting) != 0))
                read[setting] = hidpp.Call(feature, 3, 0x00, (byte)(setting >> 8), (byte)setting)[3] != 2;
        else if (Led(hidpp, found, out feature, out advertised))
            foreach (int setting in Offered.Where(setting => (advertised & setting) != 0))
                read[setting] = hidpp.Call(feature, 4, (byte)(setting >> 8), (byte)setting)[2] != 2;
        return read;
    }

    public static void Set(Hidpp hidpp, FoundDevice found, int setting, bool on)
    {
        byte feature, state = (byte)(on ? 1 : 2), high = (byte)(setting >> 8), low = (byte)setting;
        int advertised;
        if (Rgb(hidpp, found, out feature, out advertised) && (advertised & setting) != 0)
        {
            var read = hidpp.Call(feature, 3, 0x00, high, low);
            hidpp.Call(feature, 3, new byte[] { 0x01, high, low, state }.Concat(read.Skip(4).Take(6)).ToArray());
        }
        else if (Led(hidpp, found, out feature, out advertised) && (advertised & setting) != 0) hidpp.Call(feature, 5, high, low, state);
        else throw new NotSupportedException("The device doesn't have this setting");
    }

    // 0x8071 when it advertises one of the settings, else 0x8070.
    static bool Rgb(Hidpp hidpp, FoundDevice found, out byte feature, out int advertised)
    {
        feature = 0;
        advertised = 0;
        if (!found.Has(0x8071)) return false;
        feature = hidpp.FeatureIndex(0x8071);
        // A 0x8071 that refuses the device's info leaves 0x8070 to try.
        byte[] reply;
        try { reply = hidpp.Call(feature, 0, 0xFF, 0xFF, 0x00); }
        catch (HidppError) { return false; }
        int capabilities = reply[3] << 8 | reply[4];
        advertised = capabilities;
        return Offered.Any(setting => (capabilities & setting) != 0);
    }

    // Not a 0x8070 the device flags hidden and internal, like the PRO X SUPERLIGHT's status light.
    static bool Led(Hidpp hidpp, FoundDevice found, out byte feature, out int advertised)
    {
        feature = 0;
        advertised = 0;
        if (!found.Has(0x8070)) return false;
        feature = hidpp.FeatureIndex(0x8070);
        if (hidpp.Hidden(0x8070)) return false;
        var reply = hidpp.Call(feature, 0);
        int capabilities = reply[1] << 8 | reply[2];
        advertised = capabilities;
        return Offered.Any(setting => (capabilities & setting) != 0);
    }
}
