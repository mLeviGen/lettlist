using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net;
using System.Text.RegularExpressions;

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
                            Folder = string.Join(" / ", folder.Where(f => !string.IsNullOrWhiteSpace(f)))
                        });
                        break;
                }
            }
            return result;
        }
    }

    internal sealed class Bookmark
    {
        public string Name { get; set; }
        public string Url { get; set; }
        public string Folder { get; set; }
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
