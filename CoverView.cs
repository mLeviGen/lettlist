using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Threading;

namespace LettList
{
    public partial class MainWindow
    {
        private readonly Queue<(string Id, bool Replace, bool Feedback)> covers = new Queue<(string, bool, bool)>();
        private readonly HashSet<string> pendingCovers = new HashSet<string>();
        private readonly Dictionary<string, DateTime> coverRetries = new Dictionary<string, DateTime>();
        private readonly DispatcherTimer coverWatch = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(250) };
        private readonly DispatcherTimer coverSave = new DispatcherTimer(DispatcherPriority.Background) { Interval = TimeSpan.FromSeconds(3) };
        private readonly HashSet<Button> titleRows = new HashSet<Button>();
        private bool coverWorker;

        private void StartCovers()
        {
            coverSave.Tick += (_, __) =>
            {
                coverSave.Stop();
                if (dirty) Save();
            };
            coverWatch.Tick += (_, __) =>
            {
                coverWatch.Stop();
                QueueVisibleCovers();
            };
            PageScroll.ScrollChanged += (_, __) => WatchCovers();
            Loaded += (_, __) => WatchCovers();
        }

        private void WatchCovers()
        {
            if (page != "queue") return;
            coverWatch.Stop();
            coverWatch.Start();
        }

        private void QueueVisibleCovers()
        {
            if (page != "queue" || !IsVisible) return;
            foreach (var row in titleRows)
            {
                if (!(row.Tag is Title title) || !row.IsLoaded || !row.IsVisible) continue;
                var top = row.TranslatePoint(new Point(), PageScroll).Y;
                if (top + row.ActualHeight >= StickyHeader.ActualHeight - 80 &&
                    top < PageScroll.ActualHeight + 130) QueueCover(title);
            }
        }

        private void FindMissingCovers()
        {
            int before = covers.Count;
            foreach (var title in OrderedTitles()) QueueCover(title, retry: true);
            int added = covers.Count - before;
            Message(added > 0 ? $"Подбираю обложки · {added} в очереди" :
                coverWorker ? "Подбираю обложки…" : "Очередь поиска обложек пуста.");
        }

        private void QueueCover(Title title, bool retry = false, bool feedback = false)
        {
            if (title == null || title.Category == "Ссылки" || string.IsNullOrWhiteSpace(title.Name)) return;
            if (!feedback && !string.IsNullOrEmpty(title.Poster)) return;
            if (!retry && (title.PosterChecked > DateTime.UtcNow.AddDays(-7).Ticks ||
                coverRetries.TryGetValue(title.Id, out var nextTry) && nextTry > DateTime.UtcNow)) return;
            if (!pendingCovers.Add(title.Id))
            {
                if (feedback) Message("Эта обложка уже в очереди поиска.");
                return;
            }
            covers.Enqueue((title.Id, feedback, feedback));
            if (!coverWorker) FindCovers();
        }

        private async void FindCovers()
        {
            coverWorker = true;
            while (covers.Count > 0 && !Dispatcher.HasShutdownStarted)
            {
                var entry = covers.Dequeue();
                try
                {
                    var title = library.Titles.FirstOrDefault(t => t.Id == entry.Id);
                    if (title == null || (!entry.Replace && !string.IsNullOrEmpty(title.Poster))) continue;
                    var name = title.Name;
                    var bookmark = title.SourceUrl;
                    var found = await CoverCatalog.Find(title);
                    title = library.Titles.FirstOrDefault(t => t.Id == entry.Id);
                    if (title == null || title.Name != name || title.SourceUrl != bookmark ||
                        (!entry.Replace && !string.IsNullOrEmpty(title.Poster))) continue;
                    title.PosterChecked = DateTime.UtcNow.Ticks;
                    if (found.Poster != null)
                    {
                        title.Poster = found.Poster;
                        title.PosterSource = found.Page;
                    }
                    if (entry.Feedback)
                    {
                        if (Save())
                            Message(found.Poster == null ? "Точного совпадения для обложки не нашлось." : "Обложка обновлена.");
                    }
                    else
                    {
                        dirty = true;
                        if (!coverSave.IsEnabled) coverSave.Start();
                    }
                }
                catch (Exception ex) when (CatalogError(ex))
                {
                    coverRetries[entry.Id] = DateTime.UtcNow.AddMinutes(5);
                    if (entry.Feedback) Message("Каталог обложек сейчас недоступен.", true);
                    if (ex is InvalidOperationException && ex.Message.Contains("подождать"))
                        await Task.Delay(TimeSpan.FromSeconds(30));
                }
                finally
                {
                    pendingCovers.Remove(entry.Id);
                }
                await Task.Delay(1000);
            }
            coverWorker = false;
        }
    }
}
