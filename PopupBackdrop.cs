using System;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Effects;
using System.Windows.Shapes;
using System.Windows.Threading;

namespace LettList
{
    public sealed class PopupBackdrop : Grid
    {
        public static readonly DependencyProperty RadiusProperty = DependencyProperty.Register(
            nameof(Radius), typeof(double), typeof(PopupBackdrop), new PropertyMetadata(16d));

        private readonly VisualBrush sample = new VisualBrush { ViewboxUnits = BrushMappingMode.Absolute };
        private readonly Rectangle blurred;
        private readonly Border tint = new Border();

        internal FrameworkElement BackdropSource { get; set; }

        private const double SamplePadding = 18;
        public double TintOpacity { get; set; } = .87;

        public double Radius
        {
            get => (double)GetValue(RadiusProperty);
            set => SetValue(RadiusProperty, value);
        }

        public PopupBackdrop()
        {
            IsHitTestVisible = false;
            blurred = new Rectangle
            {
                Fill = sample,
                Margin = new Thickness(-SamplePadding),
                Effect = new BlurEffect { Radius = SamplePadding, RenderingBias = RenderingBias.Performance }
            };
            Children.Add(blurred);
            tint.SetResourceReference(Border.BackgroundProperty, "Surface");
            Children.Add(tint);
            Loaded += (_, __) => Dispatcher.BeginInvoke((Action)Refresh, DispatcherPriority.Render);
            IsVisibleChanged += (_, __) =>
            {
                if (IsVisible) Dispatcher.BeginInvoke((Action)Refresh, DispatcherPriority.Render);
            };
            Unloaded += (_, __) => sample.Visual = null;
            SizeChanged += (_, __) => Refresh();
        }

        public void RefreshBackdrop() => Refresh();

        private void Refresh()
        {
            if (!IsLoaded || !IsVisible) return;
            var bounds = new Rect(RenderSize);
            Clip = new RectangleGeometry(bounds, Radius, Radius);
            var root = BackdropSource ?? Application.Current.MainWindow?.Content as FrameworkElement;
            var source = PresentationSource.FromVisual(this);
            if (root == null || source == null || bounds.Width == 0 || bounds.Height == 0 ||
                PresentationSource.FromVisual(root) is not PresentationSource owner ||
                (owner == source && (root == this || root.IsAncestorOf(this))))
            {
                sample.Visual = null;
                tint.Opacity = 1;
                return;
            }

            Rect region;
            try
            {
                bounds.Inflate(SamplePadding, SamplePadding);
                var topLeft = root.PointFromScreen(PointToScreen(bounds.TopLeft));
                var bottomRight = root.PointFromScreen(PointToScreen(bounds.BottomRight));
                region = new Rect(topLeft, bottomRight);
            }
            catch (InvalidOperationException)
            {
                sample.Visual = null;
                tint.Opacity = 1;
                return;
            }
            if (region.Width <= 0 || region.Height <= 0)
            {
                sample.Visual = null;
                tint.Opacity = 1;
                return;
            }
            sample.Viewbox = region;
            sample.Visual = root;
            tint.Opacity = TintOpacity;
        }
    }
}
