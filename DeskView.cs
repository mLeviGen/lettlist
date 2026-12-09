using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using static LettList.Ui;

namespace LettList
{
    public partial class MainWindow
    {
        private static readonly CultureInfo Russian = CultureInfo.GetCultureInfo("ru-RU");
        private const string DatePattern = "dd.MM.yyyy HH:mm";

        private void RenderTasks()
        {
            var pending = library.Tasks.Count(t => !t.Done);
            Header("Дела", $"Открыто: {pending}  ·  Выполнено: {library.Tasks.Count - pending}",
                Button("Добавить дело", () => EditTask(), "plus", "Accent", "DarkInk", compact));
            var open = library.Tasks.Where(t => !t.Done).OrderBy(t => t.Due == 0 ? long.MaxValue : t.Due).ToList();
            var done = library.Tasks.Where(t => t.Done).ToList();
            Section("Предстоит");
            if (open.Count == 0) Page.Children.Add(Empty("Добавьте дело и при необходимости назначьте напоминание."));
            foreach (var task in open) Page.Children.Add(TaskRow(task));
            if (done.Count > 0)
            {
                Section("Выполнено", 21);
                foreach (var task in done) Page.Children.Add(TaskRow(task));
            }
        }

        private void Section(string title, int top = 0)
        {
            var label = Text(title, 21, bold: true);
            label.Margin = new Thickness(0, top, 0, 9);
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
            var card = Card(entry, 17, padding: new Thickness(9, 8, 6, 8), outlined: true);
            card.Margin = new Thickness(0, 0, 0, 6);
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
            if (notices.Count == 0) return;

            foreach (var task in notices)
            {
                task.Notified = true;
                ((App)Application.Current).Notify("Напоминание LettList", task.Name);
            }
            Message(notices.Count == 1 ? "Напоминание: " + notices[0].Name : $"Напоминаний: {notices.Count}.");
            Save();
        }

        private static DateTime LocalTime(long utc) => new DateTime(utc, DateTimeKind.Utc).ToLocalTime();

        private bool? showDemoStats;

        private void RenderStats()
        {
            var hasDemo = library.History.Any(e => e.Demo);
            var demo = hasDemo && (showDemoStats ?? !library.History.Any(e => !e.Demo));
            var items = library.History.Where(e => e.Demo == demo).ToList();
            var watched = items.Where(e => e.Action == "watched").ToList();
            var starts = items.Count(e => e.Action == "opened");
            var minutes = watched.Sum(e => (long)e.Minutes);
            var subtitle = demo ? "Демонстрационная история" : "Ваша история просмотра";
            var display = new List<Button>();
            if (hasDemo) display.Add(Button(demo ? "Мои данные" : "Демо", () => { showDemoStats = !demo; Render(); }));
            Header("Статистика", subtitle, display.ToArray());
            var metrics = new System.Windows.Controls.Primitives.UniformGrid { Columns = 3, Margin = new Thickness(0, 0, 0, 18) };
            Metric(watched.Count.ToString(Russian), "Просмотрено");
            Metric(minutes >= 60 ? $"{minutes / 60} ч {minutes % 60:00} мин" : minutes + " мин", "По данным серий");
            Metric(starts.ToString(Russian), "Открытий тайтлов");
            Page.Children.Add(metrics);

            Section("Последние 7 дней");
            var days = new System.Windows.Controls.Primitives.UniformGrid { Columns = 7 };
            var today = DateTime.Today;
            var counts = Enumerable.Range(0, 7).Select(i =>
            {
                var date = today.AddDays(i - 6);
                return (date, count: watched.Count(e => LocalTime(e.At).Date == date));
            }).ToList();
            var maximum = Math.Max(1, counts.Max(c => c.count));
            foreach (var day in counts)
            {
                var bar = new Grid { Height = 83, Width = compact ? 23 : 35 };
                bar.Children.Add(new Border { Background = Brush("Raised"), CornerRadius = new CornerRadius(8) });
                bar.Children.Add(new Border
                {
                    Background = Brush("Accent"), CornerRadius = new CornerRadius(8),
                    Height = Math.Max(3, day.count * 83.0 / maximum), VerticalAlignment = VerticalAlignment.Bottom
                });
                var column = new StackPanel { HorizontalAlignment = HorizontalAlignment.Center, ToolTip = day.date.ToString("dd MMMM", Russian) };
                var amount = Text(day.count.ToString(Russian), 13, day.count == 0 ? "Quiet" : "Ink", true);
                amount.HorizontalAlignment = HorizontalAlignment.Center;
                amount.Margin = new Thickness(0, 0, 0, 6);
                column.Children.Add(amount);
                column.Children.Add(bar);
                var date = Text(day.date.ToString("ddd", Russian), 12, "Dim");
                date.HorizontalAlignment = HorizontalAlignment.Center;
                date.Margin = new Thickness(0, 7, 0, 0);
                column.Children.Add(date);
                days.Children.Add(column);
            }
            Page.Children.Add(Card(days, 19, padding: new Thickness(14), outlined: true));
            Section("Недавнее", 21);
            foreach (var entry in items.OrderByDescending(e => e.At).Take(12))
            {
                var action = entry.Action == "watched" ? "Просмотрено" : entry.Action == "link" ? "Открыта ссылка" : "Открыта карточка";
                var name = new StackPanel();
                name.Children.Add(Text(entry.TitleName, 15, bold: true));
                name.Children.Add(Text(action + (entry.Description == null ? "" : " · " + entry.Description), 12, "Dim"));
                var date = Text(LocalTime(entry.At).ToString("dd MMM, HH:mm", Russian), 12, "Dim");
                date.Margin = new Thickness(10, 0, 0, 0);
                var saved = library.Titles.FirstOrDefault(t => t.Id == entry.TitleId);
                var content = Split(name, date);
                if (saved == null)
                {
                    Page.Children.Add(Card(content, 14, padding: new Thickness(11, 8, 11, 8)));
                    continue;
                }
                var row = Button(entry.TitleName, () => OpenTitle(saved), background: null);
                row.Height = 52;
                row.Padding = new Thickness(11, 0, 11, 0);
                row.HorizontalContentAlignment = HorizontalAlignment.Stretch;
                row.Content = content;
                Page.Children.Add(row);
            }
            if (items.Count == 0) Page.Children.Add(Empty("История появится после открытия тайтла или отметки серии."));

            void Metric(string value, string label)
            {
                var box = new StackPanel();
                box.Children.Add(Text(value, compact ? 23 : 31, bold: true));
                box.Children.Add(Text(label, 12, "Dim", wrap: true));
                var tile = Card(box, 17, padding: new Thickness(compact ? 11 : 17), outlined: true);
                tile.Margin = new Thickness(0, 0, metrics.Children.Count == 2 ? 0 : 7, 0);
                metrics.Children.Add(tile);
            }
        }
    }
}
