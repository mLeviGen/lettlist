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
    internal static class AnimePlanCatalog
    {
        private static readonly HttpClient Client = new HttpClient(new HttpClientHandler { AllowAutoRedirect = false })
        { Timeout = TimeSpan.FromSeconds(10), MaxResponseContentBufferSize = 1024 * 1024 };
        private const string Fields = "id name russian kind status episodes episodesAired duration url airedOn{year}";
        private static readonly Regex AnimeId = new Regex(@"^/animes/z?(\d+)(?:[-/]|$)", RegexOptions.CultureInvariant);

        static AnimePlanCatalog() => Client.DefaultRequestHeaders.UserAgent.ParseAdd("LettList/0.5.6");

        public static async Task<List<WatchPart>> Find(Title title, string address, CancellationToken token)
        {
            var id = Id(address) ?? Id(title.SourceUrl) ?? Id(title.CatalogUrl);
            var known = title.WatchParts?.FirstOrDefault(p => p.Primary && !string.IsNullOrEmpty(p.CatalogKey));
            if (string.IsNullOrWhiteSpace(address) && known != null) id = known.CatalogKey;
            if (!string.IsNullOrWhiteSpace(address) && Id(address) == null)
                throw new InvalidOperationException("Укажите ссылку на аниме в Shikimori.");
            bool posterMatch = id == null && (id = Id(title.PosterSource)) != null;

            var argument = id == null ? "search" : "ids";
            var query = $"query($value:String!){{animes({argument}:$value,limit:8)" +
                "{" + Fields + " related{relationKind anime{" + Fields + "}}}}";
            var json = new JavaScriptSerializer();
            using var content = new StringContent(json.Serialize(new { query, variables = new { value = id ?? title.Name } }), Encoding.UTF8, "application/json");
            using var response = await Client.PostAsync("https://shikimori.io/api/graphql", content, token);
            if (response.StatusCode == (HttpStatusCode)429)
                throw new InvalidOperationException("Shikimori просит подождать. Повторите позже.");
            response.EnsureSuccessStatusCode();
            var hits = json.Deserialize<Reply>(await response.Content.ReadAsStringAsync())?.data?.animes;
            var key = NormalName(title.Name);
            bool NameMatches(Anime anime) => NormalName(anime.name) == key || NormalName(anime.russian) == key;
            var root = id == null ? hits?.Where(a =>
                NameMatches(a) &&
                (string.IsNullOrEmpty(title.Year) || a.airedOn?.year.ToString(CultureInfo.InvariantCulture) == title.Year)).ToList()
                : hits?.Where(a => a.id == id && (!posterMatch || NameMatches(a))).ToList();
            if (root?.Count != 1)
                throw new InvalidOperationException("Однозначного совпадения нет. Укажите адрес карточки Shikimori.");

            var entry = root[0];
            var result = new List<WatchPart> { Part(entry, primary: true) };
            foreach (var relation in (entry.related ?? new List<Relation>()).Where(r => Supported(r.anime?.kind))
                .OrderBy(r => r.relationKind == "prequel" ? 0 : r.relationKind == "sequel" ? 1 : 2)
                .ThenBy(r => r.anime.airedOn?.year))
            {
                if (result.Any(p => p.CatalogKey == relation.anime.id)) continue;
                result.Add(Part(relation.anime, primary: false));
            }
            return result;
        }

        internal static bool HasLink(Title title) =>
            Id(title.SourceUrl) != null || Id(title.PosterSource) != null ||
            title.WatchParts?.Any(p => p.Primary && !string.IsNullOrEmpty(p.CatalogKey)) == true;

        private static string Id(string address)
        {
            var uri = Links.Parse(address);
            if (!CoverCatalog.IsShiki(uri)) return null;
            var match = AnimeId.Match(uri.AbsolutePath);
            return match.Success ? match.Groups[1].Value : null;
        }

        private static bool Supported(string kind) =>
            kind == "tv" || kind == "tv_short" || kind == "movie" || kind == "ova" || kind == "ona" ||
            kind == "special" || kind == "tv_special";

        private static string NormalName(string name) =>
            new string((name ?? "").ToLowerInvariant().Replace('ё', 'е').Where(char.IsLetterOrDigit).ToArray());

        private static WatchPart Part(Anime item, bool primary)
        {
            int aired = Math.Max(0, item.episodesAired);
            int total = Math.Max(0, item.episodes);
            if (item.kind == "movie" && total == 0) total = 1;
            if (item.status == "released") aired = Math.Max(aired, total);
            return new WatchPart
            {
                CatalogKey = item.id, CatalogUrl = item.url, Primary = primary, Required = primary,
                Name = string.IsNullOrWhiteSpace(item.russian) ? item.name : item.russian,
                Kind = item.kind switch
                {
                    "movie" => "Фильм", "ova" => "OVA", "ona" => "ONA",
                    "special" or "tv_special" => "Спецвыпуск", _ => "Сезон"
                },
                Released = aired, Total = total == 0 ? 0 : Math.Max(total, aired),
                Airing = item.status == "ongoing" || item.status == "anons", Minutes = item.duration
            };
        }

        private sealed class Reply { public Data data { get; set; } }
        private sealed class Data { public List<Anime> animes { get; set; } }
        private sealed class Relation
        {
            public string relationKind { get; set; }
            public Anime anime { get; set; }
        }
        private sealed class AirDate { public int year { get; set; } }
        private sealed class Anime
        {
            public string id { get; set; }
            public string name { get; set; }
            public string russian { get; set; }
            public string url { get; set; }
            public string kind { get; set; }
            public string status { get; set; }
            public int episodes { get; set; }
            public int episodesAired { get; set; }
            public int duration { get; set; }
            public AirDate airedOn { get; set; }
            public List<Relation> related { get; set; }
        }
    }
}
