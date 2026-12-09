using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Threading;

namespace LettList
{
    // The full height participates in scrolling, while only rows near the viewport have visuals.
    internal sealed class ViewportRows : Panel
    {
        private readonly ScrollViewer viewport;
        private readonly int count;
        private readonly double rowHeight;
        private readonly Func<int, FrameworkElement> createRow;
        private readonly SortedDictionary<int, FrameworkElement> realized = new();
        private DispatcherOperation pending;
        private double lastTop = double.NaN;
        private double lastHeight;

        public ViewportRows(ScrollViewer viewport, int count, double rowHeight, Func<int, FrameworkElement> createRow)
        {
            this.viewport = viewport;
            this.count = count;
            this.rowHeight = rowHeight;
            this.createRow = createRow;
            Loaded += (_, __) =>
            {
                viewport.LayoutUpdated -= ViewportLayoutUpdated;
                viewport.LayoutUpdated += ViewportLayoutUpdated;
                viewport.ScrollChanged -= ViewportScrollChanged;
                viewport.ScrollChanged += ViewportScrollChanged;
                ScheduleUpdate();
            };
            Unloaded += (_, __) =>
            {
                viewport.LayoutUpdated -= ViewportLayoutUpdated;
                viewport.ScrollChanged -= ViewportScrollChanged;
                CancelUpdate();
            };
            IsVisibleChanged += (_, __) =>
            {
                if (IsVisible) ScheduleUpdate();
                else CancelUpdate();
            };
        }

        protected override Size MeasureOverride(Size availableSize)
        {
            double width = availableSize.Width;
            foreach (var row in realized.Values) row.Measure(new Size(width, rowHeight));
            if (double.IsInfinity(width)) width = realized.Values.Select(row => row.DesiredSize.Width).DefaultIfEmpty().Max();
            return new Size(width, count * rowHeight);
        }

        protected override Size ArrangeOverride(Size finalSize)
        {
            foreach (var pair in realized)
                pair.Value.Arrange(new Rect(0, pair.Key * rowHeight, finalSize.Width, rowHeight));
            return finalSize;
        }

        private bool CanRealize => IsLoaded && IsVisible && viewport.ActualHeight > 0 && IsDescendantOf(viewport);

        private void ViewportLayoutUpdated(object sender, EventArgs e) => CheckViewport();

        private void ViewportScrollChanged(object sender, ScrollChangedEventArgs e) => CheckViewport();

        private void CheckViewport()
        {
            if (!CanRealize || pending != null) return;
            double top = TranslatePoint(new Point(), viewport).Y;
            if (top != lastTop || viewport.ActualHeight != lastHeight) ScheduleUpdate();
        }

        private void ScheduleUpdate()
        {
            if (pending == null && !Dispatcher.HasShutdownStarted)
                pending = Dispatcher.BeginInvoke(DispatcherPriority.Background, (Action)UpdateRows);
        }

        private void CancelUpdate()
        {
            pending?.Abort();
            pending = null;
            lastTop = double.NaN;
        }

        private void UpdateRows()
        {
            pending = null;
            if (!CanRealize) return;
            lastTop = TranslatePoint(new Point(), viewport).Y;
            lastHeight = viewport.ActualHeight;
            // Reserve two rows on either side so a wheel step can reveal content immediately.
            int first = Math.Max(0, (int)Math.Floor(-lastTop / rowHeight) - 2);
            int end = Math.Min(count, (int)Math.Ceiling((lastHeight - lastTop) / rowHeight) + 2);
            foreach (var pair in realized.ToArray())
            {
                if ((pair.Key >= first && pair.Key < end) || pair.Value.IsKeyboardFocusWithin) continue;
                Children.Remove(pair.Value);
                realized.Remove(pair.Key);
            }

            var elapsed = Stopwatch.StartNew();
            int added = 0;
            for (int i = first; i < end; i++)
            {
                if (realized.ContainsKey(i)) continue;
                if (added >= 6 || (added > 0 && elapsed.Elapsed.TotalMilliseconds >= 4))
                {
                    ScheduleUpdate();
                    return;
                }
                var row = createRow(i);
                Children.Insert(realized.Keys.TakeWhile(index => index < i).Count(), row);
                realized.Add(i, row);
                added++;
            }
        }
    }
}
