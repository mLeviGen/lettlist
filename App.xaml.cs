using System;
using System.IO;
using System.Reflection;
using System.Threading;
using System.Windows;
using Forms = System.Windows.Forms;

namespace LettList
{
    public partial class App : Application
    {
        static App()
        {
            AppDomain.CurrentDomain.AssemblyResolve += (_, args) =>
            {
                if (new AssemblyName(args.Name).Name != "QRCoder") return null;
                var app = typeof(App).Assembly;
                using var resource = app.GetManifestResourceStream("LettList.QRCoder.dll");
                if (resource == null) return null;
                using var bytes = new MemoryStream();
                resource.CopyTo(bytes);
                return Assembly.Load(bytes.ToArray());
            };
        }

        private Mutex instance;
        private EventWaitHandle activate;
        private RegisteredWaitHandle activationListener;
        private Forms.NotifyIcon tray;
        private bool exiting;

        protected override void OnStartup(StartupEventArgs e)
        {
            base.OnStartup(e);
            string folder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "LettList");
            var dataIndex = Array.IndexOf(e.Args, "--data");
            if (dataIndex >= 0 && dataIndex + 1 < e.Args.Length) folder = Path.GetFullPath(e.Args[dataIndex + 1]);

            string key;
            using (var sha = System.Security.Cryptography.SHA256.Create())
                key = "Local\\LettList-" + BitConverter.ToString(sha.ComputeHash(System.Text.Encoding.UTF8.GetBytes(folder.ToUpperInvariant())));

            activate = new EventWaitHandle(false, EventResetMode.AutoReset, key + "-show");
            instance = new Mutex(true, key, out bool ownInstance);
            if (!ownInstance)
            {
                activate.Set();
                Shutdown();
                return;
            }

            try
            {
                var store = new LibraryStore(folder);
                var window = new MainWindow(store, store.Load());
                MainWindow = window;
                CreateTray(window);
                window.Closing += (_, args) =>
                {
                    if (exiting) return;
                    args.Cancel = true;
                    window.Hide();
                };
                activationListener = ThreadPool.RegisterWaitForSingleObject(activate,
                    (_, __) => Dispatcher.BeginInvoke(new Action(Reveal)), null, Timeout.Infinite, false);
                window.Show();
            }
            catch (Exception ex) when (ex is IOException || ex is UnauthorizedAccessException)
            {
                MessageBox.Show(ex.Message, "LettList", MessageBoxButton.OK, MessageBoxImage.Error);
                Shutdown(1);
            }
        }

        private void CreateTray(MainWindow window)
        {
            using var stream = typeof(App).Assembly.GetManifestResourceStream("LettList.Assets.LettList.ico");
            using var source = stream == null ? null : new System.Drawing.Icon(stream);
            tray = new Forms.NotifyIcon
            {
                Icon = source == null ? System.Drawing.SystemIcons.Application : (System.Drawing.Icon)source.Clone(),
                Text = "LettList",
                Visible = true,
                ContextMenuStrip = new Forms.ContextMenuStrip()
            };
            tray.ContextMenuStrip.Items.Add("Открыть LettList", null, (_, __) => Reveal());
            tray.ContextMenuStrip.Items.Add("Выход", null, (_, __) => ExitLettList(window));
            tray.DoubleClick += (_, __) => Reveal();
            tray.BalloonTipClicked += (_, __) => Reveal();
        }

        internal bool ExitLettList(MainWindow window, Action beforeExit = null)
        {
            if (!window.SavePending()) return false;
            beforeExit?.Invoke();
            exiting = true;
            Shutdown();
            return true;
        }

        internal void Notify(string title, string message) =>
            tray?.ShowBalloonTip(7000, title, message, Forms.ToolTipIcon.Info);

        private void Reveal()
        {
            if (MainWindow == null) return;
            MainWindow.Show();
            if (MainWindow.WindowState == WindowState.Minimized) MainWindow.WindowState = WindowState.Normal;
            MainWindow.Activate();
        }

        protected override void OnExit(ExitEventArgs e)
        {
            activationListener?.Unregister(null);
            if (tray != null)
            {
                tray.Visible = false;
                tray.ContextMenuStrip.Dispose();
                if (tray.Icon != System.Drawing.SystemIcons.Application) tray.Icon.Dispose();
                tray.Dispose();
            }
            activate?.Dispose();
            instance?.Dispose();
            base.OnExit(e);
        }
    }
}
