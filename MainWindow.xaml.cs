using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.Globalization;
using System.Linq;
using System.Threading;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;
using static LettList.Ui;

namespace LettList
{
    public partial class MainWindow : Window
    {
        private readonly LibraryStore store;
        private readonly Library library;
        private readonly HashSet<string> refreshing = new HashSet<string>();
        private readonly DispatcherTimer reminderPoll = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1) };
        private readonly DispatcherTimer feedbackTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(4) };
        private readonly Dictionary<string, string> statuses = new Dictionary<string, string>
        {
            ["watching"] = "Смотрю", ["planned"] = "В планах", ["done"] = "Просмотрено"
        };
        private string page = "queue";
        private string filter = "all";
        private string category = "Тайтлы";
        private string collection;
        private readonly Stack<(string Page, string TitleId, string EpisodeKey)> backHistory = new();
        private readonly Stack<(string Page, string TitleId, string EpisodeKey)> forwardHistory = new();
        private Button backButton;
        private Button forwardButton;
        private readonly List<(string Page, Button Button, UIElement Idle, UIElement Active)> railTabs = new();
        private bool railCompact;
        private string railTheme;
        private int activeRailIndex = -1;
        private Title selected;
        private Episode current;
        private ComboBox episodes;
        private StackPanel episodeActions;
        private bool compact;
        private bool dirty;
        private string query = "";
        private CancellationTokenSource pageLoad;
        private double? pendingScroll;

        internal MainWindow(LibraryStore store, Library library)
        {
            this.store = store;
            this.library = library;
            ThemePreset.Apply(library.ThemeId);
            InitializeComponent();
            Icon = Ui.Brand();
            Width = Math.Min(Width, SystemParameters.WorkArea.Width - 16);
            Height = Math.Min(Height, SystemParameters.WorkArea.Height - 16);
            compact = Width < 830;
            CreateWindowMenu();
            SourceInitialized += (_, __) => InitializeCaption();
            Loaded += (_, __) => UpdateHeaderBackdrop();
            Closed += (_, __) => pageLoad?.Cancel();
            // The first rendered frame provides the final DWM caption button bounds.
            ContentRendered += (_, __) => ReserveCaptionButtons();
            StickyHeader.SizeChanged += (_, __) => UpdateHeaderBackdrop();
            PageScroll.ScrollChanged += (_, __) => HeaderBlur.Visibility =
                PageScroll.VerticalOffset > 0 ? Visibility.Visible : Visibility.Hidden;
            StickyHeader.PreviewMouseWheel += (_, e) =>
            {
                if (e.Handled || PageScroll.ScrollableHeight == 0) return;
                PageScroll.ScrollToVerticalOffset(PageScroll.VerticalOffset - e.Delta * .5);
                e.Handled = true;
            };
            StartCovers();
            Render();
            SizeChanged += (_, __) =>
            {
                ReserveCaptionButtons();
                bool narrow = ActualWidth < 830;
                if (compact == narrow) return;
                compact = narrow;
                Render(false);
            };
            StateChanged += (_, __) =>
            {
                CloseWindowMenu();
                collectionGrid?.InvalidateMeasure();
                Dispatcher.BeginInvoke((Action)ReserveCaptionButtons, DispatcherPriority.Loaded);
            };
            Deactivated += (_, __) => CloseWindowMenu();
            DpiChanged += (_, __) => Dispatcher.BeginInvoke((Action)ReserveCaptionButtons, DispatcherPriority.Loaded);
            PreviewKeyDown += (_, e) =>
            {
                if (e.Key == Key.N && Keyboard.Modifiers == ModifierKeys.Control)
                {
                    e.Handled = true;
                    if (page == "tasks") EditTask();
                    else AddTitle();
                }
                if (e.Key == Key.Escape && CloseWindowMenu(restoreFocus: true))
                {
                    e.Handled = true;
                }
                else if (e.Key == Key.Escape && page == "detail")
                {
                    e.Handled = MoveHistory(backHistory, forwardHistory);
                }
                else if (Keyboard.Modifiers == ModifierKeys.Alt && e.Key == Key.System)
                {
                    if (e.SystemKey == Key.Left) e.Handled = MoveHistory(backHistory, forwardHistory);
                    if (e.SystemKey == Key.Right) e.Handled = MoveHistory(forwardHistory, backHistory);
                }
            };
            reminderPoll.Tick += (_, __) => CheckReminders();
            reminderPoll.Start();
            StartBridge();
            feedbackTimer.Tick += (_, __) =>
            {
                feedbackTimer.Stop();
                Feedback.Visibility = Visibility.Collapsed;
            };
            if (store.Recovery != null) Message(store.Recovery);
        }

        private void UpdateHeaderBackdrop()
        {
            if (StickyHeader.ActualWidth <= 0 || StickyHeader.ActualHeight <= 0) return;
            HeaderSample.Viewbox = new Rect(0, 0, StickyHeader.ActualWidth, StickyHeader.ActualHeight);
            if (PageScroll.Template.FindName("PART_VerticalScrollBar", PageScroll) is ScrollBar bar)
                bar.Margin = new Thickness(0, StickyHeader.ActualHeight, 0, 9);
        }

        private (string Page, string TitleId, string EpisodeKey) CurrentPage =>
            page == "detail" ? (page, selected?.Id, current?.Key) : (page, null, null);

        private void Navigate(string target, Title title = null, Episode episode = null)
        {
            var previous = CurrentPage;
            bool changed = previous.Page != target || previous.TitleId != title?.Id;
            if (changed)
            {
                backHistory.Push(previous);
                forwardHistory.Clear();
            }
            ShowPage(target, title, episode, changed);
        }

        private bool MoveHistory(Stack<(string Page, string TitleId, string EpisodeKey)> from,
            Stack<(string Page, string TitleId, string EpisodeKey)> to)
        {
            DiscardMissingPages(from);
            if (from.Count == 0) return false;
            var next = from.Pop();
            var title = next.Page == "detail" ? library.Titles.Find(t => t.Id == next.TitleId) : null;
            var episode = title?.Episodes.Find(e => e.Key == next.EpisodeKey);
            to.Push(CurrentPage);
            ShowPage(next.Page, title, episode, true);
            return true;
        }

        private void DiscardMissingPages(Stack<(string Page, string TitleId, string EpisodeKey)> history)
        {
            var visible = CurrentPage;
            while (history.Count > 0)
            {
                var previous = history.Peek();
                bool samePage = previous.Page == visible.Page && previous.TitleId == visible.TitleId;
                if (!samePage && (previous.Page != "detail" || library.Titles.Any(title => title.Id == previous.TitleId)))
                    return;
                history.Pop();
            }
        }

        private void ShowPage(string target, Title title, Episode episode, bool animate)
        {
            page = target;
            selected = title;
            current = episode ?? title?.Next ?? title?.Episodes.LastOrDefault();
            Render(animate: animate);
        }

        private async void Render(bool top = true, bool animate = false)
        {
            double offset = top ? 0 : pendingScroll ?? PageScroll.VerticalOffset;
            pageLoad?.Cancel();
            pageLoad?.Dispose();
            pageLoad = new CancellationTokenSource();
            var token = pageLoad.Token;
            pendingScroll = offset;
            RenderRail();
            DiscardMissingPages(backHistory);
            DiscardMissingPages(forwardHistory);
            backButton.IsEnabled = backHistory.Count > 0;
            forwardButton.IsEnabled = forwardHistory.Count > 0;
            selectedQueueRow = null;
            selectedQueueTitleId = null;
            collectionGrid = null;
            ContinueDock.Content = null;
            Page.Children.Clear();
            if (PageHeader.ColumnDefinitions.Count == 0)
            {
                PageHeader.ColumnDefinitions.Add(new ColumnDefinition());
                PageHeader.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            }
            PageScroll.ScrollToTop();
            var target = page;
            Header(target switch
            {
                "detail" => selected?.Name,
                "tasks" => "Дела",
                "stats" => "Статистика",
                "settings" => "Настройки",
                _ => "Очередь просмотра"
            }, null);

            try
            {
                await Dispatcher.Yield(DispatcherPriority.Background);
                token.ThrowIfCancellationRequested();
                switch (target)
                {
                    case "detail": RenderDetail(); break;
                    case "tasks": await RenderTasksAsync(token); break;
                    case "stats": await RenderStatsAsync(token); break;
                    case "settings": RenderSettings(); break;
                    default: await RenderQueueAsync(token); break;
                }
                token.ThrowIfCancellationRequested();
                if (animate) Motion.Reveal(PageHeader, 4);
                if (offset > 0)
                {
                    await Dispatcher.Yield(DispatcherPriority.Loaded);
                    token.ThrowIfCancellationRequested();
                    PageScroll.ScrollToVerticalOffset(offset);
                }
                pendingScroll = null;
            }
            catch (OperationCanceledException) when (token.IsCancellationRequested || Dispatcher.HasShutdownStarted)
            {
                // A newer page render owns the viewport now.
            }
        }

        private void RenderRail()
        {
            RailColumn.Width = new GridLength(compact ? 54 : 72);
            RailPanel.VerticalAlignment = library.RailCentered ? VerticalAlignment.Center : VerticalAlignment.Top;
            bool rebuild = railTabs.Count == 0 || compact != railCompact || library.ThemeId != railTheme;
            if (rebuild)
            {
                railTabs.Clear();
                Rail.Children.Clear();
                railCompact = compact;
                railTheme = library.ThemeId;
                AddRail("queue", "Очередь");
                AddRail("tasks", "Дела");
                AddRail("stats", "Статистика");
                RailHighlight.Width = railTabs[0].Button.Width;
                RailHighlight.Height = railTabs[0].Button.Height;
            }

            var tab = page == "detail" ? "queue" : page;
            int next = railTabs.FindIndex(item => item.Page == tab);
            if (!rebuild && activeRailIndex == next) return;
            int fade = rebuild ? 0 : 155;
            if (next >= 0)
            {
                var button = railTabs[next].Button;
                double top = next * (button.Height + button.Margin.Top + button.Margin.Bottom);
                Motion.SlideTo(RailHighlightOffset, top, rebuild || activeRailIndex < 0 ? 0 : 210);
            }
            Motion.FadeTo(RailHighlight, next < 0 ? 0 : 1, fade);
            for (int i = 0; i < railTabs.Count; i++)
            {
                var item = railTabs[i];
                bool selected = i == next;
                Motion.FadeTo(item.Idle, selected ? 0 : 1, fade);
                Motion.FadeTo(item.Active, selected ? 1 : 0, fade);
                AutomationProperties.SetItemStatus(item.Button, selected ? "Выбрано" : "");
            }
            activeRailIndex = next;
        }

        private void AddRail(string target, string label)
        {
            var idle = Face("Dim", false);
            var active = Face("DarkInk", true);
            active.Opacity = 0;
            var button = Button(label, () =>
            {
                Motion.Pulse(RailScale);
                Navigate(target);
            }, background: null);
            button.Content = new Grid { IsHitTestVisible = false, Children = { idle, active } };
            button.Padding = new Thickness(0);
            button.Width = compact ? 39 : 54;
            button.Height = compact ? 39 : 47;
            button.ToolTip = label;
            button.Margin = new Thickness(0, 1, 0, 1);
            railTabs.Add((target, button, idle, active));
            Rail.Children.Add(button);

            StackPanel Face(string color, bool bold)
            {
                var face = new StackPanel { HorizontalAlignment = HorizontalAlignment.Center };
                face.Children.Add(Ui.Icon(target, 19, color));
                if (!compact)
                {
                    var caption = Text(label, 9.5, color, bold);
                    caption.Margin = new Thickness(0, 3, 0, 0);
                    caption.HorizontalAlignment = HorizontalAlignment.Center;
                    face.Children.Add(caption);
                }
                return face;
            }
        }

        private void Header(string title, string sub, params Button[] actions)
        {
            PageHeader.Children.Clear();
            var head = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 10, 0) };
            head.Children.Add(Text(title, compact ? 27 : 34, bold: true));
            if (!string.IsNullOrEmpty(sub))
            {
                var subtitle = Text(sub, 13, "Dim", wrap: compact);
                subtitle.Margin = new Thickness(0, 3, 0, 0);
                head.Children.Add(subtitle);
            }
            PageHeader.Children.Add(head);
            var tray = Row(actions);
            tray.VerticalAlignment = VerticalAlignment.Center;
            foreach (Button b in tray.Children) b.Margin = new Thickness(8, 0, 0, 0);
            Grid.SetColumn(tray, 1);
            PageHeader.Children.Add(tray);
        }

        private void Menu(Button anchor, params (string label, Action action)[] items)
        {
            var menu = CreateMenu(items);
            menu.PlacementTarget = anchor;
            menu.Placement = PlacementMode.Bottom;
            menu.IsOpen = true;
        }

        private static ContextMenu CreateMenu(params (string label, Action action)[] items)
        {
            var menu = new ContextMenu();
            foreach (var (label, action) in items)
            {
                if (label == null)
                {
                    menu.Items.Add(new Separator { Background = Brush("Edge"), Margin = new Thickness(7, 4, 7, 4) });
                    continue;
                }
                var item = new MenuItem { Header = label };
                item.Click += (_, __) => action();
                menu.Items.Add(item);
            }
            return menu;
        }

        private static FrameworkElement Empty(string text) => Card(Text(text, 14, "Dim", wrap: true), 16,
            padding: new Thickness(17), outlined: true);

        private void ToggleDemo()
        {
            if (library.Titles.Any(t => t.Demo))
            {
                library.Titles.RemoveAll(t => t.Demo);
                library.History.RemoveAll(e => e.Demo);
                Message("Демонстрационные тайтлы убраны.");
            }
            else
            {
                var samples = Samples.Create();
                var demo = samples.Titles.Where(t => library.Titles.All(saved => saved.CatalogId != t.CatalogId)).ToList();
                var ids = new HashSet<string>(demo.Select(t => t.Id));
                library.Titles.AddRange(demo);
                library.History.AddRange(samples.History.Where(e => ids.Contains(e.TitleId)));
                Message("Демонстрационные тайтлы добавлены.");
            }
            Save();
            if (!library.Titles.Any(t => t.Category == category))
            {
                category = "Тайтлы";
                collection = null;
            }
            Render(false);
        }

        private void OpenData()
        {
            try
            {
                System.IO.Directory.CreateDirectory(store.Folder);
                Process.Start(new ProcessStartInfo(store.Folder) { UseShellExecute = true });
            }
            catch (Exception ex) when (ex is System.IO.IOException || ex is UnauthorizedAccessException || ex is Win32Exception)
            {
                Message(ex.Message, true);
            }
        }

        private void Message(string text, bool error = false)
        {
            FeedbackText.Text = text;
            FeedbackText.Foreground = Brush(error ? "Error" : "Ink");
            Feedback.Visibility = Visibility.Visible;
            Motion.Reveal(Feedback, 3, 150, .4);
            feedbackTimer.Stop();
            feedbackTimer.Start();
        }

        private bool Save()
        {
            dirty = true;
            var saved = SavePending();
            if (saved) ScheduleBridge();
            return saved;
        }

        internal bool SavePending()
        {
            if (!dirty) return true;
            try
            {
                store.Save(library);
                dirty = false;
                return true;
            }
            catch (Exception ex) when (ex is System.IO.IOException || ex is UnauthorizedAccessException || ex is InvalidOperationException)
            {
                if (!IsVisible)
                {
                    Show();
                    Activate();
                }
                Message("Не удалось сохранить данные. " + ex.Message, true);
                return false;
            }
        }
    }
}
