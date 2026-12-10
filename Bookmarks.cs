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
        private static readonly Regex MarkdownLink = new Regex(
            @"\[(?<label>[^\]]*)\]\((?<url>https?://(?:[^()\s]+|\([^()\s]*\))+)\)",
            RegexOptions.IgnoreCase, TimeSpan.FromSeconds(3));
        private static readonly char[] DividerChars = { '-', '—', '–', '=', '_', '*', '•' };

        private static string DividerName(string label)
        {
            if (string.IsNullOrWhiteSpace(label)) return null;
            var trimmed = label.Trim();
            while (trimmed.Length > 0)
            {
                var next = trimmed.Trim(DividerChars).Trim();
                if (next.Length == trimmed.Length) break;
                trimmed = next;
            }
            return trimmed.Length == 0 ? null : trimmed;
        }

        public static List<Bookmark> Read(string path)
        {
            if (new FileInfo(path).Length > 16 * 1024 * 1024)
                throw new IOException("Файл закладок больше 16 МБ.");
            if (string.Equals(Path.GetExtension(path), ".txt", StringComparison.OrdinalIgnoreCase))
                return ReadText(File.ReadLines(path));
            var folder = new List<string>();
            var dividers = new Stack<string>();
            var result = new List<Bookmark>();
            string pendingFolder = null;
            string divider = null;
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
                            dividers.Push(divider);
                            divider = null;
                            folder.Add(pendingFolder);
                            pendingFolder = null;
                        }
                        else if (folder.Count > 0)
                        {
                            folder.RemoveAt(folder.Count - 1);
                            divider = dividers.Pop();
                        }
                        break;
                    case "A":
                        var href = Href.Match(tag.Groups["attrs"].Value);
                        if (!href.Success) break;
                        var raw = WebUtility.HtmlDecode(href.Groups.Cast<Group>().Skip(1).First(g => g.Success).Value);
                        if (IsDivider(raw))
                        {
                            divider = DividerName(label);
                            break;
                        }
                        var url = Links.Parse(raw);
                        if (url == null) break;
                        result.Add(new Bookmark
                        {
                            Name = string.IsNullOrWhiteSpace(label) ? url.Host : label,
                            Url = url.AbsoluteUri,
                            Kind = GuessKind(url),
                            Folder = !string.IsNullOrEmpty(divider)
                                ? divider
                                : string.Join(" / ", folder.Where(f => !string.IsNullOrWhiteSpace(f)))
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

                var markdown = MarkdownLink.Matches(line);
                if (markdown.Count > 0)
                {
                    foreach (Match match in markdown)
                    {
                        var address = match.Groups["url"].Value;
                        var label = match.Groups["label"].Value.Trim();
                        if (IsDivider(address)) ApplyDivider(label);
                        else if (Links.Parse(address) is Uri link) AddItem(link, label, GuessKind(link));
                    }
                    continue;
                }

                if (line[0] == '[' && line[line.Length - 1] == ']')
                {
                    group = line.Substring(1, line.Length - 2).Trim();
                    nextGroup = false;
                    continue;
                }

                var columns = line.Split('\t');
                if (IsDivider(columns.Last()))
                {
                    ApplyDivider(columns.Length >= 2 ? columns[0].Trim() : "");
                    continue;
                }
                var uri = Links.Parse(columns.Last());
                if (uri == null) continue;

                var kind = GuessKind(uri);
                if (kind != "Поиск" && columns.Length == 3 && Kinds.Contains(columns[1].Trim())) kind = columns[1].Trim();
                var name = columns.Length >= 2 ? columns[0].Trim() : "";
                AddItem(uri, name, kind);
            }
            return result;

            void ApplyDivider(string label)
            {
                var divider = DividerName(label);
                if (!string.IsNullOrEmpty(divider))
                {
                    group = divider;
                    nextGroup = false;
                }
                else
                {
                    group = null;
                    nextGroup = true;
                }
            }

            void AddItem(Uri uri, string name, string kind)
            {
                if (nextGroup)
                {
                    group = $"Подборка {++groupNumber:00}";
                    nextGroup = false;
                }
                result.Add(new Bookmark
                {
                    Name = name.Length != 0 ? name : InferName(uri, kind),
                    Url = uri.AbsoluteUri,
                    Folder = group,
                    Kind = kind
                });
            }
        }

        private static bool IsDivider(string address) =>
            string.Equals(address.Trim(), "http://./", StringComparison.OrdinalIgnoreCase);

        private static string GuessKind(Uri uri)
        {
            var host = uri.Host.ToLowerInvariant();
            if (SearchTerm(uri) != null) return "Поиск";
            if (uri.AbsolutePath == "/") return "Ссылка";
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
            if (kind == "Поиск") return SearchTerm(uri) ?? uri.Host;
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

        internal static string SearchTerm(Uri uri)
        {
            if (uri == null) return null;
            var host = uri.Host.ToLowerInvariant();
            if (host.StartsWith("www.", StringComparison.Ordinal)) host = host.Substring(4);
            var path = uri.AbsolutePath.TrimEnd('/');
            string key = null;
            if (path == "/search" && (host.StartsWith("google.", StringComparison.Ordinal) || host == "bing.com")) key = "q";
            if (path == "/search" && host.StartsWith("yandex.", StringComparison.Ordinal)) key = "text";
            if (path.Length == 0 && host == "duckduckgo.com") key = "q";
            if (path == "/results" && host == "youtube.com") key = "search_query";
            if (key == null) return null;
            var value = HttpUtility.ParseQueryString(uri.Query)[key]?.Trim();
            return string.IsNullOrEmpty(value) ? null : value;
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
            if (episode?.Season < 0) return null;
            var link = title.Link;
            if (episode != null)
                link = link?.Replace("{season}", episode.Season.ToString(System.Globalization.CultureInfo.InvariantCulture))
                    .Replace("{episode}", episode.Number.ToString(System.Globalization.CultureInfo.InvariantCulture));
            return Parse(link);
        }
    }
}
