using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using static LettList.Ui;

namespace LettList
{
    internal static class ProfileBridge
    {
        private static readonly HttpClient Client = new HttpClient(new HttpClientHandler { AllowAutoRedirect = false })
        { Timeout = TimeSpan.FromSeconds(5), MaxResponseContentBufferSize = 8192 };

        internal static void AddDeviceHeaders(HttpRequestMessage request, string device)
        {
            if (string.IsNullOrEmpty(device)) return;
            request.Headers.Add("X-LettList-Device", device);
            request.Headers.Add("X-LettList-Platform", "windows");
        }

        internal static async Task<(bool Online, Device[] Devices)> Probe(BridgeSettings settings, string device, CancellationToken token)
        {
            var endpoints = new[] { settings.Address, settings.RemoteAddress }
                .Select(BridgeSync.Endpoint).Where(uri => uri != null).Distinct();
            foreach (var endpoint in endpoints)
            {
                try
                {
                    using var request = Request(new Uri(endpoint, "devices"), settings.Key, device);
                    using var response = await Client.SendAsync(request, token);
                    if (response.IsSuccessStatusCode)
                    {
                        var body = new JavaScriptSerializer().Deserialize<DevicesReply>(await response.Content.ReadAsStringAsync());
                        return (true, body?.devices?.Where(entry => entry != null &&
                            (entry.platform == "windows" || entry.platform == "android")).ToArray());
                    }
                    if (response.StatusCode != HttpStatusCode.NotFound) continue;
                    using var check = Request(endpoint, settings.Key, device);
                    using var legacy = await Client.SendAsync(check, HttpCompletionOption.ResponseHeadersRead, token);
                    if (legacy.IsSuccessStatusCode) return (true, null);
                }
                catch (Exception ex) when (ex is HttpRequestException || ex is OperationCanceledException ||
                    ex is ArgumentException || ex is InvalidOperationException)
                {
                    if (token.IsCancellationRequested) break;
                }
            }
            return (false, null);
        }

        private static HttpRequestMessage Request(Uri uri, string key, string device)
        {
            var request = new HttpRequestMessage(HttpMethod.Get, uri);
            request.Headers.Authorization = new System.Net.Http.Headers.AuthenticationHeaderValue("Bearer", key.Trim());
            AddDeviceHeaders(request, device);
            return request;
        }

        internal sealed class Device
        {
            public string id { get; set; }
            public string platform { get; set; }
        }

        private sealed class DevicesReply { public Device[] devices { get; set; } }
    }

    public partial class MainWindow
    {
        private LocalProfile CurrentProfile
        {
            get
            {
                var profile = library.Profile ??= new LocalProfile();
                if (!Guid.TryParseExact(profile.DeviceId, "N", out var id))
                {
                    profile.DeviceId = Guid.NewGuid().ToString("N");
                    dirty = true;
                    SavePending();
                }
                return profile;
            }
        }

        private void RenderProfile()
        {
            var profile = CurrentProfile;
            var settings = library.Bridge;
            bool configured = !string.IsNullOrWhiteSpace(settings?.Key) &&
                (BridgeSync.Endpoint(settings.Address) != null || BridgeSync.Endpoint(settings.RemoteAddress) != null);

            var heading = Text("Профиль и синхронизация", 16, bold: true);
            heading.Margin = new Thickness(0, 0, 0, 8);
            Page.Children.Add(heading);

            var avatar = Card(Text(Initials(profile.Name), 20, "DarkInk", bold: true), 27, "Accent");
            avatar.Width = avatar.Height = 54;
            ((TextBlock)avatar.Child).TextAlignment = TextAlignment.Center;
            var identity = new StackPanel { Margin = new Thickness(12, 0, 10, 0), VerticalAlignment = VerticalAlignment.Center };
            identity.Children.Add(Text(string.IsNullOrWhiteSpace(profile.Name) ? "Профиль LettList" : profile.Name, 18, bold: true));
            if (!string.IsNullOrWhiteSpace(profile.Handle)) identity.Children.Add(Text("@" + profile.Handle, 12, "Dim"));
            var edit = Button("Редактировать профиль", EditLocalProfile, "edit", null, iconOnly: true);
            var card = Card(Split(Split(avatar, identity, GridLength.Auto, new GridLength(1, GridUnitType.Star)), edit),
                radius: 22, padding: new Thickness(14));
            card.Margin = new Thickness(0, 0, 0, 9);
            Page.Children.Add(card);

            var actions = new StackPanel();
            var status = Text(configured ? "Проверка…" : "Не подключено", 12, "Dim");
            status.Margin = new Thickness(0, 0, 4, 0);
            var dot = new System.Windows.Shapes.Ellipse
            {
                Width = 7, Height = 7, Fill = Brush("Quiet"),
                VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 7, 0)
            };
            var indicator = Card(Row(dot, status), 12, "Raised", new Thickness(9, 4, 9, 4));
            indicator.VerticalAlignment = VerticalAlignment.Center;
            actions.Children.Add(ProfileRow("Подключение", "link", indicator, () =>
            {
                BridgeDialog();
                if (page == "settings") Render(false, animate: false);
            }));
            Divider();
            var count = Text("", 12, "Dim");
            count.Margin = new Thickness(0, 0, 7, 0);
            ProfileBridge.Device[] devices = null;
            actions.Children.Add(ProfileRow("Устройства", "devices", Row(count, Ui.Icon("arrow", 13, "Dim")),
                () => ShowProfileDevices(profile.DeviceId, devices)));
            if (configured)
            {
                Divider();
                actions.Children.Add(ProfileRow("Выйти", "logout", new Border(), DisconnectProfile, "Error"));
            }
            var actionCard = Card(actions, radius: 22, padding: new Thickness(4));
            Page.Children.Add(actionCard);
            if (configured)
            {
                var lifetime = new CancellationTokenSource();
                RoutedEventHandler unloaded = (_, __) => lifetime.Cancel();
                actionCard.Unloaded += unloaded;
                actionCard.Loaded += Load;
                async void Load(object sender, RoutedEventArgs args)
                {
                    actionCard.Loaded -= Load;
                    try
                    {
                        var state = await ProfileBridge.Probe(settings, profile.DeviceId, lifetime.Token);
                        if (lifetime.IsCancellationRequested || !actionCard.IsLoaded || library.Bridge != settings) return;
                        status.Text = state.Online ? "Онлайн" : "Нет связи";
                        if (state.Online) dot.Fill = new SolidColorBrush(Color.FromRgb(105, 190, 117));
                        devices = state.Devices;
                        count.Text = devices?.Length.ToString(CultureInfo.InvariantCulture) ?? "";
                    }
                    finally
                    {
                        actionCard.Unloaded -= unloaded;
                        lifetime.Dispose();
                    }
                }
            }

            void Divider() => actions.Children.Add(new Border
            {
                Height = 1, Margin = new Thickness(12, 0, 12, 0), Background = Brush("Edge")
            });
        }

        private static Button ProfileRow(string label, string icon, FrameworkElement trailing, Action run, string ink = "Ink")
        {
            var row = Button(label, run, background: null, color: ink);
            var leading = Ui.Icon(icon, 18, ink);
            leading.Margin = new Thickness(0, 0, 10, 0);
            row.Content = Split(Row(leading, Text(label, 14, ink)), trailing);
            row.Height = 44;
            row.Padding = new Thickness(13, 0, 12, 0);
            row.BorderThickness = new Thickness(0);
            row.HorizontalContentAlignment = HorizontalAlignment.Stretch;
            return row;
        }

        private static string Initials(string name)
        {
            var words = (name ?? "").Split((char[])null, StringSplitOptions.RemoveEmptyEntries);
            if (words.Length == 0) return "LL";
            if (words.Length > 1)
                return (StringInfo.GetNextTextElement(words[0]) + StringInfo.GetNextTextElement(words[1])).ToUpperInvariant();
            var value = new StringInfo(words[0]);
            return value.SubstringByTextElements(0, Math.Min(2, value.LengthInTextElements)).ToUpperInvariant();
        }

        private void EditLocalProfile()
        {
            var profile = CurrentProfile;
            var dialog = Dialog("Редактировать профиль", 426, 309, out var panel);
            var name = Field(panel, "Отображаемое имя", profile.Name ?? "", 50);
            var handle = Field(panel, "Имя пользователя", profile.Handle ?? "", 32);
            var confirm = Button("Сохранить", () =>
            {
                profile.Name = name.Text.Trim();
                profile.Handle = handle.Text.Trim().TrimStart('@').Trim();
                if (!Save()) return;
                dialog.Close();
                Render(false, animate: false);
            }, "check", "Accent", "DarkInk");
            confirm.IsDefault = true;
            DialogActions(panel, dialog, confirm);
            dialog.ShowDialog();
        }

        private void ShowProfileDevices(string current, ProfileBridge.Device[] devices)
        {
            var dialog = Dialog("Устройства", 420, 400, out var panel);
            var listed = devices?.Where(entry => entry.id != current).ToArray();
            panel.Children.Add(Card(Text("Этот ПК · Windows", 15, bold: true), padding: new Thickness(12)));
            if (listed?.Length > 0)
            {
                foreach (var entry in listed)
                {
                    var item = Text(entry.platform == "android" ? "Android" : "Windows", 14);
                    item.Margin = new Thickness(12, 8, 12, 0);
                    panel.Children.Add(item);
                }
            }
            else
            {
                var hint = Text(devices == null ? "Общий список с моста недоступен." :
                    "Других активных устройств пока нет.", 13, "Dim", wrap: true);
                hint.Margin = new Thickness(12, 10, 12, 0);
                panel.Children.Add(hint);
            }
            dialog.ShowDialog();
        }

        private void DisconnectProfile()
        {
            if (MessageBox.Show(this, "Выйти из моста на этом ПК? Локальная библиотека сохранится.",
                "Выйти из моста", MessageBoxButton.YesNo, MessageBoxImage.Question) != MessageBoxResult.Yes) return;
            library.Bridge = new BridgeSettings();
            bridgeDebounce.Stop();
            bridgeTag = null;
            bridgeTagSettings = null;
            Save();
            Render(false, animate: false);
            Message("Мост отключён.");
        }
    }
}
