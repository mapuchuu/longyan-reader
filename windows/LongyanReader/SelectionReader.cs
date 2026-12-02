using System;
using System.Collections.Generic;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Automation.Text;

namespace Longyan;

/// What the reader selected, with the text around it so the core can read the sentence.
/// `OneLine`: the selection's text is on one line (its rects share a line), so the eye goes
/// beside it whatever the line's height.
/// `Trimmed`: white space at its end (a line break, a space) was left out of `Bounds`, and its
/// highlight on screen goes further.
/// The rest is the core's ReadOrigin (Sources/LongyanCore/Reading.swift), in its names
/// (ReadSource and ReadMiss, Native.cs). `Source` and `Trigger`: how it was read and what asked.
/// `Context`: "none" when only the selection came, with no text around it; left null, it is
/// what the source usually gives. `Steps`: every source asked, in order, as the trace writes
/// them ("focused:noSelection pointed:found"). `Tries`: 2 after a second read. `ReadMs`: the
/// time the read took.
record Selected(string Passage, int Start, int End, Rect? Bounds, bool OneLine = false, bool Trimmed = false, string Source = ReadSource.Focused, string Trigger = "eye",
    string? Context = null, string Steps = "", int Tries = 1, long ReadMs = 0)
{
    /// The selection only when copied; the text around it otherwise.
    string ContextName => Context ?? (Source == ReadSource.Clipboard ? "none" : "block");

    /// For ly_lookup2 and ly_prepare2: the core's ReadOrigin as JSON. Every value is one of
    /// the core's names or a number, so nothing needs escaping. The core's word-only line
    /// ("couldn't read the sentence around it here") and its trace go by it.
    public string Origin => $"{{\"trigger\":\"{Trigger}\",\"source\":\"{Source}\",\"context\":\"{ContextName}\",\"steps\":\"{Steps}\",\"tries\":{Tries},\"readMs\":{ReadMs}}}";
}

/// Reads the selection in another app, as the Mac app does with Accessibility: through UI
/// Automation's text pattern when the app offers one, else by copying (Ctrl+C) and putting
/// the clipboard back.
static class SelectionReader
{
    const int Around = 200;   // characters of context each way

    public enum Found { Selection, NothingSelected, Unreadable }

    /// What a probe found, the focused element's kind and where it is on screen (device pixels).
    /// `Why`, for the log: why nothing was read (one of ReadMiss's names, or the exception's),
    /// or where the read's time went. `Steps`: every source asked, as in Selected.
    public sealed record Probed(Found Found, Selected? Selection, ControlType? Role = null, Rect? Area = null, int Process = 0, string? Why = null, string Steps = "");

    /// One step, as the core's trace writes it: "focused:noSelection", or "focused:found".
    static string Step(string source, string? miss = null) => source + ":" + (miss ?? "found");

    public static Selected? ReadAutomation() => Probe().Selection;

    static Task<Probed>? pending;

    /// UI Automation on a thread of its own, given up after `timeout`: an app that doesn't
    /// answer must not freeze ours (the Mac caps its Accessibility calls at 0.5 s the same way).
    /// While an earlier probe is still stuck in a hung app, a new one doesn't pile up behind it.
    /// `at`: see Probe.
    public static async Task<Probed> ProbeAsync(int timeout = 500, Point? at = null)
    {
        if (pending is { IsCompleted: false }) return new Probed(Found.Unreadable, null, Why: ReadMiss.Busy, Steps: Step(ReadSource.Focused, ReadMiss.Busy));
        // When it asked, got a thread and was done, for the log.
        var asked = System.Diagnostics.Stopwatch.GetTimestamp();
        long started = 0, done = 0;
        var work = pending = Task.Run(() =>
        {
            started = System.Diagnostics.Stopwatch.GetTimestamp();
            var probed = Probe(at);
            done = System.Diagnostics.Stopwatch.GetTimestamp();
            return probed;
        });
        if (await Task.WhenAny(work, Task.Delay(timeout)) != work) return new Probed(Found.Unreadable, null, Why: ReadMiss.Timeout, Steps: Step(ReadSource.Focused, ReadMiss.Timeout));
        static long Ms(long from, long to) => (long)System.Diagnostics.Stopwatch.GetElapsedTime(from, to).TotalMilliseconds;
        var result = work.Result;
        return result with { Why = $"{result.Why}; waited {Ms(asked, started)} ms for a thread, {Ms(done, System.Diagnostics.Stopwatch.GetTimestamp())} ms to come back" };
    }

    /// One pass down the chain, as the Mac's SelectionReader.read: the focused element, and
    /// when that gave no selection, the element under `at` (where the mouse let go, or where
    /// the pointer is; device pixels). Every source asked is in `Steps`, and in the selection's
    /// own. Never a password field's.
    public static Probed Probe(Point? at = null)
    {
        var clock = System.Diagnostics.Stopwatch.StartNew();
        var result = Focused();
        // No source ends the read: a pane that never takes the focus may hold the selection.
        // Not past a password field, and an app that didn't answer isn't asked again.
        var ended = result.Steps == Step(ReadSource.Focused, ReadMiss.Password) || result.Steps == Step(ReadSource.Focused, ReadMiss.Busy);
        if (result.Selection == null && at is Point point && !ended)
        {
            var pointed = PointedInTime(point);
            var steps = result.Steps + " " + pointed.Steps;
            // Its selection; else what the focused element said.
            result = (pointed.Selection != null ? pointed : result) with { Steps = steps };
        }
        if (result.Selection is Selected s) result = result with { Selection = s with { Steps = result.Steps, ReadMs = clock.ElapsedMilliseconds } };
        return result;
    }

    /// The focused element's selection; or that it has a text pattern and nothing is selected;
    /// or that the app doesn't say (no text pattern, or no answer).
    static Probed Focused()
    {
        const string source = ReadSource.Focused;
        try
        {
            var element = AutomationElement.FocusedElement;
            if (element == null) return new Probed(Found.Unreadable, null, Why: ReadMiss.NoFocus, Steps: Step(source, ReadMiss.NoFocus));
            var info = element.Current;
            var role = info.ControlType;
            Rect? area = info.BoundingRectangle is { IsEmpty: false } r0 ? r0 : null;
            if (info.IsPassword) return new Probed(Found.NothingSelected, null, role, area, Why: ReadMiss.Password, Steps: Step(source, ReadMiss.Password));
            if (!element.TryGetCurrentPattern(TextPattern.Pattern, out var p) || p is not TextPattern text) return new Probed(Found.Unreadable, null, role, area, Why: ReadMiss.NoSelection, Steps: Step(source, ReadMiss.NoSelection));
            return InText(text, source, role, area, info.ProcessId);
        }
        catch (Exception e)
        {
            return new Probed(Found.Unreadable, null, Why: e.GetType().Name, Steps: Step(source, ReadMiss.Busy));   // the app went away or doesn't answer
        }
    }

    static Task<Probed>? pointing;

    /// The pointed element's answer, waited for 0.2 s at most: the focused element has
    /// answered by then, and an app slow to say what is under the mouse mustn't cost that
    /// answer (ProbeAsync gives the whole read 0.5 s). One at a time, as in ProbeAsync.
    static Probed PointedInTime(Point point)
    {
        if (pointing is { IsCompleted: false }) return new Probed(Found.Unreadable, null, Why: ReadMiss.Busy, Steps: Step(ReadSource.Pointed, ReadMiss.Busy));
        var work = pointing = Task.Run(() => Pointed(point));
        return work.Wait(200) ? work.Result : new Probed(Found.Unreadable, null, Why: ReadMiss.Timeout, Steps: Step(ReadSource.Pointed, ReadMiss.Timeout));
    }

    /// The element under `point` and up to 11 of its parents: the first with a text pattern
    /// says what is selected there (PointReader walks the same way to the word under the
    /// pointer). Only a selection by the point counts: one elsewhere in that text is an old one.
    static Probed Pointed(Point point)
    {
        const string source = ReadSource.Pointed;
        try
        {
            var element = AutomationElement.FromPoint(point);
            if (element == null || element.Current.ProcessId == Environment.ProcessId) return new Probed(Found.Unreadable, null, Why: ReadMiss.NoElement, Steps: Step(source, ReadMiss.NoElement));
            var walker = TreeWalker.RawViewWalker;
            var parent = element;
            for (var depth = 0; parent != null && depth < 12; depth++)
            {
                if (parent.TryGetCurrentPattern(TextPattern.Pattern, out var p) && p is TextPattern text)
                {
                    var info = parent.Current;
                    if (info.IsPassword) return new Probed(Found.NothingSelected, null, Why: ReadMiss.Password, Steps: Step(source, ReadMiss.Password));
                    Rect? area = info.BoundingRectangle is { IsEmpty: false } r0 ? r0 : null;
                    var read = InText(text, source, info.ControlType, area, info.ProcessId);
                    if (read.Selection is not Selected found) return read;
                    var near = 160 * Chip.ScaleAt(new InputWatch.POINT { X = (int)point.X, Y = (int)point.Y });
                    if (found.Bounds is Rect b && new Rect(b.X - near, b.Y - near, b.Width + 2 * near, b.Height + 2 * near).Contains(point)) return read;
                    return new Probed(Found.Unreadable, null, Why: ReadMiss.NotNear, Steps: Step(source, ReadMiss.NotNear));
                }
                parent = walker.GetParent(parent);
            }
            return new Probed(Found.Unreadable, null, Why: ReadMiss.NoSelection, Steps: Step(source, ReadMiss.NoSelection));
        }
        catch (Exception x)
        {
            return new Probed(Found.Unreadable, null, Why: x.GetType().Name, Steps: Step(source, ReadMiss.Busy));   // the app went away or doesn't answer
        }
    }

    /// What is selected in an element's text, with the text around it: the read the focused
    /// element and the pointed one share.
    static Probed InText(TextPattern text, string source, ControlType role, Rect? area, int process)
    {
        var clock = System.Diagnostics.Stopwatch.StartNew();
        var selection = text.GetSelection().FirstOrDefault();
        if (selection == null) return new Probed(Found.NothingSelected, null, role, area, Steps: Step(source, ReadMiss.EmptySelection));
        var selected = selection.GetText(-1);
        if (string.IsNullOrEmpty(selected)) return new Probed(Found.NothingSelected, null, role, area, Steps: Step(source, ReadMiss.EmptySelection));
        var readMs = clock.ElapsedMilliseconds;

        var wide = selection.Clone();
        wide.MoveEndpointByUnit(TextPatternRangeEndpoint.Start, TextUnit.Character, -Around);
        wide.MoveEndpointByUnit(TextPatternRangeEndpoint.End, TextUnit.Character, Around);
        var before = wide.Clone();
        before.MoveEndpointByRange(TextPatternRangeEndpoint.End, selection, TextPatternRangeEndpoint.Start);
        var passage = wide.GetText(-1);
        var start = before.GetText(-1).Length;
        // Some apps report ranges that don't line up: fall back to the selection alone, and say
        // so (a word's card then says its sentence couldn't be read, not that there is none).
        string? context = null;
        if (start + selected.Length > passage.Length || passage.Substring(start, selected.Length) != selected)
        {
            passage = selected; start = 0; context = "none";
        }
        var contextMs = clock.ElapsedMilliseconds - readMs;
        var (bounds, oneLine) = Bounds(selection);
        // Where the read's time went, for the log: the selection, the text around it, its place.
        var parts = $"{readMs}+{contextMs}+{clock.ElapsedMilliseconds - readMs - contextMs} ms";
        return new Probed(Found.Selection, new Selected(passage, start, start + selected.Length, bounds, oneLine, selected.TrimEnd().Length < selected.Length, Source: source, Context: context), role, area, process, parts, Step(source));
    }

    /// Where the selection is on screen: its lines' rectangles together, as the Mac's
    /// AXBoundsForRange gives. Notepad on Windows 11 counts the page's top margin (16 at 100%)
    /// as part of the first line, which put the eye that much above the text: a top line taller
    /// than the next line by a quarter and than 1.5 em (Microsoft YaHei's line is about 1.32 em)
    /// is cut to a normal line's height from the bottom, where its text is.
    /// White space at the selection's end is left out: a double-click in Chromium on Windows
    /// takes the space after the word, and a line's selection its line break, which the Mac's
    /// double-click doesn't, and the eye would sit that much further right.
    /// Also whether its text is on one line: every rect overlaps the first one by more than half
    /// of the lower of the two (a line break past the end, its rect on the next line, is left
    /// out with the white space). Never throws: no position is better than no eye.
    static (Rect?, bool) Bounds(TextPatternRange selection)
    {
        try
        {
            selection = WithoutTrailingSpace(selection);
            var rects = selection.GetBoundingRectangles().Where(x => !x.IsEmpty && x.Height > 0 && double.IsFinite(x.Left) && double.IsFinite(x.Top)).ToArray();
            if (rects.Length == 0) return (null, false);
            var top = rects.OrderBy(x => x.Top).First();
            var oneLine = rects.All(x => Math.Min(x.Bottom, top.Bottom) - Math.Max(x.Top, top.Top) > Math.Min(x.Height, top.Height) / 2);
            var line = LineHeight(selection, rects, top);
            if (line > 0 && top.Height > line * 1.25)
            {
                var cut = top.Bottom - line;
                for (var i = 0; i < rects.Length; i++)
                    if (rects[i].Top < cut && rects[i].Bottom > cut) rects[i] = new Rect(rects[i].X, cut, rects[i].Width, rects[i].Bottom - cut);
            }
            var r = rects[0];
            foreach (var x in rects.Skip(1)) r.Union(x);
            return (r, oneLine);
        }
        catch (Exception) { return (null, false); }
    }

    /// The selection as drawn, read from the screen within its rect (a little wider): the right
    /// edge of its highlight and the middle of its text's ink. On the Mac the line's box, its
    /// highlight and its ink share a centre; on Windows the box is up to 2 px off the ink, and its
    /// right edge up to a point off the highlight's. Null for either when it can't be told (no
    /// one colour covers a third of the rect, or the ink is too short to be a line of text).
    public static (double? Right, double? InkMid) Drawn(Rect b, double s)
    {
        try
        {
            // Classic Notepad's rects fall short of its highlight by up to a character at 175%.
            int x0 = (int)Math.Floor(b.Left), x1 = (int)Math.Ceiling(b.Right + b.Height + 6 * s), y0 = (int)Math.Floor(b.Top), y1 = (int)Math.Ceiling(b.Bottom);
            int w = x1 - x0, h = y1 - y0;
            if (w < 2 || h < 4 || w * h > 4_000_000) return (null, null);
            using var bmp = new System.Drawing.Bitmap(w, h, System.Drawing.Imaging.PixelFormat.Format32bppArgb);
            using (var g = System.Drawing.Graphics.FromImage(bmp)) g.CopyFromScreen(x0, y0, 0, 0, new System.Drawing.Size(w, h));
            var data = bmp.LockBits(new System.Drawing.Rectangle(0, 0, w, h), System.Drawing.Imaging.ImageLockMode.ReadOnly, System.Drawing.Imaging.PixelFormat.Format32bppArgb);
            var px = new int[w * h];
            for (var y = 0; y < h; y++) Marshal.Copy(data.Scan0 + y * data.Stride, px, y * w, w);
            bmp.UnlockBits(data);
            static int Diff(int a, int c) => Math.Abs(((a >> 16) & 255) - ((c >> 16) & 255)) + Math.Abs(((a >> 8) & 255) - ((c >> 8) & 255)) + Math.Abs((a & 255) - (c & 255));
            // The highlight: the commonest colour inside the rect.
            var inside = Math.Min((int)Math.Round(b.Right) - x0, w);
            var counts = new Dictionary<int, int>();
            for (var y = 0; y < h; y++) for (var x = 0; x < inside; x++) { var c = px[y * w + x] & 0xFFFFFF; counts[c] = counts.GetValueOrDefault(c) + 1; }
            if (counts.Count == 0) return (null, null);
            var (bg, n) = counts.MaxBy(kv => kv.Value);
            if (n * 3 < inside * h) return (null, null);
            // The highlight, or the highlight under a shadow: Edge's search button, shown over
            // a double-clicked word, shades the end of its highlight a few per cent darker, and
            // the edge was read 14 px short. A shadow darkens each channel by the same factor; a
            // grey highlight is left out, as text's anti-aliasing over the page would pass.
            int bR = (bg >> 16) & 255, bG = (bg >> 8) & 255, bB = bg & 255;
            var hued = Math.Max(bR, Math.Max(bG, bB)) - Math.Min(bR, Math.Min(bG, bB)) >= 40;
            bool Lit(int c)
            {
                if (Diff(c, bg) <= 6) return true;
                if (!hued) return false;
                int r = (c >> 16) & 255, g = (c >> 8) & 255, bl = c & 255;
                var k = (double)(r + g + bl) / (bR + bG + bB);
                return k is >= 0.85 and < 1 && Math.Abs(r - k * bR) <= 3 && Math.Abs(g - k * bG) <= 3 && Math.Abs(bl - k * bB) <= 3;
            }
            // Its rows: Chromium's is the font's height, less than the line's box.
            int hTop = -1, hBottom = -1;
            for (var y = 0; y < h; y++)
            {
                var k = 0;
                for (var x = 0; x < inside; x++) if (Diff(px[y * w + x], bg) <= 6) k++;
                if (k * 5 < inside) continue;
                if (hTop < 0) hTop = y;
                hBottom = y;
            }
            if (hTop < 0 || hBottom - hTop < 3) return (null, null);
            // A caret (Notepad shows one at the selection's moving end, blinking): a column of one
            // colour, not the highlight's, all the way down the highlight. Left out of the ink, and
            // counted as highlight at the edge.
            var caret = new bool[w];
            // The page past the selection's end: the commonest colour there.
            var after = new Dictionary<int, int>();
            for (var y = hTop; y <= hBottom; y++) for (var x = inside; x < w; x++) { var c = px[y * w + x] & 0xFFFFFF; after[c] = after.GetValueOrDefault(c) + 1; }
            var page = after.Count > 0 ? after.MaxBy(kv => kv.Value).Key : -1;
            for (var x = 0; x < w; x++)
            {
                // Its middle rows (its height needn't be the highlight's).
                int c0y = hTop + (hBottom - hTop) / 4, c1y = hBottom - (hBottom - hTop) / 4;
                // Mostly one colour (over the text's ink it inverts that instead), no highlight in it.
                var col = new Dictionary<int, int>();
                var lit = false;
                for (var y = c0y; y <= c1y && !lit; y++) { var c = px[y * w + x] & 0xFFFFFF; lit = Diff(c, bg) <= 6; col[c] = col.GetValueOrDefault(c) + 1; }
                if (lit || col.Count == 0) continue;
                var (c0, k0) = col.MaxBy(kv => kv.Value);
                if (page >= 0 && Diff(c0, page) <= 6) continue;
                // The caret inverts what it covers: over the highlight, the highlight's inverse.
                // (A glyph's stem next to the highlight is the text's colour, not that.)
                caret[x] = k0 * 10 >= (c1y - c0y + 1) * 6 && Diff(c0, ~bg & 0xFFFFFF) <= 48;
            }
            // Its right edge: the last column holding it, row by row in its middle rows, the median
            // (a rich edit box draws some rows of it a few pixels longer than the rest).
            var ends = new List<int>();
            int m0 = hTop + (hBottom - hTop) / 4, m1 = hBottom - (hBottom - hTop) / 4;
            for (var y = m0; y <= m1; y++)
                for (var x = w - 1; x >= 0; x--)
                {
                    if (!Lit(px[y * w + x])) continue;
                    var end = x;
                    while (end + 1 < w && caret[end + 1] && end - x < 3) end++;
                    ends.Add(end);
                    break;
                }
            ends.Sort();
            var right = ends.Count > 0 ? ends[ends.Count / 2] : -1;
            double? edge = right >= 0 && x0 + right + 1 >= b.Right - b.Height && x0 + right + 1 <= b.Right + b.Height ? x0 + right + 1 : null;
            // The text's ink: far from the highlight's colour, between its first and last pixel on
            // each row (not the page around it: Chromium's highlight is shorter than the box, and
            // a highlighted line break may stand taller than the text), within the rect.
            var last = Math.Min(edge is double e ? (int)e - x0 : inside, inside);
            int top = -1, bottom = -1;
            for (var y = hTop; y <= hBottom; y++)
            {
                int lo = -1, hi = -1;
                for (var x = 0; x < w; x++) if (Lit(px[y * w + x])) { if (lo < 0) lo = x; hi = x; }
                if (lo < 0) continue;
                for (var x = lo + 1; x < Math.Min(hi, last); x++)
                {
                    if (caret[x] || Diff(px[y * w + x], bg) <= 150) continue;
                    if (top < 0) top = y;
                    bottom = y;
                    break;
                }
            }
            double? mid = top >= 0 && bottom - top + 1 >= (hBottom - hTop + 1) * 0.4 ? y0 + (top + bottom + 1) / 2.0 : null;
            return (edge, mid);
        }
        catch (Exception) { return (null, null); }
    }

    static TextPatternRange WithoutTrailingSpace(TextPatternRange selection)
    {
        try
        {
            var text = selection.GetText(-1);
            var trimmed = text.TrimEnd();
            if (trimmed.Length == text.Length || trimmed.Length == 0) return selection;
            var r = selection.Clone();
            // One step a character; apps count a line break as one or two, so check as it goes.
            for (var i = 0; i < 8 && r.GetText(-1).Length > trimmed.Length; i++)
                if (r.MoveEndpointByUnit(TextPatternRangeEndpoint.End, TextUnit.Character, -1) == 0) break;
            return r.GetText(-1) == trimmed ? r : selection;
        }
        catch (Exception) { return selection; }
    }

    /// A normal line's height near the selection's top line: the selection's next line, else
    /// the document's line after or before it, else about 1.33 of the font (Microsoft YaHei's
    /// line). Zero when there's nothing to go by.
    static double LineHeight(TextPatternRange selection, Rect[] rects, Rect top)
    {
        // Only worth the extra calls when the top line is taller than its font would make it.
        // A font size the app doesn't give: no cut (a heading followed by small text isn't a margin).
        var em = Em(selection, top);
        if (em <= 0 || top.Height <= em * 1.5) return 0;
        foreach (var x in rects) if (x.Top >= top.Bottom - 1 && x.Height > 0) return x.Height;
        foreach (var step in new[] { 1, -1 })
        {
            try
            {
                var r = selection.Clone();
                if (step > 0) r.MoveEndpointByRange(TextPatternRangeEndpoint.Start, r, TextPatternRangeEndpoint.End);
                else r.MoveEndpointByRange(TextPatternRangeEndpoint.End, r, TextPatternRangeEndpoint.Start);
                if (r.Move(TextUnit.Line, step) != step) continue;
                r.ExpandToEnclosingUnit(TextUnit.Line);
                foreach (var x in r.GetBoundingRectangles())
                    if (x.Height > 0 && (step > 0 ? x.Top >= top.Bottom - 1 : x.Bottom <= top.Top + 1)) return x.Height;
            }
            catch (Exception) { }
        }
        return Math.Round(em * 1.33);
    }

    /// The selection's font size in device pixels where it is, or zero when the app doesn't say.
    static double Em(TextPatternRange selection, Rect at)
    {
        try
        {
            if (selection.GetAttributeValue(TextPattern.FontSizeAttribute) is not double points || points <= 0) return 0;
            var p = new InputWatch.POINT { X = (int)at.Left, Y = (int)at.Top };
            return points / 72 * 96 * Chip.ScaleAt(p);
        }
        catch (Exception) { return 0; }
    }

    /// What the core says of the selected part (ly_worth): 0 no Chinese character, 1 worth a
    /// card, 2 Chinese but too long for one. The core's own test, so the eye and the card agree.
    public static int Worth(Selected s) => Bridge.ly_worth(Bridge.Utf8(s.Passage), s.Start, s.End);

    /// True when the selected part has a Chinese character.
    public static bool HasChinese(Selected s) => Worth(s) != 0;

    /// The selected part's length without the white space around it, in characters. For the log.
    public static int Length(Selected s) => s.Passage.Substring(s.Start, s.End - s.Start).Trim().Length;

    /// Copies the selection and reads it from the clipboard, then puts back what was there.
    /// `earlier`: the steps of the read that found nothing, which come first in this one's.
    public static async Task<Selected?> ReadByCopying(string earlier = "")
    {
        // The shortcut's own keys must be up first, or Ctrl+C arrives as Ctrl+Alt+C.
        for (var i = 0; i < 40 && (Down(VK_MENU) || Down(VK_SHIFT) || Down(VK_LWIN) || Down(VK_RWIN)); i++) await Task.Delay(25);
        // One at a time: two would each save and restore the other's copy.
        if (Interlocked.Exchange(ref copying, 1) == 1) return null;
        // The clipboard on a thread of its own: reading what's there makes the app that copied it
        // render it, and an app that doesn't answer (Windows 11's Notepad, while it waits on the
        // clipboard itself) held the app's thread for 30 s a format. Given up after 3 s here; the
        // thread then finishes or gives up on its own.
        // Only into the window in front now, and only if Ctrl+C copies there. If that window
        // loses the front, or the copy is late, it's called off rather than sent elsewhere.
        var target = GetForegroundWindow();
        if (target == IntPtr.Zero || ForegroundApp.Get() is not { CopyWorks: true }) { Interlocked.Exchange(ref copying, 0); return null; }
        var deadline = Environment.TickCount64 + 2500;
        var done = new TaskCompletionSource<string?>();
        var thread = new Thread(() =>
        {
            try { done.TrySetResult(Copy(target, deadline)); }
            catch { done.TrySetResult(null); }
            finally { Interlocked.Exchange(ref copying, 0); }
        }) { IsBackground = true, Name = "Longyan copy" };
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        var clock = System.Diagnostics.Stopwatch.StartNew();
        var finished = await Task.WhenAny(done.Task, Task.Delay(3000)) == done.Task;
        if (Core.Logging) Core.Log($"{{\"event\":\"copy\",\"ms\":{clock.ElapsedMilliseconds},\"finished\":{(finished ? "true" : "false")}}}");
        var text = finished ? done.Task.Result : null;
        if (string.IsNullOrWhiteSpace(text)) return null;
        return new Selected(text, 0, text.Length, null, Source: ReadSource.Clipboard, Steps: (earlier.Length > 0 ? earlier + " " : "") + Step(ReadSource.Clipboard), ReadMs: clock.ElapsedMilliseconds);
    }

    static int copying;

    /// Saves what's on the clipboard (its data itself, before anything replaces it), copies,
    /// reads the copy and puts the saved data back. Waits pump COM, so apps asking for the
    /// marker meanwhile get an answer. Gives up without sending Ctrl+C if the clipboard can't
    /// be saved, the deadline has passed or `target` is no longer in front. Puts the saved data
    /// back only if nothing else has been copied since.
    static string? Copy(IntPtr target, long deadline)
    {
        bool Late() => Environment.TickCount64 > deadline || GetForegroundWindow() != target;
        DataObject? saved = null;
        try
        {
            if (Clipboard.GetDataObject() is IDataObject current)
            {
                saved = Private(current, out var kept, out var had);
                // Nothing of what was there could be read: putting it "back" would empty it.
                if (had > 0 && kept == 0) return null;
            }
        }
        catch { return null; }
        if (Late()) return null;
        var marker = "longyan-" + Guid.NewGuid();
        try { Clipboard.SetDataObject(Private(marker, out _, out _), false); } catch { return null; }
        var ours = GetClipboardSequenceNumber();
        string? text = null;
        if (!Late())
        {
            SendCopy();
            using var wait = new ManualResetEvent(false);
            for (var i = 0; i < 20; i++)
            {
                wait.WaitOne(25);
                try { text = Clipboard.ContainsText() ? Clipboard.GetText() : null; } catch { }
                if (text != null && text != marker) { ours = GetClipboardSequenceNumber(); break; }
            }
        }
        // Something copied since (by the user, or a card's Copy) stays.
        if (GetClipboardSequenceNumber() == ours)
        {
            try { if (saved != null) Clipboard.SetDataObject(saved, true); else Clipboard.Clear(); } catch { }
        }
        return text == marker ? null : text;
    }

    /// Clipboard contents marked to stay out of Win+V history and cloud clipboard sync, so the
    /// marker and the put-back don't show up there. (The app's own copy of the selection can't
    /// be marked: that one is the copied app's.)
    static DataObject Private(object content, out int kept, out int had)
    {
        var data = new DataObject();
        kept = had = 0;
        if (content is string text) data.SetText(text);
        else if (content is IDataObject saved)
        {
            foreach (var format in saved.GetFormats(false))
            {
                had++;
                try { if (saved.GetData(format, false) is object value) { data.SetData(format, value, false); kept++; } } catch { }
            }
        }
        var no = new System.IO.MemoryStream(BitConverter.GetBytes(0));
        data.SetData("ExcludeClipboardContentFromMonitorProcessing", new System.IO.MemoryStream(new byte[] { 0 }), false);
        data.SetData("CanIncludeInClipboardHistory", no, false);
        data.SetData("CanUploadToCloudClipboard", new System.IO.MemoryStream(BitConverter.GetBytes(0)), false);
        return data;
    }

    static bool Down(int vk) => (GetAsyncKeyState(vk) & 0x8000) != 0;

    static void SendCopy()
    {
        var inputs = new[]
        {
            Key(VK_CONTROL, false), Key(VK_C, false), Key(VK_C, true), Key(VK_CONTROL, true),
        };
        SendInput((uint)inputs.Length, inputs, Marshal.SizeOf<INPUT>());
    }

    static INPUT Key(int vk, bool up) => new()
    {
        type = INPUT_KEYBOARD,
        u = new InputUnion { ki = new KEYBDINPUT { wVk = (ushort)vk, dwFlags = up ? KEYEVENTF_KEYUP : 0 } },
    };

    const int VK_SHIFT = 0x10, VK_CONTROL = 0x11, VK_MENU = 0x12, VK_C = 0x43, VK_LWIN = 0x5B, VK_RWIN = 0x5C;
    const uint INPUT_KEYBOARD = 1, KEYEVENTF_KEYUP = 2;

    [StructLayout(LayoutKind.Sequential)]
    struct INPUT { public uint type; public InputUnion u; }
    [StructLayout(LayoutKind.Explicit)]
    struct InputUnion { [FieldOffset(0)] public MOUSEINPUT mi; [FieldOffset(0)] public KEYBDINPUT ki; }
    [StructLayout(LayoutKind.Sequential)]
    struct MOUSEINPUT { public int dx, dy; public uint mouseData, dwFlags, time; public IntPtr dwExtraInfo; }
    [StructLayout(LayoutKind.Sequential)]
    struct KEYBDINPUT { public ushort wVk, wScan; public uint dwFlags, time; public IntPtr dwExtraInfo; }

    [DllImport("user32.dll")] static extern uint SendInput(uint n, INPUT[] inputs, int size);
    [DllImport("user32.dll")] static extern short GetAsyncKeyState(int vk);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern uint GetClipboardSequenceNumber();
}
