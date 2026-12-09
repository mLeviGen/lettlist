using System;
using System.Linq;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Animation;

namespace LettList
{
    internal sealed class ThemePreset
    {
        private static readonly string[] Keys =
            { "Ground", "Surface", "Raised", "Hover", "Edge", "Ink", "Dim", "Quiet", "Accent", "DarkInk", "Error" };

        public static readonly ThemePreset[] All =
        {
            new ThemePreset("silver", "Серебро", "#141416", "#1C1C1F", "#252528", "#36363B",
                "#303034", "#F3F3F5", "#A8A8B1", "#85858F", "#E4E4EB", "#17171A", "#F1AAA8"),
            new ThemePreset("material-dark", "Material Dark", "#141218", "#1D1B20", "#2B2930", "#3B3643",
                "#423C49", "#E6E0E9", "#CAC4D0", "#A098AC", "#D0BCFF", "#271344", "#FFB4AB"),
            new ThemePreset("midnight", "Midnight", "#0F1216", "#181D23", "#232A33", "#303A45",
                "#36414D", "#E6EDF3", "#A8B5C4", "#8796A6", "#7FD1B9", "#0C3229", "#F1AAA8"),
            new ThemePreset("material-light", "Material Light", "#FEF7FF", "#F3EDF7", "#ECE6F0", "#DED5E8",
                "#D7CDDF", "#1D1B20", "#49454F", "#655D6D", "#6750A4", "#FFFFFF", "#9E2529")
        };

        private readonly Brush[] brushes;
        public string Id { get; }
        public string Name { get; }
        public Brush Ground => brushes[0];
        public Brush Surface => brushes[1];
        public Brush Ink => brushes[5];
        public Brush Accent => brushes[8];
        public Brush OnAccent => brushes[9];

        private ThemePreset(string id, string name, params string[] colors)
        {
            Id = id;
            Name = name;
            brushes = colors.Select(value =>
            {
                var brush = new SolidColorBrush((Color)ColorConverter.ConvertFromString(value));
                brush.Freeze();
                return (Brush)brush;
            }).ToArray();
        }

        public static void Apply(string id)
        {
            var preset = All.FirstOrDefault(theme => theme.Id == id) ?? All[0];
            var resources = Application.Current.Resources;
            for (int i = 0; i < Keys.Length; i++) resources[Keys[i]] = preset.brushes[i];
        }
    }

    internal static class Motion
    {
        public static void Reveal(UIElement element, double offset = 0, int milliseconds = 180, double from = .15)
        {
            if (!SystemParameters.ClientAreaAnimation) return;
            var duration = TimeSpan.FromMilliseconds(milliseconds);
            element.BeginAnimation(UIElement.OpacityProperty, Animation(from, element.Opacity, duration));
            if (offset == 0) return;
            var transform = new TranslateTransform();
            element.RenderTransform = transform;
            transform.BeginAnimation(TranslateTransform.YProperty, Animation(offset, 0, duration));
        }

        public static void FadeTo(UIElement element, double opacity, int milliseconds)
        {
            double from = element.Opacity;
            element.BeginAnimation(UIElement.OpacityProperty, null);
            element.Opacity = opacity;
            if (milliseconds > 0 && from != opacity && SystemParameters.ClientAreaAnimation)
                element.BeginAnimation(UIElement.OpacityProperty, Animation(from, opacity, TimeSpan.FromMilliseconds(milliseconds)));
        }

        public static void SlideTo(TranslateTransform transform, double y, int milliseconds)
        {
            double from = transform.Y;
            transform.BeginAnimation(TranslateTransform.YProperty, null);
            transform.Y = y;
            if (milliseconds > 0 && from != y && SystemParameters.ClientAreaAnimation)
                transform.BeginAnimation(TranslateTransform.YProperty, Animation(from, y, TimeSpan.FromMilliseconds(milliseconds)));
        }

        public static void Pulse(ScaleTransform transform)
        {
            if (!SystemParameters.ClientAreaAnimation) return;
            var ease = new CubicEase { EasingMode = EasingMode.EaseOut };
            var scale = new DoubleAnimationUsingKeyFrames { FillBehavior = FillBehavior.Stop };
            scale.KeyFrames.Add(new EasingDoubleKeyFrame(1.04, KeyTime.FromTimeSpan(TimeSpan.FromMilliseconds(85)), ease));
            scale.KeyFrames.Add(new EasingDoubleKeyFrame(1, KeyTime.FromTimeSpan(TimeSpan.FromMilliseconds(230)), ease));
            transform.BeginAnimation(ScaleTransform.ScaleXProperty, scale);
            transform.BeginAnimation(ScaleTransform.ScaleYProperty, scale);
        }

        private static DoubleAnimation Animation(double from, double to, TimeSpan duration) =>
            new DoubleAnimation(from, to, new Duration(duration))
            {
                EasingFunction = new CubicEase { EasingMode = EasingMode.EaseOut },
                FillBehavior = FillBehavior.Stop
            };
    }
}
