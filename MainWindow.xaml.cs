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
using System.Windows.Media.Animation;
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
        private readonly DispatcherTimer windowBoundsSave = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(500) };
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
        private int continueDockRevision;
        private bool continueDismissing;
        private int feedbackRevision;
        private TrackerServer trackerServer;
        private readonly Dictionary<string, double> trackedSeconds = new Dictionary<string, double>();
        private readonly Dictionary<string, double> episodeSeconds = new Dictionary<string, double>();
        private readonly HashSet<string> autoMarkedKeys = new HashSet<string>();
        private string lastTrackedSummary;

        internal MainWindow(LibraryStore store, Library library)
        {
            this.store = store;
            this.library = library;
            Ui.SetArtCacheFolder(System.IO.Path.Combine(store.Folder, "cache", "posters"));
            ThemePreset.Apply(library.ThemeId);
            InitializeComponent();
            FeedbackBackdrop.BackdropSource = Workspace;
            Icon = Ui.Brand();
            RestoreWindowBounds();
            compact = (WindowState == WindowState.Maximized ? SystemParameters.WorkArea.Width : Width) < 830;
            CreateWindowMenu();
            SourceInitialized += (_, __) => InitializeCaption();
            Loaded += (_, __) => UpdateHeaderBackdrop();
            Closing += (_, __) => SaveWindowBounds();
            Closed += (_, __) =>
            {
                windowBoundsSave.Stop();
                SaveWindowBounds();
                pageLoad?.Cancel();
                trackerServer?.Dispose();
            };
            windowBoundsSave.Tick += (_, __) =>
            {
                windowBoundsSave.Stop();
                SaveWindowBounds();
            };
            // The first rendered frame provides the final DWM caption button bounds.
            ContentRendered += (_, __) =>
            {
                ReserveCaptionButtons();
                if (Keyboard.FocusedElement == WindowMenuSlot.Content || WindowMenuSlot.IsKeyboardFocusWithin)
                    Keyboard.ClearFocus();
            };
            StickyHeader.SizeChanged += (_, __) => UpdateHeaderBackdrop();
            PageScroll.ScrollChanged += (_, __) => HeaderBlur.Visibility =
                PageScroll.VerticalOffset > 0 ? Visibility.Visible : Visibility.Hidden;
            PageScroll.AllowDrop = true;
            PageScroll.AddHandler(DragDrop.PreviewDragOverEvent, new DragEventHandler(ScrollQueueDuringDrag), true);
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
                ScheduleWindowBoundsSave();
                bool narrow = ActualWidth < 830;
                if (compact == narrow) return;
                compact = narrow;
                Render(false);
            };
            LocationChanged += (_, __) => ScheduleWindowBoundsSave();
            StateChanged += (_, __) =>
            {
                CloseWindowMenu();
                collectionGrid?.InvalidateMeasure();
                if (WindowState != WindowState.Minimized) SaveWindowBounds();
                Dispatcher.BeginInvoke((Action)ReserveCaptionButtons, DispatcherPriority.Loaded);
            };
            Deactivated += (_, __) => CloseWindowMenu();
            DpiChanged += (_, __) => Dispatcher.BeginInvoke((Action)ReserveCaptionButtons, DispatcherPriority.Loaded);
            PreviewKeyDown += (_, e) =>
            {
                if (e.Key == Key.N && Keyboard.Modifiers == ModifierKeys.Control)
                {
                    CloseWindowMenu();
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
            StartLettId();
            if (string.IsNullOrWhiteSpace(library.TrackerToken))
            {
                library.TrackerToken = TrackerServer.GenerateToken();
                dirty = true;
            }
            StartTracker();
            feedbackTimer.Tick += (_, __) => HideFeedback();
            if (store.Recovery != null) Message(store.Recovery);
        }

        private void RestoreWindowBounds()
        {
            double maxW = Math.Max(MinWidth, SystemParameters.VirtualScreenWidth);
            double maxH = Math.Max(MinHeight, SystemParameters.VirtualScreenHeight);
            if (library.WindowWidth is double savedW && !double.IsNaN(savedW) && !double.IsInfinity(savedW) && savedW >= MinWidth)
                Width = Math.Min(savedW, maxW);
            else
                Width = Math.Min(Width, SystemParameters.WorkArea.Width - 16);

            if (library.WindowHeight is double savedH && !double.IsNaN(savedH) && !double.IsInfinity(savedH) && savedH >= MinHeight)
                Height = Math.Min(savedH, maxH);
            else
                Height = Math.Min(Height, SystemParameters.WorkArea.Height - 16);

            if (library.WindowLeft is double savedL && !double.IsNaN(savedL) && !double.IsInfinity(savedL) &&
                library.WindowTop is double savedT && !double.IsNaN(savedT) && !double.IsInfinity(savedT))
            {
                double vLeft = SystemParameters.VirtualScreenLeft;
                double vTop = SystemParameters.VirtualScreenTop;
                double vRight = vLeft + SystemParameters.VirtualScreenWidth;
                double vBottom = vTop + SystemParameters.VirtualScreenHeight;
                if (savedL + Width >= vLeft + 120 && savedL <= vRight - 120 &&
                    savedT >= vTop - 16 && savedT <= vBottom - 48)
                {
                    WindowStartupLocation = WindowStartupLocation.Manual;
                    Left = savedL;
                    Top = savedT;
                }
            }

            if (library.WindowMaximized) WindowState = WindowState.Maximized;
        }

        private void ScheduleWindowBoundsSave()
        {
            if (!IsLoaded || WindowState == WindowState.Minimized) return;
            windowBoundsSave.Stop();
            windowBoundsSave.Start();
        }

        private bool CaptureWindowBounds()
        {
            if (!IsLoaded || WindowState == WindowState.Minimized) return false;
            bool maximized = WindowState == WindowState.Maximized;
            double left, top, width, height;
            if (maximized)
            {
                if (RestoreBounds.IsEmpty || RestoreBounds.Width < MinWidth || RestoreBounds.Height < MinHeight)
                {
                    if (library.WindowMaximized == maximized) return false;
                    library.WindowMaximized = maximized;
                    return true;
                }
                left = RestoreBounds.Left;
                top = RestoreBounds.Top;
                width = RestoreBounds.Width;
                height = RestoreBounds.Height;
            }
            else
            {
                if (ActualWidth < MinWidth || ActualHeight < MinHeight) return false;
                left = Left;
                top = Top;
                width = ActualWidth;
                height = ActualHeight;
            }

            bool changed = library.WindowMaximized != maximized ||
                !Near(library.WindowWidth, width) || !Near(library.WindowHeight, height) ||
                !Near(library.WindowLeft, left) || !Near(library.WindowTop, top);
            if (!changed) return false;

            library.WindowMaximized = maximized;
            library.WindowWidth = Math.Round(width);
            library.WindowHeight = Math.Round(height);
            library.WindowLeft = Math.Round(left);
            library.WindowTop = Math.Round(top);
            return true;

            static bool Near(double? a, double b) => a is double v && Math.Abs(v - b) < 1;
        }

        private void SaveWindowBounds()
        {
            if (!CaptureWindowBounds()) return;
            dirty = true;
            SavePending();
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
            if (!changed && episode?.Key == current?.Key) return;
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
            CloseWindowMenu();
            page = target;
            selected = title;
            current = episode ?? title?.Next ?? title?.ReleasedEpisodes.LastOrDefault();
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
            var target = page;
            bool keepContent = !top && !animate && (target == "stats" || target == "tasks");
            if (!continueDismissing && (target != "queue" || top || animate)) ShowContinueCard(null);
            if (!keepContent) Page.Children.Clear();
            if (PageHeader.ColumnDefinitions.Count == 0)
            {
                PageHeader.ColumnDefinitions.Add(new ColumnDefinition());
                PageHeader.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            }
            if (offset == 0) PageScroll.ScrollToTop();
            if (animate && SystemParameters.ClientAreaAnimation)
            {
                PageHeader.BeginAnimation(OpacityProperty, null);
                Page.BeginAnimation(OpacityProperty, null);
                PageHeader.Opacity = 0;
                Page.Opacity = 0;
            }
            else
            {
                PageHeader.BeginAnimation(OpacityProperty, null);
                Page.BeginAnimation(OpacityProperty, null);
                PageHeader.Opacity = 1;
                Page.Opacity = 1;
            }
            if (target == "settings")
                PageHeader.Children.Clear();
            else if (!keepContent)
                Header(target switch
                {
                    "detail" => selected?.Name,
                    "tasks" => "Дела",
                    "stats" => "Статистика",
                    _ => "Очередь просмотра"
                }, target == "detail" ? null : " ");

            try
            {
                await Dispatcher.Yield(DispatcherPriority.Background);
                token.ThrowIfCancellationRequested();
                switch (target)
                {
                    case "detail": RenderDetail(); break;
                    case "tasks": await RenderTasksAsync(token, keepContent); break;
                    case "stats": await RenderStatsAsync(token, keepContent); break;
                    case "settings": RenderSettings(); break;
                    default: await RenderQueueAsync(token); break;
                }
                token.ThrowIfCancellationRequested();
                PageHeader.Opacity = 1;
                Page.Opacity = 1;
                if (animate)
                {
                    Motion.Reveal(PageHeader, offset: 0, milliseconds: 180, from: 0);
                    Motion.Reveal(Page, offset: 0, milliseconds: 200, from: 0);
                }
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
            Button button = null;
            button = Button(label, () =>
            {
                if (page == target)
                {
                    if (PageScroll.VerticalOffset > 0) PageScroll.ScrollToTop();
                }
                else
                {
                    Motion.Pulse(RailScale);
                    Navigate(target);
                }
                if (button.IsMouseOver) Keyboard.ClearFocus();
            }, background: null);
            button.Content = new Grid { IsHitTestVisible = false, Children = { idle, active } };
            button.Style = (Style)FindResource("RowPill");
            button.BorderThickness = new Thickness(0);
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
                face.Children.Add(Ui.Icon(target, compact ? 20 : 22, color));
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
                    menu.Items.Add(MenuSeparator());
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

        private void ShowContinueCard(FrameworkElement card)
        {
            continueDockRevision++;
            continueDismissing = false;
            ContinueDock.BeginAnimation(OpacityProperty, null);
            ContinueDockOffset.BeginAnimation(TranslateTransform.YProperty, null);
            ContinueDock.Opacity = 1;
            ContinueDockOffset.Y = 0;
            ContinueDock.Content = card;
            ContinueDock.IsHitTestVisible = card != null;
            ContinueDock.Visibility = card == null ? Visibility.Collapsed : Visibility.Visible;
            Page.Margin = new Thickness(0, 0, 0, card != null ? 84 : 12);
        }

        private void DismissContinueCard(bool animate)
        {
            if (!animate || ContinueDock.Content == null || !SystemParameters.ClientAreaAnimation)
            {
                ShowContinueCard(null);
                return;
            }
            int revision = ++continueDockRevision;
            continueDismissing = true;
            ContinueDock.IsHitTestVisible = false;
            Page.Margin = new Thickness(0, 0, 0, 12);
            double distance = Math.Max(64, ContinueDock.ActualHeight + 24);
            var slide = new DoubleAnimation(0, distance, new Duration(TimeSpan.FromMilliseconds(220)))
            {
                EasingFunction = new CubicEase { EasingMode = EasingMode.EaseInOut }
            };
            var fade = new DoubleAnimation(ContinueDock.Opacity, 0, new Duration(TimeSpan.FromMilliseconds(180)))
            {
                EasingFunction = new CubicEase { EasingMode = EasingMode.EaseOut }
            };
            slide.Completed += (_, __) =>
            {
                if (revision != continueDockRevision) return;
                continueDismissing = false;
                ContinueDock.BeginAnimation(OpacityProperty, null);
                ContinueDockOffset.BeginAnimation(TranslateTransform.YProperty, null);
                ContinueDock.Content = null;
                ContinueDock.Opacity = 1;
                ContinueDockOffset.Y = 0;
                ContinueDock.Visibility = Visibility.Collapsed;
            };
            ContinueDockOffset.BeginAnimation(TranslateTransform.YProperty, slide);
            ContinueDock.BeginAnimation(OpacityProperty, fade);
        }

        private void RemoveDemoTitles()
        {
            library.Titles.RemoveAll(t => t.Demo);
            library.History.RemoveAll(e => e.Demo);
            Message("Демонстрационные тайтлы убраны.");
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
            feedbackRevision++;
            FeedbackText.Text = text;
            FeedbackText.Foreground = Brush(error ? "Error" : "Ink");
            Feedback.BeginAnimation(OpacityProperty, null);
            FeedbackOffset.BeginAnimation(TranslateTransform.YProperty, null);
            FeedbackScale.BeginAnimation(ScaleTransform.ScaleXProperty, null);
            FeedbackScale.BeginAnimation(ScaleTransform.ScaleYProperty, null);
            Feedback.Visibility = Visibility.Visible;
            Feedback.Opacity = 1;
            FeedbackOffset.Y = 0;
            FeedbackScale.ScaleX = 1;
            FeedbackScale.ScaleY = 1;
            if (SystemParameters.ClientAreaAnimation)
            {
                var ease = new CubicEase { EasingMode = EasingMode.EaseOut };
                var fade = new DoubleAnimation(0, 1, new Duration(TimeSpan.FromMilliseconds(200)))
                {
                    EasingFunction = ease, FillBehavior = FillBehavior.Stop
                };
                var slide = new DoubleAnimation(-16, 0, new Duration(TimeSpan.FromMilliseconds(230)))
                {
                    EasingFunction = ease, FillBehavior = FillBehavior.Stop
                };
                var scale = new DoubleAnimation(0.95, 1, new Duration(TimeSpan.FromMilliseconds(230)))
                {
                    EasingFunction = ease, FillBehavior = FillBehavior.Stop
                };
                Feedback.BeginAnimation(OpacityProperty, fade);
                FeedbackOffset.BeginAnimation(TranslateTransform.YProperty, slide);
                FeedbackScale.BeginAnimation(ScaleTransform.ScaleXProperty, scale);
                FeedbackScale.BeginAnimation(ScaleTransform.ScaleYProperty, scale);
            }
            feedbackTimer.Stop();
            feedbackTimer.Start();
        }

        private void HideFeedback()
        {
            feedbackTimer.Stop();
            if (Feedback.Visibility != Visibility.Visible) return;
            if (!SystemParameters.ClientAreaAnimation)
            {
                Feedback.Visibility = Visibility.Collapsed;
                return;
            }
            int revision = ++feedbackRevision;
            var ease = new CubicEase { EasingMode = EasingMode.EaseIn };
            var fade = new DoubleAnimation(Feedback.Opacity, 0, new Duration(TimeSpan.FromMilliseconds(210)))
            {
                EasingFunction = ease
            };
            var slide = new DoubleAnimation(FeedbackOffset.Y, -14, new Duration(TimeSpan.FromMilliseconds(220)))
            {
                EasingFunction = ease
            };
            var scale = new DoubleAnimation(FeedbackScale.ScaleX, 0.96, new Duration(TimeSpan.FromMilliseconds(220)))
            {
                EasingFunction = ease
            };
            fade.Completed += (_, __) =>
            {
                if (revision != feedbackRevision) return;
                Feedback.BeginAnimation(OpacityProperty, null);
                FeedbackOffset.BeginAnimation(TranslateTransform.YProperty, null);
                FeedbackScale.BeginAnimation(ScaleTransform.ScaleXProperty, null);
                FeedbackScale.BeginAnimation(ScaleTransform.ScaleYProperty, null);
                Feedback.Opacity = 1;
                FeedbackOffset.Y = 0;
                FeedbackScale.ScaleX = 1;
                FeedbackScale.ScaleY = 1;
                Feedback.Visibility = Visibility.Collapsed;
            };
            Feedback.BeginAnimation(OpacityProperty, fade);
            FeedbackOffset.BeginAnimation(TranslateTransform.YProperty, slide);
            FeedbackScale.BeginAnimation(ScaleTransform.ScaleXProperty, scale);
            FeedbackScale.BeginAnimation(ScaleTransform.ScaleYProperty, scale);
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
            if (CaptureWindowBounds()) dirty = true;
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

        private static readonly HashSet<string> GenericTrackerPaths = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
        {
            "/watch", "/video", "/anime", "/catalog", "/series", "/movie", "/film", "/player", "/embed", "/index", "/index.html", "/main", "/home"
        };

        private void StartTracker()
        {
            StopTracker();
            if (!library.TrackerEnabled) return;
            trackerServer = new TrackerServer(
                () => library.TrackerToken,
                () => new { ok = true, app = "lettlist", version = 1, active = lastTrackedSummary },
                ev =>
                {
                    if (Dispatcher.HasShutdownStarted || Dispatcher.HasShutdownFinished)
                        return new { ok = false, error = "closing" };
                    try
                    {
                        return Dispatcher.Invoke(() => HandleTrackerEvent(ev));
                    }
                    catch (OperationCanceledException)
                    {
                        return new { ok = false, error = "closing" };
                    }
                });
            trackerServer.Start();
        }

        private void StopTracker()
        {
            trackerServer?.Dispose();
            trackerServer = null;
        }

        private object HandleTrackerEvent(TrackerEvent ev)
        {
            if (ev == null) return new { ok = true, matched = (string)null };
            if (IsExcludedTrackerSite(ev.pageUrl) || IsExcludedTrackerSite(ev.frameUrl))
                return new { ok = true, ignored = true };
            var title = MatchTrackerTitle(ev);
            if (title == null) return new { ok = true, matched = (string)null };

            double delta = double.IsNaN(ev.deltaSeconds) || double.IsInfinity(ev.deltaSeconds)
                ? 0 : Math.Max(0, Math.Min(60, ev.deltaSeconds));
            bool statusChanged = false;
            title.LastOpened = DateTime.UtcNow.Ticks;
            if (title.IsWatchTitle && title.Status == "planned" && (delta > 0 || ev.ended))
            {
                title.Status = "watching";
                statusChanged = true;
            }

            Episode ep = null;
            WatchPart observedPart = null;
            if (ev.episode is int epNum && epNum > 0)
            {
                var matches = title.Episodes.Where(e => (ev.season == null || e.Season == ev.season) && e.Number == epNum).Take(2).ToArray();
                if (matches.Length == 1) ep = matches[0];
                var part = FindObservedWatchPart(title, ev.season, epNum);
                if (part != null && (ep == null || ep.Season == part.Season))
                {
                    ep ??= title.Episodes.FirstOrDefault(e => e.Season == part.Season && e.Number == epNum);
                    if (ep == null || epNum > part.Released) observedPart = part;
                    if (ep == null)
                    {
                        ep = Episode.Manual(part.Season, epNum);
                        ep.Minutes = part.Minutes;
                        if (part.Season < 0) ep.PartName = part.Name;
                    }
                }
                else if (ep != null && title.Part(ep.Season) is WatchPart known && epNum > known.Released)
                {
                    ep = null;
                }
            }
            else
            {
                ep = title.Next;
            }

            trackedSeconds.TryGetValue(title.Id, out var acc);
            acc += delta;

            int addedMin = 0;
            bool changed = statusChanged;
            if (acc >= 60)
            {
                int wholeMin = (int)(acc / 60.0);
                acc -= wholeMin * 60.0;
                addedMin = wholeMin;
                RecordWatchedTime(title, ep, wholeMin);
                changed = true;
            }
            trackedSeconds[title.Id] = acc;

            bool validDuration = !double.IsNaN(ev.duration) && !double.IsInfinity(ev.duration) && ev.duration > 0;
            bool validTime = !double.IsNaN(ev.currentTime) && !double.IsInfinity(ev.currentTime) && ev.currentTime >= 0;
            // Players that hide their real position never reach 85%, so also count the
            // episode once 85% of its runtime has actually been played.
            string epTimeKey = ep != null ? $"{title.Id}/{ep.Key}" : null;
            double epPlayed = 0;
            if (epTimeKey != null)
            {
                episodeSeconds.TryGetValue(epTimeKey, out epPlayed);
                epPlayed += delta;
                episodeSeconds[epTimeKey] = epPlayed;
            }
            double epRuntime = ep != null && ep.Minutes > 0 ? ep.Minutes * 60.0 : (validDuration ? ev.duration : 0);
            bool reachedByTime = ep != null && epRuntime >= 120 && epPlayed >= epRuntime * 0.85;
            bool reachedThreshold = ev.ended || (validDuration && validTime && ev.duration >= 120 && ev.currentTime / ev.duration >= 0.85) || reachedByTime;
            string markKey = $"{title.Id}:{ep?.Key ?? ev.pageUrl ?? ""}";
            bool marked = false;

            if (reachedThreshold && ep != null && !title.Watched.Contains(ep.Key) && autoMarkedKeys.Add(markKey))
            {
                bool alreadyLoggedTime = HasRecentTimeEntry(title.Id, ep.Key);
                double fallbackMin = ep.Minutes > 0 ? ep.Minutes : (validDuration ? ev.duration / 60.0 : 0);
                int mins = alreadyLoggedTime ? 0 : Math.Max(1, (int)Math.Round(acc >= 30 ? acc / 60.0 : fallbackMin));
                trackedSeconds[title.Id] = 0;
                episodeSeconds.Remove(epTimeKey);
                if (observedPart != null)
                {
                    var parts = title.WatchParts.Select(part => part.Copy()).ToList();
                    var updated = parts.Find(part => part.Season == observedPart.Season);
                    updated.Released = Math.Max(updated.Released, ep.Number);
                    ApplyWatchPlan(title, parts);
                    ep = title.Episodes.Find(e => e.Season == ep.Season && e.Number == ep.Number);
                }
                title.SetWatched(ep, true);
                library.History.Add(new WatchEvent
                {
                    Id = Guid.NewGuid().ToString("N"),
                    TitleId = title.Id,
                    TitleName = title.Name,
                    Action = "watched",
                    EpisodeKey = ep.Key,
                    Description = ep.Short,
                    Minutes = mins,
                    At = DateTime.UtcNow.Ticks,
                    Demo = title.Demo
                });
                addedMin += mins;
                marked = true;
                Save();
                Message($"Автоотметка: {title.Name} · {ep.Short}");
                RefreshAfterTracker(title);
            }
            else if (reachedThreshold && title.Episodes.Count == 0 && (title.WatchParts?.Count ?? 0) == 0 &&
                title.IsWatchTitle && autoMarkedKeys.Add(markKey))
            {
                bool alreadyLoggedTime = HasRecentTimeEntry(title.Id, null);
                double fallbackMin = validDuration ? ev.duration / 60.0 : 0;
                int mins = alreadyLoggedTime ? 0 : Math.Max(1, (int)Math.Round(acc >= 30 ? acc / 60.0 : fallbackMin));
                trackedSeconds[title.Id] = 0;
                library.History.Add(new WatchEvent
                {
                    Id = Guid.NewGuid().ToString("N"),
                    TitleId = title.Id,
                    TitleName = title.Name,
                    Action = "watched",
                    EpisodeKey = null,
                    Description = null,
                    Minutes = mins,
                    At = DateTime.UtcNow.Ticks,
                    Demo = title.Demo
                });
                addedMin += mins;
                marked = true;
                Save();
                Message($"Засчитан просмотр: {title.Name}");
                RefreshAfterTracker(title);
            }
            else if (changed)
            {
                Save();
                if (addedMin > 0 && page == "stats") Render(false);
                else if (statusChanged) RefreshAfterTracker(title);
            }

            lastTrackedSummary = ep != null ? $"{title.Name} · {ep.Short}" : title.Name;
            return new { ok = true, matched = title.Name, episode = ep?.Short, minutesAdded = addedMin, autoWatched = marked };
        }

        private void RecordWatchedTime(Title title, Episode ep, int minutes)
        {
            long now = DateTime.UtcNow.Ticks;
            long cutoff = now - TimeSpan.FromMinutes(30).Ticks;
            var recent = library.History.LastOrDefault(h =>
                h.Action == "time" && h.TitleId == title.Id && h.EpisodeKey == ep?.Key && h.At >= cutoff);
            if (recent != null)
            {
                recent.Minutes += minutes;
                recent.At = now;
                return;
            }
            library.History.Add(new WatchEvent
            {
                Id = Guid.NewGuid().ToString("N"),
                TitleId = title.Id,
                TitleName = title.Name,
                Action = "time",
                EpisodeKey = ep?.Key,
                Description = ep?.Short,
                Minutes = minutes,
                At = now,
                Demo = title.Demo
            });
        }

        private bool HasRecentTimeEntry(string titleId, string episodeKey)
        {
            long cutoff = DateTime.UtcNow.Ticks - TimeSpan.FromMinutes(45).Ticks;
            return library.History.Any(h =>
                h.Action == "time" && h.TitleId == titleId && h.EpisodeKey == episodeKey && h.At >= cutoff);
        }

        private void RefreshAfterTracker(Title title)
        {
            if (page == "queue")
            {
                if (category == "Тайтлы")
                    ShowContinueCard(ContinueCard());
            }
            else if (page == "detail" && selected == title)
            {
                current = title.Next ?? title.ReleasedEpisodes.LastOrDefault();
                Render(false);
            }
        }

        private Title MatchTrackerTitle(TrackerEvent ev)
        {
            var candidates = library.Titles.OrderBy(t => t.Demo ? 1 : 0).ToList();
            var (evHost, evPath) = NormalizeTrackerUrl(ev.pageUrl);
            if (evHost == null)
                (evHost, evPath) = NormalizeTrackerUrl(ev.frameUrl);

            if (evHost != null)
            {
                // 1a. Exact normalized host + path match.
                foreach (var title in candidates)
                {
                    foreach (var url in new[] { title.SourceUrl, title.Link })
                    {
                        var (host, path) = NormalizeTrackerUrl(url);
                        if (host != null && host == evHost && path == evPath)
                            return title;
                    }
                }

                // 1b. Same host with URL path prefix match (e.g. /anime/slug/episode-3).
                Title bestHostPrefix = null;
                int bestHostPrefixLen = 0;
                foreach (var title in candidates)
                {
                    if (bestHostPrefix != null && !bestHostPrefix.Demo && title.Demo) break;
                    foreach (var url in new[] { title.SourceUrl, title.Link })
                    {
                        var (host, path) = NormalizeTrackerUrl(url);
                        if (host != null && host == evHost && path.Length > 1 &&
                            evPath.StartsWith(path + "/", StringComparison.Ordinal) && path.Length > bestHostPrefixLen)
                        {
                            bestHostPrefix = title;
                            bestHostPrefixLen = path.Length;
                        }
                    }
                }
                if (bestHostPrefix != null) return bestHostPrefix;

                // 2. Same path slug match across mirrors (e.g. /catalog/item/basnya).
                if (IsSpecificTrackerPath(evPath))
                {
                    Title bestSlug = null;
                    int bestSlugLen = 0;
                    foreach (var title in candidates)
                    {
                        if (bestSlug != null && !bestSlug.Demo && title.Demo) break;
                        foreach (var url in new[] { title.SourceUrl, title.Link })
                        {
                            var (_, path) = NormalizeTrackerUrl(url);
                            if (!IsSpecificTrackerPath(path)) continue;
                            bool exact = evPath == path;
                            bool prefix = !exact && path.Count(c => c == '/') >= 2 &&
                                evPath.StartsWith(path + "/", StringComparison.Ordinal);
                            if ((exact || prefix) && path.Length > bestSlugLen)
                            {
                                bestSlug = title;
                                bestSlugLen = path.Length;
                            }
                        }
                    }
                    if (bestSlug != null) return bestSlug;
                }
            }

            // 3. Fallback: pageTitle contains title.Name (length >= 4, preferring longest match).
            var pageTitle = ev.pageTitle?.Trim();
            if (!string.IsNullOrEmpty(pageTitle))
            {
                Title bestName = null;
                int bestNameLen = 0;
                foreach (var title in candidates)
                {
                    if (bestName != null && !bestName.Demo && title.Demo) break;
                    var name = title.Name?.Trim();
                    if (string.IsNullOrEmpty(name) || name.Length < 4) continue;
                    if (pageTitle.IndexOf(name, StringComparison.OrdinalIgnoreCase) >= 0 && name.Length > bestNameLen)
                    {
                        bestName = title;
                        bestNameLen = name.Length;
                    }
                }
                if (bestName != null) return bestName;
            }

            return null;
        }

        private static bool IsSpecificTrackerPath(string path) =>
            !string.IsNullOrEmpty(path) && path.Length >= 4 && !GenericTrackerPaths.Contains(path);

        private static (string Host, string Path) NormalizeTrackerUrl(string raw)
        {
            var uri = Links.Parse(raw);
            if (uri == null) return (null, null);
            var host = uri.Host.ToLowerInvariant();
            string[] prefixes = { "www.", "old.", "ru.", "site.", "m." };
            bool stripped;
            do
            {
                stripped = false;
                foreach (var prefix in prefixes)
                {
                    if (host.StartsWith(prefix, StringComparison.Ordinal) && host.Length > prefix.Length + 3)
                    {
                        host = host.Substring(prefix.Length);
                        stripped = true;
                        break;
                    }
                }
            } while (stripped);

            string rawPath = uri.AbsolutePath ?? "/";
            try { rawPath = Uri.UnescapeDataString(rawPath); } catch (UriFormatException) { }
            var path = rawPath.TrimEnd('/').ToLowerInvariant();
            if (path.Length == 0) path = "/";
            return (host, path);
        }

        private static string TrackerHost(string value)
        {
            value = value.Trim();
            var uri = Links.Parse(value.Contains("://") ? value : "https://" + value);
            return uri?.IdnHost.TrimEnd('.').ToLowerInvariant();
        }

        private bool IsExcludedTrackerSite(string value)
        {
            var uri = Links.Parse(value);
            if (uri == null) return false;
            var host = uri.IdnHost.TrimEnd('.');
            return (library.TrackerExcludedSites ?? new List<string>()).Any(site =>
                host.Equals(site, StringComparison.OrdinalIgnoreCase) ||
                host.EndsWith("." + site, StringComparison.OrdinalIgnoreCase));
        }

        private void TrackerDialog()
        {
            var dialog = Dialog("Трекер браузера", 530, 530, out var panel);
            var desc = Text(
                $"Локальный трекер слушает http://127.0.0.1:{TrackerServer.Port} для расширения Firefox (и будущих браузерных интеграций) и автоматически отмечает просмотренные серии.",
                13.5, "Dim", wrap: true);
            desc.Margin = new Thickness(0, 0, 0, 10);
            panel.Children.Add(desc);

            var enabled = new CheckBox
            {
                Content = $"Включить локальный трекер (127.0.0.1:{TrackerServer.Port})",
                Foreground = Brush("Ink"),
                IsChecked = library.TrackerEnabled,
                Margin = new Thickness(0, 0, 0, 8)
            };
            AutomationName(enabled, "Включить локальный трекер");
            panel.Children.Add(enabled);

            string statusLabel;
            string statusColor;
            if (trackerServer != null && trackerServer.IsRunning)
            {
                statusLabel = $"Работает · http://127.0.0.1:{TrackerServer.Port}";
                statusColor = "Dim";
            }
            else if (!library.TrackerEnabled)
            {
                statusLabel = "Выключен";
                statusColor = "Dim";
            }
            else if (!string.IsNullOrWhiteSpace(trackerServer?.LastError))
            {
                statusLabel = "Ошибка: " + trackerServer.LastError;
                statusColor = "Error";
            }
            else
            {
                statusLabel = "Выключен";
                statusColor = "Dim";
            }
            var status = Text(statusLabel, 12.5, statusColor, wrap: true);
            status.Margin = new Thickness(0, 0, 0, 10);
            panel.Children.Add(status);

            var tokenCaption = Text("Токен доступа", 12, "Dim", true);
            tokenCaption.Margin = new Thickness(0, 2, 0, 5);
            panel.Children.Add(tokenCaption);

            var tokenBox = Input("Токен доступа", library.TrackerToken ?? "", 128);
            tokenBox.IsReadOnly = true;
            tokenBox.Margin = new Thickness(0, 0, 0, 8);
            panel.Children.Add(tokenBox);

            var copy = Button("Скопировать токен", () =>
            {
                if (string.IsNullOrWhiteSpace(library.TrackerToken))
                {
                    library.TrackerToken = TrackerServer.GenerateToken();
                    tokenBox.Text = library.TrackerToken;
                    Save();
                }
                else
                {
                    SavePending();
                }
                try
                {
                    Clipboard.SetText(library.TrackerToken);
                    Message("Токен скопирован.");
                }
                catch (System.Runtime.InteropServices.ExternalException ex)
                {
                    Message("Не удалось скопировать токен: " + ex.Message, true);
                }
            });
            copy.Margin = new Thickness(0, 0, 8, 0);

            var regenerate = Button("Обновить токен", () =>
            {
                library.TrackerToken = TrackerServer.GenerateToken();
                tokenBox.Text = library.TrackerToken;
                Save();
                Message("Токен обновлён.");
            }, background: null, color: "Dim");

            var tokenButtons = Row(copy, regenerate);
            tokenButtons.Margin = new Thickness(0, 0, 0, 10);
            panel.Children.Add(tokenButtons);

            var hint = Text(
                "Расширение для Firefox находится в папке extension/ репозитория (about:debugging → Загрузить временное дополнение).",
                12, "Dim", wrap: true);
            hint.Margin = new Thickness(0, 2, 0, 8);
            panel.Children.Add(hint);

            var excluded = Field(panel, "Исключённые сайты (по одному в строке)",
                string.Join(Environment.NewLine, library.TrackerExcludedSites ?? new List<string>()), 4096);
            excluded.AcceptsReturn = true;
            excluded.Height = 90;
            excluded.VerticalScrollBarVisibility = ScrollBarVisibility.Auto;

            var done = Button("Готово", () =>
            {
                bool want = enabled.IsChecked == true;
                var sites = excluded.Text.Split(new[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries)
                    .Select(TrackerHost).Where(host => !string.IsNullOrEmpty(host)).Distinct().ToList();
                bool changed = library.TrackerEnabled != want ||
                    !sites.SequenceEqual(library.TrackerExcludedSites ?? new List<string>());
                library.TrackerExcludedSites = sites;
                library.TrackerEnabled = want;
                if (want)
                {
                    if (trackerServer == null || !trackerServer.IsRunning) StartTracker();
                }
                else
                {
                    StopTracker();
                }
                if (changed || dirty) Save();
                dialog.Close();
            }, "check", "Accent", "DarkInk");
            done.IsDefault = true;
            var actions = Row(done);
            actions.Margin = new Thickness(0, 8, 0, 0);
            actions.HorizontalAlignment = HorizontalAlignment.Right;
            panel.Children.Add(actions);

            dialog.ShowDialog();
        }
    }
}
