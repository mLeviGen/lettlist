using System;
using System.Linq;
using System.Windows;
using System.Windows.Controls;

namespace LettList
{
    internal sealed class CollectionGrid : Panel
    {
        private const double Gap = 10;
        private int columns;

        protected override Size MeasureOverride(Size availableSize)
        {
            double width = double.IsInfinity(availableSize.Width)
                ? (Window.GetWindow(this)?.ActualWidth ?? 600)
                : availableSize.Width;
            bool maximized = Window.GetWindow(this)?.WindowState == WindowState.Maximized;
            columns = width >= 1250 || (maximized && width >= 900) ? 3 : width >= 630 ? 2 : 1;
            double columnWidth = ColumnWidth(width);
            var heights = new double[columns];
            for (int i = 0; i < InternalChildren.Count; i++)
            {
                var child = InternalChildren[i];
                child.Measure(new Size(columnWidth, double.PositiveInfinity));
                heights[i % columns] += child.DesiredSize.Height + Gap;
            }
            return new Size(width, Math.Max(0, heights.Max() - Gap));
        }

        protected override Size ArrangeOverride(Size finalSize)
        {
            double columnWidth = ColumnWidth(finalSize.Width);
            var offsets = new double[columns];
            for (int i = 0; i < InternalChildren.Count; i++)
            {
                var child = InternalChildren[i];
                int column = i % columns;
                double height = child.DesiredSize.Height;
                child.Arrange(new Rect(column * (columnWidth + Gap), offsets[column], columnWidth, height));
                offsets[column] += height + Gap;
            }
            return finalSize;
        }

        private double ColumnWidth(double width) => Math.Max(0, (width - Gap * (columns - 1)) / columns);
    }
}
