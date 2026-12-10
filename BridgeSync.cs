using System;
using System.Collections.Generic;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Text;
using System.Threading.Tasks;
using System.Web.Script.Serialization;

namespace LettList
{
    internal sealed class BridgeSettings
    {
        public string Address { get; set; }
        public string RemoteAddress { get; set; }
        public string Key { get; set; }
        [ScriptIgnore]
        public string DeviceId { get; set; }
        public Dictionary<string, string> Baseline { get; set; } = new Dictionary<string, string>();
    }

    internal sealed class BridgeSnapshot
    {
        public Dictionary<string, string> records { get; set; }
    }

    internal static class BridgeSync
    {
        private static readonly JavaScriptSerializer Json = new JavaScriptSerializer { MaxJsonLength = 16 * 1024 * 1024 };
        private static readonly HttpClient Client = new HttpClient(new HttpClientHandler { AllowAutoRedirect = false })
        {
            Timeout = TimeSpan.FromSeconds(8), MaxResponseContentBufferSize = 16 * 1024 * 1024
        };

        public static Uri Endpoint(string input)
        {
            var uri = Links.Parse(input);
            if (uri == null || uri.UserInfo.Length != 0 || uri.Query.Length != 0 || uri.Fragment.Length != 0)
                return null;
            return new Uri(uri.AbsoluteUri.TrimEnd('/') + "/v1/library");
        }

        public static async Task<(Dictionary<string, string> Remote, string Tag)> Get(BridgeSettings settings, string cachedTag)
        {
            using var request = Request(settings, HttpMethod.Get);
            ProfileBridge.AddDeviceHeaders(request, settings.DeviceId);
            if (cachedTag != null) request.Headers.TryAddWithoutValidation("If-None-Match", cachedTag);
            using var response = await Client.SendAsync(request);
            if (response.StatusCode == HttpStatusCode.NotModified) return (null, cachedTag);
            Check(response);
            var body = Json.Deserialize<BridgeSnapshot>(await response.Content.ReadAsStringAsync());
            if (body?.records == null || response.Headers.ETag == null)
                throw new InvalidOperationException("Сервер не ответил как мост LettList.");
            return (body.records, response.Headers.ETag.Tag);
        }

        public static async Task<bool> Put(BridgeSettings settings, string tag, Dictionary<string, string> records)
        {
            using var request = Request(settings, HttpMethod.Put);
            request.Headers.TryAddWithoutValidation("If-Match", tag);
            request.Content = new StringContent(Json.Serialize(new BridgeSnapshot { records = records }), Encoding.UTF8, "application/json");
            using var response = await Client.SendAsync(request);
            if (response.StatusCode == HttpStatusCode.Conflict) return false;
            Check(response);
            return true;
        }

        private static HttpRequestMessage Request(BridgeSettings settings, HttpMethod method)
        {
            var endpoint = Endpoint(settings.Address) ?? throw new InvalidOperationException("Неверный адрес моста.");
            var request = new HttpRequestMessage(method, endpoint);
            request.Headers.Authorization = new System.Net.Http.Headers.AuthenticationHeaderValue("Bearer", settings.Key);
            return request;
        }

        private static void Check(HttpResponseMessage response)
        {
            if (response.StatusCode == HttpStatusCode.Unauthorized)
                throw new InvalidOperationException("Мост отклонил ключ подключения.");
            response.EnsureSuccessStatusCode();
        }

        private static string Entry(object value, params string[] ignore)
        {
            if (value == null) throw new InvalidOperationException("Мост вернул пустую запись.");
            var fields = Json.Deserialize<Dictionary<string, object>>(Json.Serialize(value));
            foreach (var key in ignore) fields.Remove(key);
            return Json.Serialize(fields);
        }

        private static string TitleEntry(Title value) =>
            Entry(value, "Watched", "Status", "LastOpened", "Demo", "CatalogChecked", "PosterChecked", "SequelNotified");

        private static string TaskEntry(DeskTask value) => Entry(value, "Notified");
        private static string HistoryEntry(WatchEvent value) => Entry(value, "Demo");

        public static Dictionary<string, string> Capture(Library library)
        {
            var result = new Dictionary<string, string>();
            foreach (var title in library.Titles.Where(t => !t.Demo))
            {
                result["title/" + title.Id] = TitleEntry(title);
                result["status/" + title.Id] = title.Status;
                foreach (var episodeKey in title.Watched)
                    result[$"mark/{title.Id}/{episodeKey}"] = "1";
            }
            foreach (var task in library.Tasks) result["task/" + task.Id] = TaskEntry(task);
            foreach (var entry in library.History.Where(h => !h.Demo))
            {
                var key = entry.Id ?? $"{entry.TitleId}/{entry.At}/{entry.Action}/{entry.EpisodeKey}";
                result["event/" + key] = HistoryEntry(entry);
            }
            return result;
        }

        public static Dictionary<string, string> Normalize(Dictionary<string, string> records)
        {
            var result = new Dictionary<string, string>();
            foreach (var pair in records)
            {
                switch (Type(pair.Key))
                {
                    case "title": result[pair.Key] = TitleEntry(Json.Deserialize<Title>(pair.Value)); break;
                    case "task": result[pair.Key] = TaskEntry(Json.Deserialize<DeskTask>(pair.Value)); break;
                    case "event": result[pair.Key] = HistoryEntry(Json.Deserialize<WatchEvent>(pair.Value)); break;
                    case "status":
                    case "mark":
                        result[pair.Key] = pair.Value;
                        break;
                }
            }
            return result;
        }

        public static Dictionary<string, string> Merge(Dictionary<string, string> baseline,
            Dictionary<string, string> local, Dictionary<string, string> remote)
        {
            var result = new Dictionary<string, string>(remote);
            foreach (var entry in local)
            {
                if (!baseline.TryGetValue(entry.Key, out var previous) || previous != entry.Value)
                    result[entry.Key] = entry.Value;
            }
            foreach (var key in baseline.Keys)
            {
                if (!local.ContainsKey(key)) result.Remove(key);
            }
            return result;
        }

        public static bool Same(Dictionary<string, string> first, Dictionary<string, string> second) =>
            first.Count == second.Count &&
            first.All(p => second.TryGetValue(p.Key, out var value) && p.Value == value);

        public static void Apply(Library library, Dictionary<string, string> records)
        {
            var previousTitles = library.Titles.Where(t => !t.Demo).ToDictionary(t => t.Id);
            var previousTasks = library.Tasks.ToDictionary(t => t.Id);
            var titles = new Dictionary<string, Title>();
            var tasks = new List<DeskTask>();
            var history = new List<WatchEvent>();
            foreach (var pair in records)
            {
                switch (Type(pair.Key))
                {
                    case "title":
                        var title = Json.Deserialize<Title>(pair.Value);
                        if (pair.Key != "title/" + title.Id || title.Name == null || title.Episodes == null)
                            throw new InvalidOperationException("Мост вернул неполную карточку тайтла.");
                        if (previousTitles.TryGetValue(title.Id, out var old))
                        {
                            title.LastOpened = old.LastOpened;
                            if (title.CatalogId == old.CatalogId) title.CatalogChecked = old.CatalogChecked;
                            if (title.Name == old.Name && title.SourceUrl == old.SourceUrl) title.PosterChecked = old.PosterChecked;
                            if (title.SequelDate == old.SequelDate) title.SequelNotified = old.SequelNotified;
                        }
                        if (records.TryGetValue("status/" + title.Id, out var status)) title.Status = status;
                        titles.Add(title.Id, title);
                        break;
                    case "task":
                        var task = Json.Deserialize<DeskTask>(pair.Value);
                        if (pair.Key != "task/" + task.Id || task.Name == null ||
                            task.Due < 0 || task.Due > DateTime.MaxValue.Ticks || task.FocusMinutes < 1 || task.FocusMinutes > 240)
                            throw new InvalidOperationException("Мост вернул неполное дело.");
                        if (previousTasks.TryGetValue(task.Id, out var previous) && previous.Due == task.Due)
                            task.Notified = previous.Notified;
                        tasks.Add(task);
                        break;
                    case "event":
                        var entry = Json.Deserialize<WatchEvent>(pair.Value);
                        if (entry.At < 0 || entry.At > DateTime.MaxValue.Ticks || entry.TitleId == null)
                            throw new InvalidOperationException("Мост вернул неполную историю.");
                        history.Add(entry);
                        break;
                }
            }
            foreach (var pair in records.Where(p => p.Key.StartsWith("mark/", StringComparison.Ordinal)))
            {
                var parts = pair.Key.Split(new[] { '/' }, 3);
                if (parts.Length == 3 && titles.TryGetValue(parts[1], out var title))
                    title.Watched.Add(parts[2]);
            }
            foreach (var entry in history.Where(h => h.Action == "opened" || h.Action == "link"))
            {
                if (titles.TryGetValue(entry.TitleId, out var title)) title.LastOpened = Math.Max(title.LastOpened, entry.At);
            }
            library.Titles = titles.Values.Concat(library.Titles.Where(t => t.Demo)).ToList();
            library.Tasks = tasks;
            library.History = history.Concat(library.History.Where(h => h.Demo)).ToList();
        }

        private static string Type(string key)
        {
            var split = key.IndexOf('/');
            return split < 0 ? "" : key.Substring(0, split);
        }
    }
}
