using System;
using System.Collections.Generic;
using System.Globalization;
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
        private string expandedContinueTitleId;
        private CollectionGrid collectionGrid;

        private async Task RenderQueueAsync(CancellationToken token)
        {
            var watching = library.Titles.Count(IsActiveTitle);
            var planned = library.Titles.Count(t => t.IsWatchTitle && t.Status == "planned");
            var hasDemo = library.Titles.Any(t => t.Demo);
            var more = Button("Список и примеры", () => { }, "more", null, iconOnly: true);
            var menu = new List<(string Label, Action Run)>
            {
                ("Найти недостающие обложки", FindMissingCovers),
                ("Синхронизировать сейчас", () => SyncLettId(true)),
                ("Открыть папку данных", OpenData)
            };
            if (hasDemo) menu.Add(("Убрать демонстрационные тайтлы", RemoveDemoTitles));
            more.Click += (_, __) => Menu(more, menu.ToArray());
            Header("Очередь просмотра", $"{watching} смотрю  ·  {planned} в планах" + (hasDemo ? "  ·  Есть примеры" : ""),
                Button("Импорт закладок", ImportBookmarks, "import", background: null, iconOnly: compact),
                Button("Добавить тайтл", () => AddTitle(), "plus", "Accent", "DarkInk", compact), more);

            ShowContinueCard(category == "Тайтлы" ? ContinueCard() : null);

            var section = new StackPanel { Margin = new Thickness(0, 0, 10, 0), VerticalAlignment = VerticalAlignment.Center };
            var sectionTitle = Text(SectionHeading(), 21, bold: true);
            section.Children.Add(sectionTitle);
            var openHint = Text(OpenTitleHint + " · Перетаскивайте, чтобы менять порядок", 12, "Dim", wrap: true);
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
            var rows = new StackPanel();
            var titles = library.Titles.Select(t => (Title: t, t.Id, t.Category, t.Name, t.SourceUrl, t.Collection, t.Status, t.LastOpened)).ToArray();
            int revision = 0;
            Page.Children.Add(QueueFilters(onFilterChanged: async categoryChanged =>
            {
                if (categoryChanged)
                {
                    sectionTitle.Text = SectionHeading();
                    ShowContinueCard(category == "Тайтлы" ? ContinueCard() : null);
                }
                await RefreshResultsAsync(typing: false, fade: true);
            }));
            Page.Children.Add(rows);
            search.TextChanged += async (_, __) =>
            {
                query = search.Text;
                await RefreshResultsAsync(typing: true, fade: false);
            };
            await RefreshResultsAsync(typing: false, fade: false);

            string SectionHeading() =>
                category == "Тайтлы" ? "Мои тайтлы" : category == "Чтение" ? "Чтение"
                : category == "Поиски" ? "Поисковые ссылки" : "Сохранённые ссылки";

            async Task RefreshResultsAsync(bool typing, bool fade)
            {
                int request = ++revision;
                var area = category;
                var state = filter;
                var group = collection;
                var grouped = showCollections;
                var term = search.Text.Trim();
                var titlePositions = Rank(library.TitleOrder, area);
                var folderPositions = Rank(library.CollectionOrder, area);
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
                            .OrderBy(t => Position(titlePositions, t.Id))
                            .ThenBy(t => StatusOrder(t.Status))
                            .ThenByDescending(t => t.Status == "watching" ? t.LastOpened : 0)
                            .ToArray();
                        token.ThrowIfCancellationRequested();
                        var folders = grouped
                            ? matches.GroupBy(t => string.IsNullOrWhiteSpace(t.Collection) ? "" : t.Collection)
                                .OrderBy(g => Position(folderPositions, g.Key))
                                .ThenBy(g => g.Key.Length == 0)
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
                        if (fade) Motion.Reveal(rows, offset: 0, milliseconds: 150, from: 0);
                        return;
                    }
                    if (!grouped)
                    {
                        rows.Children.Add(QueueRows(result.Titles, insideFolder: false));
                        if (fade) Motion.Reveal(rows, offset: 0, milliseconds: 150, from: 0);
                        return;
                    }

                    var grid = new CollectionGrid();
                    collectionGrid = grid;
                    rows.Children.Add(grid);
                    if (fade) Motion.Reveal(rows, offset: 0, milliseconds: 150, from: 0);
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

        private WrapPanel QueueFilters(Action<bool> onFilterChanged)
        {
            var toolbar = new WrapPanel { Margin = new Thickness(0, 0, 0, 2) };
            bool updatingControls = false;
            Button allButton = null;
            Button collectionsButton = null;
            ComboBox collectionsPicker = null;
            ComboBox statusPicker = null;
            var statusOptions = new[] { "all" }.Concat(statuses.Keys).ToList();

            allButton = ViewMode("Все", false);
            collectionsButton = ViewMode("Подборки", true);
            toolbar.Children.Add(allButton);
            toolbar.Children.Add(collectionsButton);

            if (library.Titles.Any(t => !t.IsWatchTitle))
            {
                var types = Choice("Раздел библиотеки");
                types.Width = compact ? 115 : 137;
                types.Height = 34;
                types.Margin = new Thickness(0, 0, 8, 8);
                types.ItemsSource = new[] { "Тайтлы", "Чтение", "Поиски", "Ссылки" };
                types.SelectedItem = category;
                ApplySelection(types, () =>
                {
                    category = (string)types.SelectedItem;
                    collection = null;
                    filter = "all";
                }, categoryChanged: true);
                toolbar.Children.Add(types);
            }

            collectionsPicker = Choice("Подборка");
            collectionsPicker.Width = compact ? 137 : 172;
            collectionsPicker.Height = 34;
            collectionsPicker.Margin = new Thickness(0, 0, 8, 8);
            ApplySelection(collectionsPicker, () =>
            {
                collection = collectionsPicker.SelectedIndex > 0 ? (string)collectionsPicker.SelectedItem : null;
            }, categoryChanged: false);
            toolbar.Children.Add(collectionsPicker);

            statusPicker = Choice("Статус просмотра");
            statusPicker.Width = 148;
            statusPicker.Height = 34;
            statusPicker.Margin = new Thickness(0, 0, 8, 8);
            statusPicker.Items.Add("Все статусы");
            foreach (var status in statuses.Values) statusPicker.Items.Add(status);
            ApplySelection(statusPicker, () =>
            {
                filter = statusOptions[statusPicker.SelectedIndex];
            }, categoryChanged: false);
            toolbar.Children.Add(statusPicker);

            SyncFilterControls();
            return toolbar;

            void SyncFilterControls()
            {
                updatingControls = true;
                try
                {
                    StyleViewMode(allButton, !showCollections);
                    StyleViewMode(collectionsButton, showCollections);

                    var groups = OrderedCollections(category).Where(name => name.Length > 0).ToList();
                    if (collection != null && !groups.Contains(collection)) collection = null;
                    collectionsPicker.ItemsSource = new[] { "Все подборки" }.Concat(groups).ToArray();
                    collectionsPicker.SelectedIndex = groups.IndexOf(collection) + 1;
                    collectionsPicker.Visibility = !showCollections && groups.Count > 0 ? Visibility.Visible : Visibility.Collapsed;

                    statusPicker.SelectedIndex = Math.Max(0, statusOptions.IndexOf(filter));
                    statusPicker.Visibility = category == "Тайтлы" ? Visibility.Visible : Visibility.Collapsed;
                }
                finally
                {
                    updatingControls = false;
                }
            }

            void StyleViewMode(Button button, bool active)
            {
                button.Background = Brush(active ? "Accent" : "Surface");
                button.Foreground = Brush(active ? "DarkInk" : "Dim");
                button.BorderBrush = active ? Brushes.Transparent : Brush("Edge");
                AutomationProperties.SetItemStatus(button, active ? "Выбрано" : "");
            }

            void ApplySelection(ComboBox choice, Action update, bool categoryChanged)
            {
                var dropDownVisible = false;
                var refreshAfterClose = false;
                choice.DropDownOpened += (_, __) => dropDownVisible = true;
                choice.DropDownClosed += (_, __) =>
                {
                    dropDownVisible = false;
                    if (!refreshAfterClose) return;
                    refreshAfterClose = false;
                    if (!choice.IsDescendantOf(Page)) return;
                    SyncFilterControls();
                    onFilterChanged(categoryChanged);
                };
                choice.SelectionChanged += (_, __) =>
                {
                    if (updatingControls || choice.SelectedIndex < 0) return;
                    update();
                    if (dropDownVisible) refreshAfterClose = true;
                    else
                    {
                        SyncFilterControls();
                        onFilterChanged(categoryChanged);
                    }
                };
            }

            Button ViewMode(string label, bool collectionsView)
            {
                bool active = showCollections == collectionsView;
                Button button = null;
                button = Button(label, () =>
                {
                    if (showCollections == collectionsView) return;
                    showCollections = collectionsView;
                    SyncFilterControls();
                    if (button.IsMouseOver) System.Windows.Input.Keyboard.ClearFocus();
                    onFilterChanged(false);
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
            expander.ContextMenu = name.Length > 0
                ? CreateMenu(
                    ("Переименовать подборку", () => EditCollection(name)),
                    ("Добавить запись в подборку", () => EditTitle(null, name)),
                    (null, null),
                    ("Убрать подборку", () => ClearCollection(name)),
                    ("Удалить подборку и записи", () => RemoveCollection(name)))
                : CreateMenu(
                    ("Назначить подборку", () => EditCollection("")));
            EnableQueueDrag(expander, null, name);
            return expander;
        }

        private void EditCollection(string existingName)
        {
            var dialog = Dialog(existingName.Length == 0 ? "Назначить подборку" : "Редактировать подборку", 480, 320, out var panel);
            var nameField = Field(panel, "Название подборки", existingName, 120);
            List<Title> allMatches;
            List<Title> catMatches;
            CheckBox allSections = null;
            if (existingName.Length > 0)
            {
                allMatches = library.Titles.Where(t => t.Collection == existingName).ToList();
                catMatches = allMatches.Where(t => t.Category == category).ToList();
                if (allMatches.Count > catMatches.Count)
                {
                    allSections = new CheckBox
                    {
                        Content = $"Применить ко всем разделам (всего {allMatches.Count})",
                        Foreground = Brush("Ink"),
                        IsChecked = true,
                        Margin = new Thickness(0, 2, 0, 6)
                    };
                    panel.Children.Add(allSections);
                }
            }
            else
            {
                catMatches = library.Titles.Where(t => t.Category == category && string.IsNullOrWhiteSpace(t.Collection)).ToList();
                allMatches = catMatches;
            }
            var error = FormError(panel);
            var confirm = Button("Сохранить", () =>
            {
                var next = nameField.Text.Trim();
                if (next.Length == 0)
                {
                    error.Text = "Введите название подборки.";
                    nameField.Focus();
                    return;
                }
                if (next == existingName)
                {
                    dialog.Close();
                    return;
                }
                var targets = allSections == null || allSections.IsChecked == true ? allMatches : catMatches;
                var categories = new HashSet<string>();
                foreach (var item in targets)
                {
                    item.Collection = next;
                    categories.Add(item.Category);
                }
                foreach (var cat in categories)
                {
                    if (library.CollectionOrder?.TryGetValue(cat, out var order) == true)
                    {
                        int index = order.IndexOf(existingName);
                        if (index >= 0)
                        {
                            order[index] = next;
                            library.CollectionOrder[cat] = order.Distinct().ToList();
                        }
                    }
                    if (expandedCollections.Remove((cat, existingName)))
                        expandedCollections.Add((cat, next));
                }
                if (collection == existingName) collection = next;
                Save();
                dialog.Close();
                Render(false);
                Message(existingName.Length == 0 ? $"Назначена подборка «{next}»." : $"Подборка переименована в «{next}».");
            }, "check", "Accent", "DarkInk");
            confirm.IsDefault = true;
            DialogActions(panel, dialog, confirm);
            dialog.Loaded += (_, __) => { nameField.Focus(); nameField.SelectAll(); };
            dialog.ShowDialog();
        }

        private void ClearCollection(string name)
        {
            var targets = library.Titles.Where(t => t.Collection == name).ToList();
            if (targets.Count == 0) return;
            if (MessageBox.Show(this, $"Убрать подборку «{name}» у {targets.Count} записей? Сами записи останутся в списке.",
                    "LettList", MessageBoxButton.YesNo, MessageBoxImage.Question) != MessageBoxResult.Yes) return;
            foreach (var item in targets) item.Collection = null;
            expandedCollections.RemoveWhere(entry => entry.Folder == name);
            if (collection == name) collection = null;
            Save();
            Render(false);
            Message($"Подборка «{name}» убрана.");
        }

        private void RemoveCollection(string name)
        {
            var targets = library.Titles.Where(t => t.Collection == name).ToList();
            if (targets.Count == 0) return;
            if (MessageBox.Show(this, $"Удалить подборку «{name}» вместе с {targets.Count} записями?",
                    "LettList", MessageBoxButton.YesNo, MessageBoxImage.Warning) != MessageBoxResult.Yes) return;
            var removed = new HashSet<string>(targets.Select(t => t.Id));
            var removedDemo = new HashSet<string>(targets.Where(t => t.Demo).Select(t => t.Id));
            library.Titles.RemoveAll(t => removed.Contains(t.Id));
            if (removedDemo.Count > 0)
                library.History.RemoveAll(e => e.Demo && removedDemo.Contains(e.TitleId));
            expandedCollections.RemoveWhere(entry => entry.Folder == name);
            if (collection == name) collection = null;
            if (!library.Titles.Any(t => t.Category == category)) category = "Тайтлы";
            Save();
            Render(false);
            Message($"Удалена подборка «{name}» ({targets.Count}).");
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

            var cover = Poster(title, 10, 100);
            cover.Width = 34;
            cover.Height = 42;
            var labels = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(9, 0, 10, 0) };
            labels.Children.Add(Text(title.Name, 14, bold: true));
            labels.Children.Add(Text(resume?.Short ?? title.Meta, 12, "Dim"));
            var card = new StackPanel();
            var scale = new ScaleTransform(1, 1);
            FrameworkElement summary = null;
            bool expanded = expandedContinueTitleId == title.Id;
            Button details = null;
            var label = Split(cover, labels, GridLength.Auto, new GridLength(1, GridUnitType.Star));
            var marker = new ContentControl
            {
                Content = Ui.Icon(expanded ? "down" : "up", 14, "Dim"),
                VerticalContentAlignment = VerticalAlignment.Center
            };
            details = Button("Сведения о тайтле", () =>
            {
                Motion.Pulse(scale);
                EnsureSummary();
                expanded = !expanded;
                expandedContinueTitleId = expanded ? title.Id : null;
                summary.Visibility = expanded ? Visibility.Visible : Visibility.Collapsed;
                marker.Content = Ui.Icon(expanded ? "down" : "up", 14, "Dim");
                AutomationProperties.SetItemStatus(details, expanded ? "Раскрыто" : "Свёрнуто");
                if (expanded) Motion.Reveal(summary, 4, 150, .5);
            }, background: null);
            details.Content = Split(label, marker);
            details.Style = (Style)FindResource("RowPill");
            details.Height = 46;
            details.Padding = new Thickness(4, 0, 8, 0);
            details.Margin = new Thickness(0, 0, 8, 0);
            details.BorderThickness = new Thickness(0);
            details.HorizontalContentAlignment = HorizontalAlignment.Stretch;
            details.ToolTip = "Сведения о тайтле";

            var play = Button("Продолжить", () =>
            {
                expandedContinueTitleId = null;
                DismissContinueCard(animate: true);
                OpenTitle(title, resume);
            }, "play", "Accent", "DarkInk");
            play.Height = 34;
            card.Children.Add(Split(details, play));
            if (expanded)
            {
                EnsureSummary();
                summary.Visibility = Visibility.Visible;
                AutomationProperties.SetItemStatus(details, "Раскрыто");
            }
            var border = Card(card, radius: 22, padding: new Thickness(7), outlined: true);
            border.SetResourceReference(Border.BorderBrushProperty, "Quiet");
            border.SnapsToDevicePixels = true;
            border.RenderTransformOrigin = new Point(.5, .5);
            border.RenderTransform = scale;
            border.MaxWidth = 560;
            border.MinWidth = compact ? 320 : 420;
            return border;

            void EnsureSummary()
            {
                if (summary != null) return;
                var info = new StackPanel { Margin = new Thickness(10, 6, 10, 8) };
                info.Children.Add(Text(TitleMetadata(title), 12, "Dim", wrap: true));
                info.Children.Add(Text(StatusName(title) + " · " + title.Progress, 12, "Dim", wrap: true));
                if (!string.IsNullOrWhiteSpace(resume?.Name))
                    info.Children.Add(Text(resume.Name, 12, "Ink", wrap: true));
                var rating = RatingPicker(title);
                if (rating != null)
                {
                    rating.Margin = new Thickness(0, 8, 0, 0);
                    info.Children.Add(rating);
                }

                var notesBox = Input("Заметки к тайтлу", title.Notes ?? "", 1000);
                notesBox.AcceptsReturn = true;
                notesBox.TextWrapping = TextWrapping.Wrap;
                notesBox.Height = double.NaN;
                notesBox.MinHeight = 52;
                notesBox.MaxHeight = 108;
                notesBox.VerticalContentAlignment = VerticalAlignment.Top;
                notesBox.Padding = new Thickness(12, 8, 12, 8);
                notesBox.VerticalScrollBarVisibility = ScrollBarVisibility.Auto;
                var notesHint = Text("Заметки к тайтлу…", 13, "Quiet");
                notesHint.Margin = new Thickness(13, 9, 12, 8);
                notesHint.VerticalAlignment = VerticalAlignment.Top;
                notesHint.IsHitTestVisible = false;
                notesHint.Visibility = string.IsNullOrEmpty(notesBox.Text) ? Visibility.Visible : Visibility.Collapsed;
                var notesGrid = new Grid { Margin = new Thickness(0, 8, 0, 0) };
                notesGrid.Children.Add(notesBox);
                notesGrid.Children.Add(notesHint);
                info.Children.Add(notesGrid);

                var notesTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(450) };
                void CommitNotes()
                {
                    notesTimer.Stop();
                    var trimmed = notesBox.Text.Trim();
                    if (trimmed == (title.Notes ?? "")) return;
                    title.Notes = trimmed.Length == 0 ? null : trimmed;
                    Save();
                }
                notesTimer.Tick += (_, __) => CommitNotes();
                notesBox.TextChanged += (_, __) =>
                {
                    notesHint.Visibility = string.IsNullOrEmpty(notesBox.Text) ? Visibility.Visible : Visibility.Collapsed;
                    notesTimer.Stop();
                    notesTimer.Start();
                };
                notesBox.LostFocus += (_, __) => CommitNotes();
                notesBox.Unloaded += (_, __) => CommitNotes();

                if (title.SequelDate > 0)
                {
                    var when = LocalTime(title.SequelDate).Date;
                    var sequelBtn = Button($"Продолжение · {when:dd.MM.yyyy}", () => EditSequelDate(title), "bell", "Raised", "Ink");
                    sequelBtn.Height = 32;
                    sequelBtn.FontSize = 12.5;
                    var countdown = Text(SequelStatusText(when), 12, "Dim");
                    countdown.Margin = new Thickness(9, 0, 0, 0);
                    var sequelRow = Row(sequelBtn, countdown);
                    sequelRow.Margin = new Thickness(0, 8, 0, 0);
                    info.Children.Add(sequelRow);
                }
                else
                {
                    var sequelBtn = Button("Продолжение будет", () => EditSequelDate(title), "bell", "Raised", "Ink");
                    sequelBtn.Height = 32;
                    sequelBtn.FontSize = 12.5;
                    sequelBtn.HorizontalAlignment = HorizontalAlignment.Left;
                    sequelBtn.Margin = new Thickness(0, 8, 0, 0);
                    info.Children.Add(sequelBtn);
                }

                summary = info;
                card.Children.Insert(0, summary);
            }
        }

        private static string SequelStatusText(DateTime when)
        {
            int days = (when.Date - DateTime.Today).Days;
            if (days > 1) return $"через {days} дн.";
            if (days == 1) return "завтра";
            if (days == 0) return "сегодня";
            return "уже вышло";
        }

        private void EditSequelDate(Title title)
        {
            var dialog = Dialog("Продолжение тайтла", 470, 355, out var panel);
            panel.Children.Add(Text(title.Name, 15, bold: true, wrap: true));
            var note = Text("Укажите дату выхода продолжения — приложение напомнит за 3 дня до неё.", 13, "Dim", wrap: true);
            note.Margin = new Thickness(0, 3, 0, 4);
            panel.Children.Add(note);
            var dateField = Field(panel, "Дата · ДД.ММ.ГГГГ",
                title.SequelDate > 0 ? LocalTime(title.SequelDate).ToString("dd.MM.yyyy", Russian) : "", 20);
            var quick = new WrapPanel { Margin = new Thickness(0, 0, 0, 6) };
            Quick("Через неделю", () => DateTime.Today.AddDays(7));
            Quick("Через месяц", () => DateTime.Today.AddMonths(1));
            Quick("Через 3 месяца", () => DateTime.Today.AddMonths(3));
            var clearDate = Button("Убрать дату", () => dateField.Clear(), background: null);
            clearDate.Height = 32;
            clearDate.Margin = new Thickness(0, 0, 6, 6);
            quick.Children.Add(clearDate);
            panel.Children.Add(quick);
            var error = FormError(panel);
            var confirm = Button("Сохранить", () =>
            {
                var raw = dateField.Text.Trim();
                if (raw.Length == 0)
                {
                    title.SequelDate = 0;
                    title.SequelNotified = false;
                    Save();
                    dialog.Close();
                    Render(false);
                    Message("Дата продолжения убрана.");
                    return;
                }
                DateTime local;
                if (DateTime.TryParseExact(raw, "dd.MM.yyyy", Russian, DateTimeStyles.None, out var date))
                    local = date.Date.AddHours(10);
                else if (!DateTime.TryParseExact(raw, DatePattern, Russian, DateTimeStyles.None, out local))
                {
                    error.Text = "Введите дату в формате ДД.ММ.ГГГГ, например " + DateTime.Today.AddMonths(1).ToString("dd.MM.yyyy", Russian) + ".";
                    dateField.Focus();
                    return;
                }
                if (TimeZoneInfo.Local.IsInvalidTime(local))
                {
                    error.Text = "Введите дату в формате ДД.ММ.ГГГГ, например " + DateTime.Today.AddMonths(1).ToString("dd.MM.yyyy", Russian) + ".";
                    dateField.Focus();
                    return;
                }
                title.SequelDate = local.ToUniversalTime().Ticks;
                title.SequelNotified = false;
                Save();
                dialog.Close();
                Render(false);
                Message($"Напоминание о продолжении: {local:dd.MM.yyyy}.");
            }, "check", "Accent", "DarkInk");
            confirm.IsDefault = true;
            DialogActions(panel, dialog, confirm);
            dialog.Loaded += (_, __) => { dateField.Focus(); dateField.SelectAll(); };
            dialog.ShowDialog();

            void Quick(string label, Func<DateTime> date)
            {
                var button = Button(label, () => dateField.Text = date().ToString("dd.MM.yyyy", Russian));
                button.Height = 32;
                button.Margin = new Thickness(0, 0, 6, 6);
                quick.Children.Add(button);
            }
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
                if (e.ClickCount != 2) return;
                e.Handled = true;
                OpenTitle(title);
            };
            AutomationProperties.SetHelpText(row, OpenTitleHint);
            row.Style = (Style)FindResource("RowPill");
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
            var artwork = Poster(title, 9, 100);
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
                int released = title.ReleasedCount;
                if (!compact && released > 0)
                {
                    int seen = title.Seen;
                    var meter = Progress(seen, released, 58);
                    meter.Margin = new Thickness(0, 0, 8, 0);
                    indicator.Children.Add(meter);
                    var number = Text($"{seen} / {released}", 12, "Dim");
                    number.Width = 70;
                    indicator.Children.Add(number);
                }
                if (title.IsWatchTitle)
                {
                    var status = Text(StatusName(title), 11.5, "Dim", true);
                    status.TextAlignment = TextAlignment.Center;
                    var chip = Card(status, 12, "Raised", new Thickness(6, 3, 6, 3));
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
            menu.Items.Add(MenuSeparator());
            AddMenuItem("Редактировать", () => EditTitle(title));
            AddMenuItem("Открыть карточку", () => OpenTitle(title));
            if (title.CanHaveCover)
                AddMenuItem("Найти обложку", () => QueueCover(title, retry: true, feedback: true));
            menu.Items.Add(MenuSeparator());
            AddMenuItem("Удалить из очереди", () => RemoveTitle(title));
            menu.Opened += (_, __) => summary.Header = TitleSummary(title, title.Next);
            menu.Closed += (_, __) => summary.Header = null;
            row.ContextMenu = menu;
            EnableQueueDrag(row, title, null);
            return row;

            void AddMenuItem(string label, Action action)
            {
                var item = new MenuItem { Header = label };
                item.Click += (_, __) => action();
                menu.Items.Add(item);
            }
        }

        private string StatusName(Title title) =>
            statuses.TryGetValue(title.Status, out var label) ? label : "В планах";

        private static string TitleMetadata(Title title) =>
            title.Meta + (string.IsNullOrWhiteSpace(title.Collection) ? "" : " · " + title.Collection);

        private FrameworkElement TitleSummary(Title title, Episode next)
        {
            var cover = Poster(title, 10, 144);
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
                if (title.ReleaseSummary is string summary) labels.Children.Add(Text(summary, 12, "Dim", wrap: true));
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
            if (title.WatchParts?.Count > 0)
                return (title, title.Next ?? title.RequiredEpisodes.LastOrDefault(e => title.Watched.Contains(e.Key)));
            var lastIndex = last == null ? -1 : title.Episodes.FindIndex(e => e.Key == last.EpisodeKey);
            if (lastIndex < 0) lastIndex = title.Episodes.FindLastIndex(e => title.Watched.Contains(e.Key));
            var resume = title.Episodes.Skip(lastIndex + 1).FirstOrDefault(e => !title.Watched.Contains(e.Key)) ??
                title.Next ?? title.Episodes[lastIndex];
            return (title, resume);
        }
    }
}
