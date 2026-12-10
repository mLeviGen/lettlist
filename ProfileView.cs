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
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Shapes;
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
                if (!Guid.TryParseExact(profile.DeviceId, "N", out _))
                {
                    profile.DeviceId = Guid.NewGuid().ToString("N");
                    dirty = true;
                    SavePending();
                }
                return profile;
            }
        }

        private string CurrentDeviceName =>
            string.IsNullOrWhiteSpace(CurrentProfile.DeviceName)
                ? Environment.MachineName
                : CurrentProfile.DeviceName.Trim();

        private FrameworkElement ProfileAvatar(string name, double size)
        {
            if (hubAvatar != null)
            {
                return new Border
                {
                    Width = size,
                    Height = size,
                    CornerRadius = new CornerRadius(size / 2),
                    Background = new ImageBrush(hubAvatar) { Stretch = Stretch.UniformToFill },
                    BorderBrush = Brush("Edge"),
                    BorderThickness = new Thickness(1),
                    VerticalAlignment = VerticalAlignment.Center
                };
            }
            if (lettId?.user != null)
            {
                var label = Text(Initials(name), size * 0.36, "DarkInk", bold: true);
                label.HorizontalAlignment = HorizontalAlignment.Center;
                label.VerticalAlignment = VerticalAlignment.Center;
                var startColor = (Brush("Raised") as SolidColorBrush)?.Color ?? Color.FromRgb(42, 42, 46);
                var endColor = (Brush("Accent") as SolidColorBrush)?.Color ?? Color.FromRgb(127, 209, 185);
                return new Border
                {
                    Width = size,
                    Height = size,
                    CornerRadius = new CornerRadius(size / 2),
                    Background = new LinearGradientBrush(startColor, endColor, new Point(0, 0), new Point(1, 1)),
                    VerticalAlignment = VerticalAlignment.Center,
                    Child = label
                };
            }
            return Ui.Icon("connection", 24, "Dim");
        }

        private Border ProfileStatusPill()
        {
            Color color;
            string label;
            if (bridgeBusy)
            {
                color = Color.FromRgb(255, 193, 7);
                label = "Синхронизация…";
            }
            else if (lettIdLastSync != null && string.IsNullOrEmpty(lettIdSyncError))
            {
                color = Color.FromRgb(102, 187, 106);
                label = "Онлайн";
            }
            else
            {
                color = Color.FromRgb(239, 83, 80);
                label = "Офлайн";
            }

            var dot = new Ellipse
            {
                Width = 8,
                Height = 8,
                Fill = new SolidColorBrush(color),
                VerticalAlignment = VerticalAlignment.Center,
                Margin = new Thickness(0, 0, 6, 0)
            };
            var text = new TextBlock
            {
                Text = label,
                FontSize = 12,
                FontWeight = FontWeights.SemiBold,
                Foreground = new SolidColorBrush(color),
                VerticalAlignment = VerticalAlignment.Center
            };
            return new Border
            {
                Background = new SolidColorBrush(Color.FromArgb(46, color.R, color.G, color.B)),
                CornerRadius = new CornerRadius(999),
                Padding = new Thickness(10, 4, 10, 4),
                VerticalAlignment = VerticalAlignment.Center,
                Child = Row(dot, text)
            };
        }

        private void RenderProfile()
        {
            SettingsSection("Профиль и синхронизация");
            var user = lettId?.user;
            if (user == null)
            {
                var enter = Button("Войти", ShowSignInModal, background: "Accent", color: "DarkInk");
                enter.Padding = new Thickness(18, 0, 18, 0);
                var row = Split(Text("Профиль", 16, bold: true), enter);
                Page.Children.Add(Card(row, radius: 22, padding: new Thickness(16, 12, 12, 12), outlined: true));
                return;
            }

            var name = library.LettIdPendingName ?? user.displayName;
            if (string.IsNullOrWhiteSpace(name)) name = user.username;

            var avatar = new Border
            {
                Child = ProfileAvatar(name, 64),
                Cursor = Cursors.Hand,
                ToolTip = "Изменить аватар",
                VerticalAlignment = VerticalAlignment.Center
            };
            avatar.MouseLeftButtonUp += (_, __) => PickAndUploadLettIdAvatar();

            var identity = new StackPanel
            {
                Margin = new Thickness(14, 0, 8, 0),
                VerticalAlignment = VerticalAlignment.Center,
                Children =
                {
                    Text(name, 20, bold: true),
                    Text("@" + user.username, 13, "Dim")
                }
            };
            ((FrameworkElement)identity.Children[1]).Margin = new Thickness(0, 2, 0, 0);

            var edit = Button("Изменить", ShowProfileEditMenu, "edit", null, "Dim", iconOnly: true);
            edit.BorderThickness = new Thickness(0);
            edit.VerticalAlignment = VerticalAlignment.Center;

            var headerGrid = new Grid();
            headerGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            headerGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            headerGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            headerGrid.Children.Add(avatar);
            headerGrid.Children.Add(identity);
            headerGrid.Children.Add(edit);
            Grid.SetColumn(identity, 1);
            Grid.SetColumn(edit, 2);

            var profileCard = Card(headerGrid, radius: 22, padding: new Thickness(16), outlined: true);
            Page.Children.Add(profileCard);

            var othersCount = hubDevices?.Count(d => !d.current && d.id != CurrentProfile.DeviceId) ?? 0;
            var deviceCount = hubDevices != null ? othersCount + 1 : 1;

            var countAndChevron = Row(
                Text(deviceCount.ToString(CultureInfo.InvariantCulture), 13, "Dim"),
                Ui.Icon("chevron", 20, "Dim"));
            ((FrameworkElement)countAndChevron.Children[0]).Margin = new Thickness(0, 0, 4, 0);

            var actionsPanel = new StackPanel();
            actionsPanel.Children.Add(ProfileRow("Подключение", "connection", ProfileStatusPill(), ShowConnectionDialog));
            actionsPanel.Children.Add(ProfileDivider());
            actionsPanel.Children.Add(ProfileRow("Устройства", "devices", countAndChevron, ShowLettIdDevicesDialog));
            actionsPanel.Children.Add(ProfileDivider());
            actionsPanel.Children.Add(ProfileRow("Управлять аккаунтом", "link", Ui.Icon("chevron", 20, "Dim"), () => Launch(Hub)));
            actionsPanel.Children.Add(ProfileDivider());
            actionsPanel.Children.Add(ProfileRow("Выйти", "logout", new Border(), ConfirmAndLogoutLettId, ink: "Error"));

            var actionsCard = Card(actionsPanel, radius: 22, padding: new Thickness(6), outlined: true);
            actionsCard.Margin = new Thickness(0, 12, 0, 0);
            Page.Children.Add(actionsCard);
        }

        private static Border ProfileDivider() => new Border
        {
            Height = 1,
            Margin = new Thickness(12, 2, 12, 2),
            Background = Brush("Edge"),
            Opacity = 0.55
        };

        private static Button ProfileRow(string label, string icon, FrameworkElement trailing, Action run, string ink = "Ink")
        {
            var row = Button(label, run, background: null, color: ink);
            row.Style = (Style)Application.Current.FindResource("RowPill");
            var leading = Ui.Icon(icon, 22, ink == "Ink" ? "Dim" : ink);
            leading.Margin = new Thickness(0, 0, 12, 0);
            row.Content = Split(Row(leading, Text(label, 16, ink)), trailing);
            row.Height = 48;
            row.Padding = new Thickness(12, 0, 12, 0);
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
    }
}
