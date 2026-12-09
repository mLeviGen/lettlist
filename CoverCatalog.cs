using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;

namespace LettList
{
    internal static class CoverCatalog
    {
        private static readonly HttpClient Shiki = new HttpClient(new HttpClientHandler { AllowAutoRedirect = false })
        {
            Timeout = TimeSpan.FromSeconds(8), MaxResponseContentBufferSize = 1024 * 1024
        };
        private static readonly JavaScriptSerializer Json = new JavaScriptSerializer();
        private static readonly Regex ShikiId = new Regex(@"^/(animes|mangas)/z?(\d+)(?:-|/|$)", RegexOptions.CultureInvariant);
        private static readonly Regex AnimeHost = new Regex(@"(?:^|\.)(?:yummyani|yummyanime|animego|animestars|anitube|anilibria|anime1)\.", RegexOptions.IgnoreCase);

        static CoverCatalog() => Shiki.DefaultRequestHeaders.UserAgent.ParseAdd("LettList/0.4.0");

        public static bool IsShiki(Uri uri)
        {
            if (uri == null || uri.Scheme != "https") return false;
            return uri.Host == "shikimori.one" || uri.Host == "shikimori.io" ||
                uri.Host.EndsWith(".shikimori.one", StringComparison.Ordinal) ||
                uri.Host.EndsWith(".shikimori.io", StringComparison.Ordinal);
        }

        public static bool IsAnime(Title title)
        {
            if (title.Kind == "Аниме" || title.Kind == "Анимация") return true;
            if (title.Kind != "Фильм") return false;
            var source = Links.Parse(title.SourceUrl);
            return source != null && (AnimeHost.IsMatch(source.Host) ||
                (IsShiki(source) && source.AbsolutePath.StartsWith("/animes/", StringComparison.Ordinal)));
        }

        public static async Task<(string Poster, string Page)> Find(Title title)
        {
            var read = title.Category == "Чтение";
            var source = Links.Parse(title.SourceUrl);
            var explicitId = IsShiki(source) ? ShikiId.Match(source.AbsolutePath) : null;
            if (explicitId?.Success == true)
            {
                var hits = await Query(explicitId.Groups[1].Value, "ids", explicitId.Groups[2].Value);
                var byId = hits.FirstOrDefault(x => x.id == explicitId.Groups[2].Value);
                if (Usable(byId)) return Result(byId);
            }
            if (read || IsAnime(title))
            {
                var hits = await Query(read ? "mangas" : "animes", "search", title.Name);
                var key = NormalName(title.Name);
                var exact = hits.Where(x => Usable(x) && YearMatches(title.Year, x.airedOn?.year) &&
                    (NormalName(x.name) == key || NormalName(x.russian) == key)).ToList();
                if (exact.Count == 1) return Result(exact[0]);
                if (read || exact.Count > 1) return (null, null);
            }

            var candidates = await Catalog.Search(title.Name, CancellationToken.None);
            var reference = NormalName(title.Name);
            var possible = candidates.Where(x => !string.IsNullOrWhiteSpace(x.Poster) &&
                (string.IsNullOrEmpty(title.Year) || title.Year == x.Year)).ToList();
            var matched = possible.Where(x => NormalName(x.Name) == reference).ToList();
            if (matched.Count == 1) return (matched[0].Poster, matched[0].CatalogUrl);
            if (matched.Count > 1 || possible.Count == 0) return (null, null);

            foreach (var hit in possible.Take(3))
            {
                await Task.Delay(500);
                var alternatives = await Catalog.Aliases(hit.CatalogId, CancellationToken.None);
                if (alternatives.Any(alias => NormalName(alias) == reference)) matched.Add(hit);
            }
            return matched.Count == 1 ? (matched[0].Poster, matched[0].CatalogUrl) : (null, null);
        }

        private static bool YearMatches(string expected, int? year) =>
            !year.HasValue || string.IsNullOrEmpty(expected) || expected == year.Value.ToString(CultureInfo.InvariantCulture);

        private static string NormalName(string name) => string.IsNullOrEmpty(name) ? "" :
            new string(name.ToLowerInvariant().Replace('ё', 'е').Where(char.IsLetterOrDigit).ToArray());

        private static bool Usable(ShikiTitle title) =>
            title != null && PosterAddress(title) != null;

        private static (string Poster, string Page) Result(ShikiTitle title) =>
            (PosterAddress(title), IsShiki(Links.Parse(title.url)) ? title.url : null);

        private static string PosterAddress(ShikiTitle title)
        {
            if (title.poster == null) return null;
            var original = Links.Parse(title.poster.originalUrl);
            if (IsShiki(original) && !original.AbsolutePath.EndsWith(".webp", StringComparison.OrdinalIgnoreCase))
                return title.poster.originalUrl;
            return IsShiki(Links.Parse(title.poster.mainUrl)) ? title.poster.mainUrl : null;
        }

        private static async Task<List<ShikiTitle>> Query(string field, string argument, string value)
        {
            var date = field == "animes" ? " airedOn{year}" : "";
            string query = $"query($value:String!){{{field}({argument}:$value,limit:8)" +
                "{id name russian url" + date + " poster{mainUrl originalUrl}}}";
            var body = Json.Serialize(new { query, variables = new { value } });
            using var content = new StringContent(body, Encoding.UTF8, "application/json");
            using var response = await Shiki.PostAsync("https://shikimori.io/api/graphql", content);
            if (response.StatusCode == (HttpStatusCode)429)
                throw new InvalidOperationException("Каталог просит подождать.");
            response.EnsureSuccessStatusCode();
            var result = Json.Deserialize<ShikiReply>(await response.Content.ReadAsStringAsync());
            if (result?.data == null) throw new InvalidOperationException("Каталог не вернул обложки.");
            return (field == "animes" ? result.data.animes : result.data.mangas) ?? new List<ShikiTitle>();
        }

        private sealed class ShikiReply { public ShikiData data { get; set; } }
        private sealed class ShikiData
        {
            public List<ShikiTitle> animes { get; set; }
            public List<ShikiTitle> mangas { get; set; }
        }
        private sealed class ShikiTitle
        {
            public string id { get; set; }
            public string name { get; set; }
            public string russian { get; set; }
            public string url { get; set; }
            public ShikiDate airedOn { get; set; }
            public ShikiPoster poster { get; set; }
        }
        private sealed class ShikiDate { public int? year { get; set; } }
        private sealed class ShikiPoster
        {
            public string mainUrl { get; set; }
            public string originalUrl { get; set; }
        }
    }
}
