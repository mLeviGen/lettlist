using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Net.Http;
using System.Threading;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Shell;
using Microsoft.Win32;
using static LettList.Ui;

namespace LettList
{
    public partial class MainWindow
    {
        private void OpenTitle(Title title, Episode resume = null)
        {
            var episode = resume ?? title.Next ?? title.Episodes.LastOrDefault();
            title.LastOpened = DateTime.UtcNow.Ticks;
            if (title.IsWatchTitle) Record(title, "opened", episode);
            Save();
            Navigate("detail", title, episode);
            QueueCover(title);
            if (!title.Demo && !title.ManualEpisodes && title.CatalogId > 0 &&
                title.CatalogChecked < DateTime.UtcNow.AddHours(-12).Ticks) Refresh(title, true);
        }

        private void Record(Title title, string action, Episode episode)
        {
            library.History.Add(new WatchEvent
            {
                Id = Guid.NewGuid().ToString("N"), TitleId = title.Id, TitleName = title.Name, Action = action, EpisodeKey = episode?.Key,
                Description = episode?.Short, Minutes = action == "watched" ? episode?.Minutes ?? 0 : 0,
                At = DateTime.UtcNow.Ticks, Demo = title.Demo
            });
        }

        private void RenderDetail()
        {
            var title = selected;
            var menu = Button("Действия с тайтлом", () => { }, "more", null, iconOnly: true);
            menu.Click += (_, __) =>
            {
                var entries = new List<(string, Action)> { ("Редактировать тайтл", () => EditTitle(title)) };
                if (title.Category != "Ссылки")
                    entries.Add(("Найти обложку", () => QueueCover(title, retry: true, feedback: true)));
                if (title.IsWatchTitle)
                {
                    entries.Add(("Дата продолжения", () => EditSequelDate(title)));
                    entries.Add(("Настроить сезоны вручную", () => EditSeasons(title)));
                    entries.Add(("Найти в каталоге", () => AddTitle(title)));
                }
                if (title.CatalogId > 0) entries.Add(("Обновить список серий", () => Refresh(title)));
                if (title.Demo) entries.Add(("Добавить в мой список с нуля", () =>
                {
                    ConvertDemo(title);
                    Save();
                    Render(false);
                    Message("Тайтл добавлен в ваш список.");
                }));
                entries.Add(("Удалить из очереди", () => RemoveTitle(title)));
                Menu(menu, entries.ToArray());
            };
            Header(title.Name, title.Meta + (title.Demo ? "  ·  Пример" : "") +
                (string.IsNullOrWhiteSpace(title.Collection) ? "" : "  ·  " + title.Collection), menu);

            if (!title.IsWatchTitle)
            {
                var address = Links.Parse(title.SourceUrl ?? title.Link);
                if (address != null)
                {
                    var summary = new StackPanel();
                    summary.Children.Add(Text(address.Host, 18, bold: true));
                    var open = Button("Открыть закладку", () => Launch(address), "link", "Accent", "DarkInk");
                    open.HorizontalAlignment = HorizontalAlignment.Left;
                    open.Margin = new Thickness(0, 12, 0, 0);
                    summary.Children.Add(open);
                    Page.Children.Add(Card(summary, padding: new Thickness(16), outlined: true));
                }
                return;
            }

            var info = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(17, 0, 0, 0) };
            info.Children.Add(Text("Прогресс просмотра", 23, bold: true));
            var amount = Text(title.Episodes.Count > 0 ? $"{title.Seen} из {title.Episodes.Count} просмотрено" : "Список серий не задан",
                14, "Dim", wrap: compact);
            amount.Margin = new Thickness(0, 5, 0, 0);
            info.Children.Add(amount);
            var progress = Progress(title.Seen, title.Episodes.Count, compact ? 174 : 229);
            progress.HorizontalAlignment = HorizontalAlignment.Left;
            progress.Margin = new Thickness(0, 13, 0, 0);
            info.Children.Add(progress);

            var status = Choice("Статус");
            foreach (var s in statuses.Values) status.Items.Add(s);
            status.SelectedIndex = Math.Max(0, statuses.Keys.ToList().IndexOf(title.Status));
            status.Width = 156;
            status.HorizontalAlignment = HorizontalAlignment.Left;
            status.Margin = new Thickness(0, 14, 0, 0);
            status.SelectionChanged += (_, __) =>
            {
                if (status.SelectedIndex < 0) return;
                title.Status = statuses.Keys.ElementAt(status.SelectedIndex);
                Save();
            };
            info.Children.Add(status);
            if (title.SequelDate > 0)
            {
                var when = LocalTime(title.SequelDate).Date;
                var sequel = Text($"Продолжение · {when:dd.MM.yyyy} · {SequelStatusText(when)}", 13, "Dim", wrap: true);
                sequel.Margin = new Thickness(0, 10, 0, 0);
                info.Children.Add(sequel);
            }
            if (!string.IsNullOrWhiteSpace(title.Notes))
            {
                var notes = Text(title.Notes, 13, "Dim", wrap: true);
                notes.Margin = new Thickness(0, 8, 0, 0);
                info.Children.Add(notes);
            }

            var cover = Poster(title, 14, 200);
            cover.Width = compact ? 87 : 108;
            cover.Height = compact ? 129 : 151;
            Page.Children.Add(Card(Split(cover, info, GridLength.Auto, new GridLength(1, GridUnitType.Star)),
                padding: new Thickness(16), outlined: true));

            var nextHeading = Text("Эпизоды", 22, bold: true);
            nextHeading.Margin = new Thickness(0, 20, 0, 10);
            Page.Children.Add(nextHeading);

            var part = new StackPanel();
            episodeActions = new StackPanel();
            var feature = Text("", 16, bold: true, wrap: true);
            if (title.Episodes.Count > 0)
            {
                var seasons = Choice("Сезон");
                var values = title.Episodes.Select(e => e.Season).Distinct().ToList();
                foreach (var s in values) seasons.Items.Add(s == 0 ? "Фильм" : s >= 1900 ? s.ToString() : "Сезон " + s);
                episodes = Choice("Серия");
                episodes.Margin = new Thickness(8, 0, 0, 0);
                AutomationName(episodes, "Серия");
                var dropdowns = Split(seasons, episodes, new GridLength(compact ? 104 : 143), new GridLength(1, GridUnitType.Star));
                part.Children.Add(dropdowns);
                feature.Margin = new Thickness(0, 14, 0, 0);
                part.Children.Add(feature);
                List<Episode> seasonEpisodes = null;
                bool updatingEpisodes = false;
                int initialSeasonIndex = Math.Max(0, values.IndexOf(current?.Season ?? title.Next?.Season ?? values[0]));
                seasons.SelectedIndex = initialSeasonIndex;
                ChooseSeason(values[initialSeasonIndex], renderActions: false);

                seasons.SelectionChanged += (_, __) =>
                {
                    if (seasons.SelectedIndex >= 0) ChooseSeason(values[seasons.SelectedIndex], renderActions: true);
                };
                episodes.SelectionChanged += (_, __) =>
                {
                    if (updatingEpisodes) return;
                    SelectEpisode(episodes.SelectedIndex, renderActions: true);
                };

                void ChooseSeason(int season, bool renderActions)
                {
                    var set = title.Episodes.Where(e => e.Season == season).ToList();
                    int preferred = set.FindIndex(e => e.Key == current?.Key);
                    if (preferred < 0) preferred = set.FindIndex(e => !title.Watched.Contains(e.Key));
                    int targetIndex = Math.Max(0, preferred);
                    seasonEpisodes = set;
                    var watched = new HashSet<string>(title.Watched);
                    updatingEpisodes = true;
                    try
                    {
                        episodes.ItemsSource = set.Select(ep =>
                        {
                            var label = ep.Season == 0 ? "Фильм" : $"Серия {ep.Number}";
                            var name = string.IsNullOrWhiteSpace(ep.Name) ? "" : " — " + ep.Name;
                            return label + name + (watched.Contains(ep.Key) ? "  ✓" : "");
                        }).ToArray();
                        episodes.SelectedIndex = targetIndex;
                    }
                    finally
                    {
                        updatingEpisodes = false;
                    }
                    SelectEpisode(targetIndex, renderActions);
                }

                void SelectEpisode(int index, bool renderActions)
                {
                    if (seasonEpisodes == null || index < 0 || index >= seasonEpisodes.Count) return;
                    var ep = seasonEpisodes[index];
                    current = ep;
                    feature.Text = ep.Label + (ep.Minutes > 0 ? $"  ·  {ep.Minutes} мин" : "");
                    if (renderActions) RenderEpisodeActions();
                }
            }
            else
            {
                var blank = Text("Найдите тайтл в каталоге или задайте количество серий вручную.", 14, "Dim", wrap: true);
                part.Children.Add(blank);
                var setup = new WrapPanel { Margin = new Thickness(0, 10, 0, 0) };
                setup.Children.Add(Button("Найти в каталоге", () => AddTitle(title), "search"));
                var manual = Button("Настроить серии", () => EditSeasons(title));
                manual.Margin = new Thickness(8, 0, 0, 0);
                setup.Children.Add(manual);
                part.Children.Add(setup);
                current = null;
            }
            part.Children.Add(episodeActions);
            RenderEpisodeActions();
            Page.Children.Add(Card(part, padding: new Thickness(16), outlined: true));

            var sources = new WrapPanel { Margin = new Thickness(0, 12, 0, 0) };
            var bookmark = Links.Parse(title.SourceUrl);
            var source = Links.Parse(title.CatalogUrl);
            if (bookmark != null)
                sources.Children.Add(Button("Закладка · " + bookmark.Host, () => Launch(bookmark), "link", null, "Dim"));
            if (source != null)
                sources.Children.Add(Button("TVmaze · карточка тайтла", () => Launch(source), "link", null, "Dim"));
            if (Links.Parse(title.PosterSource) is Uri posterSource && posterSource != source && posterSource != bookmark)
                sources.Children.Add(Button("Обложка · " + (CoverCatalog.IsShiki(posterSource) ? "Shikimori" : "TVmaze"),
                    () => Launch(posterSource), "link", null, "Dim"));
            if (sources.Children.Count > 0) Page.Children.Add(sources);
        }

        private void RenderEpisodeActions()
        {
            episodeActions.Children.Clear();
            var title = selected;
            var episode = current;
            var actions = new WrapPanel { Margin = new Thickness(0, 11, 0, 0) };
            var link = Links.ForEpisode(title, episode);
            if (link != null)
            {
                var stream = Button("Открыть ссылку", () =>
                {
                    if (!Launch(link)) return;
                    title.LastOpened = DateTime.UtcNow.Ticks;
                    Record(title, "link", episode);
                    Save();
                }, "link");
                stream.Margin = new Thickness(0, 0, 8, 0);
                actions.Children.Add(stream);
            }
            if (episode != null)
            {
                bool wasWatched = title.Watched.Contains(episode.Key);
                var watched = Button(wasWatched ? "Снять отметку" : "Серия просмотрена", () =>
                {
                    title.SetWatched(episode, !wasWatched);
                    if (wasWatched)
                    {
                        var record = library.History.FindLastIndex(e => e.Action == "watched" && e.TitleId == title.Id && e.EpisodeKey == episode.Key);
                        if (record >= 0) library.History.RemoveAt(record);
                    }
                    else Record(title, "watched", episode);
                    title.LastOpened = DateTime.UtcNow.Ticks;
                    current = wasWatched ? episode : title.Next ?? episode;
                    Save();
                    Render(false);
                    Message(wasWatched ? "Отметка снята." : title.Next == null ? "Тайтл просмотрен." : "Серия отмечена. Выбрана следующая.");
                }, "check", wasWatched ? "Raised" : "Accent", wasWatched ? "Ink" : "DarkInk");
                actions.Children.Add(watched);
            }
            if (actions.Children.Count > 0) episodeActions.Children.Add(actions);
        }

        private bool Launch(Uri url)
        {
            try
            {
                Process.Start(new ProcessStartInfo(url.AbsoluteUri) { UseShellExecute = true });
                return true;
            }
            catch (Exception ex) when (ex is Win32Exception || ex is InvalidOperationException)
            {
                Message("Не удалось открыть ссылку. " + ex.Message, true);
                return false;
            }
        }

        private void RemoveTitle(Title title)
        {
            if (MessageBox.Show(this, $"Удалить «{title.Name}» из очереди?", "LettList",
                    MessageBoxButton.YesNo, MessageBoxImage.Question) != MessageBoxResult.Yes) return;
            library.Titles.Remove(title);
            if (title.Demo) library.History.RemoveAll(e => e.TitleId == title.Id && e.Demo);
            Save();
            if (page == "detail" && selected == title) Navigate("queue");
            else Render(false);
        }

        private async void Refresh(Title title, bool quiet = false)
        {
            if (!refreshing.Add(title.Id)) return;
            var id = title.CatalogId;
            if (!quiet) Message("Обновляю список серий…");
            try
            {
                var result = await Catalog.Episodes(id, CancellationToken.None);
                if (title.CatalogId != id || !library.Titles.Contains(title) || (quiet && title.ManualEpisodes)) return;
                if (result.Count == 0 && title.Episodes.Count > 0)
                {
                    if (!quiet) Message("Каталог не вернул серии. Сохранён текущий список.", true);
                    return;
                }

                title.CatalogChecked = DateTime.UtcNow.Ticks;
                var oldNext = title.Next;
                bool wasComplete = title.Episodes.Count > 0 && oldNext == null;
                bool changed = title.ManualEpisodes || !title.Episodes.Select(Fields).SequenceEqual(result.Select(Fields));
                if (changed) RebindEpisodes(title, result, title.ManualEpisodes);
                if (wasComplete && title.Status == "done" && title.Next != null) title.Status = "watching";
                if (page == "detail" && selected == title && changed)
                {
                    current = current?.Key == oldNext?.Key ? title.Next : title.Episodes.Find(e => e.Key == current?.Key);
                    current = current ?? title.Next ?? title.Episodes.LastOrDefault();
                    Render(false);
                }
                Save();
                if (!quiet) Message($"Список обновлён · {result.Count} серий.");
            }
            catch (Exception ex) when (CatalogError(ex))
            {
                if (!quiet) Message(ex is InvalidOperationException ? ex.Message : "Каталог пока недоступен. Список серий сохранён.", true);
            }
            finally
            {
                refreshing.Remove(title.Id);
            }
        }

        private static (string, int, int, string, string, int) Fields(Episode episode) =>
            (episode.Key, episode.Season, episode.Number, episode.Name, episode.Date, episode.Minutes);

        private static bool CatalogError(Exception ex) =>
            ex is HttpRequestException || ex is OperationCanceledException || ex is InvalidOperationException ||
            ex is ArgumentException;

        private void EditTitle(Title title, string defaultCollection = null)
        {
            var dialog = Dialog(title == null ? "Добавить вручную" : "Редактировать тайтл", 540, 560, out var panel);
            var name = Field(panel, "Название", title?.Name ?? "");

            var coverCaption = Text("Обложка", 12, "Dim", true);
            coverCaption.Margin = new Thickness(0, 8, 0, 5);
            panel.Children.Add(coverCaption);

            var preview = Art(title?.Poster, "film", 10, 128, portrait: true);
            preview.Width = 48;
            preview.Height = 64;
            preview.VerticalAlignment = VerticalAlignment.Top;
            preview.Margin = new Thickness(0, 0, 12, 0);

            var cover = Input("Ссылка на обложку или путь к файлу", title?.Poster ?? "", 2200);
            cover.ToolTip = "Ссылка http(s):// на изображение или путь к локальному файлу";
            cover.TextChanged += (_, __) => Ui.SetArtUrl(preview, cover.Text.Trim());

            var browse = Button("Выбрать файл…", () =>
            {
                var picker = new OpenFileDialog
                {
                    Filter = "Изображения (*.png;*.jpg;*.jpeg;*.webp;*.bmp)|*.png;*.jpg;*.jpeg;*.webp;*.bmp",
                    Title = "Выберите обложку"
                };
                if (picker.ShowDialog(dialog) == true) cover.Text = picker.FileName;
            });
            browse.Height = 32;
            browse.FontSize = 12.5;
            browse.Margin = new Thickness(0, 0, 8, 0);

            var clearCover = Button("Убрать", () => cover.Clear(), background: null);
            clearCover.Height = 32;
            clearCover.FontSize = 12.5;

            var coverButtons = Row(browse, clearCover);
            coverButtons.Margin = new Thickness(0, 7, 0, 0);

            var coverControls = new StackPanel();
            coverControls.Children.Add(cover);
            coverControls.Children.Add(coverButtons);

            var coverSection = Split(preview, coverControls, GridLength.Auto, new GridLength(1, GridUnitType.Star));
            coverSection.Margin = new Thickness(0, 0, 0, 9);
            panel.Children.Add(coverSection);

            var source = Field(panel, "Ссылка на страницу", title?.SourceUrl, 2200);
            var group = Field(panel, "Подборка", title?.Collection ?? defaultCollection, 120);
            var link = title?.Link == null ? null : Field(panel, "Дополнительная ссылка на эпизод", title.Link, 2200);
            var error = FormError(panel);
            var confirm = Button("Сохранить", () =>
            {
                if (string.IsNullOrWhiteSpace(name.Text))
                {
                    error.Text = "Введите название.";
                    name.Focus();
                    return;
                }
                var pageUrl = source.Text.Trim();
                if (pageUrl.Length > 0 && Links.Parse(pageUrl) == null)
                {
                    error.Text = "Введите ссылку с http:// или https://.";
                    source.Focus();
                    return;
                }
                var address = link?.Text.Trim() ?? "";
                if (address.Length > 0 && Links.Parse(address.Replace("{season}", "1").Replace("{episode}", "1")) == null)
                {
                    error.Text = "Введите ссылку с http:// или https://.";
                    link.Focus();
                    return;
                }
                var coverInput = cover.Text.Trim();
                var coverUri = Links.Parse(coverInput);
                var coverExt = "";
                if (coverInput.Length > 0 && coverUri == null)
                {
                    try { coverExt = Path.GetExtension(coverInput)?.ToLowerInvariant() ?? ""; }
                    catch (ArgumentException) { coverExt = ""; }
                    bool validImage = File.Exists(coverInput) &&
                        (coverExt == ".png" || coverExt == ".jpg" || coverExt == ".jpeg" || coverExt == ".webp" || coverExt == ".bmp");
                    if (!validImage)
                    {
                        error.Text = "Укажите ссылку http(s):// на картинку или выберите файл изображения.";
                        cover.Focus();
                        return;
                    }
                }
                var saved = title ?? new Title();
                string finalPoster = null;
                if (coverInput.Length > 0)
                {
                    if (coverUri != null)
                    {
                        finalPoster = coverUri.AbsoluteUri;
                    }
                    else
                    {
                        try
                        {
                            var coversFolder = Path.Combine(store.Folder, "covers");
                            var fullSource = Path.GetFullPath(coverInput);
                            var fullCovers = Path.GetFullPath(coversFolder).TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar)
                                + Path.DirectorySeparatorChar;
                            if (fullSource.StartsWith(fullCovers, StringComparison.OrdinalIgnoreCase))
                            {
                                finalPoster = coverInput;
                            }
                            else
                            {
                                if (new FileInfo(coverInput).Length > 16 * 1024 * 1024)
                                {
                                    error.Text = "Файл обложки больше 16 МБ.";
                                    cover.Focus();
                                    return;
                                }
                                Directory.CreateDirectory(coversFolder);
                                var destPath = Path.Combine(coversFolder, $"{saved.Id}_{DateTime.UtcNow.Ticks}{coverExt}");
                                File.Copy(coverInput, destPath, overwrite: true);
                                finalPoster = destPath;
                            }
                        }
                        catch (Exception ex) when (ex is IOException || ex is UnauthorizedAccessException)
                        {
                            error.Text = "Не удалось сохранить файл обложки. " + ex.Message;
                            cover.Focus();
                            return;
                        }
                    }
                }
                var newName = name.Text.Trim();
                var newSource = pageUrl.Length > 0 ? pageUrl : null;
                bool coverChanged = !string.Equals(saved.Poster ?? "", finalPoster ?? "", StringComparison.Ordinal);
                if (coverChanged)
                {
                    saved.Poster = finalPoster;
                    saved.PosterSource = finalPoster == null ? null : (Links.Parse(finalPoster) != null ? finalPoster : "local");
                    saved.PosterChecked = DateTime.UtcNow.Ticks;
                }
                else if ((saved.Name != newName || saved.SourceUrl != newSource) && string.IsNullOrEmpty(saved.Poster))
                {
                    saved.PosterChecked = 0;
                }
                saved.Name = newName;
                saved.Link = address.Length > 0 ? address : null;
                saved.SourceUrl = newSource;
                saved.Collection = string.IsNullOrWhiteSpace(group.Text) ? null : group.Text.Trim();
                if (title == null) library.Titles.Add(saved);
                if (saved.Demo) ConvertDemo(saved);
                Save();
                dialog.Close();
                if (title == null) OpenTitle(saved);
                else Render(false);
            }, "check", "Accent", "DarkInk");
            confirm.IsDefault = true;
            DialogActions(panel, dialog, confirm);
            dialog.Loaded += (_, __) => name.Focus();
            dialog.ShowDialog();
        }

        private void EditSeasons(Title title)
        {
            var dialog = Dialog("Сезоны и серии", 505, 337, out var panel);
            panel.Children.Add(Text("Укажите количество серий через запятую. Например, 12, 24, 10.", 14, "Dim", wrap: true));
            var original = string.Join(", ", title.Episodes.GroupBy(e => e.Season).Select(g => g.Max(e => e.Number)));
            var sizes = Field(panel, "Серий по сезонам", original, 750);
            var film = new CheckBox { Content = "Один фильм", Foreground = Brush("Ink"), IsChecked = title.Episodes.Any(e => e.Season == 0) };
            film.Margin = new Thickness(0, 4, 0, 8);
            film.Checked += (_, __) => sizes.IsEnabled = false;
            film.Unchecked += (_, __) => sizes.IsEnabled = true;
            sizes.IsEnabled = film.IsChecked != true;
            panel.Children.Add(film);
            var error = FormError(panel);
            var confirm = Button("Сохранить", () =>
            {
                var all = new List<Episode>();
                if (film.IsChecked == true) all.Add(Episode.Manual(0, 1));
                else
                {
                    var parts = sizes.Text.Split(',');
                    for (int i = 0; i < parts.Length; i++)
                    {
                        if (!int.TryParse(parts[i].Trim(), out var count) || count < 1 || count > 1000 || all.Count + count > 5000)
                        {
                            error.Text = "Укажите от 1 до 1000 серий в сезоне. Всего можно добавить до 5000.";
                            return;
                        }
                        for (int number = 1; number <= count; number++) all.Add(Episode.Manual(i + 1, number));
                    }
                }
                RebindEpisodes(title, all, matchPosition: true, manual: true);
                current = title.Next ?? all.LastOrDefault();
                Save();
                dialog.Close();
                Render(false);
            }, "check", "Accent", "DarkInk");
            confirm.IsDefault = true;
            DialogActions(panel, dialog, confirm);
            dialog.ShowDialog();
        }

        private void AddTitle(Title existing = null)
        {
            var dialog = Dialog(existing == null ? "Добавить тайтл" : "Привязать к каталогу", 647, 670, out var panel);
            var status = Text("Поиск по названию в каталоге TVmaze.", 13, "Dim", wrap: true);
            var search = Input("Название для поиска", existing?.Name ?? "");
            var results = new StackPanel { Margin = new Thickness(0, 5, 0, 0) };
            var token = new CancellationTokenSource();
            int searchNumber = 0;
            bool selecting = false;
            var find = Button("Найти", Search, "search", "Accent", "DarkInk");
            find.Margin = new Thickness(7, 0, 0, 0);
            var fields = Split(search, find);
            panel.Children.Add(fields);
            status.Margin = new Thickness(0, 10, 0, 7);
            panel.Children.Add(status);
            if (existing == null)
            {
                var manual = Button("Добавить вручную", () => { dialog.Close(); EditTitle(null); }, "link", null);
                manual.HorizontalAlignment = HorizontalAlignment.Left;
                panel.Children.Add(manual);
            }
            panel.Children.Add(results);
            dialog.Closed += (_, __) => { token.Cancel(); token.Dispose(); };
            search.KeyDown += (_, e) =>
            {
                if (e.Key != System.Windows.Input.Key.Enter) return;
                e.Handled = true;
                Search();
            };
            dialog.Loaded += (_, __) => { search.Focus(); search.SelectAll(); };
            dialog.ShowDialog();

            async void Search()
            {
                if (selecting) return;
                var words = search.Text.Trim();
                if (words.Length < 2)
                {
                    status.Text = "Введите хотя бы два символа.";
                    return;
                }
                int version = ++searchNumber;
                results.Children.Clear();
                status.Text = "Ищу в TVmaze…";
                try
                {
                    var matches = await Catalog.Search(words, token.Token);
                    if (version != searchNumber || !dialog.IsVisible) return;
                    status.Text = matches.Count == 0 ? "Совпадений нет. Попробуйте другое название." : "Выберите нужный тайтл.";
                    foreach (var hit in matches)
                    {
                        var result = Button(hit.Name, () => Select(hit), background: null);
                        result.Height = 62;
                        result.Padding = new Thickness(6, 0, 12, 0);
                        result.HorizontalContentAlignment = HorizontalAlignment.Stretch;
                        var cover = Art(hit.Poster, "film", 7, 100, true);
                        cover.Width = 36;
                        cover.Height = 49;
                        var caption = new StackPanel { Margin = new Thickness(10, 0, 0, 0), VerticalAlignment = VerticalAlignment.Center };
                        caption.Children.Add(Text(hit.Name, 15, bold: true));
                        caption.Children.Add(Text(hit.Meta, 12, "Dim"));
                        result.Content = Split(cover, caption, GridLength.Auto, new GridLength(1, GridUnitType.Star));
                        results.Children.Add(result);
                    }
                }
                catch (Exception ex) when (CatalogError(ex))
                {
                    if (version == searchNumber && dialog.IsVisible)
                        status.Text = ex is InvalidOperationException ? ex.Message : "Каталог пока недоступен. Можно добавить тайтл вручную.";
                }
            }

            async void Select(Title found)
            {
                if (selecting) return;
                var duplicate = library.Titles.FirstOrDefault(t => t.CatalogId == found.CatalogId && !t.Demo && t != existing);
                if (duplicate != null)
                {
                    if (existing != null)
                    {
                        status.Text = "Этот тайтл уже есть в вашей очереди.";
                        return;
                    }
                    dialog.Close();
                    OpenTitle(duplicate);
                    return;
                }
                selecting = true;
                results.IsEnabled = false;
                status.Text = "Получаю список серий…";
                try
                {
                    var tokenValue = token.Token;
                    var foundEpisodes = await Catalog.Episodes(found.CatalogId, tokenValue);
                    string backdrop = null;
                    try { backdrop = await Catalog.Backdrop(found.CatalogId, tokenValue); }
                    catch (Exception ex) when (CatalogError(ex)) { }
                    if (!dialog.IsVisible) return;
                    if (existing == null)
                    {
                        found.Episodes = foundEpisodes;
                        found.Backdrop = backdrop;
                        found.CatalogChecked = DateTime.UtcNow.Ticks;
                        var sample = library.Titles.FirstOrDefault(t => t.CatalogId == found.CatalogId && t.Demo);
                        if (sample != null)
                        {
                            library.Titles.Remove(sample);
                            library.History.RemoveAll(e => e.TitleId == sample.Id && e.Demo);
                        }
                        library.Titles.Add(found);
                    }
                    else
                    {
                        if (existing.CatalogId > 0 && existing.CatalogId != found.CatalogId &&
                            MessageBox.Show(dialog, "Заменить привязку к каталогу? Серии сверяются по номеру сезона и серии.",
                                "LettList", MessageBoxButton.YesNo, MessageBoxImage.Question) != MessageBoxResult.Yes) return;
                        if (foundEpisodes.Count > 0)
                            RebindEpisodes(existing, foundEpisodes, existing.ManualEpisodes || existing.CatalogId != found.CatalogId);
                        existing.CatalogId = found.CatalogId;
                        existing.CatalogChecked = DateTime.UtcNow.Ticks;
                        existing.CatalogUrl = found.CatalogUrl;
                        if (!string.IsNullOrEmpty(found.Poster))
                        {
                            existing.Poster = found.Poster;
                            existing.PosterSource = null;
                        }
                        existing.Backdrop = backdrop;
                        existing.Year = found.Year;
                        existing.Kind = found.Kind;
                    }
                    Save();
                    dialog.Close();
                    if (existing == null) OpenTitle(found);
                    else
                    {
                        current = existing.Next ?? existing.Episodes.LastOrDefault();
                        Render(false);
                    }
                }
                catch (Exception ex) when (CatalogError(ex))
                {
                    if (dialog.IsVisible) status.Text = ex is InvalidOperationException ? ex.Message : "Не удалось получить серии. Попробуйте ещё раз.";
                }
                finally
                {
                    selecting = false;
                    results.IsEnabled = true;
                }
            }
        }

        private void RebindEpisodes(Title title, List<Episode> incoming, bool matchPosition, bool manual = false)
        {
            if (matchPosition)
            {
                var previous = title.Episodes.Where(e => title.Watched.Contains(e.Key)).ToLookup(e => (e.Season, e.Number));
                foreach (var ep in incoming)
                {
                    var keys = new HashSet<string>(previous[(ep.Season, ep.Number)].Select(e => e.Key));
                    if (keys.Count == 0) continue;
                    if (!title.Watched.Contains(ep.Key)) title.Watched.Add(ep.Key);
                    title.Watched.RemoveAll(key => key != ep.Key && keys.Contains(key));
                    foreach (var log in library.History.Where(h => h.TitleId == title.Id && h.Action == "watched" && keys.Contains(h.EpisodeKey)))
                        log.EpisodeKey = ep.Key;
                }
            }
            title.Episodes = incoming;
            title.ManualEpisodes = manual;
        }

        private void ConvertDemo(Title title)
        {
            title.Demo = false;
            title.Status = "planned";
            title.Watched.Clear();
            title.LastOpened = DateTime.UtcNow.Ticks;
            library.History.RemoveAll(e => e.TitleId == title.Id && e.Demo);
            current = title.Next;
            Record(title, "opened", current);
        }

        private async void ImportBookmarks()
        {
            var picker = new OpenFileDialog
            {
                Filter = "Закладки и списки ссылок (*.html;*.htm;*.txt)|*.html;*.htm;*.txt",
                Title = "Выберите файл закладок или список ссылок"
            };
            if (picker.ShowDialog(this) != true) return;
            List<Bookmark> found;
            try { found = await System.Threading.Tasks.Task.Run(() => Bookmarks.Read(picker.FileName)); }
            catch (Exception ex) when (ex is System.IO.IOException || ex is UnauthorizedAccessException ||
                ex is System.Text.RegularExpressions.RegexMatchTimeoutException)
            {
                Message("Не удалось прочитать закладки. " + ex.Message, true);
                return;
            }
            var known = new HashSet<string>(library.Titles.SelectMany(t => new[] { t.SourceUrl, t.Link })
                .Select(url => Links.Parse(url)?.AbsoluteUri).Where(x => x != null), StringComparer.Ordinal);
            var available = found.Where(b => !known.Contains(b.Url)).GroupBy(b => b.Url).Select(g => g.First()).ToList();
            if (available.Count == 0)
            {
                Message("В файле нет новых HTTP(S)-закладок.");
                return;
            }
            var dialog = Dialog("Импорт закладок", 680, 690, out var panel);
            var filterBox = Field(panel, "Поиск по папке, названию или адресу");
            var marked = new HashSet<Bookmark>();
            var checkboxes = new StackPanel();
            var scrolling = new ScrollViewer
            {
                Content = checkboxes, VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
                MaxHeight = Math.Max(130, Math.Min(420, Height - 235))
            };
            var countLabel = Text("", 13, "Dim");
            var visible = available;
            Button accept = null;
            var all = Button("Выбрать найденные", () => { marked.UnionWith(visible); Fill(); }, "check");
            all.Margin = new Thickness(0, 0, 9, 0);
            var clear = Button("Снять выбор", () => { marked.Clear(); Fill(); }, background: null);
            panel.Children.Add(Row(all, clear));
            countLabel.Margin = new Thickness(0, 8, 0, 7);
            panel.Children.Add(countLabel);
            panel.Children.Add(scrolling);
            var removeDemo = new CheckBox
            {
                Content = "Убрать демонстрационные тайтлы",
                Foreground = Brush("Ink"),
                IsChecked = library.Titles.All(t => t.Demo),
                Margin = new Thickness(0, 9, 0, 0)
            };
            AutomationName(removeDemo, "Убрать демонстрационные тайтлы");
            if (library.Titles.Any(t => t.Demo)) panel.Children.Add(removeDemo);
            accept = Button("Импортировать", () =>
            {
                if (removeDemo.IsChecked == true)
                {
                    library.Titles.RemoveAll(t => t.Demo);
                    library.History.RemoveAll(e => e.Demo);
                }
                foreach (var entry in available.Where(marked.Contains))
                    library.Titles.Add(new Title { Name = entry.Name, SourceUrl = entry.Url, Collection = entry.Folder, Kind = entry.Kind ?? "Сериал" });
                Save();
                dialog.Close();
                filter = "all";
                collection = null;
                category = library.Titles.Any(t => t.IsWatchTitle) ? "Тайтлы" : library.Titles.First().Category;
                query = "";
                Navigate("queue");
                Message($"Импортировано закладок: {marked.Count}.");
            }, "import", "Accent", "DarkInk");
            DialogActions(panel, dialog, accept);
            filterBox.TextChanged += (_, __) => Fill();
            Fill();
            dialog.ShowDialog();

            void Fill()
            {
                var q = filterBox.Text.Trim();
                visible = available.Where(b => (b.Name + "\n" + b.Folder + "\n" + b.Url)
                    .IndexOf(q, StringComparison.CurrentCultureIgnoreCase) >= 0).ToList();
                checkboxes.Children.Clear();
                foreach (var b in visible.Take(250))
                {
                    var content = new StackPanel { Margin = new Thickness(5, 0, 0, 0) };
                    content.Children.Add(Text(b.Name, 14, bold: true));
                    content.Children.Add(Text(string.IsNullOrEmpty(b.Folder) ? b.Url : b.Folder + "  ·  " + b.Url, 12, "Dim"));
                    var box = new CheckBox { Content = content, IsChecked = marked.Contains(b), Margin = new Thickness(0, 5, 0, 6) };
                    AutomationName(box, b.Name);
                    box.Checked += (_, __) => { marked.Add(b); Count(); };
                    box.Unchecked += (_, __) => { marked.Remove(b); Count(); };
                    checkboxes.Children.Add(box);
                }
                Count();
            }

            void Count()
            {
                countLabel.Text = $"Выбрано {marked.Count}   ·   Найдено {visible.Count}" + (visible.Count > 250 ? "   ·   Показано 250" : "");
                accept.IsEnabled = marked.Count > 0;
            }
        }

        private Window Dialog(string title, double width, double height, out StackPanel panel)
        {
            var body = new StackPanel { Margin = new Thickness(20, 6, 20, 20) };
            var wrapper = new DockPanel();
            var backdrop = new PopupBackdrop { Radius = 22, TintOpacity = .86 };
            var frame = new Grid
            {
                Background = Brushes.Transparent,
                RenderTransformOrigin = new Point(.5, .5)
            };
            frame.Children.Add(backdrop);
            frame.Children.Add(new Border
            {
                Child = wrapper,
                Background = Brushes.Transparent,
                CornerRadius = new CornerRadius(22)
            });
            var dialog = new Window
            {
                Owner = this, Title = title, ShowInTaskbar = false, WindowStartupLocation = WindowStartupLocation.CenterOwner,
                Width = Math.Min(width, Math.Max(455, ActualWidth - 37)),
                MaxHeight = Math.Min(height, Math.Max(430, SystemParameters.WorkArea.Height - 44)),
                SizeToContent = SizeToContent.Height, ResizeMode = ResizeMode.NoResize, WindowStyle = WindowStyle.None,
                AllowsTransparency = true, Background = Brushes.Transparent,
                Content = frame
            };
            var close = Button("Закрыть", dialog.Close, "close", null, "Dim", true);
            close.BorderThickness = new Thickness(0);
            close.IsCancel = true;
            var header = Split(Text(title, 22, bold: true), close);
            header.Margin = new Thickness(20, 14, 12, 10);
            header.Background = Brushes.Transparent;
            header.MouseLeftButtonDown += (_, e) =>
            {
                if (e.ChangedButton == System.Windows.Input.MouseButton.Left)
                    try { dialog.DragMove(); } catch (InvalidOperationException) { }
            };
            DockPanel.SetDock(header, System.Windows.Controls.Dock.Top);
            wrapper.Children.Add(header);
            wrapper.Children.Add(new ScrollViewer { Content = body, VerticalScrollBarVisibility = ScrollBarVisibility.Auto });
            dialog.LocationChanged += (_, __) => backdrop.RefreshBackdrop();
            dialog.Loaded += (_, __) => Motion.Reveal(frame, milliseconds: 150, from: .5);
            panel = body;
            return dialog;
        }

        private static TextBox Field(Panel panel, string label, string value = "", int max = 256)
        {
            var caption = Text(label, 12, "Dim", true);
            caption.Margin = new Thickness(0, 8, 0, 5);
            panel.Children.Add(caption);
            var field = Input(label, value, max);
            field.Margin = new Thickness(0, 0, 0, 9);
            panel.Children.Add(field);
            return field;
        }

        private static TextBlock FormError(Panel panel)
        {
            var error = Text("", 13, "Error", wrap: true);
            panel.Children.Add(error);
            return error;
        }

        private static void DialogActions(Panel panel, Window dialog, Button confirm)
        {
            var cancel = Button("Отмена", dialog.Close, background: null);
            cancel.BorderThickness = new Thickness(0);
            cancel.Margin = new Thickness(0, 0, 8, 0);
            var row = Row(cancel, confirm);
            row.Margin = new Thickness(0, 12, 0, 0);
            row.HorizontalAlignment = HorizontalAlignment.Right;
            panel.Children.Add(row);
        }

        private static void AutomationName(DependencyObject item, string name) =>
            System.Windows.Automation.AutomationProperties.SetName(item, name);
    }
}
