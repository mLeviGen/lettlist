using System.Linq;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using static LettList.Ui;

namespace LettList
{
    public partial class MainWindow
    {
        internal const int MaxRating = 10;

        // A 1-10 score, offered once at least one episode is watched (or the title is done).
        // Clicking the current score again clears it.
        private FrameworkElement RatingPicker(Title title)
        {
            if (title == null || title.Demo) return null;
            if (title.Seen == 0 && title.Status != "done" && title.Rating <= 0) return null;

            var caption = Text(RatingCaption(title.Rating), 12, "Dim");
            caption.Margin = new Thickness(0, 0, 0, 5);
            var scores = new WrapPanel();
            var buttons = new Button[MaxRating];
            for (int value = 1; value <= MaxRating; value++)
            {
                int score = value;
                var button = Button(score.ToString(), () =>
                {
                    title.Rating = title.Rating == score ? 0 : score;
                    Save();
                    Paint();
                    Message(title.Rating > 0 ? $"Оценка «{title.Name}»: {title.Rating}/10" : $"Оценка «{title.Name}» снята.");
                });
                button.Width = 30;
                button.Height = 30;
                button.Padding = new Thickness(0);
                button.FontSize = 12.5;
                button.Margin = new Thickness(0, 0, 4, 4);
                button.ToolTip = $"Оценка {score} из {MaxRating}";
                AutomationProperties.SetName(button, $"Оценка {score} из {MaxRating}");
                buttons[score - 1] = button;
                scores.Children.Add(button);
            }
            Paint();

            var panel = new StackPanel();
            panel.Children.Add(caption);
            panel.Children.Add(scores);
            return panel;

            void Paint()
            {
                caption.Text = RatingCaption(title.Rating);
                for (int i = 0; i < buttons.Length; i++)
                {
                    bool on = title.Rating > 0 && i < title.Rating;
                    bool current = i + 1 == title.Rating;
                    buttons[i].SetResourceReference(Control.BackgroundProperty, on ? "Accent" : "Raised");
                    buttons[i].SetResourceReference(Control.ForegroundProperty, on ? "DarkInk" : "Ink");
                    buttons[i].SetResourceReference(Control.BorderBrushProperty, on ? "Accent" : "Edge");
                    buttons[i].FontWeight = current ? FontWeights.Bold : FontWeights.Normal;
                    AutomationProperties.SetItemStatus(buttons[i], current ? "Выбрано" : "");
                }
            }
        }

        private static string RatingCaption(int rating) =>
            rating > 0 ? $"Ваша оценка · {rating}/10" : "Оцените тайтл";
    }
}
