using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows.Forms;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;

namespace Domiso.WebHost
{
    internal sealed class Options
    {
        public string Bridge, Assets, Screenshot;
        public int Parent;
        public bool Test, Hidden, ExitAfterScreenshot;
        public static Options Parse(string[] args)
        {
            var o = new Options();
            for (int i = 0; i < args.Length; i++)
            {
                switch (args[i])
                {
                    case "--bridge": o.Bridge = Next(args, ref i); break;
                    case "--assets": o.Assets = Next(args, ref i); break;
                    case "--parent": o.Parent = int.Parse(Next(args, ref i), CultureInfo.InvariantCulture); break;
                    case "--test": o.Test = true; break;
                    case "--hidden": o.Hidden = true; break;
                    case "--screenshot": o.Screenshot = Path.GetFullPath(Next(args, ref i)); break;
                    case "--exit-after-screenshot": o.ExitAfterScreenshot = true; break;
                    default: throw new ArgumentException("Unknown argument: " + args[i]);
                }
            }
            if (string.IsNullOrWhiteSpace(o.Bridge) || string.IsNullOrWhiteSpace(o.Assets) || o.Parent <= 0)
                throw new ArgumentException("Required: --bridge <directory> --parent <PID> --assets <directory>");
            o.Bridge = Path.GetFullPath(o.Bridge);
            o.Assets = Path.GetFullPath(o.Assets);
            if (!File.Exists(Path.Combine(o.Assets, "index.html"))) throw new FileNotFoundException("Missing assets/index.html");
            if ((o.Hidden || o.Screenshot != null || o.ExitAfterScreenshot) && !o.Test)
                throw new ArgumentException("Screenshot/hidden/exit test hooks require --test.");
            if (o.ExitAfterScreenshot && o.Screenshot == null) throw new ArgumentException("Missing --screenshot.");
            return o;
        }
        static string Next(string[] args, ref int i)
        {
            if (++i >= args.Length) throw new ArgumentException("Missing argument value.");
            return args[i];
        }
    }

    internal static class Program
    {
        internal static string LogPath;
        [STAThread]
        static int Main(string[] args)
        {
            try
            {
                var options = Options.Parse(args);
                Directory.CreateDirectory(options.Bridge);
                LogPath = Path.Combine(options.Bridge, "host.log");
                Native.BindOwnedProcessTree();
                try { Native.SetProcessDpiAwarenessContext(new IntPtr(-4)); } catch (EntryPointNotFoundException) { Native.SetProcessDPIAware(); }
                Application.EnableVisualStyles();
                Application.SetCompatibleTextRenderingDefault(false);
                Application.SetUnhandledExceptionMode(UnhandledExceptionMode.CatchException);
                Application.ThreadException += (s, e) => Log("UI error: " + e.Exception);
                AppDomain.CurrentDomain.UnhandledException += (s, e) => Log("Unhandled: " + e.ExceptionObject);
                using (var form = new HostForm(options)) Application.Run(form);
                return 0;
            }
            catch (Exception e) { Log(e.ToString()); return 2; }
        }
        internal static void Log(string message)
        {
            try { if (LogPath != null) File.AppendAllText(LogPath, DateTime.UtcNow.ToString("o") + " " + message + Environment.NewLine, new UTF8Encoding(false)); }
            catch { }
        }
    }

    internal sealed class HostForm : Form
    {
        const string Origin = "https://domiso.local";
        readonly Options options;
        readonly WebView2 web;
        readonly Process parent;
        readonly System.Windows.Forms.Timer timer;
        readonly JavaScriptSerializer json = new JavaScriptSerializer { MaxJsonLength = 8 * 1024 * 1024 };
        readonly string commands;
        long sequence = DateTime.UtcNow.Ticks;
        bool ready, ending, tickBusy, testBusy, dialogBusy;
        string lastState;
        public HostForm(Options value)
        {
            options = value;
            commands = Path.Combine(options.Bridge, "commands");
            Directory.CreateDirectory(commands);
            parent = Process.GetProcessById(options.Parent);
            if (parent.HasExited) throw new InvalidOperationException("Parent has exited.");
            // Opening the process handle binds this host to this exact process, even if a PID is reused.
            var parentHandle = parent.Handle;
            Text = "Domiso";
            Icon = System.Drawing.Icon.ExtractAssociatedIcon(Application.ExecutablePath);
            FormBorderStyle = FormBorderStyle.None;
            BackColor = Color.FromArgb(246, 247, 250);
            StartPosition = FormStartPosition.Manual;
            AutoScaleMode = AutoScaleMode.None;
            var screen = Screen.FromPoint(Cursor.Position);
            if (parent.MainWindowHandle != IntPtr.Zero) screen = Screen.FromHandle(parent.MainWindowHandle);
            var work = screen.WorkingArea;
            float scale;
            using (var graphics = Graphics.FromHwnd(IntPtr.Zero)) scale = graphics.DpiX / 96f;
            var width = Math.Min((int)(1020 * scale), Math.Max(320, work.Width - 24));
            var height = Math.Min((int)(760 * scale), Math.Max(240, work.Height - 24));
            MinimumSize = new Size(Math.Min((int)(660 * scale), width), Math.Min((int)(480 * scale), height));
            Bounds = new Rectangle(work.X + (work.Width - width) / 2, work.Y + (work.Height - height) / 2, width, height);
            web = new WebView2 { Dock = DockStyle.Fill, DefaultBackgroundColor = BackColor, TabStop = true };
            Controls.Add(web);
            timer = new System.Windows.Forms.Timer { Interval = 90 };
            timer.Tick += Tick;
            Shown += async (s, e) => await InitializeAsync();
            FormClosing += OnHostClosing;
        }
        protected override bool ShowWithoutActivation { get { return options.Test; } }
        protected override CreateParams CreateParams
        {
            get { var p = base.CreateParams; p.Style |= 0x00040000 | 0x00020000 | 0x00010000; return p; }
        }
        protected override void OnHandleCreated(EventArgs e)
        {
            base.OnHandleCreated(e);
            // Desktop/system DPI can differ from the monitor that received this
            // HWND. Size the logical viewport only after the real HWND exists.
            ApplyMonitorBounds(Bounds, WindowDpi(), true);
            AtomicWrite(Path.Combine(options.Bridge, "window.txt"), Handle.ToInt64().ToString(CultureInfo.InvariantCulture));
            try { int round = 2; Native.DwmSetWindowAttribute(Handle, 33, ref round, sizeof(int)); } catch { }
        }
        int WindowDpi()
        {
            try { return Math.Max(96, (int)Native.GetDpiForWindow(Handle)); }
            catch (EntryPointNotFoundException) { return Math.Max(96, DeviceDpi); }
        }
        void ApplyMonitorBounds(Rectangle requested, int dpi, bool initial)
        {
            var work = Screen.FromRectangle(requested).WorkingArea;
            double scale = dpi / 96.0;
            int availableWidth = Math.Max(1, work.Width - 24), availableHeight = Math.Max(1, work.Height - 24);
            int minWidth = Math.Min((int)Math.Round(660 * scale), availableWidth);
            int minHeight = Math.Min((int)Math.Round(480 * scale), availableHeight);
            MinimumSize = new Size(minWidth, minHeight);
            int width = Math.Max(minWidth, Math.Min(initial ? (int)Math.Round(1020 * scale) : requested.Width, availableWidth));
            int height = Math.Max(minHeight, Math.Min(initial ? (int)Math.Round(760 * scale) : requested.Height, availableHeight));
            int x = initial ? work.X + (work.Width - width) / 2 : Math.Max(work.Left, Math.Min(requested.X, work.Right - width));
            int y = initial ? work.Y + (work.Height - height) / 2 : Math.Max(work.Top, Math.Min(requested.Y, work.Bottom - height));
            Bounds = new Rectangle(x, y, width, height);
        }
        protected override void OnDpiChanged(DpiChangedEventArgs e)
        {
            // Preserve the user's logical size using Windows' suggested rect,
            // then clip it to the destination monitor's available work area.
            e.Cancel = true;
            ApplyMonitorBounds(e.SuggestedRectangle, e.DeviceDpiNew, false);
            base.OnDpiChanged(e);
        }
        protected override void WndProc(ref Message m)
        {
            if (m.Msg == 0x0083 && m.WParam != IntPtr.Zero) { m.Result = IntPtr.Zero; return; }
            if (m.Msg == 0x0024)
            {
                var info = (Native.MINMAXINFO)Marshal.PtrToStructure(m.LParam, typeof(Native.MINMAXINFO));
                var screen = Screen.FromHandle(Handle);
                info.ptMaxPosition = new Native.POINT(screen.WorkingArea.X - screen.Bounds.X, screen.WorkingArea.Y - screen.Bounds.Y);
                info.ptMaxSize = new Native.POINT(screen.WorkingArea.Width, screen.WorkingArea.Height);
                info.ptMinTrackSize = new Native.POINT(MinimumSize.Width, MinimumSize.Height);
                Marshal.StructureToPtr(info, m.LParam, false);
                m.Result = IntPtr.Zero;
                return;
            }
            base.WndProc(ref m);
        }
        async Task InitializeAsync()
        {
            timer.Start();
            try
            {
                var environment = await CoreWebView2Environment.CreateAsync(null, Path.Combine(options.Bridge, "webview-profile"),
                    new CoreWebView2EnvironmentOptions("--disable-features=msEdgeSidebarV2"));
                if (ending) return;
                await web.EnsureCoreWebView2Async(environment);
                var core = web.CoreWebView2;
                core.Settings.AreDevToolsEnabled = options.Test;
                core.Settings.AreDefaultContextMenusEnabled = false;
                core.Settings.AreBrowserAcceleratorKeysEnabled = false;
                core.Settings.IsStatusBarEnabled = false;
                core.Settings.IsZoomControlEnabled = false;
                core.Settings.IsSwipeNavigationEnabled = false;
                core.Settings.IsPasswordAutosaveEnabled = false;
                core.Settings.IsGeneralAutofillEnabled = false;
                core.SetVirtualHostNameToFolderMapping("domiso.local", options.Assets, CoreWebView2HostResourceAccessKind.DenyCors);
                core.NavigationStarting += (s, e) => { if (!LocalUri(e.Uri)) { e.Cancel = true; Program.Log("Blocked navigation."); } };
                core.FrameNavigationStarting += (s, e) => { if (!LocalUri(e.Uri)) e.Cancel = true; };
                core.NewWindowRequested += (s, e) => { e.Handled = true; };
                core.DownloadStarting += (s, e) => { e.Cancel = true; };
                core.PermissionRequested += (s, e) => { e.State = CoreWebView2PermissionState.Deny; };
                core.AddWebResourceRequestedFilter("*", CoreWebView2WebResourceContext.All);
                core.WebResourceRequested += (s, e) =>
                {
                    if (!LocalUri(e.Request.Uri) && !e.Request.Uri.StartsWith("data:", StringComparison.OrdinalIgnoreCase) && !e.Request.Uri.StartsWith("blob:" + Origin + "/", StringComparison.OrdinalIgnoreCase))
                        e.Response = environment.CreateWebResourceResponse(new MemoryStream(), 403, "External resources disabled", "Content-Type: text/plain");
                };
                core.WebMessageReceived += WebMessage;
                core.ProcessFailed += (s, e) => Program.Log("WebView process failed: " + e.ProcessFailedKind);
                core.NavigationCompleted += async (s, e) =>
                {
                    if (!e.IsSuccess) { Program.Log("Navigation failed: " + e.WebErrorStatus); return; }
                    ready = true;
                    lastState = null;
                    SendState();
                    var work = Screen.FromHandle(Handle).WorkingArea;
                    AtomicWrite(Path.Combine(options.Bridge, "host-ready.json"), json.Serialize(new { pid = Process.GetCurrentProcess().Id, hwnd = Handle.ToInt64(), runtime = environment.BrowserVersionString, browserPid = core.BrowserProcessId, ownedProcessTree = Native.OwnedProcessTree, dpi = WindowDpi(), clientWidth = ClientSize.Width, clientHeight = ClientSize.Height, workWidth = work.Width, workHeight = work.Height, test = options.Test }));
                    if (options.Screenshot != null)
                    {
                        await Task.Delay(650);
                        await CapturePage(options.Screenshot);
                        if (options.ExitAfterScreenshot) Shutdown();
                    }
                    if (options.Hidden && !ending) Hide();
                };
                await core.AddScriptToExecuteOnDocumentCreatedAsync(ResizeScript);
                core.Navigate(Origin + "/index.html");
            }
            catch (Exception e) { Program.Log("Initialization failed: " + e); Shutdown(); }
        }
        static bool LocalUri(string text)
        {
            Uri uri;
            return Uri.TryCreate(text, UriKind.Absolute, out uri) && uri.Scheme == "https" && uri.Host == "domiso.local" && uri.IsDefaultPort && string.IsNullOrEmpty(uri.UserInfo);
        }
        void WebMessage(object sender, CoreWebView2WebMessageReceivedEventArgs e)
        {
            if (!LocalUri(e.Source)) return;
            try
            {
                if (e.WebMessageAsJson.Length > 1024 * 1024) throw new InvalidDataException("Message too large.");
                var message = json.DeserializeObject(e.WebMessageAsJson) as Dictionary<string, object>;
                if (message == null) return;
                string action = Field(message, "action"), value = Field(message, "value"), extra = Field(message, "extra");
                if (string.IsNullOrWhiteSpace(action) || action.Length > 100 || action.Any(c => char.IsControl(c))) return;
                if (action.StartsWith("dialog.", StringComparison.Ordinal)) { Dialog(action, value); return; }
                switch (action)
                {
                    case "drag": case "window.drag": Native.ReleaseCapture(); Native.SendMessage(Handle, 0x00A1, new IntPtr(2), IntPtr.Zero); return;
                    case "resize": case "window.resize": ResizeWindow(value); return;
                    case "minimize": case "window.minimize": WindowState = FormWindowState.Minimized; return;
                    case "maximize": case "window.maximize": WindowState = WindowState == FormWindowState.Maximized ? FormWindowState.Normal : FormWindowState.Maximized; return;
                    case "close": case "window.close": HideToTray(); return;
                    default: WriteCommand(action, value, extra); return;
                }
            }
            catch (Exception ex) { Program.Log("Message rejected: " + ex.Message); }
        }
        string Field(Dictionary<string, object> map, string key)
        {
            object value;
            if (!map.TryGetValue(key, out value) || value == null) return "";
            return value is string ? (string)value : value is Dictionary<string, object> || value is object[] ? json.Serialize(value) : Convert.ToString(value, CultureInfo.InvariantCulture);
        }
        void ResizeWindow(string direction)
        {
            var edges = new Dictionary<string, int> { { "w", 10 }, { "e", 11 }, { "n", 12 }, { "nw", 13 }, { "ne", 14 }, { "s", 15 }, { "sw", 16 }, { "se", 17 } };
            int edge;
            if (WindowState == FormWindowState.Normal && edges.TryGetValue(direction, out edge))
            { Native.ReleaseCapture(); Native.SendMessage(Handle, 0x00A1, new IntPtr(edge), IntPtr.Zero); }
        }
        void Dialog(string action, string value)
        {
            if (dialogBusy) return;
            dialogBusy = true;
            try
            {
                if (action == "dialog.addFolder" || action == "dialog.outDir")
                {
                    using (var dialog = new FolderBrowserDialog { Description = action == "dialog.addFolder" ? "选择曲库文件夹" : "选择 MIDI 导出目录", ShowNewFolderButton = true })
                    {
                        if (Directory.Exists(value)) dialog.SelectedPath = value;
                        if (dialog.ShowDialog(this) == DialogResult.OK) WriteCommand(action == "dialog.addFolder" ? "library.addFolder" : "midi.outDir", dialog.SelectedPath, "");
                    }
                    return;
                }
                if (action == "dialog.encryption")
                {
                    using (var dialog = new SaveFileDialog { Title = "导出加密曲谱", Filter = "Domiso 加密曲谱 (*.dms)|*.dms", DefaultExt = "dms", AddExtension = true, OverwritePrompt = true, RestoreDirectory = true })
                    {
                        SetInitial(dialog, value);
                        if (dialog.ShowDialog(this) == DialogResult.OK) WriteCommand("encryption.export", dialog.FileName, "");
                    }
                    return;
                }
                if (action != "dialog.openFile" && action != "dialog.addFiles" && action != "dialog.midiFile") return;
                bool midi = action == "dialog.midiFile";
                using (var dialog = new OpenFileDialog { Title = midi ? "选择 MIDI 文件" : "选择曲谱", Filter = midi ? "MIDI 文件 (*.mid;*.midi)|*.mid;*.midi" : "曲谱 (*.mid;*.midi;*.txt;*.dms)|*.mid;*.midi;*.txt;*.dms|MIDI 文件 (*.mid;*.midi)|*.mid;*.midi|文本曲谱 (*.txt)|*.txt|加密曲谱 (*.dms)|*.dms", Multiselect = action == "dialog.addFiles", CheckFileExists = true, RestoreDirectory = true })
                {
                    SetInitial(dialog, value);
                    if (dialog.ShowDialog(this) == DialogResult.OK)
                        WriteCommand(midi ? "midi.file" : action == "dialog.addFiles" ? "library.addFiles" : "loadFile", string.Join("\n", dialog.FileNames), "");
                }
            }
            catch (Exception e) { Program.Log("Dialog failed: " + e.Message); }
            finally { dialogBusy = false; }
        }
        static void SetInitial(FileDialog dialog, string value)
        {
            if (string.IsNullOrWhiteSpace(value)) return;
            if (Directory.Exists(value)) dialog.InitialDirectory = value;
            else
            {
                dialog.FileName = Path.GetFileName(value);
                var directory = Path.GetDirectoryName(value);
                if (!string.IsNullOrEmpty(directory) && Directory.Exists(directory)) dialog.InitialDirectory = directory;
            }
        }
        void WriteCommand(string action, string value, string extra)
        {
            long id = Interlocked.Increment(ref sequence);
            string path = Path.Combine(commands, id.ToString("D20", CultureInfo.InvariantCulture) + "_" + Process.GetCurrentProcess().Id + ".cmd");
            var text = "action\t" + Encode(action) + "\nvalue\t" + Encode(value) + "\nextra\t" + Encode(extra) + "\n";
            AtomicWrite(path, text);
        }
        static string Encode(string value) { return Convert.ToBase64String(Encoding.UTF8.GetBytes(value ?? "")); }
        static void AtomicWrite(string path, string content)
        {
            Directory.CreateDirectory(Path.GetDirectoryName(path));
            var temporary = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
            try
            {
                File.WriteAllText(temporary, content, new UTF8Encoding(false));
                if (File.Exists(path)) File.Replace(temporary, path, null);
                else File.Move(temporary, path);
            }
            finally { if (File.Exists(temporary)) File.Delete(temporary); }
        }
        async void Tick(object sender, EventArgs e)
        {
            if (tickBusy || ending) return;
            tickBusy = true;
            try
            {
                if (parent.HasExited || File.Exists(Path.Combine(options.Bridge, "shutdown"))) { Shutdown(); return; }
                if (ready) SendState();
                if (ready && options.Test && !testBusy) await RunTestRequest();
            }
            catch (Exception ex) { Program.Log("Tick error: " + ex.Message); }
            finally { tickBusy = false; }
        }
        void SendState()
        {
            string path = Path.Combine(options.Bridge, "state.json");
            try
            {
                if (!File.Exists(path) || new FileInfo(path).Length > 8 * 1024 * 1024) return;
                string state;
                using (var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
                using (var reader = new StreamReader(file, Encoding.UTF8, true)) state = reader.ReadToEnd();
                if (state == lastState || string.IsNullOrWhiteSpace(state)) return;
                json.DeserializeObject(state); // Incomplete producer writes never replace the previous good state.
                web.CoreWebView2.PostWebMessageAsJson(state);
                lastState = state;
            }
            catch (IOException) { }
            catch (ArgumentException) { }
            catch (InvalidOperationException) { }
        }
        async Task RunTestRequest()
        {
            string directory = Path.Combine(options.Bridge, "test-requests");
            if (!Directory.Exists(directory)) return;
            var requestPath = Directory.GetFiles(directory, "*.json").OrderBy(p => p, StringComparer.Ordinal).FirstOrDefault();
            if (requestPath == null) return;
            testBusy = true;
            string id = Path.GetFileNameWithoutExtension(requestPath);
            string claimed = requestPath + ".running";
            try
            {
                File.Move(requestPath, claimed);
                var request = json.DeserializeObject(File.ReadAllText(claimed, Encoding.UTF8)) as Dictionary<string, object>;
                string action = Field(request, "action"), value = Field(request, "value");
                object result;
                if (action == "script") result = await web.CoreWebView2.ExecuteScriptAsync(value);
                else if (action == "capture") { await CapturePage(value); result = Path.GetFullPath(value); }
                else if (action == "show") { Show(); result = true; }
                else if (action == "close") { result = true; Shutdown(); }
                else throw new ArgumentException("Unknown test action.");
                AtomicWrite(Path.Combine(options.Bridge, "test-results", id + ".json"), json.Serialize(new { ok = true, result = result }));
            }
            catch (Exception ex) { AtomicWrite(Path.Combine(options.Bridge, "test-results", id + ".json"), json.Serialize(new { ok = false, error = ex.Message })); }
            finally { if (File.Exists(claimed)) File.Delete(claimed); testBusy = false; }
        }
        async Task CapturePage(string path)
        {
            path = Path.GetFullPath(path);
            Directory.CreateDirectory(Path.GetDirectoryName(path));
            using (var file = new FileStream(path, FileMode.Create, FileAccess.Write, FileShare.Read))
                await web.CoreWebView2.CapturePreviewAsync(CoreWebView2CapturePreviewImageFormat.Png, file);
        }
        void HideToTray() { WriteCommand("close", "", ""); Hide(); }
        void OnHostClosing(object sender, FormClosingEventArgs e)
        {
            if (!ending && e.CloseReason == CloseReason.UserClosing) { e.Cancel = true; HideToTray(); }
        }
        void Shutdown() { if (ending) return; ending = true; timer.Stop(); Close(); }
        protected override void Dispose(bool disposing)
        {
            if (disposing)
            {
                ending = true;
                timer.Dispose();
                web.Dispose();
                parent.Dispose();
                try { File.Delete(Path.Combine(options.Bridge, "window.txt")); File.Delete(Path.Combine(options.Bridge, "host-ready.json")); } catch { }
            }
            base.Dispose(disposing);
        }
        const string ResizeScript = @"document.addEventListener('DOMContentLoaded',()=>{
 const directions=['n','s','e','w','ne','nw','se','sw'];
 for(const d of directions){const el=document.createElement('div');el.dataset.domisoResize=d;
 let s='position:fixed;z-index:2147483647;touch-action:none;';
 s+=d.includes('n')?'top:0;':d.includes('s')?'bottom:0;':'top:8px;bottom:8px;';
 s+=d.includes('e')?'right:0;':d.includes('w')?'left:0;':'left:8px;right:8px;';
 s+=d.length===2?'width:8px;height:8px;':(d==='n'||d==='s'?'height:5px;':'width:5px;');
 el.style.cssText=s+'cursor:'+d+'-resize';el.addEventListener('pointerdown',e=>{e.preventDefault();chrome.webview.postMessage({action:'window.resize',value:d});});document.body.appendChild(el);}
});";
    }

    internal static class Native
    {
        // The OS closes this handle when the host exits, including abnormal exits.
        // The job contains only this new host and its own WebView descendants.
        static IntPtr lifetimeJob;
        internal static bool OwnedProcessTree { get { return lifetimeJob != IntPtr.Zero; } }
        internal static void BindOwnedProcessTree()
        {
            var job = CreateJobObject(IntPtr.Zero, null);
            if (job == IntPtr.Zero) throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
            var limits = new JOB_LIMITS();
            limits.Basic.LimitFlags = 0x2000; // JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
            if (!SetInformationJobObject(job, 9, ref limits, Marshal.SizeOf(typeof(JOB_LIMITS))) || !AssignProcessToJobObject(job, new IntPtr(-1)))
            {
                int error = Marshal.GetLastWin32Error();
                CloseHandle(job);
                throw new System.ComponentModel.Win32Exception(error, "Cannot own the UI process tree.");
            }
            lifetimeJob = job;
        }
        [StructLayout(LayoutKind.Sequential)] internal struct JOB_BASIC { public long ProcessTime, JobTime; public uint LimitFlags; public UIntPtr MinimumWorkingSet, MaximumWorkingSet; public uint ActiveProcessLimit; public UIntPtr Affinity; public uint Priority, Scheduling; }
        [StructLayout(LayoutKind.Sequential)] internal struct IO_COUNTERS { public ulong ReadOperations, WriteOperations, OtherOperations, ReadBytes, WriteBytes, OtherBytes; }
        [StructLayout(LayoutKind.Sequential)] internal struct JOB_LIMITS { public JOB_BASIC Basic; public IO_COUNTERS IO; public UIntPtr ProcessMemory, JobMemory, PeakProcessMemory, PeakJobMemory; }
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] internal static extern IntPtr CreateJobObject(IntPtr attributes, string name);
        [DllImport("kernel32.dll", SetLastError = true)] internal static extern bool SetInformationJobObject(IntPtr job, int kind, ref JOB_LIMITS limits, int length);
        [DllImport("kernel32.dll", SetLastError = true)] internal static extern bool AssignProcessToJobObject(IntPtr job, IntPtr process);
        [DllImport("kernel32.dll")] internal static extern bool CloseHandle(IntPtr handle);
        [StructLayout(LayoutKind.Sequential)] internal struct POINT { public int x, y; public POINT(int a, int b) { x = a; y = b; } }
        [StructLayout(LayoutKind.Sequential)] internal struct MINMAXINFO { public POINT ptReserved, ptMaxSize, ptMaxPosition, ptMinTrackSize, ptMaxTrackSize; }
        [DllImport("user32.dll")] internal static extern bool SetProcessDpiAwarenessContext(IntPtr context);
        [DllImport("user32.dll")] internal static extern bool SetProcessDPIAware();
        [DllImport("user32.dll")] internal static extern uint GetDpiForWindow(IntPtr hwnd);
        [DllImport("user32.dll")] internal static extern bool ReleaseCapture();
        [DllImport("user32.dll")] internal static extern IntPtr SendMessage(IntPtr hwnd, int message, IntPtr wparam, IntPtr lparam);
        [DllImport("dwmapi.dll")] internal static extern int DwmSetWindowAttribute(IntPtr hwnd, int attribute, ref int value, int size);
    }
}
