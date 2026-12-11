using System;
using System.ComponentModel;
using System.Diagnostics;
using System.Linq;
using System.Runtime.InteropServices;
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
        private static readonly Uri Releases = new Uri("https://github.com/mLeviGen/lettlist/releases");
        private static readonly Version Installed = Version.Parse(typeof(App).Assembly.GetName().Version.ToString(3));
        private Button maximizeButton;
        private Button titleProfileButton;
        private string openMenuTag;
        private bool captionHookAttached;
        private bool showAllThemes;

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
            burger = Button("Меню окна", () => ShowWindowMenu(burger), background: null);
            burger.Content = Ui.Icon("menu", 22, "Dim");
            burger.ToolTip = "Меню окна";
            burger.Padding = new Thickness(0);
            burger.Width = 34;
            burger.Height = 34;
            burger.BorderThickness = new Thickness(0);
            WindowMenuSlot.Content = burger;
            NavigationButtons.Children.Clear();
            backButton = HistoryButton("Назад", "back", () => MoveHistory(backHistory, forwardHistory));
            forwardButton = HistoryButton("Вперёд", "arrow", () => MoveHistory(forwardHistory, backHistory));
            NavigationButtons.Children.Add(backButton);
            NavigationButtons.Children.Add(forwardButton);

            CaptionButtons.Children.Clear();
            titleProfileButton = CreateTitleBarProfilePill();
            titleProfileButton.VerticalAlignment = VerticalAlignment.Center;
            titleProfileButton.Margin = new Thickness(0, 0, 12, 0);
            CaptionButtons.Children.Add(titleProfileButton);
            CaptionButtons.Children.Add(CaptionAction("Свернуть", "min", 18, () => SystemCommands.MinimizeWindow(this)));
            maximizeButton = CaptionAction("Развернуть", "max", 16, ToggleMaximized);
            CaptionButtons.Children.Add(maximizeButton);
            CaptionButtons.Children.Add(CaptionAction("Закрыть", "close", 18, Close, isClose: true));
            UpdateMaximizeGlyph();
        }

        private Button CaptionAction(string label, string glyph, double size, Action click, bool isClose = false)
        {
            var button = new Button
            {
                Style = (Style)FindResource(isClose ? "CaptionCloseButton" : "CaptionButton"),
                ToolTip = label,
                Content = Ui.Icon(glyph, size, null)
            };
            AutomationProperties.SetName(button, label);
            button.Click += (_, __) => click();
            return button;
        }

        private void UpdateMaximizeGlyph()
        {
            if (maximizeButton == null) return;
            bool max = WindowState == WindowState.Maximized;
            var label = max ? "Восстановить" : "Развернуть";
            maximizeButton.ToolTip = label;
            AutomationProperties.SetName(maximizeButton, label);
            maximizeButton.Content = Ui.Icon(max ? "restore" : "max", max ? 14 : 16, null);
        }

        private static Button HistoryButton(string label, string icon, Action click)
        {
            Button button = null;
            button = Button(label, () =>
            {
                click();
                if (button.IsMouseOver) Keyboard.ClearFocus();
            }, background: null);
            button.Content = Ui.Icon(icon, 22, "Dim");
            button.ToolTip = label;
            button.Padding = new Thickness(0);
            button.Height = 34;
            button.Width = 32;
            button.BorderThickness = new Thickness(0);
            ToolTipService.SetShowOnDisabled(button, true);
            return button;
        }

        private void ShowWindowMenu(Button anchor)
        {
            var wasBurger = WindowMenuLayer.Visibility == Visibility.Visible && openMenuTag == "burger";
            CloseWindowMenu(restoreFocus: false);
            if (wasBurger) return;
            openMenuTag = "burger";
            var isMax = WindowState == WindowState.Maximized;
            (string Label, Action Run)[] items =
            {
                ("Настройки", () => Navigate("settings")),
                ("Аккаунт LettID", ShowLettId),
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
            var wasProfile = openMenuTag == "profile";
            openMenuTag = null;
            WindowMenuLayer.Visibility = Visibility.Collapsed;
            WindowMenuLayer.Children.Clear();
            if (restoreFocus)
            {
                if (wasProfile && titleProfileButton != null) titleProfileButton.Focus();
                else if (WindowMenuSlot.Content is Button anchor) anchor.Focus();
            }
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

        private void SettingsSection(string label, double top = 0)
        {
            var upper = label.ToUpperInvariant();
            var heading = Text(string.Join("\u200A", upper.ToCharArray()), 12, "Dim");
            AutomationProperties.SetName(heading, upper);
            heading.Margin = new Thickness(4, top, 4, 9);
            Page.Children.Add(heading);
        }

        private void RenderSettings()
        {
            RenderProfile();
            SettingsSection("Тема", 28);
            Button ThemeCard(ThemePreset preset)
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
                    Child = new TextBlock { Text = "LettList", Foreground = preset.Ink, FontWeight = FontWeights.Medium }
                };
                var dot = new Border
                {
                    Background = preset.Accent, CornerRadius = new CornerRadius(9), Width = 18, Height = 18,
                    Margin = new Thickness(9, 0, 0, 0), VerticalAlignment = VerticalAlignment.Center
                };
                strip.Child = Split(highlight, dot);
                surface.Children.Add(strip);
                var caption = Text(preset.Name, 14, bold: active);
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
                return option;
            }

            const int previewCount = 4;
            var previewThemes = ThemePreset.All.Take(previewCount).ToArray();
            var previewGrid = new UniformGrid { Columns = compact ? 2 : Math.Min(4, previewThemes.Length), Margin = new Thickness(-4, 0, -4, 0) };
            foreach (var preset in previewThemes)
                previewGrid.Children.Add(ThemeCard(preset));
            Page.Children.Add(previewGrid);

            var extraThemes = ThemePreset.All.Skip(previewCount).ToArray();
            if (extraThemes.Length > 0)
            {
                var toggleThemes = Button(showAllThemes ? "Свернуть" : "Все темы", () =>
                {
                    showAllThemes = !showAllThemes;
                    Render(false, animate: false);
                }, showAllThemes ? "up" : "down", background: "Surface");
                toggleThemes.HorizontalAlignment = HorizontalAlignment.Center;
                toggleThemes.Margin = new Thickness(0, 6, 0, 10);
                Page.Children.Add(toggleThemes);

                if (showAllThemes)
                {
                    var extraGrid = new UniformGrid { Columns = compact ? 2 : 3, Margin = new Thickness(-4, 0, -4, 0) };
                    foreach (var preset in extraThemes)
                        extraGrid.Children.Add(ThemeCard(preset));
                    Page.Children.Add(extraGrid);
                }
            }

            SettingsSection("Левое меню", 20);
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
