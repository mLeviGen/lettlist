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
            new ThemePreset("lettudio", "Lettudio", "#161616", "#232323", "#323232", "#424242",
                "#3B3B3B", "#EDEDED", "#B5B5B5", "#8F8F8F", "#CFA3CC", "#1D121D", "#F1AAA8"),
            new ThemePreset("indigo", "Индиго", "#0C0E14", "#141821", "#1E2432", "#2B3447",
                "#283144", "#ECEFF4", "#A8B2C6", "#8B95AA", "#7AA2F7", "#0C162B", "#F1AAA8"),
            new ThemePreset("dusk", "Сумерки", "#1E1F22", "#2B2D31", "#383A40", "#474A52",
                "#42454D", "#F2F3F5", "#B5BAC1", "#949BA4", "#6470F0", "#FFFFFF", "#F1AAA8"),
            new ThemePreset("oled", "OLED", "#000000", "#09090B", "#141418", "#232329",
                "#1E1E24", "#FAFAFA", "#A1A1AA", "#71717A", "#E4E4E7", "#09090B", "#F1AAA8"),
            new ThemePreset("emerald", "Изумруд", "#121212", "#1A1A1A", "#282828", "#363636",
                "#323232", "#FFFFFF", "#B3B3B3", "#878787", "#2BC46A", "#082413", "#F1AAA8"),
            new ThemePreset("sunset", "Закат", "#16110F", "#201916", "#2C221E", "#3B2E29",
                "#372B26", "#F5EDE8", "#BEB0A7", "#A8968C", "#FF8A5B", "#281108", "#F4A59C"),
            new ThemePreset("ocean", "Океан", "#0B1417", "#111D21", "#1A2A30", "#243A42",
                "#21363E", "#E6F2F4", "#A3BCC2", "#86A3AA", "#4FD1C5", "#082725", "#F1AAA8"),
            new ThemePreset("sakura", "Сакура", "#161214", "#201A1D", "#2C2328", "#3B2F36",
                "#372C32", "#F6ECF0", "#C2B0B8", "#A8949D", "#F48FB1", "#2C0F1A", "#F4A5A5"),
            new ThemePreset("mocha", "Мокко", "#15120F", "#1F1A16", "#2B241F", "#3A312A",
                "#362D27", "#F1EAE3", "#BBAE9F", "#A39686", "#D9A066", "#26180A", "#F1AAA8"),
            new ThemePreset("forest", "Лес", "#0E1310", "#151C17", "#1F2922", "#2A382E",
                "#27342B", "#E8F0EA", "#A7BAA9", "#8DA394", "#7FD3A3", "#0B2617", "#F1AAA8"),
            new ThemePreset("midnight", "Midnight", "#0F1216", "#181D23", "#232A33", "#303A45",
                "#36414D", "#E6EDF3", "#A8B5C4", "#8796A6", "#7FD1B9", "#0C3229", "#F1AAA8"),
            new ThemePreset("material-dark", "Material Dark", "#141218", "#1D1B20", "#2B2930", "#3B3643",
                "#423C49", "#E6E0E9", "#CAC4D0", "#A098AC", "#D0BCFF", "#271344", "#FFB4AB"),
            new ThemePreset("material-light", "Material Light", "#FEF7FF", "#F3EDF7", "#ECE6F0", "#DED5E8",
                "#D7CDDF", "#1D1B20", "#49454F", "#655D6D", "#6750A4", "#FFFFFF", "#9E2529"),
            new ThemePreset("material-blue", "Material Blue", "#111418", "#1D2024", "#272A2F", "#343942",
                "#383D47", "#E1E2E8", "#C3C6CF", "#969BA8", "#A8C8FF", "#0B2549", "#FFB4AB"),
            new ThemePreset("material-green", "Material Green", "#10140F", "#1C211B", "#262B25", "#333B31",
                "#374035", "#E0E4DB", "#C2C8BC", "#939C8C", "#9AD49A", "#0E2B12", "#FFB4AB"),
            new ThemePreset("material-amoled", "Material AMOLED", "#000000", "#141316", "#211F24", "#2F2C35",
                "#2D2A33", "#EDE6F0", "#C4BECB", "#9790A1", "#D7C4FF", "#271344", "#FFB4AB"),
            new ThemePreset("oneui9-dark", "One UI 9 Dark", "#000000", "#181818", "#2A2A2A", "#383838",
                "#2E2E2E", "#FAFAFA", "#B5B5B5", "#9C9C9C", "#3E91FF", "#FFFFFF", "#FF6B6B"),
            new ThemePreset("oneui9-galaxy-ai", "One UI 9 Galaxy AI", "#05050A", "#15151F", "#262634", "#343448",
                "#303044", "#F5F4FF", "#B7B5CF", "#9D9BB8", "#8B93FF", "#101238", "#FFB4AB"),
            new ThemePreset("oneui9-light", "One UI 9 Light", "#F4F4F6", "#FFFFFF", "#E7E7EA", "#D8D8DE",
                "#D4D4DA", "#111111", "#525257", "#6F6F73", "#0A7CFF", "#FFFFFF", "#C62828")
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
            var ground = ((SolidColorBrush)preset.Ground).Color;
            var topGlow = new LinearGradientBrush(new GradientStopCollection
            {
                new GradientStop(Color.FromArgb(255, ground.R, ground.G, ground.B), 0.0),
                new GradientStop(Color.FromArgb(190, ground.R, ground.G, ground.B), 0.38),
                new GradientStop(Color.FromArgb(0, ground.R, ground.G, ground.B), 1.0)
            }, new Point(0, 0), new Point(0, 1));
            topGlow.Freeze();
            resources["TopGlow"] = topGlow;
        }
    }

    internal static class Motion
    {
        public static void Reveal(UIElement element, double offset = 0, int milliseconds = 180, double from = .15)
        {
            if (!SystemParameters.ClientAreaAnimation) return;
            var duration = TimeSpan.FromMilliseconds(milliseconds);
            element.BeginAnimation(UIElement.OpacityProperty, null);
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
            scale.KeyFrames.Add(new EasingDoubleKeyFrame(0.968, KeyTime.FromTimeSpan(TimeSpan.FromMilliseconds(65)), ease));
            scale.KeyFrames.Add(new EasingDoubleKeyFrame(1.014, KeyTime.FromTimeSpan(TimeSpan.FromMilliseconds(165)), ease));
            scale.KeyFrames.Add(new EasingDoubleKeyFrame(1, KeyTime.FromTimeSpan(TimeSpan.FromMilliseconds(260)), ease));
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
