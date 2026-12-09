using System;
using System.ComponentModel;
using System.Diagnostics;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Shell;
using static LettList.Ui;

namespace LettList
{
    public partial class MainWindow
    {
        private static readonly Uri Releases = new Uri("https://github.com/mLeviGen/lettlist/tags");
        private static readonly Version Installed = Version.Parse(typeof(App).Assembly.GetName().Version.ToString(3));
        private bool checkingVersion;

        private void InitializeCaption()
        {
            if (!SystemParameters.IsGlassEnabled)
            {
                WindowChrome.SetWindowChrome(this, null);
                return;
            }
            ApplyCaptionTheme();
        }

        private void ApplyCaptionTheme()
        {
            const int useImmersiveDarkMode = 20;
            const int borderColor = 34;
            const int captionColor = 35;
            var handle = new WindowInteropHelper(this).Handle;
            if (handle == IntPtr.Zero) return;

            var ground = ((SolidColorBrush)Brush("Ground")).Color;
            var surface = ((SolidColorBrush)Brush("Surface")).Color;
            var edge = ((SolidColorBrush)Brush("Edge")).Color;
            int dark = ground.R * 299 + ground.G * 587 + ground.B * 114 < 128000 ? 1 : 0;
            // Match the Surface overlay in MainWindow.xaml.
            int caption = ColorRef(Blend(ground.R, surface.R), Blend(ground.G, surface.G), Blend(ground.B, surface.B));
            int border = ColorRef(edge.R, edge.G, edge.B);
            DwmSetWindowAttribute(handle, useImmersiveDarkMode, ref dark, sizeof(int));
            DwmSetWindowAttribute(handle, captionColor, ref caption, sizeof(int));
            if (DwmSetWindowAttribute(handle, borderColor, ref border, sizeof(int)) == 0)
                WindowOutline.Visibility = Visibility.Collapsed;

            static int Blend(byte ground, byte surface) => (76 * ground + 24 * surface + 50) / 100;
            static int ColorRef(int r, int g, int b) => r | (g << 8) | (b << 16);
        }

        private void ReserveCaptionButtons()
        {
            const int captionButtonBounds = 5;
            if (!IsVisible || ActualWidth <= 0 || ActualHeight <= 0 || WindowState == WindowState.Minimized ||
                PresentationSource.FromVisual(this) is not HwndSource source ||
                DwmGetWindowAttribute(source.Handle, captionButtonBounds, out var buttons, Marshal.SizeOf<NativeRect>()) != 0 ||
                buttons.Right <= buttons.Left || buttons.Bottom <= buttons.Top)
                return;

            // Leave this region transparent so DWM can draw and hit-test its caption buttons.
            var toDip = source.CompositionTarget.TransformFromDevice;
            var topLeft = toDip.Transform(new Point(buttons.Left, buttons.Top));
            var bottomRight = toDip.Transform(new Point(buttons.Right, buttons.Bottom));
            Outer.Clip = new CombinedGeometry(GeometryCombineMode.Exclude,
                new RectangleGeometry(new Rect(0, 0, ActualWidth, ActualHeight)),
                new RectangleGeometry(new Rect(topLeft, bottomRight)));
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct NativeRect
        {
            public int Left, Top, Right, Bottom;
        }

        [DllImport("dwmapi.dll")]
        private static extern int DwmGetWindowAttribute(IntPtr handle, int attribute, out NativeRect bounds, int size);

        [DllImport("dwmapi.dll")]
        private static extern int DwmSetWindowAttribute(IntPtr handle, int attribute, ref int value, int size);

        private void CreateWindowMenu()
        {
            Button burger = null;
            burger = Button("Меню окна", () => ShowWindowMenu(burger), "menu", null, "Dim", true);
            burger.Width = 34;
            burger.Height = 34;
            burger.Margin = new Thickness(0, 0, 4, 0);
            WindowMenuSlot.Content = burger;
            NavigationButtons.Children.Clear();
            backButton = HistoryButton("Назад", "back", () => MoveHistory(backHistory, forwardHistory));
            forwardButton = HistoryButton("Вперёд", "arrow", () => MoveHistory(forwardHistory, backHistory));
            NavigationButtons.Children.Add(backButton);
            NavigationButtons.Children.Add(forwardButton);
        }

        private static Button HistoryButton(string label, string icon, Action click)
        {
            var button = Button(label, click, icon, null, "Dim", true);
            button.Height = 34;
            button.Width = 34;
            ToolTipService.SetShowOnDisabled(button, true);
            return button;
        }

        private void ShowWindowMenu(Button anchor)
        {
            if (CloseWindowMenu(restoreFocus: true)) return;
            var isMax = WindowState == WindowState.Maximized;
            (string Label, Action Run)[] items =
            {
                ("Настройки", () => Navigate("settings")),
                (null, null),
                ("Свернуть", () => SystemCommands.MinimizeWindow(this)),
                (isMax ? "Восстановить" : "Развернуть", ToggleMaximized),
                (Topmost ? "Открепить поверх окон" : "Поверх окон", () => Topmost = !Topmost),
                ("Скрыть в трей", Close),
                (null, null),
                ("О приложении", ShowAbout),
                ("Проверить обновления", CheckVersion)
            };

            var actions = new StackPanel();
            KeyboardNavigation.SetDirectionalNavigation(actions, KeyboardNavigationMode.Cycle);
            KeyboardNavigation.SetTabNavigation(actions, KeyboardNavigationMode.Cycle);
            Button first = null;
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
                    CloseWindowMenu(restoreFocus: true);
                    run();
                }, background: null);
                button.Height = 34;
                button.BorderThickness = new Thickness(0);
                button.FontWeight = FontWeights.Normal;
                button.HorizontalContentAlignment = HorizontalAlignment.Left;
                button.Padding = new Thickness(12, 0, 12, 0);
                actions.Children.Add(button);
                first ??= button;
            }

            var below = anchor.TranslatePoint(new Point(0, anchor.ActualHeight), WindowMenuLayer);
            var menu = new Grid
            {
                Width = 202, HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Top,
                Margin = new Thickness(below.X, below.Y + 10, 0, 0), Background = Brushes.Transparent
            };
            menu.Children.Add(new PopupBackdrop { BackdropSource = Workspace });
            var frame = Card(actions, radius: 12, padding: new Thickness(4), outlined: true);
            frame.Background = Brushes.Transparent;
            menu.Children.Add(frame);

            WindowMenuLayer.Children.Add(menu);
            WindowMenuLayer.Visibility = Visibility.Visible;
            first?.Focus();
            Motion.Reveal(menu, milliseconds: 130, from: .7);
        }

        private void WindowMenuLayerMouseDown(object sender, MouseButtonEventArgs e)
        {
            if (e.OriginalSource != WindowMenuLayer) return;
            CloseWindowMenu(restoreFocus: true);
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
            catch (Exception ex) when (ex is Win32Exception || ex is InvalidOperationException || ex is TimeoutException)
            {
                var answer = MessageBox.Show(this,
                    "Проверка приватного репозитория не удалась. Открыть список версий в браузере?",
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
            var start = new ProcessStartInfo
            {
                FileName = "gh.exe",
                Arguments = "api repos/mLeviGen/lettlist/tags?per_page=30 --jq .[].name",
                UseShellExecute = false, CreateNoWindow = true,
                RedirectStandardOutput = true, RedirectStandardError = true
            };
            start.EnvironmentVariables["GH_PROMPT_DISABLED"] = "1";
            using var gh = Process.Start(start) ?? throw new InvalidOperationException();
            var output = gh.StandardOutput.ReadToEndAsync();
            var errors = gh.StandardError.ReadToEndAsync();
            if (!await Task.Run(() => gh.WaitForExit(8000)))
            {
                try { gh.Kill(); } catch (InvalidOperationException) { }
                throw new TimeoutException();
            }
            await errors;
            if (gh.ExitCode != 0) throw new InvalidOperationException();
            return (await output).Split(new[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries)
                .Select(line => Version.TryParse(line.Trim().TrimStart('v'), out var version) ? version : null)
                .Where(version => version != null && version.Build >= 0 && version.Revision < 0)
                .OrderByDescending(version => version).FirstOrDefault() ?? throw new InvalidOperationException();
        }

        private void RenderSettings()
        {
            Header("Настройки", null);
            Section("Тема");
            var cards = new UniformGrid { Columns = 2, Margin = new Thickness(-4, 0, -4, 0) };
            foreach (var preset in ThemePreset.All)
            {
                var active = (library.ThemeId ?? "silver") == preset.Id;
                var surface = new StackPanel();
                var strip = new Border
                {
                    Background = preset.Ground, CornerRadius = new CornerRadius(12),
                    Padding = new Thickness(11), Margin = new Thickness(0, 0, 0, 7), Height = 63
                };
                var highlight = new Border
                {
                    Background = preset.Surface, CornerRadius = new CornerRadius(12), Padding = new Thickness(10, 4, 10, 4),
                    Child = new TextBlock { Text = "LettList", Foreground = preset.Ink, FontWeight = FontWeights.SemiBold }
                };
                var dot = new Border
                {
                    Background = preset.Accent, CornerRadius = new CornerRadius(13), Width = 27, Height = 27,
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
                    Render(false);
                    Motion.Reveal(Page, 4, from: .7);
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
