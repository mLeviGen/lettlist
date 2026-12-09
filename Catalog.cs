using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;

namespace LettList
{
    internal static class Catalog
    {
        private static readonly HttpClient Client = new HttpClient { Timeout = TimeSpan.FromSeconds(12) };
        private const string Base = "https://api.tvmaze.com/";
        private static readonly JavaScriptSerializer Json = new JavaScriptSerializer { MaxJsonLength = 16 * 1024 * 1024 };

        public static async Task<List<Title>> Search(string name, CancellationToken token)
        {
            var hits = await Fetch<Hit[]>("search/shows?q=" + Uri.EscapeDataString(name), token);
            return hits.Where(h => h.show != null).Take(12).Select(h => h.show.ToTitle()).ToList();
        }

        public static async Task<IEnumerable<string>> Aliases(int id, CancellationToken token)
        {
            var names = await Fetch<Alias[]>($"shows/{id}/akas", token);
            return names.Select(item => item.name);
        }

        public static async Task<List<Episode>> Episodes(int id, CancellationToken token)
        {
            var episodes = await Fetch<CatalogEpisode[]>($"shows/{id}/episodes", token);
            var today = DateTime.UtcNow.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);
            return episodes.Where(e => e.number > 0 && e.season > 0 &&
                    (string.IsNullOrEmpty(e.airdate) || string.CompareOrdinal(e.airdate, today) <= 0))
                .OrderBy(e => e.season).ThenBy(e => e.number)
                .Select(e => new Episode
                {
                    Key = "tvmaze:" + e.id, Season = e.season, Number = e.number.Value, Name = e.name,
                    Date = e.airdate, Minutes = e.runtime ?? 0
                }).ToList();
        }

        public static async Task<string> Backdrop(int id, CancellationToken token)
        {
            var images = await Fetch<Artwork[]>($"shows/{id}/images", token);
            return images.Where(i => i.type == "background")
                .Select(i => i.resolutions?.original?.url)
                .FirstOrDefault(url => !string.IsNullOrEmpty(url));
        }

        private static async Task<T> Fetch<T>(string endpoint, CancellationToken token)
        {
            using (var response = await Client.GetAsync(Base + endpoint, token))
            {
                if ((int)response.StatusCode == 429) throw new InvalidOperationException("Каталог просит подождать. Повторите через минуту.");
                if (response.StatusCode == HttpStatusCode.NotFound) throw new InvalidOperationException("В каталоге нет этой записи.");
                response.EnsureSuccessStatusCode();
                return Json.Deserialize<T>(await response.Content.ReadAsStringAsync());
            }
        }

        private sealed class Hit { public Show show { get; set; } }
        private sealed class Alias { public string name { get; set; } }

        private sealed class Show
        {
            public int id { get; set; }
            public string name { get; set; }
            public string type { get; set; }
            public string premiered { get; set; }
            public string url { get; set; }
            public ImageUrls image { get; set; }

            public Title ToTitle() => new Title
            {
                CatalogId = id, Name = name, CatalogUrl = url, Poster = image?.medium,
                Kind = type == "Animation" ? "Анимация" : type == "Anime" ? "Аниме" : "Сериал",
                Year = premiered?.Split('-')[0]
            };
        }

        private sealed class CatalogEpisode
        {
            public int id { get; set; }
            public string name { get; set; }
            public int season { get; set; }
            public int? number { get; set; }
            public string airdate { get; set; }
            public int? runtime { get; set; }
        }

        private sealed class Artwork
        {
            public string type { get; set; }
            public Resolution resolutions { get; set; }
        }

        private sealed class Resolution { public ImageUrls original { get; set; } }
        private sealed class ImageUrls { public string medium { get; set; } public string url { get; set; } }
    }
}
