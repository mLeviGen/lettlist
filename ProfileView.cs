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
            SettingsSection("Профиль и синхронизация");
            var user = lettId?.user;
            var name = library.LettIdPendingName ?? user?.displayName;
            if (string.IsNullOrWhiteSpace(name)) name = user?.username;
            var label = user == null ? "Войти через LettID" : name;
            var identity = new StackPanel();
            identity.Children.Add(Text(label, 18, bold: true));
            if (user != null) identity.Children.Add(Text("@" + user.username, 13, "Dim"));
            var button = Button("Аккаунт LettID", ShowLettId, background: "Surface");
            button.Padding = new Thickness(16, 0, 16, 0);
            button.HorizontalContentAlignment = HorizontalAlignment.Stretch;
            button.Height = 74;
            button.Content = Split(Row(Ui.Icon("connection", 24, "Dim"),
                new Border { Margin = new Thickness(12, 0, 0, 0), Child = identity }),
                Ui.Icon("chevron", 20, "Dim"));
            Page.Children.Add(button);
        }

        private static Button ProfileRow(string label, string icon, FrameworkElement trailing, Action run, string ink = "Ink")
        {
            var row = Button(label, run, background: null, color: ink);
            var leading = Ui.Icon(icon, 24, ink == "Ink" ? "Dim" : ink);
            leading.Margin = new Thickness(0, 0, 12, 0);
            row.Content = Split(Row(leading, Text(label, 16, ink)), trailing);
            row.Height = 48;
            row.Padding = new Thickness(16, 0, 24, 0);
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
                var nextName = name.Text.Trim();
                var nextHandle = handle.Text.Trim().TrimStart('@').Trim();
                if (nextName != (profile.Name ?? ""))
                {
                    profile.Name = nextName;
                    profile.NameShared = true;
                }
                if (nextHandle != (profile.Handle ?? ""))
                {
                    profile.Handle = nextHandle;
                    profile.HandleShared = true;
                }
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
