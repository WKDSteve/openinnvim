// uninstall.exe: removes OpenInNvim (per user). Started from Settings > Apps or by double click.
//
//   uninstall.exe                a confirmation window
//   uninstall.exe /S             silent; the config file is kept
//   /REMOVECONFIG                also delete open-in-nvim.ini        /LOG=<file>
//
// A program cannot delete the file it runs from, but it can rename it: as its last step the uninstaller
// moves itself to %TEMP% as OpenInNvim-uninstall-<id>.old, where Windows' own clean-up finds it. It
// starts no other process.
// What goes: the menu entries, the three default-app ProgIDs, the "Apps" entry and the files named in
// install.manifest.txt (plain file names only, never a recursive delete). The folder goes only when it
// ends up empty. C# 5, ASCII only.

using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Windows.Forms;

namespace OpenInNvimSetup
{
    internal sealed class UninstallSummary
    {
        public int Entries;
        public int DefaultApp;
        public int FilesDeleted;
        public bool ConfigKept;
        public bool FolderRemoved;
        public List<string> Leftovers = new List<string>();
    }

    internal static class Uninstaller
    {
        public static UninstallSummary Remove(Args a, string self, string dir, bool removeConfig)
        {
            UninstallSummary s = new UninstallSummary();
            s.Entries = Reg.RemoveContextEntries(a.Keys);
            s.DefaultApp = Reg.RemoveDefaultApp(a.Keys);
            Reg.RemoveUninstallKey(a.Keys);
            Shell.AssocChanged(a.Keys);

            if (Fs.IsRepository(dir))
            {
                Log.Line("the folder is a repository, files are left alone: " + dir);
                return s;
            }

            // Plain file names only: the manifest is a file in a folder anybody can write to.
            List<string> names = new List<string>(Product.Files);
            string manifest = Path.Combine(dir, Product.ManifestName);
            if (File.Exists(manifest))
            {
                foreach (string line in File.ReadAllLines(manifest))
                {
                    string n = line.Trim();
                    if (n.Length > 0 && n == Path.GetFileName(n) && !names.Contains(n)) { names.Add(n); }
                }
            }
            else if (!File.Exists(Path.Combine(dir, Product.ExeName)))
            {
                Log.Line("no manifest and no launcher in " + dir + ": nothing deleted");
                return s;
            }
            if (!names.Contains(Product.ConfigName)) { names.Add(Product.ConfigName); }

            foreach (string n in names)
            {
                string target = Path.Combine(dir, n);
                bool isConfig = n.EndsWith(".ini", StringComparison.OrdinalIgnoreCase);
                if (!File.Exists(target)) { continue; }
                if (string.Equals(target, self, StringComparison.OrdinalIgnoreCase)) { continue; }
                if (isConfig && !removeConfig) { s.ConfigKept = true; Log.Line("config kept: " + target); continue; }
                if (Fs.TryDelete(target)) { s.FilesDeleted++; Log.Line("deleted " + target); }
                else { s.Leftovers.Add(target); Log.Line("could not delete " + target); }
            }
            Fs.TryDelete(manifest);
            Fs.RemoveLeftovers(dir);
            MoveSelfAway(s, self, dir);

            try
            {
                if (Directory.Exists(dir) && Directory.GetFileSystemEntries(dir).Length == 0)
                {
                    Directory.Delete(dir, false);
                    s.FolderRemoved = true;
                    Log.Line("removed empty folder " + dir);
                }
            }
            catch (Exception ex) { Log.Line("folder not removed: " + ex.Message); }
            return s;
        }

        // Only if this program is one of the files of the folder. A rename works on a running program; across
        // drives it would be a copy followed by a delete that cannot work, so then the file stays.
        private static void MoveSelfAway(UninstallSummary s, string self, string dir)
        {
            if (!string.Equals(Path.GetDirectoryName(self), dir, StringComparison.OrdinalIgnoreCase)) { return; }
            string aside = Path.Combine(Path.GetTempPath(), "OpenInNvim-uninstall-" + Guid.NewGuid().ToString("N") + ".old");
            try
            {
                if (!string.Equals(Path.GetPathRoot(self), Path.GetPathRoot(aside), StringComparison.OrdinalIgnoreCase))
                {
                    throw new IOException("%TEMP% is on another drive");
                }
                File.Move(self, aside);
                s.FilesDeleted++;
                Log.Line("moved " + self + " to " + aside);
            }
            catch (Exception ex)
            {
                s.Leftovers.Add(self);
                Log.Line("could not move " + self + " away: " + ex.Message);
            }
        }
    }

    internal sealed class ConfirmForm : Form
    {
        private readonly CheckBox config = new CheckBox();
        public bool RemoveConfig { get { return config.Checked; } }

        public ConfirmForm(string dir)
        {
            Text = Product.Name + " - Uninstall";
            FormBorderStyle = FormBorderStyle.FixedDialog;
            MaximizeBox = false;
            MinimizeBox = false;
            StartPosition = FormStartPosition.CenterScreen;
            ClientSize = new Size(480, 170);
            Font = SystemFonts.MessageBoxFont;

            Label text = new Label();
            text.Text = "Remove OpenInNvim from this computer?\r\n\r\nThe Explorer menu entries, the default-app entries and the files in\r\n" + dir + "\r\nare removed.";
            text.SetBounds(16, 14, 448, 80);
            Controls.Add(text);
            config.Text = "Also delete my settings (" + Product.ConfigName + ")";
            config.SetBounds(16, 100, 448, 22);
            Controls.Add(config);
            Button ok = new Button();
            ok.Text = "Uninstall";
            ok.SetBounds(292, 128, 84, 30);
            ok.DialogResult = DialogResult.OK;
            Controls.Add(ok);
            Button cancel = new Button();
            cancel.Text = "Cancel";
            cancel.SetBounds(384, 128, 80, 30);
            cancel.DialogResult = DialogResult.Cancel;
            Controls.Add(cancel);
            AcceptButton = ok;
            CancelButton = cancel;
        }
    }

    internal static class UninstallProgram
    {
        [STAThread]
        private static int Main(string[] argv)
        {
            Args a = Args.Parse(argv);
            Log.Open(a.LogFile);
            try
            {
                string self = Process.GetCurrentProcess().MainModule.FileName;
                string dir = !string.IsNullOrEmpty(a.Dir) ? Fs.Normalize(a.Dir) : Path.GetDirectoryName(self);
                return Run(a, self, dir);
            }
            catch (Exception ex)
            {
                Log.Line("failed: " + ex);
                if (!a.Silent) { MessageBox.Show(ex.Message, Product.Name + " - Uninstall failed", MessageBoxButtons.OK, MessageBoxIcon.Error); }
                return 1;
            }
        }

        // Ask (unless silent), remove, report.
        private static int Run(Args a, string self, string dir)
        {
            bool removeConfig = a.RemoveConfig;
            if (!a.Silent)
            {
                Application.EnableVisualStyles();
                Application.SetCompatibleTextRenderingDefault(false);
                using (ConfirmForm f = new ConfirmForm(dir))
                {
                    if (f.ShowDialog() != DialogResult.OK) { return 2; }
                    removeConfig = removeConfig || f.RemoveConfig;
                }
            }
            // The folder cannot go while it is the current directory of this process (double click).
            Environment.CurrentDirectory = Path.GetTempPath();
            UninstallSummary s = Uninstaller.Remove(a, self, dir, removeConfig);

            if (!a.Silent)
            {
                string msg = "OpenInNvim was removed.";
                if (s.ConfigKept) { msg += "\r\nYour settings (" + Product.ConfigName + ") were kept in " + dir + "."; }
                if (s.Leftovers.Count > 0) { msg += "\r\n\r\nCould not delete (still in use?):\r\n" + string.Join("\r\n", s.Leftovers.ToArray()); }
                MessageBox.Show(msg, Product.Name, MessageBoxButtons.OK, s.Leftovers.Count > 0 ? MessageBoxIcon.Warning : MessageBoxIcon.Information);
            }
            return s.Leftovers.Count > 0 ? 1 : 0;
        }
    }
}
