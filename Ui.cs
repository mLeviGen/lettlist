using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net.Http;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Data;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Path = System.Windows.Shapes.Path;

namespace LettList
{
    internal static class Ui
    {
        private static readonly HttpClient ArtClient = new HttpClient
        {
            Timeout = TimeSpan.FromSeconds(10), MaxResponseContentBufferSize = 8 * 1024 * 1024
        };
        private static readonly Dictionary<(Uri, int), Task<BitmapSource>> Artwork =
            new Dictionary<(Uri, int), Task<BitmapSource>>();
        private static readonly Queue<(Uri, int)> ArtOrder = new Queue<(Uri, int)>();

        private static readonly Dictionary<string, Geometry> Icons = new Dictionary<string, string>
        {
            ["queue"] = "M3 5H21V17H3Z M9 21H15 M10 8L15 11L10 14Z",
            ["menu"] = "M4 6H20 M4 12H20 M4 18H20",
            ["tasks"] = "M9 5H21 M9 12H21 M9 19H21 M2 4L4 6L7 3 M2 11L4 13L7 10 M2 18L4 20L7 17",
            ["stats"] = "M4 20H21 M6 16V10 M12 16V4 M18 16V7",
            ["plus"] = "M12 5V19 M5 12H19",
            ["import"] = "M12 3V15 M7 10L12 15L17 10 M4 15V20H20V15",
            ["play"] = "M8 5L19 12L8 19Z",
            ["check"] = "M4 12L9 17L20 6",
            ["arrow"] = "M4 12H20 M14 6L20 12L14 18",
            ["back"] = "M20 12H4 M10 6L4 12L10 18",
            ["up"] = "M6 15L12 9L18 15",
            ["down"] = "M6 9L12 15L18 9",
            ["folder"] = "M3 19V5H9L11 7H21V19Z",
            ["more"] = "M4 12H5 M11.5 12H12.5 M19 12H20",
            ["link"] = "M13 4H20V11 M20 4L11 13 M9 5H4V20H19V15",
            ["min"] = "M5 12H19",
            ["max"] = "M6 6H18V18H6Z",
            ["restore"] = "M5 9H15V19H5Z M9 6V4H20V15H18",
            ["close"] = "M6 6L18 18 M18 6L6 18",
            ["film"] = "M2 5H22V19H2Z M6 5V19 M18 5V19 M2 10H6 M2 14H6 M18 10H22 M18 14H22",
            ["bell"] = "M3 17H21L18 14V9A6 6 0 0 0 6 9V14Z M10 21H14",
            ["search"] = "M10 3A7 7 0 1 1 10 17A7 7 0 1 1 10 3 M15 15L21 21"
        }.ToDictionary(pair => pair.Key, pair =>
        {
            var geometry = Geometry.Parse(pair.Value);
            geometry.Freeze();
            return geometry;
        });

        public static Brush Brush(string name) => (Brush)Application.Current.FindResource(name);

        public static TextBlock Text(string text, double size = 14, string color = "Ink",
            bool bold = false, bool wrap = false) => new TextBlock
        {
            Text = text ?? "", FontSize = size, Foreground = Brush(color),
            FontWeight = bold ? FontWeights.SemiBold : FontWeights.Normal,
            TextWrapping = wrap ? TextWrapping.Wrap : TextWrapping.NoWrap,
            TextTrimming = wrap ? TextTrimming.None : TextTrimming.CharacterEllipsis,
            VerticalAlignment = VerticalAlignment.Center
        };

        public static FrameworkElement Icon(string icon, double size, string color = "Ink")
        {
            var ink = Brush(color);
            return new Viewbox
            {
                Width = size, Height = size, VerticalAlignment = VerticalAlignment.Center,
                Child = new Canvas
                {
                    Width = 24, Height = 24,
                    Children =
                    {
                        new Path
                        {
                            Data = Icons[icon], Stroke = ink,
                            Fill = icon == "play" ? ink : null,
                            StrokeThickness = icon == "more" ? 2.4 : 1.65,
                            StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round,
                            StrokeLineJoin = PenLineJoin.Round
                        }
                    }
                }
            };
        }

        public static Button Button(string label, Action click, string icon = null,
            string background = "Raised", string color = "Ink", bool iconOnly = false)
        {
            var button = new Button
            {
                Style = (Style)Application.Current.FindResource("Pill"),
                Background = background == null ? Brushes.Transparent : Brush(background),
                BorderBrush = background == "Raised" || background == "Surface" ? Brush("Edge") : Brushes.Transparent,
                Foreground = Brush(color), ToolTip = iconOnly ? label : null
            };
            AutomationProperties.SetName(button, label);
            if (icon == null) button.Content = label;
            else if (iconOnly)
            {
                button.Width = 39;
                button.Padding = new Thickness(0);
                button.Content = Icon(icon, 17, color);
            }
            else
            {
                var line = Row(Icon(icon, 17, color), Text(label, 14, color, true));
                ((FrameworkElement)line.Children[0]).Margin = new Thickness(0, 0, 8, 0);
                button.Content = line;
            }
            button.Click += (_, __) => click();
            return button;
        }

        public static TextBox Input(string name, string value = "", int max = 256)
        {
            var field = new TextBox
            {
                Style = (Style)Application.Current.FindResource("Input"),
                Text = value ?? "", MaxLength = max
            };
            AutomationProperties.SetName(field, name);
            return field;
        }

        public static ComboBox Choice(string name)
        {
            var choice = new ComboBox { Style = (Style)Application.Current.FindResource("Choice") };
            AutomationProperties.SetName(choice, name);
            return choice;
        }

        public static StackPanel Row(params UIElement[] elements)
        {
            var panel = new StackPanel { Orientation = Orientation.Horizontal };
            foreach (var e in elements) panel.Children.Add(e);
            return panel;
        }

        public static Border Card(UIElement content, int radius = 16, string color = "Surface",
            Thickness? padding = null, bool outlined = false) => new Border
        {
            Child = content, CornerRadius = new CornerRadius(radius), Background = Brush(color),
            Padding = padding ?? new Thickness(), BorderBrush = Brush("Edge"),
            BorderThickness = new Thickness(outlined ? 1 : 0)
        };

        public static Grid Split(UIElement first, UIElement second, GridLength? left = null, GridLength? right = null)
        {
            var grid = new Grid();
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = left ?? new GridLength(1, GridUnitType.Star) });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = right ?? GridLength.Auto });
            grid.Children.Add(first);
            grid.Children.Add(second);
            Grid.SetColumn(second, 1);
            return grid;
        }

        public static Border Art(string url, string icon, double radius, double decode, bool portrait = false)
        {
            return new ArtFrame(icon, radius, (int)decode, portrait) { ImageUrl = url };
        }

        public static Border Poster(Title title, double radius, int decode)
        {
            var frame = new ArtFrame("film", radius, decode, true);
            frame.SetBinding(ArtFrame.ImageUrlProperty,
                new Binding(nameof(Title.Poster)) { Source = title, Mode = BindingMode.OneWay });
            return frame;
        }

        private sealed class ArtFrame : Border
        {
            public static readonly DependencyProperty ImageUrlProperty = DependencyProperty.Register(
                nameof(ImageUrl), typeof(string), typeof(ArtFrame),
                new PropertyMetadata(null, (obj, _) => ((ArtFrame)obj).Reload()));

            private readonly int decode;
            private readonly FrameworkElement placeholder;
            public string ImageUrl
            {
                get => (string)GetValue(ImageUrlProperty);
                set => SetValue(ImageUrlProperty, value);
            }

            public ArtFrame(string icon, double radius, int decode, bool portrait)
            {
                this.decode = decode;
                CornerRadius = new CornerRadius(radius);
                Background = Brush("Raised");
                placeholder = Icon(icon, portrait ? 21 : 48, "Quiet");
                placeholder.HorizontalAlignment = HorizontalAlignment.Center;
                Child = placeholder;
                Loaded += (_, __) =>
                {
                    if (Child == placeholder) LoadImage();
                };
            }

            private void Reload()
            {
                Child = placeholder;
                if (IsLoaded) LoadImage();
            }

            private void LoadImage()
            {
                var uri = Links.Parse(ImageUrl);
                if (uri != null && uri.Scheme == "https" &&
                    (uri.Host == "static.tvmaze.com" || CoverCatalog.IsShiki(uri)))
                    DisplayArtwork(this, uri, decode);
            }
        }

        private static async void DisplayArtwork(ArtFrame frame, Uri uri, int width)
        {
            var key = (uri, width);
            if (!Artwork.TryGetValue(key, out var pending))
            {
                Artwork[key] = pending = LoadArtwork(uri, width);
                ArtOrder.Enqueue(key);
                if (ArtOrder.Count > 64) Artwork.Remove(ArtOrder.Dequeue());
            }
            var image = await pending;
            if (image == null || !frame.IsLoaded || Links.Parse(frame.ImageUrl) != uri) return;
            var artwork = new Border
            {
                CornerRadius = frame.CornerRadius,
                Background = new ImageBrush(image) { Stretch = Stretch.UniformToFill }
            };
            frame.Child = artwork;
            if (frame.IsLoaded) Motion.Reveal(artwork, milliseconds: 220, from: 0);
        }

        private static async Task<BitmapSource> LoadArtwork(Uri uri, int width)
        {
            try
            {
                var bytes = await ArtClient.GetByteArrayAsync(uri).ConfigureAwait(false);
                using (var stream = new MemoryStream(bytes, writable: false))
                {
                    var image = new BitmapImage();
                    image.BeginInit();
                    image.CacheOption = BitmapCacheOption.OnLoad;
                    image.DecodePixelWidth = width;
                    image.StreamSource = stream;
                    image.EndInit();
                    image.Freeze();
                    return image;
                }
            }
            catch (Exception ex) when (ex is HttpRequestException || ex is OperationCanceledException ||
                ex is IOException || ex is NotSupportedException || ex is InvalidOperationException ||
                ex is ArgumentException || ex is System.Runtime.InteropServices.COMException)
            {
                return null;
            }
        }

        public static BitmapImage Brand() => new BitmapImage(new Uri("pack://application:,,,/Assets/LettList.png"));
    }
}
