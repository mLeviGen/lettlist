using System;
using System.Linq;
using System.Net.Http;
using System.Windows;
using System.Windows.Threading;
using static LettList.Ui;

namespace LettList
{
    public partial class MainWindow
    {
        private readonly DispatcherTimer bridgePoll = new DispatcherTimer { Interval = TimeSpan.FromSeconds(45) };
        private readonly DispatcherTimer bridgeDebounce = new DispatcherTimer { Interval = TimeSpan.FromSeconds(2) };
        private bool bridgeBusy;
        private string bridgeTag;
        private BridgeSettings bridgeTagSettings;

        private void StartBridge()
        {
            bridgePoll.Tick += (_, __) => SyncBridge();
            bridgeDebounce.Tick += (_, __) => { bridgeDebounce.Stop(); SyncBridge(); };
            Loaded += (_, __) => SyncBridge();
            Activated += (_, __) => ScheduleBridge();
            bridgePoll.Start();
        }

        private void ScheduleBridge()
        {
            if (string.IsNullOrWhiteSpace(library.Bridge?.Address)) return;
            bridgeDebounce.Stop();
            bridgeDebounce.Start();
        }

        private bool CanApplyBridge() =>
            !Application.Current.Windows.OfType<Window>().Any(w => w != this && w.IsVisible);

        private async void SyncBridge(bool report = false)
        {
            var settings = library.Bridge;
            if (BridgeSync.Endpoint(settings?.Address) == null || string.IsNullOrEmpty(settings.Key))
            {
                if (report) BridgeDialog();
                return;
            }
            if (bridgeBusy)
            {
                if (report) Message("Синхронизация уже идёт.");
                return;
            }
            if (!CanApplyBridge()) return;

            settings.DeviceId = CurrentProfile.DeviceId;
            bridgeBusy = true;
            if (report) Message("Связываюсь с мостом…");
            try
            {
                for (int attempt = 0; attempt < 4; attempt++)
                {
                    var cached = bridgeTagSettings == settings &&
                        BridgeSync.Same(settings.Baseline, BridgeSync.Capture(library)) ? bridgeTag : null;
                    var (remote, tag) = await BridgeSync.Get(settings, cached);
                    if (settings != library.Bridge || !CanApplyBridge()) return;
                    var sent = BridgeSync.Capture(library);
                    if (remote == null)
                    {
                        if (!BridgeSync.Same(settings.Baseline, sent)) ScheduleBridge();
                        if (SavePending() && report) Message("Список уже синхронизирован.");
                        return;
                    }
                    var upload = BridgeSync.Merge(settings.Baseline, sent, remote);
                    var agreed = BridgeSync.Normalize(upload);
                    bool published = !BridgeSync.Same(upload, remote);
                    if (published && !await BridgeSync.Put(settings, tag, upload)) continue;
                    if (settings != library.Bridge || !CanApplyBridge()) return;

                    var now = BridgeSync.Capture(library);
                    var combined = BridgeSync.Merge(sent, now, agreed);
                    bool changed = !BridgeSync.Same(now, combined);
                    if (changed)
                    {
                        var id = selected?.Id;
                        var episode = current?.Key;
                        BridgeSync.Apply(library, combined);
                        selected = library.Titles.FirstOrDefault(t => t.Id == id);
                        if (page == "detail")
                        {
                            if (selected == null) page = "queue";
                            else current = selected.Episodes.Find(e => e.Key == episode) ?? selected.Next;
                        }
                    }

                    if (changed || !BridgeSync.Same(settings.Baseline, agreed))
                    {
                        settings.Baseline = agreed;
                        dirty = true;
                    }
                    bridgeTagSettings = settings;
                    bridgeTag = published ? null : tag;
                    var saved = SavePending();
                    if (changed && IsVisible) Render(false);
                    if (!BridgeSync.Same(combined, agreed)) ScheduleBridge();
                    if (report && saved) Message("Список синхронизирован.");
                    return;
                }
                if (report) Message("Другое устройство ещё сохраняет изменения. Попробуйте чуть позже.", true);
            }
            catch (Exception ex) when (ex is HttpRequestException || ex is OperationCanceledException ||
                ex is InvalidOperationException || ex is ArgumentException || ex is FormatException)
            {
                if (report) Message(ex is InvalidOperationException ? ex.Message : "Мост недоступен. Изменения сохранены здесь.", true);
            }
            finally
            {
                bridgeBusy = false;
                if (settings != library.Bridge) ScheduleBridge();
            }
        }

        private void BridgeDialog()
        {
            var dialog = Dialog("Мост LettList", 555, 414, out var panel);
            panel.Children.Add(Text("Введите адрес и ключ из окна моста. Телефон использует тот же ключ.", 14, "Dim", wrap: true));
            var address = Field(panel, "Адрес моста", library.Bridge?.Address ?? "http://127.0.0.1:4535", 512);
            var secret = new System.Windows.Controls.PasswordBox
            {
                Style = (Style)Application.Current.FindResource("SecretInput"),
                Password = library.Bridge?.Key ?? "", MaxLength = 512,
                Margin = new Thickness(0, 0, 0, 9)
            };
            AutomationName(secret, "Ключ моста");
            var caption = Text("Ключ моста", 12, "Dim", true);
            caption.Margin = new Thickness(0, 3, 0, 5);
            panel.Children.Add(caption);
            panel.Children.Add(secret);
            var error = FormError(panel);
            if (library.Bridge?.Address != null)
            {
                var off = Button("Отключить мост", () =>
                {
                    library.Bridge = new BridgeSettings();
                    Save();
                    dialog.Close();
                    Message("Мост отключён.");
                }, background: null, color: "Dim");
                off.HorizontalAlignment = HorizontalAlignment.Left;
                panel.Children.Add(off);
            }
            var apply = Button("Подключить", () =>
            {
                var value = address.Text.Trim().TrimEnd('/');
                var key = secret.Password.Trim();
                if (BridgeSync.Endpoint(value) == null || key.Length < 24 || key.Any(c => c < 33 || c > 126))
                {
                    error.Text = "Укажите адрес HTTP(S) и ключ моста без пробелов.";
                    return;
                }
                if (library.Bridge?.Address != value || library.Bridge?.Key != key)
                    library.Bridge = new BridgeSettings { Address = value, Key = key };
                Save();
                dialog.Close();
                SyncBridge(true);
            }, "link", "Accent", "DarkInk");
            apply.IsDefault = true;
            DialogActions(panel, dialog, apply);
            dialog.ShowDialog();
        }
    }
}
