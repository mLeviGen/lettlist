using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.Linq;
using System.Net.Http;
using System.Runtime.InteropServices;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Documents;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Shell;
using static LettList.Ui;

namespace LettList
{
    public partial class MainWindow
    {
        private static readonly Uri Releases = new Uri("https://github.com/mLeviGen/lettlist/releases");
        private static readonly HttpClient UpdateClient = CreateUpdateClient();
        private static readonly Version Installed = Version.Parse(typeof(App).Assembly.GetName().Version.ToString(3));
        private bool checkingVersion;
        private Button maximizeButton;
        private bool captionHookAttached;

        private static HttpClient CreateUpdateClient()
        {
            var client = new HttpClient { Timeout = TimeSpan.FromSeconds(8) };
            client.DefaultRequestHeaders.UserAgent.ParseAdd("LettList/1.0");
            client.DefaultRequestHeaders.Accept.ParseAdd("application/vnd.github+json");
            return client;
        }

        private void InitializeCaption()
        {
            if (!SystemParameters.IsGlassEnabled)
            {
                WindowChrome.SetWindowChrome(this, null);
                return;
            }
            if (!captionHookAttached && PresentationSource.FromVisual(this) is HwndSource source)
            {
                source.AddHook(CaptionHitTestHook);
                captionHookAttached = true;
            }
            ApplyCaptionTheme();
            ReserveCaptionButtons();
        }

        private void ApplyCaptionTheme()
        {
            const int useImmersiveDarkMode = 20;
            const int windowCornerPreference = 33;
            const int borderColor = 34;
            const int captionColor = 35;
            var handle = new WindowInteropHelper(this).Handle;
            if (handle == IntPtr.Zero) return;

            var ground = ((SolidColorBrush)Brush("Ground")).Color;
            var edge = ((SolidColorBrush)Brush("Edge")).Color;
            int dark = ground.R * 299 + ground.G * 587 + ground.B * 114 < 128000 ? 1 : 0;
            int caption = ColorRef(ground);
            int border = ColorRef(edge);
            int round = 2;
            DwmSetWindowAttribute(handle, useImmersiveDarkMode, ref dark, sizeof(int));
            DwmSetWindowAttribute(handle, captionColor, ref caption, sizeof(int));
            DwmSetWindowAttribute(handle, windowCornerPreference, ref round, sizeof(int));
            if (DwmSetWindowAttribute(handle, borderColor, ref border, sizeof(int)) == 0)
                WindowOutline.Visibility = Visibility.Collapsed;

            static int ColorRef(Color color) => color.R | (color.G << 8) | (color.B << 16);
        }

        private void ReserveCaptionButtons()
        {
            Outer.Clip = null;
            if (WindowState == WindowState.Maximized && PresentationSource.FromVisual(this) is HwndSource source)
            {
                const int smCxSizeFrame = 32;
                const int smCySizeFrame = 33;
                const int smCxPaddedBorder = 92;
                int padPxX = GetSystemMetrics(smCxSizeFrame) + GetSystemMetrics(smCxPaddedBorder);
                int padPxY = GetSystemMetrics(smCySizeFrame) + GetSystemMetrics(smCxPaddedBorder);
                var toDip = source.CompositionTarget.TransformFromDevice;
                var pad = toDip.Transform(new Point(padPxX, padPxY));
                Outer.Margin = new Thickness(pad.X, pad.Y, pad.X, pad.Y);
            }
            else
            {
                Outer.Margin = new Thickness(0);
            }
            UpdateMaximizeGlyph();
        }

        private IntPtr CaptionHitTestHook(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
        {
            const int wmNcHitTest = 0x0084;
            const int wmNcLButtonDown = 0x00A1;
            const int wmNcLButtonUp = 0x00A2;
            const int wmNcMouseLeave = 0x02A2;
            const int wmMouseMove = 0x0200;
            const int htMaxButton = 9;

            if (msg == wmNcHitTest && maximizeButton != null && maximizeButton.IsVisible &&
                WindowMenuLayer.Visibility != Visibility.Visible)
            {
                int raw = lParam.ToInt32();
                int x = (short)(raw & 0xFFFF);
                int y = (short)((raw >> 16) & 0xFFFF);
                try
                {
                    var local = maximizeButton.PointFromScreen(new Point(x, y));
                    bool inside = local.X >= 0 && local.Y >= 0 &&
                        local.X <= maximizeButton.ActualWidth && local.Y <= maximizeButton.ActualHeight;
                    if (inside)
                    {
                        maximizeButton.Tag = "hover";
                        handled = true;
                        return new IntPtr(htMaxButton);
                    }
                    if (maximizeButton.Tag != null) maximizeButton.Tag = null;
                }
                catch (InvalidOperationException)
                {
                }
            }
            else if (msg == wmNcLButtonDown && wParam.ToInt32() == htMaxButton)
            {
                handled = true;
                return IntPtr.Zero;
            }
            else if (msg == wmNcLButtonUp && wParam.ToInt32() == htMaxButton)
            {
                if (maximizeButton != null) maximizeButton.Tag = null;
                ToggleMaximized();
                handled = true;
                return IntPtr.Zero;
            }
            else if ((msg == wmNcMouseLeave || msg == wmMouseMove) && maximizeButton?.Tag != null)
            {
                maximizeButton.Tag = null;
            }
            return IntPtr.Zero;
        }

        [DllImport("dwmapi.dll")]
        private static extern int DwmSetWindowAttribute(IntPtr handle, int attribute, ref int value, int size);

        [DllImport("user32.dll")]
        private static extern int GetSystemMetrics(int index);

        private void CreateWindowMenu()
        {
            Button burger = null;
            burger = Button("Меню окна", () => ShowWindowMenu(burger), "menu", null, "Dim", true);
            burger.Width = 34;
            burger.Height = 34;
            burger.BorderThickness = new Thickness(0);
            burger.Margin = new Thickness(0, 0, 4, 0);
            WindowMenuSlot.Content = burger;
            NavigationButtons.Children.Clear();
            backButton = HistoryButton("Назад", "back", () => MoveHistory(backHistory, forwardHistory));
            forwardButton = HistoryButton("Вперёд", "arrow", () => MoveHistory(forwardHistory, backHistory));
            NavigationButtons.Children.Add(backButton);
            NavigationButtons.Children.Add(forwardButton);

            CaptionButtons.Children.Clear();
            CaptionButtons.Children.Add(CaptionAction("Свернуть", "M 0,5 L 10,5", () => SystemCommands.MinimizeWindow(this), false));
            maximizeButton = CaptionAction("Развернуть", "M 0.5,0.5 L 9.5,0.5 L 9.5,9.5 L 0.5,9.5 Z", ToggleMaximized, false);
            CaptionButtons.Children.Add(maximizeButton);
            CaptionButtons.Children.Add(CaptionAction("Закрыть", "M 0.5,0.5 L 9.5,9.5 M 9.5,0.5 L 0.5,9.5", Close, true));
            UpdateMaximizeGlyph();
        }

        private Button CaptionAction(string label, string glyphData, Action click, bool isClose)
        {
            var button = new Button
            {
                Style = (Style)FindResource(isClose ? "CaptionCloseButton" : "CaptionButton"),
                ToolTip = label,
                Content = CaptionGlyph(glyphData)
            };
            AutomationProperties.SetName(button, label);
            button.Click += (_, __) => click();
            return button;
        }

        private static UIElement CaptionGlyph(string data)
        {
            var path = new System.Windows.Shapes.Path
            {
                Data = Geometry.Parse(data),
                StrokeThickness = 1,
                SnapsToDevicePixels = true,
                StrokeStartLineCap = PenLineCap.Flat,
                StrokeEndLineCap = PenLineCap.Flat
            };
            path.SetBinding(System.Windows.Shapes.Shape.StrokeProperty, new System.Windows.Data.Binding
            {
                Path = new PropertyPath(TextElement.ForegroundProperty),
                RelativeSource = new System.Windows.Data.RelativeSource(System.Windows.Data.RelativeSourceMode.FindAncestor, typeof(Button), 1)
            });
            return new Canvas { Width = 10, Height = 10, SnapsToDevicePixels = true, Children = { path } };
        }

        private void UpdateMaximizeGlyph()
        {
            if (maximizeButton == null) return;
            bool max = WindowState == WindowState.Maximized;
            var label = max ? "Восстановить" : "Развернуть";
            maximizeButton.ToolTip = label;
            AutomationProperties.SetName(maximizeButton, label);
            maximizeButton.Content = CaptionGlyph(max
                ? "M 0.5,2.5 L 7.5,2.5 L 7.5,9.5 L 0.5,9.5 Z M 2.5,2.5 L 2.5,0.5 L 9.5,0.5 L 9.5,7.5 L 7.5,7.5"
                : "M 0.5,0.5 L 9.5,0.5 L 9.5,9.5 L 0.5,9.5 Z");
        }

        private static Button HistoryButton(string label, string icon, Action click)
        {
            Button button = null;
            button = Button(label, () =>
            {
                click();
                if (button.IsMouseOver) Keyboard.ClearFocus();
            }, icon, null, "Dim", true);
            button.Height = 34;
            button.Width = 34;
            button.BorderThickness = new Thickness(0);
            ToolTipService.SetShowOnDisabled(button, true);
            return button;
        }

        private void ShowWindowMenu(Button anchor)
        {
            if (CloseWindowMenu(restoreFocus: false)) return;
            var isMax = WindowState == WindowState.Maximized;
            (string Label, Action Run)[] items =
            {
                ("Настройки", () => Navigate("settings")),
                ("Мост LettList", BridgeDialog),
                ("Подключить телефон по QR", ShowBridgeQr),
                ("Трекер браузера", TrackerDialog),
                (null, null),
                ("Свернуть", () => SystemCommands.MinimizeWindow(this)),
                (isMax ? "Восстановить" : "Развернуть", ToggleMaximized),
                (Topmost ? "Открепить поверх окон" : "Поверх окон", () => Topmost = !Topmost),
                ("Скрыть в трей", Close),
                (null, null),
                ("О приложении", ShowAbout),
                ("Проверить обновления", CheckVersion)
            };

            var actions = new StackPanel { Focusable = true, FocusVisualStyle = null };
            KeyboardNavigation.SetDirectionalNavigation(actions, KeyboardNavigationMode.Cycle);
            KeyboardNavigation.SetTabNavigation(actions, KeyboardNavigationMode.Cycle);
            foreach (var (label, run) in items)
            {
                if (label == null)
                {
                    actions.Children.Add(new Border
                    {
                        Height = 1, Margin = new Thickness(7, 4, 7, 4), Background = Brush("Edge")
                    });
                    continue;
                }
                var button = Button(label, () =>
                {
                    CloseWindowMenu(restoreFocus: false);
                    run();
                }, background: null);
                button.Height = 34;
                button.BorderThickness = new Thickness(0);
                button.FontWeight = FontWeights.Normal;
                button.HorizontalContentAlignment = HorizontalAlignment.Left;
                button.Padding = new Thickness(12, 0, 12, 0);
                actions.Children.Add(button);
            }

            var below = anchor.TranslatePoint(new Point(0, anchor.ActualHeight), WindowMenuLayer);
            var menu = new Grid
            {
                MinWidth = 202, HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Top,
                Margin = new Thickness(below.X, below.Y + 10, 0, 0), Background = Brushes.Transparent
            };
            menu.Children.Add(new PopupBackdrop { BackdropSource = Workspace });
            var frame = Card(actions, radius: 16, padding: new Thickness(5), outlined: false);
            frame.Background = Brushes.Transparent;
            menu.Children.Add(frame);

            WindowMenuLayer.Children.Add(menu);
            WindowMenuLayer.Visibility = Visibility.Visible;
            actions.Focus();
            Motion.Reveal(menu, milliseconds: 130, from: .7);
        }

        private void WindowMenuLayerMouseDown(object sender, MouseButtonEventArgs e)
        {
            if (e.OriginalSource != WindowMenuLayer) return;
            CloseWindowMenu(restoreFocus: false);
            e.Handled = true;
        }

        private bool CloseWindowMenu(bool restoreFocus = false)
        {
            if (WindowMenuLayer.Visibility != Visibility.Visible) return false;
            WindowMenuLayer.Visibility = Visibility.Collapsed;
            WindowMenuLayer.Children.Clear();
            if (restoreFocus && WindowMenuSlot.Content is Button anchor) anchor.Focus();
            return true;
        }

        private void ToggleMaximized()
        {
            if (WindowState == WindowState.Maximized) SystemCommands.RestoreWindow(this);
            else SystemCommands.MaximizeWindow(this);
        }

        private void ShowAbout()
        {
            var window = Dialog("О LettList", 420, 260, out var panel);
            panel.Children.Add(Text("LettList v" + Installed, 22, bold: true));
            var repo = Button("Версии на GitHub", () => Launch(Releases), "link");
            repo.HorizontalAlignment = HorizontalAlignment.Left;
            repo.Margin = new Thickness(0, 14, 0, 0);
            panel.Children.Add(repo);
            window.ShowDialog();
        }

        private async void CheckVersion()
        {
            if (checkingVersion) return;
            checkingVersion = true;
            Message("Проверяю версии на GitHub…");
            try
            {
                var newest = await LatestVersion();
                if (newest.CompareTo(Installed) <= 0)
                {
                    Message($"Установлена последняя версия · v{Installed}");
                    return;
                }
                var answer = MessageBox.Show(this, $"Доступна версия v{newest}. Открыть список версий на GitHub?",
                    "Обновление LettList", MessageBoxButton.YesNo, MessageBoxImage.Information);
                if (answer == MessageBoxResult.Yes) Launch(Releases);
            }
            catch (Exception ex) when (ex is HttpRequestException || ex is TaskCanceledException ||
                ex is InvalidOperationException || ex is TimeoutException || ex is ArgumentException)
            {
                var answer = MessageBox.Show(this,
                    "Не удалось проверить обновления. Открыть страницу релизов в браузере?",
                    "Версии LettList", MessageBoxButton.YesNo, MessageBoxImage.Information);
                if (answer == MessageBoxResult.Yes) Launch(Releases);
            }
            finally
            {
                checkingVersion = false;
            }
        }

        private static async Task<Version> LatestVersion()
        {
            var json = new JavaScriptSerializer();
            using (var releaseResponse = await UpdateClient.GetAsync("https://api.github.com/repos/mLeviGen/lettlist/releases/latest"))
            {
                if (releaseResponse.IsSuccessStatusCode)
                {
                    var body = json.Deserialize<Dictionary<string, object>>(await releaseResponse.Content.ReadAsStringAsync());
                    if (body != null && body.TryGetValue("tag_name", out var raw) &&
                        TryParseReleaseVersion(raw as string, out var releaseVersion))
                        return releaseVersion;
                }
            }

            using var tagsResponse = await UpdateClient.GetAsync("https://api.github.com/repos/mLeviGen/lettlist/tags?per_page=30");
            if (!tagsResponse.IsSuccessStatusCode) throw new InvalidOperationException();
            var tags = json.Deserialize<List<Dictionary<string, object>>>(await tagsResponse.Content.ReadAsStringAsync());
            return tags?.Select(item => item != null && item.TryGetValue("name", out var name) &&
                    TryParseReleaseVersion(name as string, out var version) ? version : null)
                .Where(version => version != null)
                .OrderByDescending(version => version)
                .FirstOrDefault() ?? throw new InvalidOperationException();

            static bool TryParseReleaseVersion(string tag, out Version version)
            {
                version = null;
                return !string.IsNullOrWhiteSpace(tag) &&
                    Version.TryParse(tag.Trim().TrimStart('v', 'V'), out version) &&
                    version.Build >= 0 && version.Revision < 0;
            }
        }

        private void RenderSettings()
        {
            Header("Настройки", null);
            RenderProfile();
            Section("Тема", 18);
            var cards = new UniformGrid { Columns = compact ? 2 : 3, Margin = new Thickness(-4, 0, -4, 0) };
            foreach (var preset in ThemePreset.All)
            {
                var active = (library.ThemeId ?? "silver") == preset.Id;
                var surface = new StackPanel();
                var strip = new Border
                {
                    Background = preset.Ground, CornerRadius = new CornerRadius(16),
                    Padding = new Thickness(11), Margin = new Thickness(0, 0, 0, 7), Height = 63
                };
                var highlight = new Border
                {
                    Background = preset.Surface, CornerRadius = new CornerRadius(14), Padding = new Thickness(10, 4, 10, 4),
                    Child = new TextBlock { Text = "LettList", Foreground = preset.Ink, FontWeight = FontWeights.SemiBold }
                };
                var dot = new Border
                {
                    Background = preset.Accent, CornerRadius = new CornerRadius(14), Width = 27, Height = 27,
                    Margin = new Thickness(9, 0, 0, 0), VerticalAlignment = VerticalAlignment.Center
                };
                dot.Child = new TextBlock
                {
                    Text = "✓", Foreground = preset.OnAccent, HorizontalAlignment = HorizontalAlignment.Center,
                    VerticalAlignment = VerticalAlignment.Center, FontSize = 14
                };
                strip.Child = Split(highlight, dot);
                surface.Children.Add(strip);
                var caption = Text(preset.Name, 14, bold: true);
                FrameworkElement flag = active ? Ui.Icon("check", 18, "Accent") : new Border();
                surface.Children.Add(Split(caption, flag));

                var option = Button(preset.Name, () =>
                {
                    if (library.ThemeId == preset.Id) return;
                    library.ThemeId = preset.Id;
                    ThemePreset.Apply(preset.Id);
                    CreateWindowMenu();
                    ApplyCaptionTheme();
                    Render(false, animate: false);
                    Save();
                }, background: "Surface");
                option.HorizontalContentAlignment = HorizontalAlignment.Stretch;
                option.Height = 116;
                option.Padding = new Thickness(12, 0, 12, 0);
                option.Margin = new Thickness(4, 0, 4, 8);
                option.BorderBrush = Brush(active ? "Accent" : "Edge");
                option.Content = surface;
                cards.Children.Add(option);
            }
            Page.Children.Add(cards);

            Section("Левое меню", 16);
            var position = Row(RailPosition("Сверху", false), RailPosition("По центру", true));
            ((FrameworkElement)position.Children[0]).Margin = new Thickness(0, 0, 8, 0);
            Page.Children.Add(position);

            Button RailPosition(string label, bool centered)
            {
                var active = library.RailCentered == centered;
                var button = Button(label, () =>
                {
                    if (library.RailCentered == centered) return;
                    library.RailCentered = centered;
                    Save();
                    Render(false);
                }, background: active ? "Accent" : "Surface", color: active ? "DarkInk" : "Ink");
                AutomationProperties.SetItemStatus(button, active ? "Выбрано" : "");
                return button;
            }
        }
    }
}
