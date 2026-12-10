using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Security.Cryptography;
using System.Text;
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
        private const int MaxArtCacheEntries = 512;
        private static readonly HttpClient ArtClient = CreateArtClient();
        private static readonly Dictionary<(string, int), Task<BitmapSource>> Artwork =
            new Dictionary<(string, int), Task<BitmapSource>>(StringTupleComparer.Instance);
        private static readonly Queue<(string, int)> ArtOrder = new Queue<(string, int)>();
        private static string artCacheFolder;

        private static HttpClient CreateArtClient()
        {
            if (ServicePointManager.DefaultConnectionLimit < 16)
                ServicePointManager.DefaultConnectionLimit = 16;
            return new HttpClient
            {
                Timeout = TimeSpan.FromSeconds(10), MaxResponseContentBufferSize = 8 * 1024 * 1024
            };
        }

        public static void SetArtCacheFolder(string folder)
        {
            artCacheFolder = folder;
        }

        private sealed class StringTupleComparer : IEqualityComparer<(string Key, int Width)>
        {
            public static readonly StringTupleComparer Instance = new StringTupleComparer();
            public bool Equals((string Key, int Width) x, (string Key, int Width) y) =>
                x.Width == y.Width && string.Equals(x.Key, y.Key, StringComparison.Ordinal);
            public int GetHashCode((string Key, int Width) obj) =>
                unchecked((StringComparer.Ordinal.GetHashCode(obj.Key ?? "") * 397) ^ obj.Width);
        }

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
            ["edit"] = "M4 20L5 15L16 4L20 8L9 19L4 20Z M14 6L18 10",
            ["devices"] = "M3 4H20V9 M3 4V16H13 M2 20H13 M8 16V20 M15 10H22V20H15Z",
            ["logout"] = "M11 5H4V19H11 M10 12H21 M17 8L21 12L17 16",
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

        public static Separator MenuSeparator() => new Separator
        {
            Style = (Style)Application.Current.FindResource("ContextMenuSeparator")
        };

        public static Border Card(UIElement content, int radius = 20, string color = "Surface",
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

        public static void SetArtUrl(Border frame, string url)
        {
            if (frame is ArtFrame art) art.ImageUrl = url;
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
                if (uri != null)
                    DisplayArtwork(this, uri, decode);
                else if (!string.IsNullOrWhiteSpace(ImageUrl) && File.Exists(ImageUrl))
                    DisplayLocalArtwork(this, ImageUrl, decode);
            }
        }

        private static async void DisplayLocalArtwork(ArtFrame frame, string path, int width)
        {
            var key = ("local:" + path.ToLowerInvariant(), width);
            if (TryApplyCached(frame, key)) return;
            var pending = GetOrAddArtwork(key, () => Task.Run(() => LoadLocalBitmap(path, width)));
            var image = await pending;
            if (image == null)
            {
                EvictIfSame(key, pending);
                return;
            }
            if (!frame.IsLoaded || !string.Equals(frame.ImageUrl, path, StringComparison.OrdinalIgnoreCase)) return;
            ApplyArtwork(frame, image, animate: true);
        }

        private static BitmapSource LoadLocalBitmap(string path, int width)
        {
            try
            {
                var info = new FileInfo(path);
                if (!info.Exists || info.Length > 16 * 1024 * 1024) return null;
                return DecodeBitmap(File.ReadAllBytes(path), width);
            }
            catch (Exception ex) when (ex is IOException || ex is UnauthorizedAccessException ||
                ex is NotSupportedException || ex is InvalidOperationException ||
                ex is ArgumentException || ex is System.Runtime.InteropServices.COMException)
            {
                return null;
            }
        }

        private static async void DisplayArtwork(ArtFrame frame, Uri uri, int width)
        {
            var key = (uri.AbsoluteUri, width);
            if (TryApplyCached(frame, key)) return;
            var pending = GetOrAddArtwork(key, () => LoadArtwork(uri, width));
            var image = await pending;
            if (image == null)
            {
                EvictIfSame(key, pending);
                return;
            }
            if (!frame.IsLoaded || Links.Parse(frame.ImageUrl) != uri) return;
            ApplyArtwork(frame, image, animate: true);
        }

        private static bool TryApplyCached(ArtFrame frame, (string, int) key)
        {
            if (!Artwork.TryGetValue(key, out var existing) ||
                existing.Status != TaskStatus.RanToCompletion || existing.Result == null)
                return false;
            ApplyArtwork(frame, existing.Result, animate: false);
            return true;
        }

        private static Task<BitmapSource> GetOrAddArtwork((string, int) key, Func<Task<BitmapSource>> factory)
        {
            if (Artwork.TryGetValue(key, out var pending)) return pending;
            Artwork[key] = pending = factory();
            ArtOrder.Enqueue(key);
            while (ArtOrder.Count > MaxArtCacheEntries)
                Artwork.Remove(ArtOrder.Dequeue());
            return pending;
        }

        private static void EvictIfSame((string, int) key, Task<BitmapSource> task)
        {
            if (Artwork.TryGetValue(key, out var current) && ReferenceEquals(current, task))
                Artwork.Remove(key);
        }

        private static void ApplyArtwork(ArtFrame frame, BitmapSource image, bool animate)
        {
            var artwork = new Border
            {
                CornerRadius = frame.CornerRadius,
                Background = new ImageBrush(image) { Stretch = Stretch.UniformToFill }
            };
            frame.Child = artwork;
            if (animate && frame.IsLoaded) Motion.Reveal(artwork, milliseconds: 180, from: 0);
        }

        private static async Task<BitmapSource> LoadArtwork(Uri uri, int width)
        {
            var cachePath = DiskCachePath(uri);
            if (cachePath != null)
            {
                var cached = await Task.Run(() => TryReadDiskCache(cachePath, width)).ConfigureAwait(false);
                if (cached != null) return cached;
            }
            try
            {
                var bytes = await ArtClient.GetByteArrayAsync(uri).ConfigureAwait(false);
                var image = DecodeBitmap(bytes, width);
                if (image != null && cachePath != null)
                    _ = Task.Run(() => WriteDiskCache(cachePath, bytes));
                return image;
            }
            catch (Exception ex) when (ex is HttpRequestException || ex is OperationCanceledException ||
                ex is IOException || ex is NotSupportedException || ex is InvalidOperationException ||
                ex is ArgumentException || ex is System.Runtime.InteropServices.COMException)
            {
                return null;
            }
        }

        private static BitmapSource DecodeBitmap(byte[] bytes, int width)
        {
            if (bytes == null || bytes.Length == 0) return null;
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

        private static string DiskCachePath(Uri uri)
        {
            var folder = artCacheFolder;
            if (string.IsNullOrEmpty(folder)) return null;
            using (var sha = SHA256.Create())
            {
                var hash = sha.ComputeHash(Encoding.UTF8.GetBytes(uri.AbsoluteUri));
                var sb = new StringBuilder(hash.Length * 2);
                foreach (var b in hash) sb.Append(b.ToString("x2"));
                return System.IO.Path.Combine(folder, sb.ToString() + ".img");
            }
        }

        private static BitmapSource TryReadDiskCache(string path, int width)
        {
            try
            {
                if (!File.Exists(path)) return null;
                var bytes = File.ReadAllBytes(path);
                var image = DecodeBitmap(bytes, width);
                if (image == null)
                {
                    try { File.Delete(path); } catch (IOException) { }
                }
                return image;
            }
            catch (Exception ex) when (ex is IOException || ex is UnauthorizedAccessException ||
                ex is NotSupportedException || ex is InvalidOperationException ||
                ex is ArgumentException || ex is System.Runtime.InteropServices.COMException)
            {
                return null;
            }
        }

        private static void WriteDiskCache(string path, byte[] bytes)
        {
            try
            {
                var dir = System.IO.Path.GetDirectoryName(path);
                if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
                var tmp = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
                File.WriteAllBytes(tmp, bytes);
                try
                {
                    if (!File.Exists(path)) File.Move(tmp, path);
                    else File.Delete(tmp);
                }
                catch (IOException)
                {
                    try { File.Delete(tmp); } catch (IOException) { }
                }
            }
            catch (Exception ex) when (ex is IOException || ex is UnauthorizedAccessException)
            {
            }
        }

        public static BitmapImage Brand() => new BitmapImage(new Uri("pack://application:,,,/Assets/LettList.png"));
    }
}
