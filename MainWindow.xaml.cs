using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.Globalization;
using System.Linq;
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
        private const string OpenTitleHint = "Дважды щёлкните по строке, чтобы открыть карточку";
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
        private Button selectedQueueRow;
        private Button dockDetails;
        private Popup dockPopup;
        private Title selected;
        private Episode current;
        private ComboBox episodes;
        private StackPanel episodeActions;
        private bool compact;
        private bool dirty;
        private string query = "";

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
            UpdateChrome();
            Loaded += (_, __) => UpdateHeaderBackdrop();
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
                bool narrow = ActualWidth < 830;
                if (compact == narrow) return;
                compact = narrow;
                Render(false);
            };
            StateChanged += (_, __) => UpdateChrome();
            Deactivated += (_, __) => CloseDockDetails();
            Dock.SizeChanged += (_, __) => CloseDockDetails();
            PreviewMouseDown += (_, __) =>
            {
                if (dockDetails?.IsMouseOver != true) CloseDockDetails();
            };
            PreviewKeyDown += (_, e) =>
            {
                if (e.Key == Key.N && Keyboard.Modifiers == ModifierKeys.Control)
                {
                    e.Handled = true;
                    if (page == "tasks") EditTask();
                    else AddTitle();
                }
                if (e.Key == Key.Escape && dockPopup?.IsOpen == true)
                {
                    dockPopup.IsOpen = false;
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

        private void UpdateChrome()
        {
            WindowButtons.Children.Clear();
            var max = WindowState == WindowState.Maximized;
            WindowButtons.Children.Add(Button("Свернуть", () => SystemCommands.MinimizeWindow(this), "min", null, "Dim", true));
            WindowButtons.Children.Add(Button(max ? "Восстановить" : "Развернуть",
                ToggleMaximized, max ? "restore" : "max", null, "Dim", true));
            WindowButtons.Children.Add(Button("Скрыть в трей", Close, "close", null, "Dim", true));
        }

        private void UpdateHeaderBackdrop()
        {
            if (StickyHeader.ActualWidth <= 0 || StickyHeader.ActualHeight <= 0) return;
            HeaderSample.Viewbox = new Rect(0, 0, StickyHeader.ActualWidth, StickyHeader.ActualHeight);
            if (PageScroll.Template.FindName("PART_VerticalScrollBar", PageScroll) is ScrollBar bar)
                bar.Margin = new Thickness(0, StickyHeader.ActualHeight, 0, 0);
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
            Render();
            if (animate)
            {
                Motion.Reveal(Page, 7);
                Motion.Reveal(PageHeader, 4);
            }
        }

        private void Render(bool top = true)
        {
            RenderRail();
            DiscardMissingPages(backHistory);
            DiscardMissingPages(forwardHistory);
            backButton.IsEnabled = backHistory.Count > 0;
            forwardButton.IsEnabled = forwardHistory.Count > 0;
            PageFrame.Margin = new Thickness(10, 0, compact ? 10 : 16, 0);
            var railWidth = RailColumn.Width.Value;
            Dock.Margin = new Thickness(railWidth, 4, railWidth, 11);
            selectedQueueRow = null;
            Page.Children.Clear();
            PageHeader.Children.Clear();
            PageHeader.ColumnDefinitions.Clear();
            PageHeader.ColumnDefinitions.Add(new ColumnDefinition());
            PageHeader.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            switch (page)
            {
                case "detail": RenderDetail(); break;
                case "tasks": RenderTasks(); break;
                case "stats": RenderStats(); break;
                case "settings": RenderSettings(); break;
                default: RenderQueue(); break;
            }
            RenderDock();
            if (top) PageScroll.ScrollToTop();
        }

        private void RenderRail()
        {
            RailColumn.Width = new GridLength(compact ? 54 : 72);
            RailPanel.VerticalAlignment = library.RailCentered ? VerticalAlignment.Center : VerticalAlignment.Top;
            Rail.Children.Clear();
            AddRail("queue", "Очередь");
            AddRail("tasks", "Дела");
            AddRail("stats", "Статистика");
        }

        private void AddRail(string target, string label)
        {
            var active = target == page || (page == "detail" && target == "queue");
            var content = new StackPanel { HorizontalAlignment = HorizontalAlignment.Center };
            var fg = active ? "DarkInk" : "Dim";
            content.Children.Add(Ui.Icon(target, 19, fg));
            if (!compact)
            {
                var caption = Text(label, 9.5, fg, active);
                caption.Margin = new Thickness(0, 3, 0, 0);
                caption.HorizontalAlignment = HorizontalAlignment.Center;
                content.Children.Add(caption);
            }

            var button = Button(label, () => Navigate(target), background: active ? "Accent" : null, color: fg);
            button.Content = content;
            button.Padding = new Thickness(0);
            button.Width = compact ? 39 : 54;
            button.Height = compact ? 39 : 47;
            button.ToolTip = label;
            button.Margin = new Thickness(0, 1, 0, 1);
            Rail.Children.Add(button);
        }

        private void Header(string title, string sub, params Button[] actions)
        {
            var head = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 10, 0) };
            head.Children.Add(Text(title, compact ? 29 : 36, bold: true));
            if (!string.IsNullOrEmpty(sub))
            {
                var subtitle = Text(sub, 13, "Dim", wrap: compact);
                subtitle.Margin = new Thickness(0, 4, 0, 0);
                head.Children.Add(subtitle);
            }
            PageHeader.Children.Add(head);
            var tray = Row(actions);
            tray.VerticalAlignment = VerticalAlignment.Center;
            foreach (Button b in tray.Children) b.Margin = new Thickness(8, 0, 0, 0);
            Grid.SetColumn(tray, 1);
            PageHeader.Children.Add(tray);
        }

        private void RenderQueue()
        {
            var watching = library.Titles.Count(t => t.IsWatchTitle && t.Status == "watching");
            var planned = library.Titles.Count(t => t.IsWatchTitle && t.Status == "planned");
            var hasDemo = library.Titles.Any(t => t.Demo);
            var more = Button("Список и примеры", () => { }, "more", null, iconOnly: true);
            more.Click += (_, __) => Menu(more,
                ("Найти недостающие обложки", FindMissingCovers),
                ("Мост LettList", BridgeDialog),
                ("Синхронизировать сейчас", () => SyncBridge(true)),
                ("Открыть папку данных", OpenData),
                (hasDemo ? "Убрать демонстрационные тайтлы" : "Загрузить демонстрационные тайтлы", ToggleDemo));
            Header("Очередь просмотра", $"{watching} смотрю  ·  {planned} в планах" + (hasDemo ? "  ·  Есть примеры" : ""),
                Button("Импорт закладок", ImportBookmarks, "import", background: null, iconOnly: compact),
                Button("Добавить тайтл", () => AddTitle(), "plus", "Accent", "DarkInk", compact), more);

            var upNext = UpNext();
            bool hasLead = false;
            if (upNext != null && category == "Тайтлы" && collection == null &&
                filter == "all" && string.IsNullOrWhiteSpace(query))
            {
                Page.Children.Add(Showcase(upNext));
                hasLead = true;
            }
            else if (library.Titles.Count == 0)
            {
                var intro = new StackPanel();
                intro.Children.Add(Text("Добавьте первый тайтл", 26, bold: true));
                intro.Children.Add(Text("Найдите сериал в каталоге или перенесите ссылку из закладок.", 14, "Dim", wrap: true));
                var action = Button("Добавить тайтл", () => AddTitle(), "plus", "Accent", "DarkInk");
                action.HorizontalAlignment = HorizontalAlignment.Left;
                action.Margin = new Thickness(0, 17, 0, 0);
                intro.Children.Add(action);
                Page.Children.Add(Card(intro, padding: new Thickness(20)));
                hasLead = true;
            }

            var section = new StackPanel { Margin = new Thickness(0, 0, 12, 0), VerticalAlignment = VerticalAlignment.Center };
            section.Children.Add(Text(category == "Тайтлы" ? "Мои тайтлы" : category == "Чтение" ? "Чтение" : "Сохранённые ссылки",
                23, bold: true));
            var openHint = Text(OpenTitleHint, 12, "Dim", wrap: true);
            openHint.Margin = new Thickness(0, 4, 0, 0);
            section.Children.Add(openHint);
            var search = Input("Фильтр по названию", query);
            search.Width = compact ? 160 : 211;
            search.ToolTip = "Фильтр по названию";
            search.Padding = new Thickness(33, 0, 9, 0);
            var searchBox = new Grid();
            searchBox.Children.Add(search);
            var searchMark = Ui.Icon("search", 15, "Quiet");
            searchMark.Margin = new Thickness(11, 0, 0, 0);
            searchMark.HorizontalAlignment = HorizontalAlignment.Left;
            searchMark.IsHitTestVisible = false;
            searchBox.Children.Add(searchMark);
            var hint = Text("Найти в списке", 13, "Quiet");
            hint.Margin = new Thickness(33, 0, 9, 0);
            hint.IsHitTestVisible = false;
            hint.Visibility = search.Text.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
            searchBox.Children.Add(hint);
            var line = Split(section, searchBox);
            line.Margin = new Thickness(0, hasLead ? 16 : 0, 0, 12);
            Page.Children.Add(line);
            QueueCollections();
            if (category == "Тайтлы")
            {
                var chips = new WrapPanel();
                AddFilter(chips, "all", "Все");
                foreach (var state in statuses) AddFilter(chips, state.Key, state.Value);
                chips.Margin = new Thickness(0, 0, 0, 4);
                Page.Children.Add(chips);
            }
            var rows = new StackPanel();
            Page.Children.Add(rows);
            FillRows();
            search.TextChanged += (_, __) =>
            {
                query = search.Text;
                hint.Visibility = search.Text.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
                FillRows();
            };

            void FillRows()
            {
                var hasMatches = FillTitleRows(rows);
                openHint.Visibility = hasMatches ? Visibility.Visible : Visibility.Collapsed;
            }

            void AddFilter(WrapPanel chips, string key, string label)
            {
                bool active = filter == key;
                var button = Button(label, () => { filter = key; Render(false); }, background: active ? "Accent" : "Surface",
                    color: active ? "DarkInk" : "Dim");
                button.Height = 34;
                button.Padding = new Thickness(compact ? 10 : 14, 0, compact ? 10 : 14, 0);
                button.Margin = new Thickness(0, 0, 8, 8);
                chips.Children.Add(button);
            }
        }

        private void QueueCollections()
        {
            var groups = library.Titles.Where(t => t.Category == category && !string.IsNullOrWhiteSpace(t.Collection))
                .Select(t => t.Collection).Distinct().ToList();
            if (collection != null && !groups.Contains(collection)) collection = null;
            var hasMaterials = library.Titles.Any(t => !t.IsWatchTitle);
            if (!hasMaterials && groups.Count == 0) return;

            var container = new WrapPanel();
            if (hasMaterials)
            {
                var types = Choice("Раздел библиотеки");
                types.Width = compact ? 130 : 150;
                types.Margin = new Thickness(0, 0, 8, 8);
                types.ItemsSource = new[] { "Тайтлы", "Чтение", "Ссылки" };
                types.SelectedItem = category;
                types.SelectionChanged += (_, __) =>
                {
                    if (!(types.SelectedItem is string value)) return;
                    category = value;
                    collection = null;
                    filter = "all";
                    Render(false);
                };
                container.Children.Add(types);
            }
            if (groups.Count > 0)
            {
                var collections = Choice("Подборка");
                collections.Width = compact ? 155 : 225;
                collections.Margin = new Thickness(0, 0, 0, 8);
                collections.Items.Add("Все подборки");
                foreach (var group in groups) collections.Items.Add(group);
                collections.SelectedIndex = groups.IndexOf(collection) + 1;
                collections.SelectionChanged += (_, __) =>
                {
                    collection = collections.SelectedIndex > 0 ? (string)collections.SelectedItem : null;
                    Render(false);
                };
                container.Children.Add(collections);
            }
            Page.Children.Add(container);
        }

        private bool FillTitleRows(StackPanel rows)
        {
            titleRows = rows;
            selectedQueueRow = null;
            rows.Children.Clear();
            var term = query.Trim();
            var matches = OrderedTitles().Where(t => t.Category == category &&
                    (collection == null || t.Collection == collection) &&
                    (filter == "all" || t.Status == filter) &&
                    (t.Name.IndexOf(term, StringComparison.CurrentCultureIgnoreCase) >= 0 ||
                        (t.SourceUrl?.IndexOf(term, StringComparison.CurrentCultureIgnoreCase) ?? -1) >= 0)).ToList();
            if (matches.Count == 0) rows.Children.Add(Empty("Здесь пока пусто."));
            else Append(0);
            return matches.Count > 0;

            void Append(int offset)
            {
                foreach (var t in matches.Skip(offset).Take(40)) rows.Children.Add(TitleRow(t));
                WatchCovers();
                var next = offset + 40;
                if (matches.Count <= next) return;
                Button more = null;
                more = Button($"Показать ещё · {matches.Count - next}", () =>
                {
                    rows.Children.Remove(more);
                    Append(next);
                }, "plus");
                more.HorizontalAlignment = HorizontalAlignment.Left;
                more.Margin = new Thickness(0, 8, 0, 0);
                rows.Children.Add(more);
            }
        }

        private IEnumerable<Title> OrderedTitles() => library.Titles
            .OrderBy(t => t.Status == "watching" ? 0 : t.Status == "planned" ? 1 : 2)
            .ThenByDescending(t => t.Status == "watching" ? t.LastOpened : 0);

        private Title UpNext() => OrderedTitles().FirstOrDefault(t => t.IsWatchTitle && t.Status == "watching");

        private FrameworkElement Showcase(Title item)
        {
            var grid = new Grid { MinHeight = compact ? 218 : 247 };
            var artwork = item.Backdrop == null ? Poster(item, 16, 760) : Art(item.Backdrop, "film", 16, 800);
            artwork.HorizontalAlignment = HorizontalAlignment.Stretch;
            artwork.Width = double.NaN;
            artwork.Margin = new Thickness(compact ? 96 : 245, 0, 0, 0);
            artwork.Opacity = .87;
            grid.Children.Add(artwork);
            var plate = ((SolidColorBrush)Brush("Raised")).Color;
            grid.Children.Add(new Border
            {
                CornerRadius = new CornerRadius(16),
                Background = new LinearGradientBrush(new GradientStopCollection
                {
                    new GradientStop(plate, 0),
                    new GradientStop(plate, compact ? .25 : .42),
                    new GradientStop(Color.FromArgb(214, plate.R, plate.G, plate.B), compact ? .52 : .59),
                    new GradientStop(Color.FromArgb(28, plate.R, plate.G, plate.B), 1)
                }, 0)
            });
            var body = new StackPanel
            {
                Margin = new Thickness(compact ? 20 : 27, 18, 19, 20),
                VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Left,
                MaxWidth = compact ? 310 : 440
            };
            var eyebrow = Row(Ui.Icon("play", 14, "Dim"), Text("ПРОДОЛЖИТЬ ПРОСМОТР", 11.5, "Dim", true));
            ((FrameworkElement)eyebrow.Children[0]).Margin = new Thickness(0, 0, 6, 0);
            body.Children.Add(eyebrow);
            var name = Text(item.Name, compact ? 32 : 46, bold: true, wrap: true);
            name.Margin = new Thickness(0, 4, 0, 2);
            body.Children.Add(name);
            var next = item.Next;
            var caption = Text(next == null ? item.Meta : $"{next.Short}  ·  {next.Name}".TrimEnd(' ', '·'), 14, "Accent", wrap: true);
            body.Children.Add(caption);
            if (item.Episodes.Count > 0)
            {
                var rail = Progress(item.Seen, item.Episodes.Count, 181);
                var count = Text(item.Progress, 12, "Dim");
                count.Margin = new Thickness(10, 0, 0, 0);
                var progress = Row(rail, count);
                progress.Margin = new Thickness(0, 12, 0, 0);
                body.Children.Add(progress);
            }
            var go = Button("Продолжить", () => OpenTitle(item), "play", "Accent", "DarkInk");
            var buttons = Row(go);
            buttons.Margin = new Thickness(0, 15, 0, 0);
            body.Children.Add(buttons);
            grid.Children.Add(body);
            return Card(grid, color: "Raised", outlined: true);
        }

        private static Grid Progress(int value, int total, int width)
        {
            var track = new Grid { Width = width, Height = 4, VerticalAlignment = VerticalAlignment.Center };
            track.Children.Add(new Border { Background = Brush("Hover"), CornerRadius = new CornerRadius(2) });
            track.Children.Add(new Border
            {
                Background = Brush("Accent"), CornerRadius = new CornerRadius(2), HorizontalAlignment = HorizontalAlignment.Left,
                Width = total == 0 ? 0 : width * value / (double)total
            });
            return track;
        }

        private FrameworkElement TitleRow(Title t)
        {
            Button row = null;
            row = Button(t.Name, () =>
            {
                if (selectedQueueRow == row) return;
                if (selectedQueueRow != null) selectedQueueRow.Background = Brushes.Transparent;
                selectedQueueRow = row;
                row.Background = Brush("Surface");
            }, background: null);
            row.PreviewMouseLeftButtonDown += (_, e) =>
            {
                if (e.ClickCount != 2 || selectedQueueRow != row) return;
                e.Handled = true;
                OpenTitle(t);
            };
            AutomationProperties.SetHelpText(row, OpenTitleHint);
            row.Tag = t;
            row.HorizontalContentAlignment = HorizontalAlignment.Stretch;
            row.Height = 60;
            row.Padding = new Thickness(6, 0, 10, 0);
            var artwork = Poster(t, 8, 110);
            artwork.Width = 38;
            artwork.Height = 48;
            artwork.VerticalAlignment = VerticalAlignment.Center;
            var details = new StackPanel { Margin = new Thickness(10, 0, 10, 0), VerticalAlignment = VerticalAlignment.Center };
            details.Children.Add(Text(t.Name, 15, bold: true));
            var metadata = Text(t.Meta + (string.IsNullOrWhiteSpace(t.Collection) ? "" : " · " + t.Collection), 12, "Dim");
            metadata.Margin = new Thickness(0, 3, 0, 0);
            details.Children.Add(metadata);
            var status = Text(StatusName(t), 11.5, "Dim", true);
            status.TextAlignment = TextAlignment.Center;
            var chip = Card(status, 8, "Raised", new Thickness(8, 4, 8, 4));
            chip.Width = 98;
            chip.VerticalAlignment = VerticalAlignment.Center;
            var indicator = Row();
            if (!compact && t.Episodes.Count > 0)
            {
                var meter = Progress(t.Seen, t.Episodes.Count, 65);
                meter.Margin = new Thickness(0, 0, 10, 0);
                indicator.Children.Add(meter);
                var number = Text($"{t.Seen} / {t.Episodes.Count}", 12, "Dim");
                number.Width = 77;
                indicator.Children.Add(number);
            }
            if (t.IsWatchTitle) indicator.Children.Add(chip);
            var arrow = Ui.Icon("arrow", 15, "Quiet");
            arrow.Margin = new Thickness(10, 0, 0, 0);
            indicator.Children.Add(arrow);
            row.Content = Split(Split(artwork, details, GridLength.Auto, new GridLength(1, GridUnitType.Star)), indicator);
            var summary = new MenuItem
            {
                IsEnabled = false, Focusable = false, IsHitTestVisible = false,
                Padding = new Thickness(8), MaxWidth = 340
            };
            var menu = new ContextMenu { Items = { summary } };
            menu.Opened += (_, __) => summary.Header = TitleSummary(t, t.Next);
            menu.Closed += (_, __) => summary.Header = null;
            row.ContextMenu = menu;
            return row;
        }

        private void RenderDock()
        {
            CloseDockDetails();
            dockDetails = null;
            var (title, resume) = LastAnime();
            if (title == null)
            {
                var empty = Text("Аниме пока не просмотрено", 13, "Dim");
                empty.TextAlignment = TextAlignment.Center;
                Dock.Child = new Border { Height = 40, Child = empty };
                return;
            }
            var cover = Poster(title, 8, 110);
            cover.Width = 33;
            cover.Height = 40;
            var name = Text(title.Name, 14, bold: true);
            name.Margin = new Thickness(10, 0, 10, 0);
            dockDetails = Button("Сведения о тайтле", () => ToggleDockDetails(title, resume), background: null);
            dockDetails.HorizontalContentAlignment = HorizontalAlignment.Stretch;
            dockDetails.Padding = new Thickness(4, 0, 8, 0);
            dockDetails.Height = 44;
            dockDetails.Margin = new Thickness(0, 0, 8, 0);
            dockDetails.ToolTip = "Сведения о тайтле";
            var titleLabel = Split(cover, name, GridLength.Auto, new GridLength(1, GridUnitType.Star));
            dockDetails.Content = Split(titleLabel, Ui.Icon("up", 14, "Dim"));
            var play = Button("Продолжить", () => OpenTitle(title, resume), "play", "Accent", "DarkInk");
            Dock.Child = Split(dockDetails, play);
        }

        private string StatusName(Title title) =>
            statuses.TryGetValue(title.Status, out var label) ? label : "В планах";

        private FrameworkElement TitleSummary(Title title, Episode next)
        {
            var cover = Poster(title, 8, 144);
            cover.Width = 48;
            cover.Height = 64;
            cover.VerticalAlignment = VerticalAlignment.Top;
            var labels = new StackPanel { Margin = new Thickness(10, 0, 0, 0), VerticalAlignment = VerticalAlignment.Center };
            labels.Children.Add(Text(title.Name, 15, bold: true, wrap: true));
            var metadata = title.Meta + (string.IsNullOrWhiteSpace(title.Collection) ? "" : " · " + title.Collection);
            labels.Children.Add(Text(metadata, 12, "Dim", wrap: true));
            if (title.IsWatchTitle)
            {
                var progress = Text(StatusName(title) + " · " + title.Progress, 12, "Dim", wrap: true);
                progress.Margin = new Thickness(0, 4, 0, 0);
                labels.Children.Add(progress);
                if (next != null) labels.Children.Add(Text(next.Label, 12, "Ink", wrap: true));
            }
            return Split(cover, labels, GridLength.Auto, new GridLength(1, GridUnitType.Star));
        }

        private void ToggleDockDetails(Title title, Episode resume)
        {
            if (dockPopup?.IsOpen == true)
            {
                CloseDockDetails();
                return;
            }
            var contents = new StackPanel();
            contents.Children.Add(TitleSummary(title, resume));
            var open = Button("Открыть карточку", () => OpenTitle(title, resume), "arrow");
            open.HorizontalAlignment = HorizontalAlignment.Right;
            open.Margin = new Thickness(0, 10, 0, 0);
            contents.Children.Add(open);
            var card = new Grid();
            card.Children.Add(new PopupBackdrop { Radius = 16 });
            var border = Card(contents, padding: new Thickness(12), outlined: true);
            border.Background = Brushes.Transparent;
            card.Children.Add(border);
            dockPopup = new Popup
            {
                Placement = PlacementMode.Top, PlacementTarget = Dock, VerticalOffset = -6,
                AllowsTransparency = true, Child = card, Width = Dock.ActualWidth
            };
            card.PreviewKeyDown += (_, e) =>
            {
                if (e.Key != Key.Escape) return;
                CloseDockDetails();
                dockDetails?.Focus();
                e.Handled = true;
            };
            dockPopup.IsOpen = true;
            Motion.Reveal(card, 8, 180, .55);
        }

        private void CloseDockDetails()
        {
            if (dockPopup == null) return;
            dockPopup.IsOpen = false;
            dockPopup = null;
        }

        private (Title Item, Episode Resume) LastAnime()
        {
            var watched = library.Titles.Where(t => CoverCatalog.IsAnime(t) && t.Seen != 0).ToList();
            if (watched.Any(t => !t.Demo)) watched.RemoveAll(t => t.Demo);
            if (watched.Count == 0) return (null, null);
            var titles = watched.ToDictionary(t => t.Id);
            var last = library.History.Where(h => h.Action == "watched" && titles.TryGetValue(h.TitleId, out var t) &&
                t.Watched.Contains(h.EpisodeKey)).OrderByDescending(h => h.At).FirstOrDefault();
            var title = last == null ? watched.OrderByDescending(t => t.LastOpened).First() : titles[last.TitleId];
            var lastIndex = last == null ? -1 : title.Episodes.FindIndex(e => e.Key == last.EpisodeKey);
            if (lastIndex < 0) lastIndex = title.Episodes.FindLastIndex(e => title.Watched.Contains(e.Key));
            var resume = title.Episodes.Skip(lastIndex + 1).FirstOrDefault(e => !title.Watched.Contains(e.Key)) ??
                title.Next ?? title.Episodes[lastIndex];
            return (title, resume);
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
