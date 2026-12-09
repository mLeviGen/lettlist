using System;
using System.IO;
using System.Linq;
using System.Web.Script.Serialization;

namespace LettList
{
    internal static class Samples
    {
        public static Library Create()
        {
            using (var stream = typeof(Samples).Assembly.GetManifestResourceStream("LettList.Assets.Samples.json"))
            using (var reader = new StreamReader(stream))
            {
                var demo = new JavaScriptSerializer().Deserialize<Title[]>(reader.ReadToEnd());
                demo[0].Status = "watching";
                demo[1].Status = "watching";
                demo[2].Status = "done";
                demo[0].LastOpened = DateTime.UtcNow.Ticks;
                demo[1].LastOpened = DateTime.UtcNow.AddDays(-1).Ticks;
                var library = new Library { Titles = demo.ToList() };
                SeedWatch(library, demo[0], 12);
                SeedWatch(library, demo[1], 3);
                SeedWatch(library, demo[2], demo[2].Episodes.Count);
                return library;
            }
        }

        private static void SeedWatch(Library library, Title title, int count)
        {
            var start = DateTime.Now.Date.AddDays(-1);
            foreach (var episode in title.Episodes.Take(count))
            {
                title.Watched.Add(episode.Key);
                library.History.Add(new WatchEvent
                {
                    At = start.AddDays(-(count - title.Watched.Count) / 4).ToUniversalTime().Ticks,
                    TitleId = title.Id, TitleName = title.Name, Action = "watched", Demo = true,
                    EpisodeKey = episode.Key, Description = episode.Short, Minutes = episode.Minutes
                });
            }
        }
    }
}
