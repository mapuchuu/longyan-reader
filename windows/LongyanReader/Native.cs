using System;
using System.Runtime.InteropServices;

namespace Longyan;

/// The shared core's C interface (Sources/LongyanBridge/Bridge.swift) and the dispatch calls
/// that run its main actor on this app's main thread.
static class Bridge
{
    const string Dll = "LongyanBridge.dll";

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    public delegate void Callback(IntPtr json);

    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl)]
    public static extern void ly_start(byte[] resources, byte[]? model, Callback cb);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl)]
    public static extern long ly_lookup(byte[] passage, int start, int end);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl)]
    public static extern void ly_prepare(byte[] passage, int start, int end);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl)]
    public static extern long ly_lookup2(byte[] passage, int start, int end, byte[] origin);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl)]
    public static extern void ly_prepare2(byte[] passage, int start, int end, byte[] origin);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl)]
    public static extern int ly_worth(byte[] passage, int start, int end);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl)]
    public static extern void ly_cancel_prepare();
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl)]
    public static extern void ly_eye_hovered();
    /// One number of the core's policy for this machine (ModelPolicy), in seconds for a time.
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl)]
    public static extern double ly_policy(byte[] name);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl)]
    public static extern void ly_pick(long id, int token, int sense);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl)]
    public static extern void ly_use_suggested(long id, int token);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl)]
    public static extern void ly_toggle_all(long id, int token);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl)]
    public static extern void ly_toggle_row(long id, int token);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl)]
    public static extern long ly_open_part_of(long id);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl)]
    public static extern long ly_fixture(byte[] json);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl)]
    public static extern void ly_close(long id);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl)]
    public static extern void ly_warm_up();
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl)]
    public static extern void ly_refresh(byte[]? model);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl)]
    public static extern void ly_shutdown();
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl)]
    public static extern int ly_gpu_test(byte[] resources, byte[] model, byte[] backend, byte[] output);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl)]
    public static extern void ly_use_gpu(byte[]? backend, int layers);
    // The trace: a local count of lookups and of the eye, never the text (BridgeTrace.swift).
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl)]
    public static extern void ly_trace_start(byte[] folder);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl)]
    public static extern void ly_trace_app(byte[] exe);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl)]
    public static extern void ly_trace_on(int on);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl)]
    public static extern void ly_count(byte[] name);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl)]
    public static extern void ly_trace_clear();
    // The app's status (AppStatus in the core): what only the app knows goes in, and the
    // sentence for a state by name comes back through `cb` before the call returns.
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl)]
    public static extern void ly_status_download(byte[] state, double progress, byte[]? why);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl)]
    public static extern void ly_status_shortcut(byte[] keys, int registered);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl)]
    public static extern void ly_status_sentence(byte[] state, Callback cb);

    /// NUL-terminated UTF-8, as the bridge reads strings.
    public static byte[] Utf8(string s)
    {
        var bytes = new byte[System.Text.Encoding.UTF8.GetByteCount(s) + 1];
        System.Text.Encoding.UTF8.GetBytes(s, 0, s.Length, bytes, 0);
        return bytes;
    }

    public static string FromUtf8(IntPtr p) => Marshal.PtrToStringUTF8(p) ?? "";

    // libdispatch's hooks for running the main queue from another event loop, as
    // CoreFoundation's run loop does: a handle that's signalled when work is queued, and the
    // call that runs it. Swift's main actor runs on the main queue.
    [DllImport("dispatch.dll", CallingConvention = CallingConvention.Cdecl)]
    public static extern IntPtr _dispatch_get_main_queue_handle_4CF();
    [DllImport("dispatch.dll", CallingConvention = CallingConvention.Cdecl)]
    public static extern void _dispatch_main_queue_callback_4CF(IntPtr msg);
}

/// How text was read, in the names the core's ReadOrigin goes by (Sources/LongyanCore/Reading.swift).
/// They travel in an origin's JSON (Selected.Origin), where a name the core doesn't know is
/// dropped without a word: so the bridge check prints `ReadNames.Json` beside the core's own
/// list (ly_read_names), and the two can't drift.
static class ReadSource
{
    public const string Focused = "focused", Pointed = "pointed", Window = "window", Climb = "climb", Pdf = "pdf",
        SelectedOnly = "selectedOnly", Pointer = "pointer", Cell = "cell", Service = "service", Clipboard = "clipboard";
    public static readonly string[] All = { Focused, Pointed, Window, Climb, Pdf, SelectedOnly, Pointer, Cell, Service, Clipboard };
}

/// Why a source passed (the core's ReadMiss).
static class ReadMiss
{
    public const string NotTrusted = "notTrusted", NoFocus = "noFocus", NoElement = "noElement", NotText = "notText",
        Password = "password", Terminal = "terminal", NoSelection = "noSelection", EmptySelection = "emptySelection",
        NoRange = "noRange", RangeOutside = "rangeOutside", NoDocument = "noDocument", NotFound = "notFound",
        NoTree = "noTree", Timeout = "timeout", Busy = "busy", OverBudget = "overBudget", NotNear = "notNear", OffScreen = "offScreen",
        CopyUnsafe = "copyUnsafe", CopiedNothing = "copiedNothing", CopiedNotText = "copiedNotText", NotWanted = "notWanted";
    public static readonly string[] All =
    {
        NotTrusted, NoFocus, NoElement, NotText, Password, Terminal, NoSelection, EmptySelection, NoRange, RangeOutside, NoDocument, NotFound,
        NoTree, Timeout, Busy, OverBudget, NotNear, OffScreen, CopyUnsafe, CopiedNothing, CopiedNotText, NotWanted,
    };
}

static class ReadNames
{
    /// As ly_read_names gives the core's: {"misses":[…],"sources":[…]}.
    public static string Json => "{\"misses\":[\"" + string.Join("\",\"", ReadMiss.All) + "\"],\"sources\":[\"" + string.Join("\",\"", ReadSource.All) + "\"]}";
}
