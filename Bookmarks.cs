using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net;
using System.Text.RegularExpressions;
using System.Web;

namespace LettList
{
    internal static class Bookmarks
    {
        private static readonly Regex Tags = new Regex(
            @"<(?<end>/)?(?<tag>H3|DL|A)\b(?<attrs>[^>]*)>(?:(?<label>[^<]*)</(?:H3|A)\s*>)?",
            RegexOptions.IgnoreCase, TimeSpan.FromSeconds(3));
        private static readonly Regex Href = new Regex(@"\bhref\s*=\s*(?:""([^""]*)""|'([^']*)'|([^\s>]+))",
            RegexOptions.IgnoreCase, TimeSpan.FromSeconds(3));

        public static List<Bookmark> Read(string path)
        {
            if (new FileInfo(path).Length > 16 * 1024 * 1024)
                throw new IOException("Файл закладок больше 16 МБ.");
            if (string.Equals(Path.GetExtension(path), ".txt", StringComparison.OrdinalIgnoreCase))
                return ReadText(File.ReadLines(path));
            var folder = new List<string>();
            var result = new List<Bookmark>();
            string pendingFolder = null;
            foreach (Match tag in Tags.Matches(File.ReadAllText(path)))
            {
                var label = WebUtility.HtmlDecode(tag.Groups["label"].Value).Trim();
                switch (tag.Groups["tag"].Value.ToUpperInvariant())
                {
                    case "H3":
                        pendingFolder = label;
                        break;
                    case "DL":
                        if (!tag.Groups["end"].Success)
                        {
                            folder.Add(pendingFolder);
                            pendingFolder = null;
                        }
                        else if (folder.Count > 0) folder.RemoveAt(folder.Count - 1);
                        break;
                    case "A":
                        var href = Href.Match(tag.Groups["attrs"].Value);
                        if (!href.Success) break;
                        var raw = WebUtility.HtmlDecode(href.Groups.Cast<Group>().Skip(1).First(g => g.Success).Value);
                        var url = Links.Parse(raw);
                        if (url == null) break;
                        result.Add(new Bookmark
                        {
                            Name = string.IsNullOrWhiteSpace(label) ? url.Host : label,
                            Url = url.AbsoluteUri,
                            Kind = GuessKind(url),
                            Folder = string.Join(" / ", folder.Where(f => !string.IsNullOrWhiteSpace(f)))
                        });
                        break;
                }
            }
            return result;
        }

        private static readonly HashSet<string> Kinds = new HashSet<string>
        {
            "Аниме", "Анимация", "Сериал", "Фильм", "Манга", "Ранобэ", "Поиск", "Ссылка"
        };

        private static List<Bookmark> ReadText(IEnumerable<string> lines)
        {
            var result = new List<Bookmark>();
            string group = null;
            int groupNumber = 0;
            bool nextGroup = true;
            foreach (var raw in lines)
            {
                var line = raw.Trim();
                if (line.Length == 0) continue;
                if (line == "http://./")
                {
                    group = null;
                    nextGroup = true;
                    continue;
                }
                if (line[0] == '[' && line[line.Length - 1] == ']')
                {
                    group = line.Substring(1, line.Length - 2).Trim();
                    nextGroup = false;
                    continue;
                }

                var columns = line.Split('\t');
                var uri = Links.Parse(columns.Last());
                if (uri == null) continue;
                if (nextGroup)
                {
                    group = $"Подборка {++groupNumber:00}";
                    nextGroup = false;
                }

                var kind = columns.Length == 3 && Kinds.Contains(columns[1].Trim()) ? columns[1].Trim() : GuessKind(uri);
                var name = columns.Length >= 2 ? columns[0].Trim() : "";
                result.Add(new Bookmark
                {
                    Name = name.Length != 0 ? name : InferName(uri, kind),
                    Url = uri.AbsoluteUri,
                    Folder = group,
                    Kind = kind
                });
            }
            return result;
        }

        private static string GuessKind(Uri uri)
        {
            var host = uri.Host.ToLowerInvariant();
            if (uri.AbsolutePath == "/") return "Ссылка";
            if (host.StartsWith("www.google.") && uri.AbsolutePath == "/search") return "Поиск";
            if (host.StartsWith("ranobelib.")) return "Ранобэ";
            if (host.StartsWith("mangalib.") || host.Contains(".mintmanga.")) return "Манга";
            if (host.Contains("yummyani") || host.Contains("anilibria") || host.Contains("anitube") ||
                host.Contains("animego") || host.Contains("anime1") || host.Contains("animestars") ||
                uri.AbsolutePath.StartsWith("/animes/") || uri.AbsolutePath.StartsWith("/animation/")) return "Аниме";
            return "Сериал";
        }

        private static string InferName(Uri uri, string kind)
        {
            if (kind == "Ссылка") return uri.Host;
            if (kind == "Поиск") return HttpUtility.ParseQueryString(uri.Query)["q"] ?? uri.Host;
            var segments = uri.AbsolutePath.Trim('/').Split('/');
            string slug = Uri.UnescapeDataString(segments.Last());
            if (kind == "Манга" || kind == "Ранобэ")
            {
                int volume = Array.FindIndex(segments, s => Regex.IsMatch(s, @"^v(?:ol)?\d", RegexOptions.IgnoreCase));
                if (volume > 0) slug = Uri.UnescapeDataString(segments[volume - 1]);
            }
            slug = Regex.Replace(slug, @"\.html?$|__A\d+$", "", RegexOptions.IgnoreCase);
            slug = Regex.Replace(slug, @"^(?:z?\d+-+)|(?:-\d{4}-\d{2}-\d{2})$|(?:-[a-z]{1,2}\d)$", "", RegexOptions.IgnoreCase);
            slug = Regex.Replace(slug, @"[-_]+", " ").Trim();
            return slug.Length == 0 ? uri.Host : char.ToUpperInvariant(slug[0]) + slug.Substring(1);
        }
    }

    internal sealed class Bookmark
    {
        public string Name { get; set; }
        public string Url { get; set; }
        public string Folder { get; set; }
        public string Kind { get; set; }
    }

    internal static class Links
    {
        public static Uri Parse(string value) =>
            Uri.TryCreate(value?.Trim(), UriKind.Absolute, out var url) &&
            (url.Scheme == Uri.UriSchemeHttps || url.Scheme == Uri.UriSchemeHttp) &&
            !string.IsNullOrEmpty(url.Host) ? url : null;

        public static Uri ForEpisode(Title title, Episode episode)
        {
            var link = title.Link;
            if (episode != null)
                link = link?.Replace("{season}", episode.Season.ToString(System.Globalization.CultureInfo.InvariantCulture))
                    .Replace("{episode}", episode.Number.ToString(System.Globalization.CultureInfo.InvariantCulture));
            return Parse(link);
        }
    }
}
