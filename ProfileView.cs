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
using System.Windows.Media.Effects;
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
                    VerticalAlignment = VerticalAlignment.Center
                };
            }
            if (lettId?.user != null)
            {
                var label = Text(Initials(name), size * 0.35, "DarkInk", bold: true);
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
                CornerRadius = new CornerRadius(12),
                Padding = new Thickness(10, 4, 10, 4),
                VerticalAlignment = VerticalAlignment.Center,
                Child = Row(dot, text)
            };
        }

        private ContentControl profileSyncStatus;
        private TextBlock profileDeviceCount;

        private int ProfileDeviceCount =>
            (hubDevices?.Count(d => !d.current && d.id != CurrentProfile.DeviceId) ?? 0) + 1;

        private void UpdateProfileSyncIndicators()
        {
            if (page != "settings" || !IsVisible || profileSyncStatus == null) return;
            profileSyncStatus.Content = ProfileStatusPill();
            profileDeviceCount.Text = ProfileDeviceCount.ToString(CultureInfo.InvariantCulture);
        }

        private void RenderProfile()
        {
            profileSyncStatus = null;
            profileDeviceCount = null;
            SettingsSection("Профиль и синхронизация");
            var user = lettId?.user;
            if (user == null)
            {
                var enter = StadiumButton("Войти через LettID", ShowSignInModal, background: "Accent", color: "DarkInk");
                enter.Padding = new Thickness(18, 0, 18, 0);
                var row = Split(Text("Аккаунт LettID", 16, bold: true), enter);
                Page.Children.Add(Card(row, radius: 20, padding: new Thickness(16, 12, 12, 12), outlined: false));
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

            var edit = Button("Изменить", ShowProfileEditMenu, "edit", null, "Ink", iconOnly: true);
            edit.Width = 40;
            edit.Height = 40;
            edit.BorderThickness = new Thickness(0);
            edit.Content = Ui.Icon("edit", 20, "Ink");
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

            var profileCard = Card(headerGrid, radius: 20, padding: new Thickness(16), outlined: false);
            Page.Children.Add(profileCard);

            profileSyncStatus = new ContentControl { Content = ProfileStatusPill() };
            profileDeviceCount = Text(ProfileDeviceCount.ToString(CultureInfo.InvariantCulture), 13.5, "Dim");
            var countAndChevron = Row(profileDeviceCount, Ui.Icon("chevron", 20, "Dim"));
            ((FrameworkElement)countAndChevron.Children[0]).Margin = new Thickness(0, 0, 4, 0);

            var actionsPanel = new StackPanel();
            actionsPanel.SizeChanged += (_, __) =>
                actionsPanel.Clip = new RectangleGeometry(new Rect(0, 0, actionsPanel.ActualWidth, actionsPanel.ActualHeight), 20, 20);
            actionsPanel.Children.Add(ProfileRow("Подключение", "connection", profileSyncStatus, ShowConnectionDialog));
            actionsPanel.Children.Add(ProfileDivider());
            actionsPanel.Children.Add(ProfileRow("Устройства", "devices", countAndChevron, ShowLettIdDevicesDialog));
            actionsPanel.Children.Add(ProfileDivider());
            actionsPanel.Children.Add(ProfileRow("Управлять аккаунтом", "link", Ui.Icon("chevron", 20, "Dim"), () => Launch(Hub)));
            actionsPanel.Children.Add(ProfileDivider());
            actionsPanel.Children.Add(ProfileRow("Выйти", "logout", new Border(), ConfirmAndLogoutLettId, ink: "Error"));

            var actionsCard = Card(actionsPanel, radius: 20, padding: new Thickness(0), outlined: false);
            actionsCard.Margin = new Thickness(0, 12, 0, 0);
            Page.Children.Add(actionsCard);
        }

        private static Border ProfileDivider() => new Border
        {
            Height = 1,
            Background = Brush("Edge"),
            Opacity = 0.35
        };

        private static Button ProfileRow(string label, string icon, FrameworkElement trailing, Action run, string ink = "Ink")
        {
            var row = Button(label, run, background: null, color: ink);
            row.Style = (Style)Application.Current.FindResource("RowFlat");
            var leading = Ui.Icon(icon, 22, ink == "Ink" ? "Dim" : ink);
            leading.Margin = new Thickness(0, 0, 16, 0);
            row.Content = Split(Row(leading, Text(label, 15, ink)), trailing);
            row.Height = 52;
            row.Padding = new Thickness(16, 0, 16, 0);
            row.BorderThickness = new Thickness(0);
            row.HorizontalContentAlignment = HorizontalAlignment.Stretch;
            return row;
        }

        private static Button StadiumButton(string label, Action click, string icon = null,
            string background = "Raised", string color = "Ink", bool outlined = false, double height = 38)
        {
            var button = Button(label, click, icon, background, color);
            button.Style = (Style)Application.Current.FindResource("StadiumPill");
            button.Height = height;
            button.HorizontalContentAlignment = HorizontalAlignment.Center;
            if (outlined)
            {
                button.BorderBrush = Brush("Edge");
                button.BorderThickness = new Thickness(1);
            }
            return button;
        }

        private Window LettudioDialog(string title, double width, double maxHeight, out StackPanel panel,
            UIElement headerTrailing = null, double titleSize = 18, Thickness? bodyPadding = null) =>
            LettudioDialog(title, width, maxHeight, out panel, out _, headerTrailing, titleSize, bodyPadding);

        private Window LettudioDialog(string title, double width, double maxHeight, out StackPanel panel,
            out TextBlock titleBlock, UIElement headerTrailing = null, double titleSize = 18, Thickness? bodyPadding = null)
        {
            var body = new StackPanel { Margin = bodyPadding ?? new Thickness(20, 4, 20, 20) };
            var wrapper = new DockPanel();
            var card = new Border
            {
                Background = Brush("Raised"),
                BorderBrush = Brush("Edge"),
                BorderThickness = new Thickness(1),
                CornerRadius = new CornerRadius(24),
                Child = wrapper,
                Effect = new DropShadowEffect
                {
                    BlurRadius = 26,
                    ShadowDepth = 8,
                    Opacity = 0.45,
                    Color = Colors.Black
                }
            };
            var frame = new Grid
            {
                Background = Brushes.Transparent,
                Margin = new Thickness(18),
                RenderTransformOrigin = new Point(0.5, 0.5)
            };
            frame.Children.Add(card);

            var dialog = new Window
            {
                Owner = this,
                Title = title,
                ShowInTaskbar = false,
                WindowStartupLocation = WindowStartupLocation.CenterOwner,
                Width = Math.Min(width, Math.Max(340, ActualWidth - 37)) + 36,
                MaxHeight = Math.Min(maxHeight, Math.Max(360, SystemParameters.WorkArea.Height - 44)) + 36,
                SizeToContent = SizeToContent.Height,
                ResizeMode = ResizeMode.NoResize,
                WindowStyle = WindowStyle.None,
                AllowsTransparency = true,
                Background = Brushes.Transparent,
                Content = frame
            };

            var close = Button("Закрыть", dialog.Close, "close", null, "Dim", true);
            close.BorderThickness = new Thickness(0);
            close.Width = 36;
            close.Height = 36;
            close.IsCancel = true;

            titleBlock = Text(title, titleSize, bold: true);
            var header = new Grid { Margin = new Thickness(20, 16, 12, 6), Background = Brushes.Transparent };
            header.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            header.Children.Add(titleBlock);
            if (headerTrailing != null)
            {
                if (headerTrailing is FrameworkElement fe)
                {
                    fe.VerticalAlignment = VerticalAlignment.Center;
                    fe.Margin = new Thickness(8, 0, 4, 0);
                }
                header.Children.Add(headerTrailing);
                Grid.SetColumn(headerTrailing, 1);
            }
            header.Children.Add(close);
            Grid.SetColumn(close, 2);

            header.MouseLeftButtonDown += (_, e) =>
            {
                if (e.ChangedButton == MouseButton.Left)
                    try { dialog.DragMove(); } catch (InvalidOperationException) { }
            };
            DockPanel.SetDock(header, Dock.Top);
            wrapper.Children.Add(header);
            wrapper.Children.Add(new ScrollViewer { Content = body, VerticalScrollBarVisibility = ScrollBarVisibility.Auto });
            dialog.Loaded += (_, __) => Motion.Reveal(frame, milliseconds: 150, from: 0.5);
            panel = body;
            return dialog;
        }

        private Button CreateTitleBarProfilePill()
        {
            var button = new Button
            {
                Style = (Style)Application.Current.FindResource("TitleProfilePill"),
                Foreground = Brush("Ink")
            };
            System.Windows.Automation.AutomationProperties.SetName(button, "Аккаунт LettID");
            button.Click += (_, __) => ShowTitleProfilePopover(button);
            titleProfileButton = button;
            UpdateTitleBarProfilePill();
            return button;
        }

        private void UpdateTitleBarProfilePill()
        {
            if (titleProfileButton == null) return;
            var user = lettId?.user;
            string name = null;
            FrameworkElement avatar;
            if (user != null)
            {
                name = library.LettIdPendingName ?? user.displayName;
                if (string.IsNullOrWhiteSpace(name)) name = user.username;
                avatar = ProfileAvatar(name, 22);
                titleProfileButton.ToolTip = $"{name} (@{user.username})";
            }
            else
            {
                avatar = new Border
                {
                    Width = 22,
                    Height = 22,
                    CornerRadius = new CornerRadius(11),
                    Background = Brush("Raised"),
                    VerticalAlignment = VerticalAlignment.Center,
                    Child = Ui.Icon("person", 13, "Dim")
                };
                titleProfileButton.ToolTip = "Аккаунт LettID";
            }

            var label = Text("LettID", 13, "Ink", bold: true);
            label.Margin = new Thickness(8, 0, 0, 0);
            titleProfileButton.Content = Row(avatar, label);
        }

        private void ShowTitleProfilePopover(Button anchor)
        {
            if (anchor == null) return;
            var wasProfile = WindowMenuLayer.Visibility == Visibility.Visible && openMenuTag == "profile";
            CloseWindowMenu(restoreFocus: false);
            if (wasProfile) return;
            openMenuTag = "profile";

            var content = new StackPanel();
            content.SizeChanged += (_, __) =>
                content.Clip = new RectangleGeometry(new Rect(0, 0, content.ActualWidth, content.ActualHeight), 22, 22);

            const string headingLabel = "ПРОФИЛЬ И СИНХРОНИЗАЦИЯ";
            var heading = Text(string.Join("\u200A", headingLabel.ToCharArray()), 11.5, "Dim");
            System.Windows.Automation.AutomationProperties.SetName(heading, headingLabel);
            heading.Margin = new Thickness(18, 16, 18, 10);
            content.Children.Add(heading);

            var user = lettId?.user;
            if (user == null)
            {
                var enter = StadiumButton("Войти", () =>
                {
                    CloseWindowMenu(false);
                    ShowSignInModal();
                }, background: "Accent", color: "DarkInk", height: 36);
                enter.Padding = new Thickness(16, 0, 16, 0);
                var row = Split(Text("Аккаунт LettID", 15, bold: true), enter);
                row.Margin = new Thickness(18, 4, 18, 18);
                content.Children.Add(row);
            }
            else
            {
                var name = library.LettIdPendingName ?? user.displayName;
                if (string.IsNullOrWhiteSpace(name)) name = user.username;

                var avatar = new Border
                {
                    Child = ProfileAvatar(name, 60),
                    Cursor = Cursors.Hand,
                    ToolTip = "Изменить аватар",
                    VerticalAlignment = VerticalAlignment.Center
                };
                avatar.MouseLeftButtonUp += (_, __) =>
                {
                    CloseWindowMenu(false);
                    PickAndUploadLettIdAvatar();
                };

                var identity = new StackPanel
                {
                    Margin = new Thickness(14, 0, 8, 0),
                    VerticalAlignment = VerticalAlignment.Center,
                    Children =
                    {
                        Text(name, 19, bold: true),
                        Text("@" + user.username, 13, "Dim")
                    }
                };
                ((FrameworkElement)identity.Children[1]).Margin = new Thickness(0, 2, 0, 0);

                var edit = Button("Изменить", () =>
                {
                    CloseWindowMenu(false);
                    ShowProfileEditMenu();
                }, "edit", null, "Ink", iconOnly: true);
                edit.Width = 40;
                edit.Height = 40;
                edit.BorderThickness = new Thickness(0);
                edit.Content = Ui.Icon("edit", 20, "Ink");
                edit.VerticalAlignment = VerticalAlignment.Center;

                var headerGrid = new Grid { Margin = new Thickness(18, 4, 14, 14) };
                headerGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                headerGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                headerGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                headerGrid.Children.Add(avatar);
                headerGrid.Children.Add(identity);
                headerGrid.Children.Add(edit);
                Grid.SetColumn(identity, 1);
                Grid.SetColumn(edit, 2);
                content.Children.Add(headerGrid);

                var othersCount = hubDevices?.Count(d => !d.current && d.id != CurrentProfile.DeviceId) ?? 0;
                var deviceCount = hubDevices != null ? othersCount + 1 : 1;
                var countAndChevron = Row(
                    Text(deviceCount.ToString(CultureInfo.InvariantCulture), 13.5, "Dim"),
                    Ui.Icon("chevron", 20, "Dim"));
                ((FrameworkElement)countAndChevron.Children[0]).Margin = new Thickness(0, 0, 4, 0);

                Border PopoverDivider() => new Border
                {
                    Height = 1,
                    Margin = new Thickness(16, 0, 16, 0),
                    Background = Brush("Edge"),
                    Opacity = 0.35
                };

                Button PopoverRow(string label, string icon, FrameworkElement trailing, Action run, string ink = "Ink")
                {
                    var item = ProfileRow(label, icon, trailing, () =>
                    {
                        CloseWindowMenu(false);
                        run();
                    }, ink);
                    item.Height = 50;
                    item.Padding = new Thickness(18, 0, 18, 0);
                    return item;
                }

                content.Children.Add(PopoverRow("Подключение", "connection", ProfileStatusPill(), ShowConnectionDialog));
                content.Children.Add(PopoverDivider());
                content.Children.Add(PopoverRow("Устройства", "devices", countAndChevron, ShowLettIdDevicesDialog));
                content.Children.Add(PopoverDivider());
                content.Children.Add(PopoverRow("Управлять аккаунтом", "link", Ui.Icon("chevron", 20, "Dim"), () => Launch(Hub)));
                content.Children.Add(PopoverDivider());
                content.Children.Add(PopoverRow("Выйти", "logout", new Border(), ConfirmAndLogoutLettId, ink: "Error"));
                content.Children.Add(new Border { Height = 6 });
            }

            var br = anchor.TranslatePoint(new Point(anchor.ActualWidth, anchor.ActualHeight), WindowMenuLayer);
            var rightMargin = Math.Max(12, WindowMenuLayer.ActualWidth - br.X);
            var popover = new Border
            {
                Width = 360,
                HorizontalAlignment = HorizontalAlignment.Right,
                VerticalAlignment = VerticalAlignment.Top,
                Margin = new Thickness(12, br.Y + 8, rightMargin, 12),
                Background = Brush("Surface"),
                BorderBrush = Brush("Edge"),
                BorderThickness = new Thickness(1),
                CornerRadius = new CornerRadius(22),
                Child = content,
                Effect = new DropShadowEffect
                {
                    BlurRadius = 28,
                    ShadowDepth = 10,
                    Opacity = 0.48,
                    Color = Colors.Black
                }
            };

            WindowMenuLayer.Children.Add(popover);
            WindowMenuLayer.Visibility = Visibility.Visible;
            Motion.Reveal(popover, milliseconds: 130, from: 0.7);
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
