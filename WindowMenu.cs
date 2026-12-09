using System;
using System.ComponentModel;
using System.Diagnostics;
using System.Linq;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using static LettList.Ui;

namespace LettList
{
    public partial class MainWindow
    {
        private static readonly Uri Releases = new Uri("https://github.com/mLeviGen/lettlist/tags");
        private static readonly Version Installed = Version.Parse(typeof(App).Assembly.GetName().Version.ToString(3));
        private bool checkingVersion;

        private void CreateWindowMenu()
        {
            Button burger = null;
            burger = Button("Меню окна", () => ShowWindowMenu(burger), "menu", null, "Dim", true);
            burger.Height = 36;
            burger.Margin = new Thickness(0, 0, 8, 0);
            WindowMenuSlot.Content = burger;
        }

        private void ShowWindowMenu(Button anchor)
        {
            var isMax = WindowState == WindowState.Maximized;
            Menu(anchor,
                ("Настройки", () => Navigate("settings")),
                (null, null),
                ("Свернуть", () => SystemCommands.MinimizeWindow(this)),
                (isMax ? "Восстановить" : "Развернуть", ToggleMaximized),
                (Topmost ? "Открепить поверх окон" : "Поверх окон", () => Topmost = !Topmost),
                ("Скрыть в трей", Close),
                (null, null),
                ("О приложении", ShowAbout),
                ("Проверить обновления", CheckVersion));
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
            var cards = new System.Windows.Controls.Primitives.UniformGrid { Columns = 2 };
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
                    UpdateChrome();
                    Render(false);
                    Motion.Reveal(PageScroll, 4, from: .7);
                    Save();
                }, background: "Surface");
                option.HorizontalContentAlignment = HorizontalAlignment.Stretch;
                option.Height = 116;
                option.Padding = new Thickness(12, 0, 12, 0);
                option.Margin = new Thickness(0, 0, 8, 8);
                option.BorderBrush = Brush(active ? "Accent" : "Edge");
                option.Content = surface;
                cards.Children.Add(option);
            }
            Page.Children.Add(cards);
        }
    }
}
