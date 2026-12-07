using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;
using System.Text;
using System.Threading.Tasks;
using System.Windows.Forms;
using Microsoft.Win32;

[assembly: AssemblyTitle("IRIS Link Setup")]
[assembly: AssemblyDescription("IRIS Link Windows Collector & Companion Sync Setup Wizard")]
[assembly: AssemblyCompany("IRIS Link")]
[assembly: AssemblyProduct("IRIS Link")]
[assembly: AssemblyVersion("0.5.1.0")]
[assembly: AssemblyFileVersion("0.5.1.0")]

namespace IrisLinkInstaller
{
    internal static class Program
    {
        [STAThread]
        private static void Main(string[] args)
        {
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);

            bool uninstallMode = false;
            bool silentMode = false;
            foreach (string arg in args)
            {
                if (string.Equals(arg, "--uninstall", StringComparison.OrdinalIgnoreCase) ||
                    string.Equals(arg, "/uninstall", StringComparison.OrdinalIgnoreCase))
                {
                    uninstallMode = true;
                }
                else if (string.Equals(arg, "--silent", StringComparison.OrdinalIgnoreCase) ||
                         string.Equals(arg, "/S", StringComparison.OrdinalIgnoreCase))
                {
                    silentMode = true;
                }
            }

            if (uninstallMode)
            {
                if (silentMode)
                {
                    InstallerEngine.RunUninstall(false);
                    return;
                }
                Application.Run(new UninstallForm());
                return;
            }

            Application.Run(new SetupWizardForm());
        }
    }

    internal static class InstallerTheme
    {
        public static readonly Color Canvas = Color.FromArgb(10, 12, 16);
        public static readonly Color Surface = Color.FromArgb(22, 26, 36);
        public static readonly Color Elevated = Color.FromArgb(29, 34, 48);
        public static readonly Color Border = Color.FromArgb(34, 40, 54);
        public static readonly Color Primary = Color.FromArgb(10, 89, 247);
        public static readonly Color Aqua = Color.FromArgb(50, 197, 255);
        public static readonly Color Success = Color.FromArgb(52, 211, 153);
        public static readonly Color InkPrimary = Color.FromArgb(242, 245, 250);
        public static readonly Color InkSecondary = Color.FromArgb(163, 174, 191);
        public static readonly Color InkMuted = Color.FromArgb(131, 144, 166);
    }

    internal static class ShortcutHelper
    {
        [ComImport]
        [Guid("00021401-0000-0000-C000-000000000046")]
        private class ShellLink { }

        [ComImport]
        [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        [Guid("000214F9-0000-0000-C000-000000000046")]
        private interface IShellLinkW
        {
            void GetPath([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder pszFile, int cchMaxPath, IntPtr pfd, int fFlags);
            void GetIDList(out IntPtr ppidl);
            void SetIDList(IntPtr pidl);
            void GetDescription([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder pszName, int cchMaxName);
            void SetDescription([MarshalAs(UnmanagedType.LPWStr)] string pszName);
            void GetWorkingDirectory([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder pszDir, int cchMaxPath);
            void SetWorkingDirectory([MarshalAs(UnmanagedType.LPWStr)] string pszDir);
            void GetArguments([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder pszArgs, int cchMaxPath);
            void SetArguments([MarshalAs(UnmanagedType.LPWStr)] string pszArgs);
            void GetHotkey(out short pwHotkey);
            void SetHotkey(short wHotkey);
            void GetShowCmd(out int piShowCmd);
            void SetShowCmd(int iShowCmd);
            void GetIconLocation([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder pszIconPath, int cchIconPath, out int piIcon);
            void SetIconLocation([MarshalAs(UnmanagedType.LPWStr)] string pszIconPath, int iIcon);
            void SetRelativePath([MarshalAs(UnmanagedType.LPWStr)] string pszPathRel, int dwReserved);
            void Resolve(IntPtr hwnd, int fFlags);
            void SetPath([MarshalAs(UnmanagedType.LPWStr)] string pszFile);
        }

        public static void CreateShortcut(string shortcutPath, string targetPath, string workingDir, string arguments, string description, string iconPath)
        {
            string dir = Path.GetDirectoryName(shortcutPath);
            if (!string.IsNullOrEmpty(dir) && !Directory.Exists(dir))
            {
                Directory.CreateDirectory(dir);
            }

            var link = (IShellLinkW)new ShellLink();
            link.SetPath(targetPath);
            link.SetWorkingDirectory(workingDir);
            if (!string.IsNullOrEmpty(arguments))
            {
                link.SetArguments(arguments);
            }
            link.SetDescription(description);
            if (!string.IsNullOrEmpty(iconPath))
            {
                link.SetIconLocation(iconPath, 0);
            }

            var file = (IPersistFile)link;
            file.Save(shortcutPath, false);
        }
    }

    internal static class InstallerEngine
    {
        public const string AppVersion = "0.5.1";
        public const string AppName = "IRIS Link";
        public const string PayloadResourceName = "IRISLinkPayload.zip";
        private const string RegAppSubKey = @"Software\IRISLink";
        private const string RegRunSubKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
        private const string RegUninstallSubKey = @"Software\Microsoft\Windows\CurrentVersion\Uninstall\IRISLink";

        public static string DefaultInstallDir
        {
            get
            {
                string local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
                return Path.Combine(local, "Programs", "IRIS Link");
            }
        }

        public static void StopRunningProcesses()
        {
            string[] names = { "iris_link_wake", "iris_link" };
            foreach (string procName in names)
            {
                try
                {
                    foreach (Process p in Process.GetProcessesByName(procName))
                    {
                        try
                        {
                            p.CloseMainWindow();
                            if (!p.WaitForExit(1200))
                            {
                                p.Kill();
                                p.WaitForExit(1500);
                            }
                        }
                        catch { }
                        finally { p.Dispose(); }
                    }
                }
                catch { }
            }
        }

        public static void Install(
            string installDir,
            bool createDesktopShortcut,
            bool createStartMenuShortcuts,
            bool enableAutoStart,
            Action<int, string> onProgress)
        {
            onProgress(5, "Stopping existing IRIS Link services...");
            StopRunningProcesses();

            if (!Directory.Exists(installDir))
            {
                Directory.CreateDirectory(installDir);
            }

            Assembly asm = Assembly.GetExecutingAssembly();
            using (Stream payloadStream = asm.GetManifestResourceStream(PayloadResourceName))
            {
                if (payloadStream == null)
                {
                    throw new InvalidOperationException("Embedded installation archive not found.");
                }

                using (ZipArchive archive = new ZipArchive(payloadStream, ZipArchiveMode.Read))
                {
                    int total = Math.Max(1, archive.Entries.Count);
                    int idx = 0;
                    foreach (ZipArchiveEntry entry in archive.Entries)
                    {
                        idx++;
                        string rel = entry.FullName.Replace('/', Path.DirectorySeparatorChar);
                        string destPath = Path.GetFullPath(Path.Combine(installDir, rel));

                        if (!destPath.StartsWith(Path.GetFullPath(installDir), StringComparison.OrdinalIgnoreCase))
                        {
                            continue;
                        }

                        if (string.IsNullOrEmpty(entry.Name))
                        {
                            if (!Directory.Exists(destPath))
                            {
                                Directory.CreateDirectory(destPath);
                            }
                            continue;
                        }

                        string parent = Path.GetDirectoryName(destPath);
                        if (!string.IsNullOrEmpty(parent) && !Directory.Exists(parent))
                        {
                            Directory.CreateDirectory(parent);
                        }

                        int pct = 10 + (int)(idx * 72.0 / total);
                        onProgress(pct, "Installing " + entry.Name + "...");
                        entry.ExtractToFile(destPath, true);
                    }
                }
            }

            onProgress(86, "Creating Uninstaller...");
            string selfExe = Assembly.GetExecutingAssembly().Location;
            string uninstallerPath = Path.Combine(installDir, "Uninstall.exe");
            if (!string.Equals(Path.GetFullPath(selfExe), Path.GetFullPath(uninstallerPath), StringComparison.OrdinalIgnoreCase))
            {
                File.Copy(selfExe, uninstallerPath, true);
            }

            string mainExe = Path.Combine(installDir, "iris_link.exe");
            string wakeExe = Path.Combine(installDir, "iris_link_wake.exe");

            onProgress(92, "Configuring shortcuts and universal wiggle wake...");
            if (createDesktopShortcut)
            {
                string desktop = Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory);
                ShortcutHelper.CreateShortcut(
                    Path.Combine(desktop, "IRIS Link.lnk"),
                    mainExe,
                    installDir,
                    "",
                    "IRIS Link - Windows Capture & Mobile Sync",
                    mainExe);
            }

            if (createStartMenuShortcuts)
            {
                string startMenu = Path.Combine(
                    Environment.GetFolderPath(Environment.SpecialFolder.Programs),
                    "IRIS Link");
                if (!Directory.Exists(startMenu))
                {
                    Directory.CreateDirectory(startMenu);
                }

                ShortcutHelper.CreateShortcut(
                    Path.Combine(startMenu, "IRIS Link.lnk"),
                    mainExe,
                    installDir,
                    "",
                    "Launch IRIS Link Studio",
                    mainExe);

                ShortcutHelper.CreateShortcut(
                    Path.Combine(startMenu, "Uninstall IRIS Link.lnk"),
                    uninstallerPath,
                    installDir,
                    "--uninstall",
                    "Uninstall IRIS Link",
                    uninstallerPath);
            }

            onProgress(96, "Registering Windows installation metadata...");
            using (RegistryKey key = Registry.CurrentUser.CreateSubKey(RegAppSubKey))
            {
                if (key != null)
                {
                    key.SetValue("InstallDir", installDir, RegistryValueKind.String);
                    key.SetValue("AppPath", mainExe, RegistryValueKind.String);
                    key.SetValue("WakeEnabled", 1, RegistryValueKind.DWord);
                    key.SetValue("WakeAutoStart", enableAutoStart ? 1 : 0, RegistryValueKind.DWord);
                    key.SetValue("HideOnClose", 1, RegistryValueKind.DWord);
                }
            }

            using (RegistryKey runKey = Registry.CurrentUser.CreateSubKey(RegRunSubKey))
            {
                if (runKey != null)
                {
                    if (enableAutoStart && File.Exists(wakeExe))
                    {
                        runKey.SetValue("IRISLinkWake", "\"" + wakeExe + "\"", RegistryValueKind.String);
                    }
                    else
                    {
                        runKey.DeleteValue("IRISLinkWake", false);
                    }
                }
            }

            long totalKb = CalculateDirectorySizeKb(installDir);
            using (RegistryKey uninstKey = Registry.CurrentUser.CreateSubKey(RegUninstallSubKey))
            {
                if (uninstKey != null)
                {
                    uninstKey.SetValue("DisplayName", AppName, RegistryValueKind.String);
                    uninstKey.SetValue("DisplayVersion", AppVersion, RegistryValueKind.String);
                    uninstKey.SetValue("Publisher", "IRIS Link", RegistryValueKind.String);
                    uninstKey.SetValue("DisplayIcon", mainExe, RegistryValueKind.String);
                    uninstKey.SetValue("InstallLocation", installDir, RegistryValueKind.String);
                    uninstKey.SetValue("UninstallString", "\"" + uninstallerPath + "\" --uninstall", RegistryValueKind.String);
                    uninstKey.SetValue("EstimatedSize", (int)Math.Max(1, totalKb), RegistryValueKind.DWord);
                    uninstKey.SetValue("NoModify", 1, RegistryValueKind.DWord);
                    uninstKey.SetValue("NoRepair", 1, RegistryValueKind.DWord);
                }
            }

            onProgress(100, "Installation complete.");
        }

        public static void RunUninstall(bool removeLocalData)
        {
            StopRunningProcesses();

            string installDir = null;
            using (RegistryKey key = Registry.CurrentUser.OpenSubKey(RegAppSubKey))
            {
                if (key != null)
                {
                    installDir = key.GetValue("InstallDir") as string;
                }
            }
            if (string.IsNullOrEmpty(installDir))
            {
                installDir = AppDomain.CurrentDomain.BaseDirectory.TrimEnd(Path.DirectorySeparatorChar);
            }

            try
            {
                string desktopShortcut = Path.Combine(
                    Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory),
                    "IRIS Link.lnk");
                if (File.Exists(desktopShortcut)) File.Delete(desktopShortcut);

                string startMenuDir = Path.Combine(
                    Environment.GetFolderPath(Environment.SpecialFolder.Programs),
                    "IRIS Link");
                if (Directory.Exists(startMenuDir)) Directory.Delete(startMenuDir, true);
            }
            catch { }

            try
            {
                using (RegistryKey runKey = Registry.CurrentUser.OpenSubKey(RegRunSubKey, true))
                {
                    if (runKey != null) runKey.DeleteValue("IRISLinkWake", false);
                }
                Registry.CurrentUser.DeleteSubKeyTree(RegUninstallSubKey, false);
                Registry.CurrentUser.DeleteSubKeyTree(RegAppSubKey, false);
            }
            catch { }

            if (removeLocalData)
            {
                try
                {
                    string dataDir = Path.Combine(
                        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                        "iris_link");
                    if (Directory.Exists(dataDir)) Directory.Delete(dataDir, true);
                }
                catch { }
            }

            if (!string.IsNullOrEmpty(installDir) && Directory.Exists(installDir))
            {
                try
                {
                    foreach (string f in Directory.GetFiles(installDir))
                    {
                        if (!string.Equals(Path.GetFileName(f), "Uninstall.exe", StringComparison.OrdinalIgnoreCase))
                        {
                            File.Delete(f);
                        }
                    }
                    string dataSub = Path.Combine(installDir, "data");
                    if (Directory.Exists(dataSub)) Directory.Delete(dataSub, true);

                    // Schedule removal of Uninstall.exe and installDir right after exit.
                    ProcessStartInfo psi = new ProcessStartInfo
                    {
                        FileName = "cmd.exe",
                        Arguments = "/c ping 127.0.0.1 -n 3 >nul & rmdir /s /q \"" + installDir + "\"",
                        WindowStyle = ProcessWindowStyle.Hidden,
                        CreateNoWindow = true,
                        UseShellExecute = false
                    };
                    Process.Start(psi);
                }
                catch { }
            }
        }

        private static long CalculateDirectorySizeKb(string dir)
        {
            long bytes = 0;
            try
            {
                foreach (string file in Directory.GetFiles(dir, "*", SearchOption.AllDirectories))
                {
                    bytes += new FileInfo(file).Length;
                }
            }
            catch { }
            return bytes / 1024;
        }
    }

    internal sealed class SetupWizardForm : Form
    {
        private int _step = 0;
        private string _installDir = InstallerEngine.DefaultInstallDir;

        private Panel _contentPanel;
        private Button _backBtn;
        private Button _nextBtn;
        private Button _cancelBtn;

        private TextBox _pathBox;
        private CheckBox _chkDesktop;
        private CheckBox _chkStartMenu;
        private CheckBox _chkAutoStart;
        private CheckBox _chkLaunchApp;

        private ProgressBar _progressBar;
        private Label _progressStatus;
        private bool _installing = false;

        public SetupWizardForm()
        {
            Text = "IRIS Link Setup Wizard (v" + InstallerEngine.AppVersion + ")";
            ClientSize = new Size(640, 440);
            FormBorderStyle = FormBorderStyle.FixedDialog;
            MaximizeBox = false;
            StartPosition = FormStartPosition.CenterScreen;
            BackColor = InstallerTheme.Canvas;
            ForeColor = InstallerTheme.InkPrimary;
            Font = new Font("Segoe UI", 9.5f);
            try { Icon = Icon.ExtractAssociatedIcon(Assembly.GetExecutingAssembly().Location); } catch { }

            BuildShell();
            RenderStep();
        }

        private void BuildShell()
        {
            Panel header = new Panel
            {
                Dock = DockStyle.Top,
                Height = 76,
                BackColor = InstallerTheme.Surface
            };
            header.Paint += (s, e) =>
            {
                using (Pen p = new Pen(InstallerTheme.Border))
                    e.Graphics.DrawLine(p, 0, header.Height - 1, header.Width, header.Height - 1);

                using (LinearGradientBrush b = new LinearGradientBrush(
                    new Rectangle(20, 18, 40, 40),
                    InstallerTheme.Primary,
                    InstallerTheme.Aqua,
                    45f))
                {
                    e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
                    e.Graphics.FillRectangle(b, 20, 18, 40, 40);
                }
            };

            Label titleLbl = new Label
            {
                Text = "IRIS LINK",
                Font = new Font("Segoe UI", 13f, FontStyle.Bold),
                ForeColor = InstallerTheme.InkPrimary,
                Location = new Point(74, 16),
                AutoSize = true
            };
            Label subLbl = new Label
            {
                Text = "Windows Studio Collector & Universal Wiggle OCR  ·  v" + InstallerEngine.AppVersion,
                Font = new Font("Segoe UI", 9f),
                ForeColor = InstallerTheme.InkSecondary,
                Location = new Point(74, 41),
                AutoSize = true
            };
            header.Controls.Add(titleLbl);
            header.Controls.Add(subLbl);

            Panel footer = new Panel
            {
                Dock = DockStyle.Bottom,
                Height = 62,
                BackColor = InstallerTheme.Surface
            };
            footer.Paint += (s, e) =>
            {
                using (Pen p = new Pen(InstallerTheme.Border))
                    e.Graphics.DrawLine(p, 0, 0, footer.Width, 0);
            };

            _backBtn = MakeButton("Back", false);
            _backBtn.Location = new Point(340, 14);
            _backBtn.Click += (s, e) => { if (_step > 0 && !_installing) { _step--; RenderStep(); } };

            _nextBtn = MakeButton("Next", true);
            _nextBtn.Location = new Point(436, 14);
            _nextBtn.Click += OnNextClicked;

            _cancelBtn = MakeButton("Cancel", false);
            _cancelBtn.Location = new Point(532, 14);
            _cancelBtn.Click += (s, e) => { if (!_installing) Close(); };

            footer.Controls.Add(_backBtn);
            footer.Controls.Add(_nextBtn);
            footer.Controls.Add(_cancelBtn);

            _contentPanel = new Panel
            {
                Dock = DockStyle.Fill,
                Padding = new Padding(26, 22, 26, 18),
                BackColor = InstallerTheme.Canvas
            };

            Controls.Add(_contentPanel);
            Controls.Add(footer);
            Controls.Add(header);
        }

        private Button MakeButton(string text, bool primary)
        {
            Button btn = new Button
            {
                Text = text,
                Size = new Size(88, 34),
                FlatStyle = FlatStyle.Flat,
                BackColor = primary ? InstallerTheme.Primary : InstallerTheme.Elevated,
                ForeColor = InstallerTheme.InkPrimary,
                Font = new Font("Segoe UI", 9.5f, FontStyle.Bold),
                Cursor = Cursors.Hand
            };
            btn.FlatAppearance.BorderColor = primary ? InstallerTheme.Primary : InstallerTheme.Border;
            btn.FlatAppearance.BorderSize = 1;
            return btn;
        }

        private void RenderStep()
        {
            _contentPanel.Controls.Clear();
            _backBtn.Visible = (_step == 1);
            _cancelBtn.Enabled = !_installing;

            if (_step == 0)
            {
                _nextBtn.Text = "Next";
                _nextBtn.Enabled = true;

                Label h1 = new Label
                {
                    Text = "Install IRIS Link on Windows",
                    Font = new Font("Segoe UI", 16f, FontStyle.Bold),
                    ForeColor = InstallerTheme.InkPrimary,
                    Location = new Point(26, 22),
                    AutoSize = true
                };
                Label desc = new Label
                {
                    Text = "This wizard installs the IRIS Link Desktop Studio, the lightweight Universal Wiggle Wake tray service, and built-in Windows OCR integration.",
                    Font = new Font("Segoe UI", 10f),
                    ForeColor = InstallerTheme.InkSecondary,
                    Location = new Point(26, 58),
                    Size = new Size(575, 46)
                };

                Panel card = new Panel
                {
                    Location = new Point(26, 118),
                    Size = new Size(575, 152),
                    BackColor = InstallerTheme.Surface
                };
                card.Paint += (s, e) =>
                {
                    using (Pen p = new Pen(InstallerTheme.Border))
                        e.Graphics.DrawRectangle(p, 0, 0, card.Width - 1, card.Height - 1);
                };

                Label features = new Label
                {
                    Text =
                        "•  Universal Wiggle Glow Capture — wiggle anywhere (even when app is closed) to glow screen edges & drag a box without covering your quiz.\r\n\r\n" +
                        "•  Built-in Windows OCR — extracts questions, MCQ options & visible answers automatically with zero extra dependencies.\r\n\r\n" +
                        "•  Seamless Mobile Sync — auto-hosted LAN WebSocket + UDP discovery + offline delivery queue.",
                    Font = new Font("Segoe UI", 9.3f),
                    ForeColor = InstallerTheme.InkPrimary,
                    Location = new Point(16, 16),
                    Size = new Size(542, 122)
                };
                card.Controls.Add(features);

                _contentPanel.Controls.Add(h1);
                _contentPanel.Controls.Add(desc);
                _contentPanel.Controls.Add(card);
            }
            else if (_step == 1)
            {
                _nextBtn.Text = "Install";
                _nextBtn.Enabled = true;

                Label h1 = new Label
                {
                    Text = "Installation Location & Options",
                    Font = new Font("Segoe UI", 14.5f, FontStyle.Bold),
                    ForeColor = InstallerTheme.InkPrimary,
                    Location = new Point(26, 18),
                    AutoSize = true
                };

                Label pathLbl = new Label
                {
                    Text = "Install folder:",
                    ForeColor = InstallerTheme.InkSecondary,
                    Location = new Point(26, 56),
                    AutoSize = true
                };

                _pathBox = new TextBox
                {
                    Text = _installDir,
                    Location = new Point(26, 78),
                    Size = new Size(478, 28),
                    BackColor = InstallerTheme.Elevated,
                    ForeColor = InstallerTheme.InkPrimary,
                    BorderStyle = BorderStyle.FixedSingle
                };

                Button browseBtn = MakeButton("Browse...", false);
                browseBtn.Location = new Point(512, 76);
                browseBtn.Size = new Size(88, 28);
                browseBtn.Click += (s, e) =>
                {
                    using (FolderBrowserDialog dlg = new FolderBrowserDialog())
                    {
                        dlg.SelectedPath = _pathBox.Text;
                        if (dlg.ShowDialog() == DialogResult.OK)
                        {
                            _installDir = dlg.SelectedPath;
                            _pathBox.Text = _installDir;
                        }
                    }
                };

                _chkDesktop = new CheckBox
                {
                    Text = "Create Desktop shortcut",
                    Checked = true,
                    ForeColor = InstallerTheme.InkPrimary,
                    Location = new Point(26, 128),
                    AutoSize = true
                };
                _chkStartMenu = new CheckBox
                {
                    Text = "Create Start Menu shortcuts (IRIS Link + Uninstall)",
                    Checked = true,
                    ForeColor = InstallerTheme.InkPrimary,
                    Location = new Point(26, 158),
                    AutoSize = true
                };
                _chkAutoStart = new CheckBox
                {
                    Text = "Start Universal Wiggle Wake tray service at Windows login",
                    Checked = true,
                    ForeColor = InstallerTheme.InkPrimary,
                    Location = new Point(26, 188),
                    AutoSize = true
                };
                _chkLaunchApp = new CheckBox
                {
                    Text = "Launch IRIS Link after installation completes",
                    Checked = true,
                    ForeColor = InstallerTheme.InkPrimary,
                    Location = new Point(26, 218),
                    AutoSize = true
                };

                _contentPanel.Controls.Add(h1);
                _contentPanel.Controls.Add(pathLbl);
                _contentPanel.Controls.Add(_pathBox);
                _contentPanel.Controls.Add(browseBtn);
                _contentPanel.Controls.Add(_chkDesktop);
                _contentPanel.Controls.Add(_chkStartMenu);
                _contentPanel.Controls.Add(_chkAutoStart);
                _contentPanel.Controls.Add(_chkLaunchApp);
            }
            else if (_step == 2)
            {
                _nextBtn.Text = "Installing...";
                _nextBtn.Enabled = false;
                _cancelBtn.Enabled = false;

                Label h1 = new Label
                {
                    Text = "Installing IRIS Link...",
                    Font = new Font("Segoe UI", 14.5f, FontStyle.Bold),
                    ForeColor = InstallerTheme.InkPrimary,
                    Location = new Point(26, 28),
                    AutoSize = true
                };

                _progressStatus = new Label
                {
                    Text = "Preparing installation files...",
                    ForeColor = InstallerTheme.InkSecondary,
                    Location = new Point(26, 74),
                    Size = new Size(570, 24)
                };

                _progressBar = new ProgressBar
                {
                    Location = new Point(26, 108),
                    Size = new Size(570, 24),
                    Minimum = 0,
                    Maximum = 100
                };

                _contentPanel.Controls.Add(h1);
                _contentPanel.Controls.Add(_progressStatus);
                _contentPanel.Controls.Add(_progressBar);
            }
            else if (_step == 3)
            {
                _backBtn.Visible = false;
                _cancelBtn.Visible = false;
                _nextBtn.Text = "Finish";
                _nextBtn.Enabled = true;

                Label h1 = new Label
                {
                    Text = "IRIS Link Installed Successfully",
                    Font = new Font("Segoe UI", 16f, FontStyle.Bold),
                    ForeColor = InstallerTheme.Success,
                    Location = new Point(26, 26),
                    AutoSize = true
                };

                Label summary = new Label
                {
                    Text =
                        "Installed to:\r\n" + _installDir + "\r\n\r\n" +
                        "•  Universal Wiggle Wake tray service is ready — wiggle your mouse anywhere on screen anytime to glow edges and OCR a region straight to mobile.\r\n" +
                        "•  You can uninstall anytime via Windows Installed Apps or the Start Menu shortcut.",
                    Font = new Font("Segoe UI", 10f),
                    ForeColor = InstallerTheme.InkSecondary,
                    Location = new Point(26, 72),
                    Size = new Size(575, 165)
                };

                _contentPanel.Controls.Add(h1);
                _contentPanel.Controls.Add(summary);
            }
        }

        private async void OnNextClicked(object sender, EventArgs e)
        {
            if (_step == 0)
            {
                _step = 1;
                RenderStep();
            }
            else if (_step == 1)
            {
                _installDir = _pathBox.Text.Trim();
                if (string.IsNullOrEmpty(_installDir))
                {
                    MessageBox.Show("Please choose a valid installation directory.", "IRIS Link Setup");
                    return;
                }
                bool desktop = _chkDesktop.Checked;
                bool startMenu = _chkStartMenu.Checked;
                bool autoStart = _chkAutoStart.Checked;
                bool launchApp = _chkLaunchApp.Checked;

                _installing = true;
                _step = 2;
                RenderStep();

                try
                {
                    await Task.Run(() => InstallerEngine.Install(
                        _installDir,
                        desktop,
                        startMenu,
                        autoStart,
                        (pct, msg) =>
                        {
                            if (!IsDisposed && IsHandleCreated)
                            {
                                BeginInvoke((Action)(() =>
                                {
                                    _progressBar.Value = Math.Min(100, Math.Max(0, pct));
                                    _progressStatus.Text = msg;
                                }));
                            }
                        }));

                    _installing = false;
                    _step = 3;
                    Tag = launchApp;
                    RenderStep();
                }
                catch (Exception ex)
                {
                    _installing = false;
                    MessageBox.Show("Installation failed:\r\n" + ex.Message, "IRIS Link Setup",
                        MessageBoxButtons.OK, MessageBoxIcon.Error);
                    _step = 1;
                    RenderStep();
                }
            }
            else if (_step == 3)
            {
                bool launchMain = Tag is bool && (bool)Tag;
                string wakeExe = Path.Combine(_installDir, "iris_link_wake.exe");
                string mainExe = Path.Combine(_installDir, "iris_link.exe");

                try
                {
                    if (File.Exists(wakeExe))
                    {
                        Process.Start(new ProcessStartInfo
                        {
                            FileName = wakeExe,
                            WorkingDirectory = _installDir
                        });
                    }
                    if (launchMain && File.Exists(mainExe))
                    {
                        Process.Start(new ProcessStartInfo
                        {
                            FileName = mainExe,
                            WorkingDirectory = _installDir
                        });
                    }
                }
                catch { }
                Close();
            }
        }
    }

    internal sealed class UninstallForm : Form
    {
        private CheckBox _chkRemoveData;

        public UninstallForm()
        {
            Text = "Uninstall IRIS Link";
            ClientSize = new Size(460, 220);
            FormBorderStyle = FormBorderStyle.FixedDialog;
            MaximizeBox = false;
            StartPosition = FormStartPosition.CenterScreen;
            BackColor = InstallerTheme.Canvas;
            ForeColor = InstallerTheme.InkPrimary;
            Font = new Font("Segoe UI", 9.5f);

            Label title = new Label
            {
                Text = "Uninstall IRIS Link?",
                Font = new Font("Segoe UI", 14f, FontStyle.Bold),
                Location = new Point(22, 20),
                AutoSize = true
            };
            Label info = new Label
            {
                Text = "This will stop the Universal Wiggle Wake service, remove shortcuts, and uninstall IRIS Link from your computer.",
                ForeColor = InstallerTheme.InkSecondary,
                Location = new Point(22, 54),
                Size = new Size(416, 46)
            };

            _chkRemoveData = new CheckBox
            {
                Text = "Also delete saved captures and settings in LocalAppData",
                Checked = false,
                ForeColor = InstallerTheme.InkPrimary,
                Location = new Point(22, 112),
                AutoSize = true
            };

            Button cancel = new Button
            {
                Text = "Cancel",
                Size = new Size(92, 34),
                Location = new Point(242, 162),
                FlatStyle = FlatStyle.Flat,
                BackColor = InstallerTheme.Elevated,
                ForeColor = InstallerTheme.InkPrimary
            };
            cancel.FlatAppearance.BorderColor = InstallerTheme.Border;
            cancel.Click += (s, e) => Close();

            Button uninstall = new Button
            {
                Text = "Uninstall",
                Size = new Size(100, 34),
                Location = new Point(342, 162),
                FlatStyle = FlatStyle.Flat,
                BackColor = Color.FromArgb(220, 38, 38),
                ForeColor = Color.White,
                Font = new Font("Segoe UI", 9.5f, FontStyle.Bold)
            };
            uninstall.FlatAppearance.BorderSize = 0;
            uninstall.Click += (s, e) =>
            {
                InstallerEngine.RunUninstall(_chkRemoveData.Checked);
                MessageBox.Show("IRIS Link has been uninstalled.", "IRIS Link");
                Close();
            };

            Controls.Add(title);
            Controls.Add(info);
            Controls.Add(_chkRemoveData);
            Controls.Add(cancel);
            Controls.Add(uninstall);
        }
    }
}
