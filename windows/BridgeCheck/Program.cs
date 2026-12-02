using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.Json.Nodes;
using System.Threading;

namespace Longyan;

/// Runs the lookups in scripts/bridge-check.txt through the bridge and prints each one's last
/// card (or hint), one JSON line each. Drains the core's main queue from this thread, as the
/// app does from its message loop. Usage: BridgeCheck RESOURCES LOOKUPS [MODEL]
///
/// With MODEL, the reading model is used: the lookups go one at a time, each until its card has
/// settled (or LONGYAN_CHECK_MINUTES, default 4), and stderr gets the model's status, each
/// card's times and the peak memory.
static class Program
{
    static string modelStatus = "";
    static string? status;
    static AutoResetEvent? queued;

    static readonly List<(string passage, int start, int end, string origin)> lookups = new();
    static readonly Dictionary<long, int> byID = new();
    static readonly Dictionary<int, string> last = new();
    static bool ready, failed;
    static long events;
    static Bridge.Callback? keep;

    static long Ask(int i) => Bridge.ly_lookup2(Bridge.Utf8(lookups[i].passage), lookups[i].start, lookups[i].end, Bridge.Utf8(lookups[i].origin));

    static int Main(string[] args)
    {
        Console.OutputEncoding = new UTF8Encoding(false);
        foreach (var line in File.ReadAllLines(args[1], Encoding.UTF8))
        {
            if (line.StartsWith("#") || line.Length == 0) continue;
            // "@" lines are steps between lookups (Step), read only when run with the model
            // (scripts/win-efficiency).
            if (line.StartsWith("@")) { if (args.Length >= 3) lookups.Add((line.Trim(), -1, -1, "{}")); continue; }
            var p = line.Split('\t');
            // A fifth column is how the text was read (ly_lookup2's origin); the fourth is the Mac check's.
            lookups.Add((p[0], int.Parse(p[1]), int.Parse(p[2]), p.Length > 4 ? p[4] : "{}"));
        }
        keep = OnEvent;
        if (args.Length >= 3) return WithModel(args[0], args[2]);
        Bridge.ly_start(Bridge.Utf8(args[0]), null, keep);
        var handle = Bridge._dispatch_get_main_queue_handle_4CF();
        Console.Error.WriteLine($"main queue handle: {handle}");
        using var queued = handle == IntPtr.Zero ? null : new AutoResetEvent(false) { SafeWaitHandle = new Microsoft.Win32.SafeHandles.SafeWaitHandle(handle, false) };

        var started = DateTime.Now;
        var asked = false;
        long seen = -1;
        var quietSince = DateTime.Now;
        while (true)
        {
            queued?.WaitOne(20);
            Bridge._dispatch_main_queue_callback_4CF(IntPtr.Zero);
            if (failed) return 1;
            if (ready && !asked)
            {
                for (var i = 0; i < lookups.Count; i++) byID[Ask(i)] = i;
                asked = true;
            }
            if (events != seen) { seen = events; quietSince = DateTime.Now; }
            if (asked && (DateTime.Now - quietSince).TotalSeconds > 3) break;
            if ((DateTime.Now - started).TotalMinutes > 5) { Console.Error.WriteLine("timed out"); return 1; }
        }
        // First the names an origin's sources and misses go by, from the app's own list
        // (Native.cs): the Mac's check prints the core's there (ly_read_names).
        Console.WriteLine(ReadNames.Json);
        // Then the last "status" event: the app's state and its sentence.
        Console.WriteLine(status ?? "{\"missing\":true}");
        for (var i = 0; i < lookups.Count; i++) Console.WriteLine(last.TryGetValue(i, out var j) ? j : "{\"missing\":true}");
        return queued == null ? 0 : SignalCheck(queued);
    }

    /// The app runs the main queue only when its handle is signalled. Checked here, on stderr:
    /// no signals while idle, the same lookups again answered on signals alone, and how long
    /// ly_shutdown takes.
    static int SignalCheck(AutoResetEvent queued)
    {
        var clock = System.Diagnostics.Stopwatch.StartNew();
        var idle = 0;
        while (clock.Elapsed.TotalSeconds < 3) if (queued.WaitOne(100)) { idle++; Bridge._dispatch_main_queue_callback_4CF(IntPtr.Zero); }
        Console.Error.WriteLine($"signal check: {idle} signals in 3 s idle");

        var first = new Dictionary<int, string>(last);
        last.Clear();
        byID.Clear();
        for (var i = 0; i < lookups.Count; i++) byID[Ask(i)] = i;
        var drains = 0;
        clock.Restart();
        // Only on a signal: a missed one shows as a lookup left without its card.
        while (queued.WaitOne(3000)) { drains++; Bridge._dispatch_main_queue_callback_4CF(IntPtr.Zero); if (clock.Elapsed.TotalMinutes > 2) break; }
        var same = Enumerable.Range(0, lookups.Count).Count(i => first.TryGetValue(i, out var a) && last.TryGetValue(i, out var b) && WithoutID(a) == WithoutID(b));
        Console.Error.WriteLine($"signal check: {same} of {lookups.Count} lookups gave the same card on signals alone, {drains} drains");

        clock.Restart();
        Bridge.ly_shutdown();
        Console.Error.WriteLine($"signal check: ly_shutdown took {clock.Elapsed.TotalMilliseconds:F1} ms");
        return same == lookups.Count ? 0 : 1;
    }

    static int WithModel(string resources, string model)
    {
        Bridge.ly_start(Bridge.Utf8(resources), Bridge.Utf8(model), keep!);
        var handle = Bridge._dispatch_get_main_queue_handle_4CF();
        queued = handle == IntPtr.Zero ? null : new AutoResetEvent(false) { SafeWaitHandle = new Microsoft.Win32.SafeHandles.SafeWaitHandle(handle, false) };
        var limit = TimeSpan.FromMinutes(double.TryParse(Environment.GetEnvironmentVariable("LONGYAN_CHECK_MINUTES"), out var m) ? m : 4);
        var clock = System.Diagnostics.Stopwatch.StartNew();
        while (!ready)
        {
            Pump();
            if (failed) return 1;
            if (clock.Elapsed.TotalMinutes > 2) { Console.Error.WriteLine("timed out loading the dictionary"); return 1; }
        }
        // A "model" event sent with "ready" comes just after it.
        clock.Restart();
        while (clock.Elapsed.TotalSeconds < 1) Pump();
        Console.Error.WriteLine($"model at start: {modelStatus}");
        // The machine's policy lines that decide the model's work (ModelPolicy.swift), as numbers.
        Console.Error.WriteLine("policy: " + string.Join(", ", new[] { "threads", "threadsBatch", "keptPrefixes", "keptPrompts", "prefixMin", "idleUnload", "cardTimeout", "firstPick", "rowLimit", "abandonAfter" }
            .Select(n => FormattableString.Invariant($"{n} {Bridge.ly_policy(Bridge.Utf8(n))}"))));
        // LONGYAN_CHECK_WARM=seconds: warm the model up that long before the first card, as when
        // the eye shows or an earlier card was looked up.
        if (double.TryParse(Environment.GetEnvironmentVariable("LONGYAN_CHECK_WARM"), out var warm))
        {
            Bridge.ly_warm_up();
            clock.Restart();
            while (clock.Elapsed.TotalSeconds < warm) Pump();
        }
        // LONGYAN_CHECK_TRACE=folder: the trace on, written there, as the app turns it on after
        // ly_start (App.cs); its lines are printed at the end (scripts/win-efficiency).
        var traceDir = Environment.GetEnvironmentVariable("LONGYAN_CHECK_TRACE");
        if (!string.IsNullOrEmpty(traceDir))
        {
            Bridge.ly_trace_start(Bridge.Utf8(traceDir));
            Bridge.ly_trace_app(Bridge.Utf8("notepad"));
        }
        var all = true;
        for (var i = 0; i < lookups.Count; i++)
        {
            if (lookups[i].start < 0) { i = Step(i, limit, ref all); continue; }
            // As the app does when the shortcut is pressed.
            Bridge.ly_warm_up();
            var t = System.Diagnostics.Stopwatch.StartNew();
            byID[Ask(i)] = i;
            all &= Wait(i, t, limit, "card", "") != null;
        }
        for (var i = 0; i < lookups.Count; i++) Console.WriteLine(last.TryGetValue(i, out var j) ? j : "{\"missing\":true}");
        Console.Error.WriteLine($"model at end: {modelStatus}");
        using var me = System.Diagnostics.Process.GetCurrentProcess();
        Console.Error.WriteLine($"peak memory: {me.PeakWorkingSet64 / 1_000_000} MB");
        Bridge.ly_shutdown();
        if (!string.IsNullOrEmpty(traceDir)) PrintTrace(traceDir);
        return all ? 0 : 1;
    }

    /// Pumps until lookup i's card has settled or `limit` is up, then prints one line:
    /// "LABEL N: first X s, settled Y s[NOTE], what the card says". The seconds since `t` started.
    static double? Wait(int i, System.Diagnostics.Stopwatch t, TimeSpan limit, string label, string note)
    {
        double? first = null, settled = null;
        while (t.Elapsed < limit)
        {
            Pump();
            if (!last.TryGetValue(i, out var json)) continue;
            first ??= t.Elapsed.TotalSeconds;
            if (Settled(json)) { settled = t.Elapsed.TotalSeconds; break; }
        }
        Console.Error.WriteLine(FormattableString.Invariant(
            $"{label} {i + 1}: first {(first is double f ? f.ToString("F1") + " s" : "never")}, settled {(settled is double s ? s.ToString("F1") + " s" : "not in " + limit.TotalMinutes + " min")}{note}, {Describe(last.GetValueOrDefault(i))}"));
        return settled;
    }

    static void PumpFor(double seconds)
    {
        var clock = System.Diagnostics.Stopwatch.StartNew();
        while (clock.Elapsed.TotalSeconds < seconds) Pump();
    }

    static void Prepare(int i) => Bridge.ly_prepare2(Bridge.Utf8(lookups[i].passage), lookups[i].start, lookups[i].end, Bridge.Utf8(lookups[i].origin));

    /// An eye event for the trace (Chip.cs sends the same names). Counts nothing while it is off.
    static void Count(string name) => Bridge.ly_count(Bridge.Utf8(name));

    [System.Runtime.InteropServices.DllImport("psapi.dll")]
    static extern bool EmptyWorkingSet(IntPtr process);

    /// Step line i, between lookups. Returns the index of the last line it used (a step that
    /// works on lookups uses the lines after it). Each prints what it did on stderr:
    /// "@wait 30": idle that long (the queue still runs, so the idle unload can happen).
    /// "@mem label": this process's memory now. "@trim": give the working set back, as Windows
    ///   does to a background app when memory is short; the next card pages the model back in.
    /// "@eye S" + a lookup: the eye shown for it, as the app tells the core (ly_prepare2), and
    ///   gone S seconds later without the pointer reaching it or a click; then 2 s more.
    /// "@hover S" + a lookup: the same, with the pointer on the eye at once (ly_eye_hovered).
    /// "@click" + a lookup: the eye shown, the pointer on it 0.3 s later, a click 0.3 s after
    ///   that; the card timed from the click, as a "card" line.
    /// "@second S" + two lookups: the first one's card opens (as the shortcut); S seconds later
    ///   it is closed and the second is selected, the pointer goes to its eye and it is clicked
    ///   0.3 s later. A "second" line times the second card from the close.
    /// "@second-eye S" + two lookups: the same, but the first had only an eye with the pointer
    ///   on it (its work started, no card) that went after S seconds.
    static int Step(int i, TimeSpan limit, ref bool all)
    {
        var line = lookups[i].passage;
        last[i] = "{\"directive\":true}";
        var parts = line.Split(new[] { ' ', '\t' }, 2, StringSplitOptions.RemoveEmptyEntries);
        var arg = parts.Length > 1 ? parts[1].Trim() : "";
        var seconds = double.TryParse(arg, System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out var sec) ? sec : 1;
        bool Has(int n)
        {
            for (var k = i + 1; k <= i + n; k++)
                if (k >= lookups.Count || lookups[k].start < 0) { Console.Error.WriteLine($"{parts[0]} needs {n} lookup line(s) after it"); return false; }
            return true;
        }
        int a = i + 1, b = i + 2;
        using var me = System.Diagnostics.Process.GetCurrentProcess();
        switch (parts[0])
        {
            case "@wait":
                PumpFor(seconds);
                Console.Error.WriteLine(FormattableString.Invariant($"waited {seconds:F0} s"));
                return i;
            case "@trim":
                var ok = EmptyWorkingSet(me.Handle);
                Console.Error.WriteLine($"trimmed the working set: {(ok ? "yes" : "no")}");
                return i;
            case "@mem":
                me.Refresh();
                Console.Error.WriteLine($"memory {arg}: working set {me.WorkingSet64 / 1_000_000} MB, private {me.PrivateMemorySize64 / 1_000_000} MB, peak {me.PeakWorkingSet64 / 1_000_000} MB");
                return i;
            case "@eye":
            case "@hover":
                if (!Has(1)) return i;
                var hover = parts[0] == "@hover";
                Console.Error.WriteLine(FormattableString.Invariant($"eye {a + 1}: shown{(hover ? ", pointer on it" : "")}, not clicked, {seconds:F0} s"));
                Count("eyeShown");
                Prepare(a);
                if (hover) Bridge.ly_eye_hovered();
                PumpFor(seconds);
                Count("eyeHidden");
                Bridge.ly_cancel_prepare();
                PumpFor(2);
                Console.Error.WriteLine($"eye {a + 1}: gone");
                last[a] = "{\"eye\":true}";
                return a;
            case "@click":
                if (!Has(1)) return i;
                Count("eyeShown");
                Prepare(a);
                PumpFor(0.3);
                Bridge.ly_eye_hovered();
                PumpFor(0.3);
                Count("eyeClicked");
                var tc = System.Diagnostics.Stopwatch.StartNew();
                byID[Ask(a)] = a;
                all &= Wait(a, tc, limit, "card", "") != null;
                return a;
            case "@second":
            case "@second-eye":
                if (!Has(2)) return i;
                var card = parts[0] == "@second";
                Console.Error.WriteLine(FormattableString.Invariant($"second {b + 1}: {(card ? "card" : "eye with the pointer on it")} for line {a + 1}, {seconds:F0} s"));
                long first = 0;
                if (card) { Bridge.ly_warm_up(); first = Ask(a); byID[first] = a; }
                else { Count("eyeShown"); Prepare(a); Bridge.ly_eye_hovered(); }
                PumpFor(seconds);
                var done = last.TryGetValue(a, out var ja) && Settled(ja);
                Console.Error.WriteLine($"second {b + 1}: closed; the first {(card ? (done ? "had settled" : "was still working") : "eye's work went with it")}");
                var t2 = System.Diagnostics.Stopwatch.StartNew();
                if (card) Bridge.ly_close(first); else { Count("eyeHidden"); Bridge.ly_cancel_prepare(); }
                Count("eyeShown");
                Prepare(b);
                Bridge.ly_eye_hovered();
                PumpFor(0.3);
                Count("eyeClicked");
                byID[Ask(b)] = b;
                if (!card) last[a] = "{\"eye\":true}";
                all &= Wait(b, t2, limit, "second", " after the close") != null;
                return b;
            default:
                Console.Error.WriteLine("unknown line: " + line);
                return i;
        }
    }

    /// The trace's two files, a line each on stderr as "trace FILE: LINE". Written on the core's
    /// own queue: a moment after the last lookup.
    static void PrintTrace(string folder)
    {
        Thread.Sleep(1000);
        foreach (var name in new[] { "lookups.jsonl", "counts.json" })
        {
            var path = Path.Combine(folder, name);
            if (!File.Exists(path)) { Console.Error.WriteLine($"trace {name}: (no file)"); continue; }
            foreach (var l in File.ReadAllLines(path, Encoding.UTF8)) Console.Error.WriteLine($"trace {name}: {l}");
        }
    }

    static void Pump()
    {
        if (queued != null) queued.WaitOne(20); else Thread.Sleep(20);
        Bridge._dispatch_main_queue_callback_4CF(IntPtr.Zero);
    }

    /// The model has nothing more to add: a word card's pick is in (or it isn't waiting for one),
    /// a phrase card has its translation and every row's meaning.
    static bool Settled(string json)
    {
        if (JsonNode.Parse(json) is not JsonObject e || e["card"] is not JsonObject card) return true;
        if ((string?)card["kind"] == "word") return (string?)card["status"] != "Reading the sentence…";
        var rows = card["rows"] as JsonArray ?? new JsonArray();
        return (card["translation"] != null || card["translationError"] != null)
            && !rows.OfType<JsonObject>().Any(r => r["pending"] is JsonValue v && v.TryGetValue<bool>(out var p) && p);
    }

    static string Describe(string? json)
    {
        if (json == null || JsonNode.Parse(json) is not JsonObject e) return "no card";
        if (e["card"] is not JsonObject card) return "hint: " + (string?)e["message"];
        if ((string?)card["kind"] == "word")
            return $"word {(string?)card["word"]}: " + ((string?)card["status"] ?? "picked") + (card["meaning"] is JsonNode mm ? $" ({(string?)mm})" : "");
        return $"phrase: " + ((string?)card["translation"] ?? (string?)card["translationError"] ?? "no translation");
    }

    static string WithoutID(string json)
    {
        if (JsonNode.Parse(json) is not JsonObject e) return json;
        e.Remove("id");
        return e.ToJsonString();
    }

    static void OnEvent(IntPtr p)
    {
        events++;
        var json = Bridge.FromUtf8(p);
        var e = JsonNode.Parse(json) as JsonObject;
        switch ((string?)e?["event"])
        {
            case "ready": ready = true; modelStatus = (string?)e!["model"] ?? ""; Console.Error.WriteLine(json); break;
            case "model": modelStatus = (string?)e!["model"] ?? ""; Console.Error.WriteLine(json); break;
            case "failed": failed = true; Console.Error.WriteLine(json); break;
            case "status": status = json; break;
            case "card":
            case "hint":
                if (byID.TryGetValue((long)e!["id"]!, out var i)) last[i] = json;
                break;
        }
    }
}
