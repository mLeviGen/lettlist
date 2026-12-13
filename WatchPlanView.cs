using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Windows;
using System.Windows.Controls;
using static LettList.Ui;

namespace LettList
{
    public partial class MainWindow
    {
        private readonly HashSet<string> refreshingWatchPlans = new HashSet<string>();

        private async void RefreshWatchPlan(Title title)
        {
            if (title.Demo || !AnimePlanCatalog.HasLink(title) ||
                title.WatchPlanChecked > DateTime.UtcNow.AddHours(-2).Ticks || !refreshingWatchPlans.Add(title.Id)) return;
            var original = title.WatchParts;
            var checkedAt = title.WatchPlanChecked;
            try
            {
                var found = await AnimePlanCatalog.Find(title, null, CancellationToken.None);
                if (!ReferenceEquals(title.WatchParts, original) || checkedAt != title.WatchPlanChecked ||
                    !library.Titles.Contains(title)) return;
                var parts = InitialParts(title);
                MergeCatalogParts(parts, found);
                ApplyWatchPlan(title, parts);
                title.WatchPlanChecked = DateTime.UtcNow.Ticks;
                Save();
                if (page == "detail" && selected == title)
                {
                    current ??= title.Next ?? title.ReleasedEpisodes.LastOrDefault();
                    Render(false);
                }
            }
            catch (Exception ex) when (CatalogError(ex)) { }
            finally { refreshingWatchPlans.Remove(title.Id); }
        }

        private void EditWatchPlan(Title title)
        {
            var dialog = Dialog("План просмотра", 713, 690, out var panel);
            var parts = InitialParts(title);
            var list = new StackPanel();
            var editors = new List<(WatchPart Part, TextBox Name, TextBox Released, TextBox Total, CheckBox Required)>();
            var error = FormError(panel);
            var catalogUrl = Field(panel, "Карточка Shikimori", title.WatchParts?.FirstOrDefault(p => p.Primary)?.CatalogUrl, 512);
            var toolbar = new WrapPanel { Margin = new Thickness(0, 0, 0, 10) };
            Button find = null;
            bool loadedFromCatalog = false;
            var cancellation = new CancellationTokenSource();
            dialog.Closed += (_, __) => cancellation.Cancel();
            find = Button("Загрузить из Shikimori", async () =>
            {
                if (!ReadFields()) return;
                find.IsEnabled = false;
                list.IsEnabled = false;
                error.Text = "Загружаю список частей…";
                try
                {
                    var found = await AnimePlanCatalog.Find(title, catalogUrl.Text, cancellation.Token);
                    if (cancellation.IsCancellationRequested) return;
                    MergeCatalogParts(parts, found);
                    loadedFromCatalog = true;
                    catalogUrl.Text = found[0].CatalogUrl ?? catalogUrl.Text;
                    Rebuild();
                    error.Text = "";
                }
                catch (Exception ex) when (CatalogError(ex))
                {
                    if (!cancellation.IsCancellationRequested)
                        error.Text = "Не удалось загрузить список. " + ex.Message;
                }
                finally
                {
                    find.IsEnabled = true;
                    list.IsEnabled = true;
                }
            }, "search");
            toolbar.Children.Add(find);
            var type = Choice("Тип части");
            type.ItemsSource = new[] { "Сезон", "OVA", "ONA", "Фильм", "Спецвыпуск" };
            type.SelectedIndex = 0;
            type.Width = 132;
            type.Margin = new Thickness(8, 0, 8, 0);
            toolbar.Children.Add(type);
            toolbar.Children.Add(Button("Добавить часть", () =>
            {
                if (!ReadFields()) return;
                var kind = (string)type.SelectedItem;
                int season = NextPartNumber(parts, kind);
                parts.Add(new WatchPart
                {
                    Season = season, Kind = kind, Name = kind == "Сезон" ? $"Сезон {season}" : kind,
                    Released = kind == "Фильм" ? 1 : 0, Total = kind == "Фильм" ? 1 : 0
                });
                Rebuild();
            }, "plus"));
            panel.Children.Add(toolbar);
            panel.Children.Add(Text("Отметьте обязательные части и укажите, сколько серий уже вышло. «Всего» можно оставить пустым.", 13, "Dim", wrap: true));
            panel.Children.Add(new ScrollViewer
            {
                Content = list, MaxHeight = 330, Margin = new Thickness(0, 8, 0, 0),
                VerticalScrollBarVisibility = ScrollBarVisibility.Auto, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled
            });
            Rebuild();
            var save = Button("Сохранить", () =>
            {
                if (!ReadFields() || !find.IsEnabled) return;
                ApplyWatchPlan(title, parts);
                if (loadedFromCatalog) title.WatchPlanChecked = DateTime.UtcNow.Ticks;
                current = title.Next ?? title.ReleasedEpisodes.LastOrDefault();
                Save();
                dialog.Close();
                Render(false);
            }, "check", "Accent", "DarkInk");
            DialogActions(panel, dialog, save);
            try { dialog.ShowDialog(); }
            finally { cancellation.Dispose(); }

            void Rebuild()
            {
                list.Children.Clear();
                editors.Clear();
                foreach (var part in parts)
                {
                    var row = new StackPanel();
                    var enabled = new CheckBox { Content = "Обязательная · " + part.Kind, IsChecked = part.Required,
                        Foreground = Brush("Ink"), Margin = new Thickness(0, 0, 0, 7) };
                    row.Children.Add(enabled);
                    var name = Input("Название части", part.Name, 120);
                    name.Margin = new Thickness(0, 0, 8, 0);
                    var released = Input("Вышло", part.Released.ToString(), 4);
                    released.Width = 70;
                    var total = Input("Всего", part.Total == 0 ? "" : part.Total.ToString(), 4);
                    total.Width = 70;
                    var counts = Row(Labeled("Вышло", released), Labeled("Всего", total));
                    var left = Labeled("Название", name);
                    row.Children.Add(Split(left, counts));
                    var card = Card(row, padding: new Thickness(10), outlined: true);
                    card.Margin = new Thickness(0, 0, 5, 6);
                    list.Children.Add(card);
                    editors.Add((part, name, released, total, enabled));
                }

                StackPanel Labeled(string caption, TextBox field)
                {
                    var stack = new StackPanel { Margin = new Thickness(0, 0, 5, 0) };
                    stack.Children.Add(Text(caption, 12, "Dim"));
                    stack.Children.Add(field);
                    return stack;
                }
            }

            bool ReadFields()
            {
                int sum = 0;
                foreach (var row in editors)
                {
                    int total = 0;
                    if (!int.TryParse(row.Released.Text, out int released) || released < 0 || released > 2000 ||
                        (!string.IsNullOrWhiteSpace(row.Total.Text) && (!int.TryParse(row.Total.Text, out total) || total < 0 || total > 2000)) ||
                        (total > 0 && released > total) || (sum += released) > 5000)
                    {
                        error.Text = "Проверьте число вышедших и заявленных серий. Вышедших серий в плане может быть до 5000.";
                        return false;
                    }
                    row.Part.Name = string.IsNullOrWhiteSpace(row.Name.Text) ? row.Part.Kind : row.Name.Text.Trim();
                    row.Part.Released = released;
                    row.Part.Total = total;
                    row.Part.Required = row.Required.IsChecked == true;
                }
                error.Text = "";
                return true;
            }
        }

        private static List<WatchPart> InitialParts(Title title)
        {
            if (title.WatchParts?.Count > 0) return title.WatchParts.Select(p => p.Copy()).ToList();
            return title.Episodes.GroupBy(e => e.Season).Select(g =>
            {
                int count = g.Max(e => e.Number);
                var label = g.Key == 0 ? "Фильм" : g.Key >= 1900 ? g.Key.ToString() : $"Сезон {g.Key}";
                return new WatchPart { Season = g.Key, Name = label, Kind = g.Key == 0 ? "Фильм" : "Сезон", Released = count, Total = count };
            }).ToList();
        }

        private static int NextPartNumber(List<WatchPart> parts, string kind) => kind == "Сезон"
            ? parts.Where(p => p.Season > 0 && p.Season < 1900).Select(p => p.Season).DefaultIfEmpty().Max() + 1
            : parts.Select(p => p.Season).DefaultIfEmpty().Min() < 0 ? parts.Min(p => p.Season) - 1 : -1;

        private static void MergeCatalogParts(List<WatchPart> parts, List<WatchPart> catalog)
        {
            foreach (var fresh in catalog)
            {
                var part = parts.FirstOrDefault(p => p.CatalogKey == fresh.CatalogKey);
                if (part == null && fresh.Primary)
                    part = parts.FirstOrDefault(p => p.Primary) ?? parts.FirstOrDefault(p => p.CatalogKey == null && p.Kind == fresh.Kind);
                if (part == null)
                {
                    fresh.Season = NextPartNumber(parts, fresh.Kind);
                    parts.Add(fresh);
                    continue;
                }
                part.CatalogKey = fresh.CatalogKey;
                part.CatalogUrl = fresh.CatalogUrl;
                part.Primary = fresh.Primary;
                part.Name = fresh.Name;
                part.Kind = fresh.Kind;
                part.Released = Math.Max(part.Released, fresh.Released);
                part.Total = fresh.Total == 0 ? 0 : Math.Max(fresh.Total, part.Released);
                part.Airing = fresh.Airing;
                part.Minutes = fresh.Minutes;
            }
        }

        private static WatchPart FindObservedWatchPart(Title title, int? season, int number)
        {
            if (!title.IsWatchTitle || number < 1 || number > 2000 || title.WatchParts == null) return null;
            var parts = title.WatchParts.Where(part => season == null ? part.Season > 0 : part.Season == season)
                .Take(2).ToArray();
            if (parts.Length != 1) return null;
            var match = parts[0];
            bool withinPlan = number <= match.Released ||
                (match.Total > 0 ? number <= match.Total : match.Airing && number == match.Released + 1);
            return withinPlan ? match : null;
        }

        private static void ApplyWatchPlan(Title title, List<WatchPart> parts)
        {
            var positions = new HashSet<(int Season, int Number)>(title.Episodes.Select(e => (e.Season, e.Number)));
            foreach (var part in parts)
                for (int number = 1; number <= part.Released; number++)
                    if (positions.Add((part.Season, number)))
                    {
                        var episode = Episode.Manual(part.Season, number);
                        episode.Minutes = part.Minutes;
                        if (part.Season < 0) episode.PartName = part.Name;
                        title.Episodes.Add(episode);
                    }
            var rank = parts.Select((p, index) => (p.Season, index)).ToDictionary(p => p.Season, p => p.index);
            title.Episodes = title.Episodes.OrderBy(e => rank.TryGetValue(e.Season, out int index) ? index : int.MaxValue)
                .ThenBy(e => e.Number).ToList();
            title.WatchParts = parts;
            title.UpdateWatchStatus();
        }
    }
}
