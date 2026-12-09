using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Threading;
using static LettList.Ui;

namespace LettList
{
    public partial class MainWindow
    {
        private const string OpenTitleHint = "Дважды щёлкните по строке, чтобы открыть карточку";
        private const double QueueRowHeight = 52;
        private const double FolderRowHeight = 48;
        private readonly HashSet<(string Category, string Folder)> expandedCollections = new();
        private bool showCollections;
        private Button selectedQueueRow;
        private string selectedQueueTitleId;
        private CollectionGrid collectionGrid;

        private async Task RenderQueueAsync(CancellationToken token)
        {
            var watching = library.Titles.Count(IsActiveTitle);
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

            if (category == "Тайтлы") ContinueDock.Content = ContinueCard();

            var section = new StackPanel { Margin = new Thickness(0, 0, 10, 0), VerticalAlignment = VerticalAlignment.Center };
            var title = category == "Тайтлы" ? "Мои тайтлы" : category == "Чтение" ? "Чтение" : "Сохранённые ссылки";
            section.Children.Add(Text(title, 21, bold: true));
            var openHint = Text(OpenTitleHint, 12, "Dim", wrap: true);
            openHint.Margin = new Thickness(0, 2, 0, 0);
            section.Children.Add(openHint);

            var search = Input("Фильтр по названию", query);
            search.Width = compact ? 148 : 211;
            search.Height = 34;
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
            searchBox.Children.Add(hint);

            var line = Split(section, searchBox);
            line.Margin = new Thickness(0, 0, 0, 8);
            Page.Children.Add(line);
            Page.Children.Add(QueueFilters());
            var rows = new StackPanel();
            Page.Children.Add(rows);
            var titles = library.Titles.Select(t => (Title: t, t.Category, t.Name, t.SourceUrl, t.Collection, t.Status, t.LastOpened)).ToArray();
            var area = category;
            var state = filter;
            var group = collection;
            var grouped = showCollections;
            int revision = 0;
            search.TextChanged += async (_, __) =>
            {
                query = search.Text;
                await RefreshResultsAsync(typing: true);
            };
            await RefreshResultsAsync(typing: false);

            async Task RefreshResultsAsync(bool typing)
            {
                int request = ++revision;
                var term = search.Text.Trim();
                hint.Visibility = search.Text.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
                try
                {
                    if (typing) await Task.Delay(100, token);
                    if (request != revision || token.IsCancellationRequested) return;
                    var result = await Task.Run(() =>
                    {
                        var matches = titles.Where(t => t.Category == area &&
                                (grouped || group == null || t.Collection == group) &&
                                (state == "all" || t.Status == state) &&
                                (t.Name.IndexOf(term, StringComparison.CurrentCultureIgnoreCase) >= 0 ||
                                    (t.SourceUrl?.IndexOf(term, StringComparison.CurrentCultureIgnoreCase) ?? -1) >= 0 ||
                                    (grouped && (t.Collection?.IndexOf(term, StringComparison.CurrentCultureIgnoreCase) ?? -1) >= 0)))
                            .OrderBy(t => StatusOrder(t.Status))
                            .ThenByDescending(t => t.Status == "watching" ? t.LastOpened : 0)
                            .ToArray();
                        token.ThrowIfCancellationRequested();
                        var folders = grouped
                            ? matches.GroupBy(t => string.IsNullOrWhiteSpace(t.Collection) ? "" : t.Collection)
                                .OrderBy(g => g.Key.Length == 0)
                                .ThenBy(g => g.Key, StringComparer.CurrentCultureIgnoreCase)
                                .Select(g => (g.Key, Titles: g.Select(t => t.Title).ToArray())).ToArray()
                            : null;
                        return (Titles: matches.Select(t => t.Title).ToArray(), Folders: folders);
                    }, token);
                    if (request != revision || token.IsCancellationRequested) return;

                    selectedQueueRow = null;
                    selectedQueueTitleId = null;
                    collectionGrid = null;
                    rows.Children.Clear();
                    openHint.Visibility = result.Titles.Length == 0 ? Visibility.Collapsed : Visibility.Visible;
                    if (result.Titles.Length == 0)
                    {
                        var empty = term.Length > 0 ? "Ничего не найдено."
                            : titles.Length == 0 ? "Добавьте первый тайтл или импортируйте закладки." : "Здесь пока пусто.";
                        rows.Children.Add(Empty(empty));
                        return;
                    }
                    if (!grouped)
                    {
                        rows.Children.Add(QueueRows(result.Titles, insideFolder: false));
                        return;
                    }

                    var grid = new CollectionGrid();
                    collectionGrid = grid;
                    rows.Children.Add(grid);
                    for (int i = 0; i < result.Folders.Length; i++)
                    {
                        if (i > 0 && i % 6 == 0)
                        {
                            await Dispatcher.Yield(DispatcherPriority.Background);
                            if (request != revision || token.IsCancellationRequested) return;
                        }
                        var folder = result.Folders[i];
                        grid.Children.Add(CollectionFolder(folder.Key, folder.Titles, term.Length > 0));
                    }
                }
                catch (OperationCanceledException) when (token.IsCancellationRequested || Dispatcher.HasShutdownStarted)
                {
                }
            }
        }

        private WrapPanel QueueFilters()
        {
            var toolbar = new WrapPanel { Margin = new Thickness(0, 0, 0, 2) };
            toolbar.Children.Add(ViewMode("Все", false));
            toolbar.Children.Add(ViewMode("Подборки", true));

            if (library.Titles.Any(t => !t.IsWatchTitle))
            {
                var types = Choice("Раздел библиотеки");
                types.Width = compact ? 115 : 137;
                types.Height = 34;
                types.Margin = new Thickness(0, 0, 8, 8);
                types.ItemsSource = new[] { "Тайтлы", "Чтение", "Ссылки" };
                types.SelectedItem = category;
                ApplySelection(types, () =>
                {
                    category = (string)types.SelectedItem;
                    collection = null;
                    filter = "all";
                });
                toolbar.Children.Add(types);
            }

            var groups = library.Titles.Where(t => t.Category == category && !string.IsNullOrWhiteSpace(t.Collection))
                .Select(t => t.Collection).Distinct().OrderBy(name => name, StringComparer.CurrentCultureIgnoreCase).ToList();
            if (collection != null && !groups.Contains(collection)) collection = null;
            if (!showCollections && groups.Count > 0)
            {
                var collections = Choice("Подборка");
                collections.Width = compact ? 137 : 172;
                collections.Height = 34;
                collections.Margin = new Thickness(0, 0, 8, 8);
                collections.ItemsSource = new[] { "Все подборки" }.Concat(groups).ToArray();
                collections.SelectedIndex = groups.IndexOf(collection) + 1;
                ApplySelection(collections, () =>
                {
                    collection = collections.SelectedIndex > 0 ? (string)collections.SelectedItem : null;
                });
                toolbar.Children.Add(collections);
            }

            if (category == "Тайтлы")
            {
                var state = Choice("Статус просмотра");
                var options = new[] { "all" }.Concat(statuses.Keys).ToList();
                state.Width = 148;
                state.Height = 34;
                state.Margin = new Thickness(0, 0, 8, 8);
                state.Items.Add("Все статусы");
                foreach (var status in statuses.Values) state.Items.Add(status);
                state.SelectedIndex = Math.Max(0, options.IndexOf(filter));
                ApplySelection(state, () =>
                {
                    filter = options[state.SelectedIndex];
                });
                toolbar.Children.Add(state);
            }
            return toolbar;

            void ApplySelection(ComboBox choice, Action update)
            {
                var dropDownVisible = false;
                var refreshAfterClose = false;
                choice.DropDownOpened += (_, __) => dropDownVisible = true;
                choice.DropDownClosed += (_, __) =>
                {
                    dropDownVisible = false;
                    if (!refreshAfterClose) return;
                    refreshAfterClose = false;
                    if (choice.IsDescendantOf(Page)) Render(false);
                };
                choice.SelectionChanged += (_, __) =>
                {
                    if (choice.SelectedIndex < 0) return;
                    update();
                    // Rebuilding the toolbar would remove the popup before its fade-out finishes.
                    if (dropDownVisible) refreshAfterClose = true;
                    else Render(false);
                };
            }

            Button ViewMode(string label, bool collectionsView)
            {
                bool active = showCollections == collectionsView;
                var button = Button(label, () =>
                {
                    if (showCollections == collectionsView) return;
                    showCollections = collectionsView;
                    Render(false);
                }, background: active ? "Accent" : "Surface", color: active ? "DarkInk" : "Dim");
                button.Height = 34;
                button.Padding = new Thickness(12, 0, 12, 0);
                button.Margin = new Thickness(0, 0, collectionsView ? 14 : 6, 8);
                AutomationProperties.SetItemStatus(button, active ? "Выбрано" : "");
                return button;
            }
        }

        private Expander CollectionFolder(string name, Title[] titles, bool searchActive)
        {
            var key = (category, name);
            var label = name.Length == 0 ? "Без подборки" : name;
            var mark = Ui.Icon("folder", 19, "Dim");
            mark.Margin = new Thickness(0, 0, 9, 0);
            var heading = Split(mark, Text(label, 14, bold: true), GridLength.Auto, new GridLength(1, GridUnitType.Star));
            heading.Margin = new Thickness(0, 0, 10, 0);
            var count = Text(titles.Length.ToString(), 12, "Dim");
            var expander = new Expander
            {
                Style = (Style)FindResource("CollectionFolder"),
                Header = Split(heading, count),
                IsExpanded = searchActive || expandedCollections.Contains(key)
            };
            AutomationProperties.SetName(expander, label);
            if (expander.IsExpanded) expander.Content = QueueRows(titles, insideFolder: true);

            expander.Expanded += (_, __) =>
            {
                if (!searchActive) expandedCollections.Add(key);
                expander.Content ??= QueueRows(titles, insideFolder: true);
            };
            expander.Collapsed += (_, __) =>
            {
                if (!searchActive) expandedCollections.Remove(key);
                expander.Content = null;
            };
            return expander;
        }

        private ViewportRows QueueRows(Title[] titles, bool insideFolder) =>
            new ViewportRows(PageScroll, titles.Length, insideFolder ? FolderRowHeight : QueueRowHeight,
                index => TitleRow(titles[index], insideFolder));

        private IEnumerable<Title> OrderedTitles() => library.Titles
            .OrderBy(t => StatusOrder(t.Status))
            .ThenByDescending(t => t.Status == "watching" ? t.LastOpened : 0);

        private static int StatusOrder(string status) => status == "watching" ? 0 : status == "planned" ? 1 : 2;

        private static bool IsActiveTitle(Title title) => title.IsWatchTitle && title.Status == "watching";

        private FrameworkElement ContinueCard()
        {
            var active = library.Titles.Where(IsActiveTitle).ToList();
            if (active.Count == 0) return null;
            var (title, resume) = LastActiveAnime(active);
            if (title == null)
            {
                title = active.OrderByDescending(t => t.LastOpened).First();
                resume = title.Next;
            }

            var cover = Poster(title, 7, 100);
            cover.Width = 34;
            cover.Height = 42;
            var labels = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(9, 0, 10, 0) };
            labels.Children.Add(Text(title.Name, 14, bold: true));
            labels.Children.Add(Text(resume?.Short ?? title.Meta, 12, "Dim"));
            var card = new StackPanel();
            FrameworkElement summary = null;
            bool expanded = false;
            Button details = null;
            var label = Split(cover, labels, GridLength.Auto, new GridLength(1, GridUnitType.Star));
            var marker = new ContentControl
            {
                Content = Ui.Icon("up", 14, "Dim"),
                VerticalContentAlignment = VerticalAlignment.Center
            };
            details = Button("Сведения о тайтле", () =>
            {
                if (summary == null)
                {
                    var info = new StackPanel { Margin = new Thickness(47, 4, 8, 6) };
                    info.Children.Add(Text(TitleMetadata(title), 12, "Dim", wrap: true));
                    info.Children.Add(Text(StatusName(title) + " · " + title.Progress, 12, "Dim", wrap: true));
                    if (!string.IsNullOrWhiteSpace(resume?.Name))
                        info.Children.Add(Text(resume.Name, 12, "Ink", wrap: true));
                    summary = info;
                    card.Children.Insert(0, summary);
                }
                expanded = !expanded;
                summary.Visibility = expanded ? Visibility.Visible : Visibility.Collapsed;
                marker.Content = Ui.Icon(expanded ? "down" : "up", 14, "Dim");
                AutomationProperties.SetItemStatus(details, expanded ? "Раскрыто" : "Свёрнуто");
                if (expanded) Motion.Reveal(summary, 4, 150, .5);
            }, background: null);
            details.Content = Split(label, marker);
            details.Height = 46;
            details.Padding = new Thickness(4, 0, 8, 0);
            details.Margin = new Thickness(0, 0, 8, 0);
            details.HorizontalContentAlignment = HorizontalAlignment.Stretch;
            details.ToolTip = "Сведения о тайтле";

            var play = Button("Продолжить", () => OpenTitle(title, resume), "play", "Accent", "DarkInk");
            play.Height = 34;
            card.Children.Add(Split(details, play));
            var border = Card(card, padding: new Thickness(6), outlined: true);
            border.MaxWidth = 560;
            border.MinWidth = compact ? 320 : 420;
            return border;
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

        private Button TitleRow(Title title, bool insideFolder)
        {
            Button row = null;
            row = Button(title.Name, () =>
            {
                if (selectedQueueRow == row) return;
                if (selectedQueueRow != null) selectedQueueRow.Background = Brushes.Transparent;
                selectedQueueRow = row;
                selectedQueueTitleId = title.Id;
                row.Background = Brush(insideFolder ? "Raised" : "Surface");
            }, background: null);
            row.PreviewMouseLeftButtonDown += (_, e) =>
            {
                if (e.ClickCount != 2 || selectedQueueRow != row) return;
                e.Handled = true;
                OpenTitle(title);
            };
            AutomationProperties.SetHelpText(row, OpenTitleHint);
            row.Tag = title;
            row.HorizontalContentAlignment = HorizontalAlignment.Stretch;
            row.Height = insideFolder ? FolderRowHeight : QueueRowHeight;
            if (selectedQueueTitleId == title.Id)
            {
                selectedQueueRow = row;
                row.Background = Brush(insideFolder ? "Raised" : "Surface");
            }
            row.Loaded += (_, __) =>
            {
                titleRows.Add(row);
                WatchCovers();
            };
            row.Unloaded += (_, __) =>
            {
                titleRows.Remove(row);
                if (selectedQueueRow == row) selectedQueueRow = null;
            };
            row.Padding = new Thickness(5, 0, insideFolder ? 6 : 10, 0);
            var artwork = Poster(title, 7, 100);
            artwork.Width = insideFolder ? 29 : 33;
            artwork.Height = insideFolder ? 38 : 42;
            artwork.VerticalAlignment = VerticalAlignment.Center;
            var details = new StackPanel { Margin = new Thickness(9, 0, 8, 0), VerticalAlignment = VerticalAlignment.Center };
            details.Children.Add(Text(title.Name, insideFolder ? 13 : 14, bold: true));
            var meta = title.Meta;
            if (insideFolder && title.IsWatchTitle)
                meta += " · " + StatusName(title);
            else if (!insideFolder && !string.IsNullOrWhiteSpace(title.Collection))
                meta += " · " + title.Collection;
            var metadata = Text(meta, 12, "Dim");
            metadata.Margin = new Thickness(0, 2, 0, 0);
            details.Children.Add(metadata);
            var indicator = Row();
            if (!insideFolder)
            {
                if (!compact && title.Episodes.Count > 0)
                {
                    int seen = title.Seen;
                    var meter = Progress(seen, title.Episodes.Count, 58);
                    meter.Margin = new Thickness(0, 0, 8, 0);
                    indicator.Children.Add(meter);
                    var number = Text($"{seen} / {title.Episodes.Count}", 12, "Dim");
                    number.Width = 70;
                    indicator.Children.Add(number);
                }
                if (title.IsWatchTitle)
                {
                    var status = Text(StatusName(title), 11.5, "Dim", true);
                    status.TextAlignment = TextAlignment.Center;
                    var chip = Card(status, 8, "Raised", new Thickness(6, 3, 6, 3));
                    chip.Width = 93;
                    chip.VerticalAlignment = VerticalAlignment.Center;
                    indicator.Children.Add(chip);
                }
            }
            var arrow = Ui.Icon("arrow", 14, "Quiet");
            arrow.Margin = new Thickness(insideFolder ? 2 : 8, 0, 0, 0);
            indicator.Children.Add(arrow);
            row.Content = Split(Split(artwork, details, GridLength.Auto, new GridLength(1, GridUnitType.Star)), indicator);

            var summary = new MenuItem
            {
                IsEnabled = false, Focusable = false, IsHitTestVisible = false,
                Padding = new Thickness(8), MaxWidth = 340
            };
            var menu = new ContextMenu { Items = { summary } };
            menu.Opened += (_, __) => summary.Header = TitleSummary(title, title.Next);
            menu.Closed += (_, __) => summary.Header = null;
            row.ContextMenu = menu;
            return row;
        }

        private string StatusName(Title title) =>
            statuses.TryGetValue(title.Status, out var label) ? label : "В планах";

        private static string TitleMetadata(Title title) =>
            title.Meta + (string.IsNullOrWhiteSpace(title.Collection) ? "" : " · " + title.Collection);

        private FrameworkElement TitleSummary(Title title, Episode next)
        {
            var cover = Poster(title, 8, 144);
            cover.Width = 48;
            cover.Height = 64;
            cover.VerticalAlignment = VerticalAlignment.Top;
            var labels = new StackPanel { Margin = new Thickness(10, 0, 0, 0), VerticalAlignment = VerticalAlignment.Center };
            labels.Children.Add(Text(title.Name, 15, bold: true, wrap: true));
            labels.Children.Add(Text(TitleMetadata(title), 12, "Dim", wrap: true));
            if (title.IsWatchTitle)
            {
                var progress = Text(StatusName(title) + " · " + title.Progress, 12, "Dim", wrap: true);
                progress.Margin = new Thickness(0, 4, 0, 0);
                labels.Children.Add(progress);
                if (next != null) labels.Children.Add(Text(next.Label, 12, "Ink", wrap: true));
            }
            return Split(cover, labels, GridLength.Auto, new GridLength(1, GridUnitType.Star));
        }

        private (Title Item, Episode Resume) LastActiveAnime(List<Title> active)
        {
            var watched = active.Where(t => t.Watched?.Count > 0 && CoverCatalog.IsAnime(t) && t.Seen != 0).ToList();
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
    }
}
