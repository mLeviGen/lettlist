using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using static LettList.Ui;

namespace LettList
{
    public partial class MainWindow
    {
        private static readonly CultureInfo Russian = CultureInfo.GetCultureInfo("ru-RU");
        private const string DatePattern = "dd.MM.yyyy HH:mm";

        private async Task RenderTasksAsync(CancellationToken token, bool replaceContent)
        {
            var tasks = library.Tasks.Select(t => (Task: t, t.Done, t.Due)).ToArray();
            var result = await Task.Run(() =>
            {
                var open = tasks.Where(t => !t.Done).OrderBy(t => t.Due == 0 ? long.MaxValue : t.Due)
                    .Select(t => t.Task).ToArray();
                var done = tasks.Where(t => t.Done).Select(t => t.Task).ToArray();
                return (Open: open, Done: done);
            }, token);
            token.ThrowIfCancellationRequested();
            if (replaceContent) Page.Children.Clear();
            Header("Дела", $"Открыто: {result.Open.Length}  ·  Выполнено: {result.Done.Length}",
                Button("Добавить дело", () => EditTask(), "plus", "Accent", "DarkInk", compact));
            Section("Предстоит");
            if (result.Open.Length == 0) Page.Children.Add(Empty("Добавьте дело и при необходимости назначьте напоминание."));
            else Page.Children.Add(new ViewportRows(PageScroll, result.Open.Length, 64, i => TaskRow(result.Open[i])));
            if (result.Done.Length > 0)
            {
                Section("Выполнено", 20);
                Page.Children.Add(new ViewportRows(PageScroll, result.Done.Length, 64, i => TaskRow(result.Done[i])));
            }
        }

        private void Section(string title, int top = 0)
        {
            var label = Text(title, 21, bold: true);
            label.Margin = new Thickness(0, top, 0, 10);
            Page.Children.Add(label);
        }

        private FrameworkElement TaskRow(DeskTask task)
        {
            var toggle = Button(task.Done ? "Вернуть в список" : "Выполнить", () =>
            {
                task.Done = !task.Done;
                if (!task.Done && task.Due > DateTime.UtcNow.Ticks) task.Notified = false;
                Save();
                Render(false);
            }, "check", task.Done ? "Accent" : "Raised", task.Done ? "DarkInk" : "Dim", true);
            var text = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(11, 0, 7, 0) };
            text.Children.Add(Text(task.Name, 15, bold: true));
            var due = task.Due == 0 ? "Без напоминания" : LocalTime(task.Due).ToString(DatePattern, Russian);
            text.Children.Add(Text(due, 12, "Dim"));
            var more = Button("Действия с делом", () => { }, "more", null, "Dim", true);
            more.Click += (_, __) => Menu(more, ("Изменить", () => EditTask(task)), ("Удалить", () =>
            {
                if (MessageBox.Show(this, $"Удалить «{task.Name}»?", "LettList",
                        MessageBoxButton.YesNo, MessageBoxImage.Question) != MessageBoxResult.Yes) return;
                library.Tasks.Remove(task);
                Save();
                Render(false);
            }));
            var entry = Split(Split(toggle, text, GridLength.Auto, new GridLength(1, GridUnitType.Star)), more);
            var card = Card(entry, padding: new Thickness(8), outlined: true);
            card.Height = 56;
            card.Margin = new Thickness(0, 0, 0, 8);
            return card;
        }

        private void EditTask(DeskTask task = null)
        {
            var dialog = Dialog(task == null ? "Новое дело" : "Изменить дело", 510, 370, out var panel);
            var name = Field(panel, "Название", task?.Name);
            var due = Field(panel, "Напоминание · ДД.ММ.ГГГГ ЧЧ:ММ", task?.Due > 0 ? LocalTime(task.Due).ToString(DatePattern, Russian) : "", 25);
            var quick = new WrapPanel { Margin = new Thickness(0, 0, 0, 7) };
            Quick("Через час", () => DateTime.Now.AddHours(1));
            Quick("Завтра в 09:00", () => DateTime.Today.AddDays(1).AddHours(9));
            quick.Children.Add(Button("Без напоминания", () => due.Clear(), background: null));
            panel.Children.Add(quick);
            var error = FormError(panel);
            var accept = Button("Сохранить", () =>
            {
                if (string.IsNullOrWhiteSpace(name.Text))
                {
                    error.Text = "Введите название дела.";
                    name.Focus();
                    return;
                }
                long when = 0;
                if (!string.IsNullOrWhiteSpace(due.Text))
                {
                    if (!DateTime.TryParseExact(due.Text.Trim(), DatePattern, Russian, DateTimeStyles.None, out var date) ||
                        TimeZoneInfo.Local.IsInvalidTime(date))
                    {
                        error.Text = "Введите местную дату и время, например " + DateTime.Today.AddDays(1).AddHours(9).ToString(DatePattern, Russian) + ".";
                        due.Focus();
                        return;
                    }
                    when = date.ToUniversalTime().Ticks;
                }
                var item = task ?? new DeskTask();
                item.Name = name.Text.Trim();
                if (item.Due != when) item.Notified = false;
                item.Due = when;
                if (task == null) library.Tasks.Add(item);
                Save();
                dialog.Close();
                Render(false);
            }, "check", "Accent", "DarkInk");
            accept.IsDefault = true;
            DialogActions(panel, dialog, accept);
            dialog.Loaded += (_, __) => name.Focus();
            dialog.ShowDialog();

            void Quick(string label, Func<DateTime> date)
            {
                var button = Button(label, () => due.Text = date().ToString(DatePattern, Russian));
                button.Height = 34;
                button.Margin = new Thickness(0, 0, 5, 0);
                quick.Children.Add(button);
            }
        }

        private void CheckReminders()
        {
            var now = DateTime.UtcNow.Ticks;
            var notices = library.Tasks.Where(t => !t.Done && !t.Notified && t.Due > 0 && t.Due <= now).ToList();
            long lead = TimeSpan.FromDays(3).Ticks;
            var sequels = library.Titles
                .Where(t => !t.Demo && t.SequelDate > 0 && !t.SequelNotified && t.SequelDate <= now + lead)
                .ToList();
            if (notices.Count == 0 && sequels.Count == 0) return;

            foreach (var task in notices)
            {
                task.Notified = true;
                ((App)Application.Current).Notify("Напоминание LettList", task.Name);
            }
            string lastSequelText = null;
            foreach (var title in sequels)
            {
                title.SequelNotified = true;
                var when = LocalTime(title.SequelDate).Date;
                int daysLeft = (when - DateTime.Today).Days;
                var text = daysLeft > 1
                    ? $"Скоро продолжение «{title.Name}» — {when:dd.MM.yyyy} (через {daysLeft} дн.)"
                    : daysLeft == 1
                        ? $"Завтра продолжение «{title.Name}» ({when:dd.MM.yyyy})"
                        : daysLeft == 0
                            ? $"Сегодня продолжение «{title.Name}»!"
                            : $"Продолжение «{title.Name}» — {when:dd.MM.yyyy}";
                lastSequelText = text;
                ((App)Application.Current).Notify("Продолжение LettList", text);
            }
            int total = notices.Count + sequels.Count;
            if (total == 1)
                Message(notices.Count == 1 ? "Напоминание: " + notices[0].Name : lastSequelText);
            else
                Message($"Напоминаний: {total}.");
            Save();
        }

        private static DateTime LocalTime(long utc) => new DateTime(utc, DateTimeKind.Utc).ToLocalTime();

        private bool? showDemoStats;

        private (long Total, long Remaining, bool Incomplete) QueueMinutes()
        {
            long total = 0, remaining = 0;
            bool incomplete = false;
            foreach (var title in library.Titles.Where(t => t.IsWatchTitle && !t.Demo))
            {
                var parts = title.WatchParts;
                var releasedBySeason = new Dictionary<int, int>();
                var upcomingBySeason = new Dictionary<int, int>();
                if (title.Episodes.Count == 0 && (parts == null || parts.Count == 0)) incomplete = true;

                foreach (var episode in title.Episodes)
                {
                    var part = title.Part(episode.Season);
                    if (part?.Required == false) continue;
                    bool upcoming = part != null && episode.Number > part.Released;
                    if (upcoming && episode.Number > part.Total) continue;
                    var counts = upcoming ? upcomingBySeason : releasedBySeason;
                    counts.TryGetValue(episode.Season, out var count);
                    counts[episode.Season] = count + 1;
                    var minutes = episode.Minutes > 0 ? episode.Minutes : part?.Minutes ?? 0;
                    if (minutes <= 0)
                    {
                        incomplete = true;
                        continue;
                    }
                    total += minutes;
                    if (upcoming || (title.Status != "done" && !title.Watched.Contains(episode.Key))) remaining += minutes;
                }

                if (parts == null) continue;
                foreach (var part in parts.Where(p => p.Required))
                {
                    upcomingBySeason.TryGetValue(part.Season, out var listedUpcoming);
                    int upcoming = Math.Max(0, part.Total - part.Released - listedUpcoming);
                    releasedBySeason.TryGetValue(part.Season, out var listed);
                    if ((part.Total == 0 && part.Airing) || (upcoming > 0 && part.Minutes <= 0) ||
                        part.Released > listed) incomplete = true;
                    if (upcoming > 0 && part.Minutes > 0)
                    {
                        long duration = (long)upcoming * part.Minutes;
                        total += duration;
                        remaining += duration;
                    }
                }
            }
            return (total, remaining, incomplete);
        }

        private async Task RenderStatsAsync(CancellationToken token, bool replaceContent)
        {
            var history = library.History.Select(e => (e.TitleId, e.TitleName, e.Action, e.Description, e.Minutes, e.At, e.Demo)).ToArray();
            var demoPreference = showDemoStats;
            var queueTime = QueueMinutes();
            var today = DateTime.Today;
            var stats = await Task.Run(() =>
            {
                bool hasDemo = history.Any(e => e.Demo);
                bool demo = hasDemo && (demoPreference ?? !history.Any(e => !e.Demo));
                var days = new int[7];
                int watched = 0, starts = 0;
                long minutes = 0;
                foreach (var entry in history)
                {
                    token.ThrowIfCancellationRequested();
                    if (entry.Demo != demo) continue;
                    if (entry.Action == "opened") starts++;
                    if (entry.Action == "time")
                    {
                        minutes += entry.Minutes;
                        continue;
                    }
                    if (entry.Action != "watched") continue;
                    watched++;
                    minutes += entry.Minutes;
                    int day = (LocalTime(entry.At).Date - today).Days + 6;
                    if (day >= 0 && day < days.Length) days[day]++;
                }
                var recent = history.Where(e => e.Demo == demo).OrderByDescending(e => e.At).Take(12).ToArray();
                return (HasDemo: hasDemo, Demo: demo, Watched: watched, Starts: starts, Minutes: minutes, Days: days, Recent: recent);
            }, token);
            token.ThrowIfCancellationRequested();
            if (replaceContent) Page.Children.Clear();
            var subtitle = stats.Demo ? "Демонстрационная история" : "Ваша история просмотра";
            var display = new List<Button>();
            if (stats.HasDemo) display.Add(Button(stats.Demo ? "Мои данные" : "Демо", () => { showDemoStats = !stats.Demo; Render(false); }));
            Header("Статистика", subtitle, display.ToArray());
            var metrics = new System.Windows.Controls.Primitives.UniformGrid { Columns = 3, Margin = new Thickness(0, 0, 0, 18) };
            Metric(metrics, stats.Watched.ToString(Russian), "Просмотрено");
            long minutes = stats.Minutes;
            Metric(metrics, minutes >= 60 ? $"{minutes / 60} ч {minutes % 60:00} мин" : minutes + " мин", "По данным серий");
            Metric(metrics, stats.Starts.ToString(Russian), "Открытий тайтлов");
            Page.Children.Add(metrics);

            Section("В очереди просмотра");
            var queueMetrics = new System.Windows.Controls.Primitives.UniformGrid { Columns = 2 };
            Metric(queueMetrics, queueTime.Total.ToString("N0", Russian) + " мин", "Всего");
            Metric(queueMetrics, queueTime.Remaining.ToString("N0", Russian) + " мин", "Осталось");
            Page.Children.Add(queueMetrics);
            if (queueTime.Incomplete)
            {
                var note = Text("По известному хронометражу и числу серий.", 12, "Dim", wrap: true);
                note.Margin = new Thickness(0, 7, 0, 0);
                Page.Children.Add(note);
            }

            Section("Последние 7 дней", 18);
            var days = new System.Windows.Controls.Primitives.UniformGrid { Columns = 7 };
            var maximum = Math.Max(1, stats.Days.Max());
            for (int i = 0; i < stats.Days.Length; i++)
            {
                int count = stats.Days[i];
                var day = today.AddDays(i - 6);
                var bar = new Grid { Height = 83, Width = compact ? 23 : 35 };
                bar.Children.Add(new Border { Background = Brush("Raised"), CornerRadius = new CornerRadius(8) });
                bar.Children.Add(new Border
                {
                    Background = Brush("Accent"), CornerRadius = new CornerRadius(8),
                    Height = Math.Max(3, count * 83.0 / maximum), VerticalAlignment = VerticalAlignment.Bottom
                });
                var column = new StackPanel { HorizontalAlignment = HorizontalAlignment.Center, ToolTip = day.ToString("dd MMMM", Russian) };
                var amount = Text(count.ToString(Russian), 13, count == 0 ? "Quiet" : "Ink", true);
                amount.HorizontalAlignment = HorizontalAlignment.Center;
                amount.Margin = new Thickness(0, 0, 0, 6);
                column.Children.Add(amount);
                column.Children.Add(bar);
                var date = Text(day.ToString("ddd", Russian), 12, "Dim");
                date.HorizontalAlignment = HorizontalAlignment.Center;
                date.Margin = new Thickness(0, 7, 0, 0);
                column.Children.Add(date);
                days.Children.Add(column);
            }
            Page.Children.Add(Card(days, padding: new Thickness(16), outlined: true));
            Section("Недавнее", 20);
            if (stats.Recent.Length == 0) Page.Children.Add(Empty("История появится после открытия тайтла или отметки серии."));
            else Page.Children.Add(new ViewportRows(PageScroll, stats.Recent.Length, 52, RecentRow));

            FrameworkElement RecentRow(int index)
            {
                var entry = stats.Recent[index];
                var action = entry.Action == "watched" ? "Просмотрено"
                    : entry.Action == "time" ? $"Просмотр · {entry.Minutes} мин"
                    : entry.Action == "link" ? "Открыта ссылка" : "Открыта карточка";
                var name = new StackPanel();
                name.Children.Add(Text(entry.TitleName, 15, bold: true));
                name.Children.Add(Text(action + (entry.Description == null ? "" : " · " + entry.Description), 12, "Dim"));
                var date = Text(LocalTime(entry.At).ToString("dd MMM, HH:mm", Russian), 12, "Dim");
                date.Margin = new Thickness(10, 0, 0, 0);
                var saved = library.Titles.FirstOrDefault(t => t.Id == entry.TitleId);
                var content = Split(name, date);
                if (saved == null)
                {
                    var card = Card(content, padding: new Thickness(12, 8, 12, 8));
                    card.Height = 52;
                    return card;
                }
                var row = Button(entry.TitleName, () => OpenTitle(saved), background: null);
                row.Style = (Style)FindResource("RowPill");
                row.Height = 52;
                row.Padding = new Thickness(11, 0, 11, 0);
                row.BorderThickness = new Thickness(0);
                row.HorizontalContentAlignment = HorizontalAlignment.Stretch;
                row.Content = content;
                return row;
            }

            void Metric(System.Windows.Controls.Primitives.UniformGrid grid, string value, string label)
            {
                var box = new StackPanel();
                box.Children.Add(Text(value, compact ? 23 : 31, bold: true));
                box.Children.Add(Text(label, 12, "Dim", wrap: true));
                var tile = Card(box, padding: new Thickness(compact ? 12 : 16), outlined: true);
                tile.Margin = new Thickness(0, 0, grid.Children.Count == grid.Columns - 1 ? 0 : 7, 0);
                grid.Children.Add(tile);
            }
        }
    }
}
