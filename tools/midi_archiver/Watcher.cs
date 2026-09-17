using System;
using System.IO;
using System.Collections.Concurrent;
using System.Collections.Generic;

namespace LyrioMidiArchive {
    public sealed class Watcher : IDisposable {
        sealed class Pending { public long Size = -1; public DateTime Changed; public DateTime Stable; public DateTime Added = DateTime.UtcNow; }
        readonly ConcurrentQueue<string> incoming = new ConcurrentQueue<string>();
        readonly Dictionary<string, Pending> pending = new Dictionary<string, Pending>(StringComparer.OrdinalIgnoreCase);
        readonly FileSystemWatcher watcher;
        readonly string destination;
        volatile bool enabled;
        volatile bool rescan;
        public bool Enabled { get { return enabled; } }
        public int Waiting { get { return pending.Count; } }
        public int Moved { get; private set; }
        public string Last { get; private set; }
        public Watcher(string source, string target) {
            source = Path.GetFullPath(source); destination = Path.GetFullPath(target);
            if (String.Equals(source.TrimEnd('\\'), destination.TrimEnd('\\'), StringComparison.OrdinalIgnoreCase)) throw new ArgumentException("Source and target must differ.");
            watcher = new FileSystemWatcher(source);
            watcher.IncludeSubdirectories = false;
            watcher.NotifyFilter = NotifyFilters.FileName | NotifyFilters.Size | NotifyFilters.LastWrite;
            watcher.Created += Changed; watcher.Changed += Changed;
            watcher.Renamed += delegate(object s, RenamedEventArgs e) { Enqueue(e.FullPath); };
            watcher.Error += delegate { rescan = true; };
            Last = "尚未归档";
        }
        static bool IsMidi(string path) { string ext = Path.GetExtension(path); return ext.Equals(".mid", StringComparison.OrdinalIgnoreCase) || ext.Equals(".midi", StringComparison.OrdinalIgnoreCase); }
        void Changed(object sender, FileSystemEventArgs e) { Enqueue(e.FullPath); }
        void Enqueue(string path) { if (enabled && IsMidi(path)) incoming.Enqueue(path); }
        public void Enable(bool value) {
            enabled = value; watcher.EnableRaisingEvents = value;
            if (value) { rescan = true; }
            else { pending.Clear(); string item; while (incoming.TryDequeue(out item)) {} rescan = false; }
        }
        public string[] Tick() {
            var notices = new List<string>();
            if (!enabled) return notices.ToArray();
            if (rescan) {
                rescan = false;
                try { foreach (string file in Directory.GetFiles(watcher.Path)) Enqueue(file); }
                catch (Exception ex) { notices.Add("检查下载目录失败：" + ex.Message); }
            }
            string path;
            while (incoming.TryDequeue(out path)) if (!pending.ContainsKey(path)) pending.Add(path, new Pending());
            foreach (string file in new List<string>(pending.Keys)) {
                Pending p = pending[file];
                try {
                    if (!File.Exists(file)) { pending.Remove(file); continue; }
                    var info = new FileInfo(file);
                    if ((info.Attributes & FileAttributes.ReparsePoint) != 0) { pending.Remove(file); continue; }
                    if (info.Length != p.Size || info.LastWriteTimeUtc != p.Changed) {
                        p.Size = info.Length; p.Changed = info.LastWriteTimeUtc; p.Stable = DateTime.UtcNow; continue;
                    }
                    if ((DateTime.UtcNow - p.Stable).TotalSeconds < 3) continue;
                    // Deny writers through the move. Read/Delete sharing permits Windows to
                    // copy across volumes (Downloads C: to library D:) and remove the source.
                    using (var stream = new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete)) {
                        if (stream.Length < 14) { pending.Remove(file); notices.Add("跳过无效 MIDI：" + info.Name); continue; }
                        byte[] header = new byte[4]; stream.Read(header, 0, 4);
                        bool midi = header[0] == 77 && header[1] == 84 && header[2] == 104 && header[3] == 100;
                        bool riff = header[0] == 82 && header[1] == 73 && header[2] == 70 && header[3] == 70;
                        if (riff) { stream.Position = 8; stream.Read(header, 0, 4); riff = header[0] == 82 && header[1] == 77 && header[2] == 73 && header[3] == 68; }
                        if (!midi && !riff) { pending.Remove(file); notices.Add("跳过无效 MIDI：" + info.Name); continue; }
                        Directory.CreateDirectory(destination);
                        string target = Path.Combine(destination, info.Name);
                        for (int n = 1; ; n++) {
                            try { File.Move(file, target); break; }
                            catch (IOException) { if (!File.Exists(target)) throw; target = Path.Combine(destination, Path.GetFileNameWithoutExtension(file) + " (" + n + ")" + info.Extension); }
                        }
                        Last = Path.GetFileName(target); Moved++;
                        notices.Add("已归档：" + Last);
                    }
                    pending.Remove(file);
                }
                catch (IOException) { if ((DateTime.UtcNow - p.Added).TotalMinutes > 30) { pending.Remove(file); notices.Add("文件持续占用，暂停重试：" + Path.GetFileName(file)); } }
                catch (Exception ex) { pending.Remove(file); notices.Add("归档失败：" + Path.GetFileName(file) + " · " + ex.Message); }
            }
            return notices.ToArray();
        }
        public void Dispose() { enabled = false; watcher.Dispose(); }
    }
}
