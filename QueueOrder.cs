using System;
using System.Collections.Generic;
using System.Linq;
using System.Windows;
using System.Windows.Documents;
using System.Windows.Input;
using System.Windows.Media;
using static LettList.Ui;

namespace LettList
{
    public partial class MainWindow
    {
        private const string QueueDragFormat = "LettList.QueueEntry";
        private QueueDrag draggedQueueItem;
        private DateTime nextQueueDragScroll;

        private void ScrollQueueDuringDrag(object sender, DragEventArgs e)
        {
            if (draggedQueueItem == null || DateTime.UtcNow < nextQueueDragScroll) return;
            double y = e.GetPosition(PageScroll).Y;
            double offset = y < 28 ? -40 : y > PageScroll.ActualHeight - 28 ? 40 : 0;
            if (offset == 0) return;
            PageScroll.ScrollToVerticalOffset(PageScroll.VerticalOffset + offset);
            nextQueueDragScroll = DateTime.UtcNow.AddMilliseconds(55);
        }

        private IEnumerable<string> OrderedCollections(string area)
        {
            var positions = Rank(library.CollectionOrder, area);
            return library.Titles.Where(t => t.Category == area).Select(t => t.Collection ?? "").Distinct()
                .OrderBy(name => Position(positions, name)).ThenBy(name => name.Length == 0)
                .ThenBy(name => name, StringComparer.CurrentCultureIgnoreCase);
        }

        private static Dictionary<string, int> Rank(Dictionary<string, List<string>> groups, string area)
        {
            var result = new Dictionary<string, int>(StringComparer.Ordinal);
            if (groups?.TryGetValue(area, out var entries) != true || entries == null) return result;
            foreach (var key in entries)
                if (key != null && !result.ContainsKey(key)) result.Add(key, result.Count);
            return result;
        }

        private static int Position(Dictionary<string, int> ranks, string id) =>
            id != null && ranks.TryGetValue(id, out int index) ? index : int.MaxValue;

        private void EnableQueueDrag(FrameworkElement element, Title title, string folder)
        {
            Point? origin = null;
            var area = category;
            bool isFolder = title == null;
            var payload = new QueueDrag(area, title?.Id, folder);
            DropCue cue = null;
            AdornerLayer layer = null;
            element.AllowDrop = true;
            element.PreviewMouseLeftButtonDown += (_, e) =>
            {
                var point = e.GetPosition(element);
                origin = e.ClickCount == 1 && (!isFolder || point.Y <= 46) ? point : (Point?)null;
            };
            element.PreviewMouseMove += (_, e) =>
            {
                if (e.LeftButton != MouseButtonState.Pressed) origin = null;
                if (origin == null || e.Handled) return;
                var delta = e.GetPosition(element) - origin.Value;
                if (Math.Abs(delta.X) < SystemParameters.MinimumHorizontalDragDistance &&
                    Math.Abs(delta.Y) < SystemParameters.MinimumVerticalDragDistance) return;
                origin = null;
                e.Handled = true;
                Mouse.Capture(null);
                draggedQueueItem = payload;
                try
                {
                    DragDrop.DoDragDrop(element, new DataObject(QueueDragFormat, payload.TitleId ?? payload.Folder),
                        DragDropEffects.Move);
                }
                finally
                {
                    draggedQueueItem = null;
                    ClearCue();
                }
            };
            element.PreviewDragOver += (_, e) =>
            {
                if (e.Handled || !Target(e, out var item, out bool after)) return;
                e.Effects = DragDropEffects.Move;
                e.Handled = true;
                layer = AdornerLayer.GetAdornerLayer(element);
                if (cue == null && layer != null)
                {
                    cue = new DropCue(element);
                    layer.Add(cue);
                }
                cue?.Update(after, isFolder, item.TitleId != null);
            };
            element.DragLeave += (_, __) => ClearCue();
            element.Unloaded += (_, __) => ClearCue();
            element.PreviewDrop += (_, e) =>
            {
                if (e.Handled || !Target(e, out var item, out bool after)) return;
                ClearCue();
                e.Handled = true;
                e.Effects = DragDropEffects.Move;
                var changed = isFolder && item.TitleId == null
                    ? ReorderFolder(area, item.Folder, folder, after)
                    : ReorderTitle(area, item.TitleId, title, folder, after);
                if (!changed) return;
                Save();
                Render(false);
            };

            bool Target(DragEventArgs e, out QueueDrag item, out bool after)
            {
                item = e.Data.GetDataPresent(QueueDragFormat, autoConvert: false) ? draggedQueueItem : null;
                var point = e.GetPosition(element);
                after = isFolder ? point.X >= element.ActualWidth / 2 : point.Y >= element.ActualHeight / 2;
                if (item == null || item.Area != area || page != "queue" || category != area) return false;
                if (isFolder && point.Y > 46) return false;
                if (item.TitleId == null) return isFolder && item.Folder != folder;
                return isFolder || item.TitleId != title.Id;
            }

            void ClearCue()
            {
                if (cue != null) layer?.Remove(cue);
                cue = null;
                layer = null;
            }
        }

        private bool ReorderFolder(string area, string from, string to, bool after)
        {
            var order = OrderedCollections(area).ToList();
            if (!Move(order, from, to, after)) return false;
            library.CollectionOrder ??= new Dictionary<string, List<string>>();
            library.CollectionOrder[area] = order;
            return true;
        }

        private bool ReorderTitle(string area, string id, Title target, string folder, bool after)
        {
            var source = library.Titles.Find(t => t.Id == id && t.Category == area);
            if (source == null || (target != null && !library.Titles.Contains(target))) return false;
            var ranks = Rank(library.TitleOrder, area);
            var ordered = OrderedTitles().Where(t => t.Category == area)
                .OrderBy(t => Position(ranks, t.Id)).ToList();
            var order = ordered.Select(t => t.Id).ToList();
            if (target != null)
            {
                if (!Move(order, source.Id, target.Id, after)) return false;
                if (showCollections) source.Collection = target.Collection;
            }
            else
            {
                if ((source.Collection ?? "") == folder) return false;
                var last = ordered.LastOrDefault(t => (t.Collection ?? "") == folder);
                if (last != null) Move(order, source.Id, last.Id, after: true);
                source.Collection = folder.Length == 0 ? null : folder;
            }
            library.TitleOrder ??= new Dictionary<string, List<string>>();
            library.TitleOrder[area] = order;
            return true;
        }

        private static bool Move(List<string> order, string from, string to, bool after)
        {
            if (from == to || !order.Contains(to) || !order.Remove(from)) return false;
            order.Insert(order.IndexOf(to) + (after ? 1 : 0), from);
            return true;
        }

        private sealed class QueueDrag
        {
            public readonly string Area, TitleId, Folder;
            public QueueDrag(string area, string titleId, string folder)
            {
                Area = area;
                TitleId = titleId;
                Folder = folder;
            }
        }

        private sealed class DropCue : Adorner
        {
            private bool after, folder, title;
            public DropCue(UIElement element) : base(element) => IsHitTestVisible = false;
            public void Update(bool insertAfter, bool isFolder, bool isTitle)
            {
                after = insertAfter;
                folder = isFolder;
                title = isTitle;
                InvalidateVisual();
            }
            protected override void OnRender(DrawingContext dc)
            {
                var pen = new Pen(Brush("Accent"), 2);
                double width = RenderSize.Width, height = RenderSize.Height;
                if (folder && title) dc.DrawRoundedRectangle(null, pen, new Rect(3, 3, Math.Max(0, width - 6), 39), 8, 8);
                else if (folder)
                {
                    double x = after ? width - 2 : 2;
                    dc.DrawLine(pen, new Point(x, 6), new Point(x, 40));
                }
                else
                {
                    double y = after ? height - 2 : 2;
                    dc.DrawLine(pen, new Point(7, y), new Point(width - 7, y));
                }
            }
        }
    }
}
