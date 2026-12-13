using System;
using System.Collections.Generic;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Runtime.ExceptionServices;
using System.Text;
using System.Text.RegularExpressions;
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

    internal sealed class BridgePingResponse
    {
        public string service { get; set; }
        public int version { get; set; }
    }

    internal sealed class BridgePairOfferResponse
    {
        public string code { get; set; }
        public int expiresIn { get; set; }
    }

    internal sealed class BridgePairRedeemResponse
    {
        public string key { get; set; }
        public string local { get; set; }
        public string remote { get; set; }
    }

    internal static class BridgeSync
    {
        private const string ProfileName = "profile/name";
        private const string ProfileHandle = "profile/handle";

        private static readonly JavaScriptSerializer Json = new JavaScriptSerializer { MaxJsonLength = 16 * 1024 * 1024 };
        private static readonly HttpClient Client = new HttpClient(new HttpClientHandler { AllowAutoRedirect = false })
        {
            Timeout = TimeSpan.FromSeconds(8), MaxResponseContentBufferSize = 16 * 1024 * 1024
        };
        private static readonly Regex BridgeLinkRegex = new Regex(
            @"lettlist://bridge\?[^\s""'<>]+",
            RegexOptions.IgnoreCase, TimeSpan.FromSeconds(2));
        private static readonly Regex HttpUrlRegex = new Regex(
            @"https?://[^\s""'<>]+",
            RegexOptions.IgnoreCase, TimeSpan.FromSeconds(2));
        private static readonly Regex KeyLineRegex = new Regex(
            @"(?:^|[\s,;])(?:key|ключ)\s*[:=]\s*([!-~]{24,})",
            RegexOptions.IgnoreCase, TimeSpan.FromSeconds(2));

        public static string LastConnectedLabel { get; private set; }
        public static string LastConnectedAddress { get; private set; }

        public static void ClearLastConnected()
        {
            LastConnectedLabel = null;
            LastConnectedAddress = null;
        }

        public static Uri BuildUri(string input, string route)
        {
            var uri = Links.Parse(input);
            if (uri == null || uri.UserInfo.Length != 0 || uri.Query.Length != 0 || uri.Fragment.Length != 0)
                return null;
            var path = string.IsNullOrEmpty(route) ? "" : (route.StartsWith("/", StringComparison.Ordinal) ? route : "/" + route);
            return new Uri(uri.AbsoluteUri.TrimEnd('/') + path);
        }

        public static Uri Endpoint(string input) => BuildUri(input, "/v1/library");

        public static IEnumerable<(string Label, string Address)> Candidates(BridgeSettings settings)
        {
            if (settings == null) yield break;
            var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            var localUri = BuildUri(settings.Address, "/v1/library");
            if (localUri != null && seen.Add(localUri.AbsoluteUri))
                yield return ("Дома", settings.Address.Trim().TrimEnd('/'));
            var remoteUri = BuildUri(settings.RemoteAddress, "/v1/library");
            if (remoteUri != null && seen.Add(remoteUri.AbsoluteUri))
                yield return ("Вне дома", settings.RemoteAddress.Trim().TrimEnd('/'));
        }

        public static bool HasEndpoint(BridgeSettings settings) => Candidates(settings).Any();

        public static async Task<(Dictionary<string, string> Remote, string Tag)> Get(BridgeSettings settings, string cachedTag)
        {
            return await SendWithFallback(settings, preferLastConnected: false, async address =>
            {
                using var request = Request(address, "/v1/library", settings.Key, HttpMethod.Get);
                ProfileBridge.AddDeviceHeaders(request, settings.DeviceId);
                if (cachedTag != null) request.Headers.TryAddWithoutValidation("If-None-Match", cachedTag);
                using var response = await Client.SendAsync(request);
                if (response.StatusCode == HttpStatusCode.NotModified) return ((Dictionary<string, string>)null, cachedTag);
                Check(response);
                var body = Json.Deserialize<BridgeSnapshot>(await response.Content.ReadAsStringAsync());
                if (body?.records == null || response.Headers.ETag == null)
                    throw new InvalidOperationException("Сервер не ответил как мост LettList.");
                return (body.records, response.Headers.ETag.Tag);
            });
        }

        public static async Task<bool> Put(BridgeSettings settings, string tag, Dictionary<string, string> records)
        {
            var payload = Json.Serialize(new BridgeSnapshot { records = records });
            return await SendWithFallback(settings, preferLastConnected: true, async address =>
            {
                using var request = Request(address, "/v1/library", settings.Key, HttpMethod.Put);
                request.Headers.TryAddWithoutValidation("If-Match", tag);
                request.Content = new StringContent(payload, Encoding.UTF8, "application/json");
                using var response = await Client.SendAsync(request);
                if (response.StatusCode == HttpStatusCode.Conflict) return false;
                Check(response);
                return true;
            });
        }

        public static async Task<(bool Ok, string Label, string Error)> Ping(BridgeSettings settings)
        {
            var candidates = Candidates(settings).ToList();
            if (candidates.Count == 0)
            {
                ClearLastConnected();
                return (false, null, "Не указан адрес моста.");
            }
            string lastError = null;
            foreach (var candidate in candidates)
            {
                var uri = BuildUri(candidate.Address, "/v1/ping");
                if (uri == null) continue;
                try
                {
                    using var request = new HttpRequestMessage(HttpMethod.Get, uri);
                    using var response = await Client.SendAsync(request);
                    if (!response.IsSuccessStatusCode)
                    {
                        lastError = $"Сервер ответил кодом {(int)response.StatusCode}.";
                        continue;
                    }
                    var body = Json.Deserialize<BridgePingResponse>(await response.Content.ReadAsStringAsync());
                    if (!string.Equals(body?.service, "lettlist", StringComparison.OrdinalIgnoreCase))
                    {
                        lastError = "Сервер не ответил как мост LettList.";
                        continue;
                    }
                    LastConnectedLabel = candidate.Label;
                    LastConnectedAddress = candidate.Address;
                    return (true, candidate.Label, null);
                }
                catch (TaskCanceledException)
                {
                    lastError = "Превышено время ожидания ответа моста.";
                }
                catch (HttpRequestException ex)
                {
                    lastError = ex.InnerException?.Message ?? ex.Message;
                }
                catch (Exception ex) when (ex is ArgumentException || ex is InvalidOperationException)
                {
                    lastError = "Сервер не ответил как мост LettList.";
                }
            }
            ClearLastConnected();
            return (false, null, lastError ?? "Мост недоступен.");
        }

        public static async Task<(string Code, int ExpiresIn)> CreatePairCode(BridgeSettings settings)
        {
            if (settings == null || string.IsNullOrWhiteSpace(settings.Key))
                throw new InvalidOperationException("Сначала укажите ключ моста.");
            var payload = Json.Serialize(new Dictionary<string, string>
            {
                ["local"] = settings.Address?.Trim().TrimEnd('/') ?? "",
                ["remote"] = settings.RemoteAddress?.Trim().TrimEnd('/') ?? ""
            });
            return await SendWithFallback(settings, preferLastConnected: true, async address =>
            {
                using var request = Request(address, "/v1/pair", settings.Key.Trim(), HttpMethod.Post);
                request.Content = new StringContent(payload, Encoding.UTF8, "application/json");
                using var response = await Client.SendAsync(request);
                if (response.StatusCode == HttpStatusCode.NotFound || response.StatusCode == HttpStatusCode.MethodNotAllowed)
                    throw new InvalidOperationException("Мост не поддерживает коды подключения. Обновите bridge.py.");
                Check(response);
                var body = Json.Deserialize<BridgePairOfferResponse>(await response.Content.ReadAsStringAsync());
                if (string.IsNullOrWhiteSpace(body?.code))
                    throw new InvalidOperationException("Сервер не вернул код подключения.");
                return (body.code.Trim(), body.expiresIn > 0 ? body.expiresIn : 300);
            });
        }

        public static async Task<(string Key, string Local, string Remote)> RedeemPairCode(string serverAddress, string code)
        {
            var uri = BuildUri(serverAddress, "/v1/pair/redeem")
                ?? throw new InvalidOperationException("Укажите корректный адрес сервера HTTP(S).");
            var normalizedCode = Regex.Replace(code ?? "", @"[\s-]+", "");
            if (normalizedCode.Length != 6 || !normalizedCode.All(char.IsDigit))
                throw new InvalidOperationException("Введите 6-значный цифровой код.");
            var payload = Json.Serialize(new Dictionary<string, string> { ["code"] = normalizedCode });
            using var request = new HttpRequestMessage(HttpMethod.Post, uri)
            {
                Content = new StringContent(payload, Encoding.UTF8, "application/json")
            };
            using var response = await Client.SendAsync(request);
            if (response.StatusCode == HttpStatusCode.NotFound)
                throw new InvalidOperationException("Код неверный или уже истёк.");
            if ((int)response.StatusCode == 429)
                throw new InvalidOperationException("Слишком много неверных попыток. Попробуйте позже.");
            if (response.StatusCode == HttpStatusCode.MethodNotAllowed)
                throw new InvalidOperationException("Мост не поддерживает коды подключения. Обновите bridge.py.");
            response.EnsureSuccessStatusCode();
            var body = Json.Deserialize<BridgePairRedeemResponse>(await response.Content.ReadAsStringAsync());
            if (string.IsNullOrWhiteSpace(body?.key))
                throw new InvalidOperationException("Сервер не вернул ключ подключения.");
            var local = (body.local ?? "").Trim().TrimEnd('/');
            var remote = (body.remote ?? "").Trim().TrimEnd('/');
            return (body.key.Trim(), local, remote);
        }

        public static string ExportLink(BridgeSettings settings)
        {
            var parts = new List<string>();
            var local = settings?.Address?.Trim().TrimEnd('/');
            var remote = settings?.RemoteAddress?.Trim().TrimEnd('/');
            var key = settings?.Key?.Trim();
            if (!string.IsNullOrEmpty(local)) parts.Add("local=" + Uri.EscapeDataString(local));
            if (!string.IsNullOrEmpty(remote)) parts.Add("remote=" + Uri.EscapeDataString(remote));
            if (!string.IsNullOrEmpty(key)) parts.Add("key=" + Uri.EscapeDataString(key));
            return parts.Count == 0 ? "lettlist://bridge" : "lettlist://bridge?" + string.Join("&", parts);
        }

        public static bool TryParseLink(string raw, out string local, out string remote, out string key)
        {
            local = "";
            remote = "";
            key = "";
            if (string.IsNullOrWhiteSpace(raw)) return false;

            var trimmed = raw.Trim();
            var linkMatch = BridgeLinkRegex.Match(trimmed);
            if (linkMatch.Success && Uri.TryCreate(linkMatch.Value, UriKind.Absolute, out var uri) &&
                string.Equals(uri.Scheme, "lettlist", StringComparison.OrdinalIgnoreCase) &&
                string.Equals(uri.Host, "bridge", StringComparison.OrdinalIgnoreCase))
            {
                var query = uri.Query.TrimStart('?');
                foreach (var part in query.Split(new[] { '&' }, StringSplitOptions.RemoveEmptyEntries))
                {
                    var eq = part.IndexOf('=');
                    if (eq <= 0) continue;
                    string name, value;
                    try
                    {
                        name = Uri.UnescapeDataString(part.Substring(0, eq)).Trim().ToLowerInvariant();
                        value = Uri.UnescapeDataString(part.Substring(eq + 1)).Trim();
                    }
                    catch (UriFormatException)
                    {
                        continue;
                    }
                    if (string.IsNullOrEmpty(value)) continue;
                    switch (name)
                    {
                        case "local":
                        case "home":
                        case "address":
                            if (Endpoint(value) != null) local = value.TrimEnd('/');
                            break;
                        case "remote":
                        case "away":
                            if (Endpoint(value) != null) remote = value.TrimEnd('/');
                            break;
                        case "key":
                        case "token":
                            if (value.Length >= 24 && value.All(c => c >= 33 && c <= 126)) key = value;
                            break;
                    }
                }
                return local.Length > 0 || remote.Length > 0 || key.Length > 0;
            }

            var urls = new List<string>();
            var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (Match match in HttpUrlRegex.Matches(trimmed))
            {
                var candidate = match.Value.TrimEnd('.', ',', ';', ')', ']', '}');
                var parsed = Links.Parse(candidate);
                if (parsed == null) continue;
                if (parsed.Host == "0.0.0.0")
                {
                    var builder = new UriBuilder(parsed) { Host = "127.0.0.1" };
                    candidate = builder.Uri.AbsoluteUri.TrimEnd('/');
                }
                else
                {
                    candidate = candidate.TrimEnd('/');
                }
                if (Endpoint(candidate) != null && seen.Add(candidate))
                    urls.Add(candidate);
            }
            if (urls.Count >= 1) local = urls[0];
            if (urls.Count >= 2) remote = urls[1];

            var keyMatch = KeyLineRegex.Match(trimmed);
            if (keyMatch.Success)
                key = keyMatch.Groups[1].Value.Trim();

            return local.Length > 0 || remote.Length > 0 || key.Length > 0;
        }

        private static List<(string Label, string Address)> OrderedCandidates(BridgeSettings settings, bool preferLastConnected)
        {
            var list = Candidates(settings).ToList();
            if (list.Count == 0)
                throw new InvalidOperationException("Неверный адрес моста.");
            if (preferLastConnected && !string.IsNullOrEmpty(LastConnectedAddress) && list.Count > 1)
            {
                var index = list.FindIndex(item => string.Equals(item.Address, LastConnectedAddress, StringComparison.OrdinalIgnoreCase));
                if (index > 0)
                {
                    var active = list[index];
                    list.RemoveAt(index);
                    list.Insert(0, active);
                }
            }
            return list;
        }

        private static async Task<T> SendWithFallback<T>(
            BridgeSettings settings,
            bool preferLastConnected,
            Func<string, Task<T>> operation)
        {
            var candidates = OrderedCandidates(settings, preferLastConnected);
            Exception lastError = null;
            foreach (var candidate in candidates)
            {
                try
                {
                    var result = await operation(candidate.Address);
                    LastConnectedLabel = candidate.Label;
                    LastConnectedAddress = candidate.Address;
                    return result;
                }
                catch (Exception ex) when (ex is HttpRequestException || ex is TaskCanceledException)
                {
                    lastError = ex;
                }
            }
            ClearLastConnected();
            ExceptionDispatchInfo.Capture(lastError).Throw();
            throw lastError;
        }

        private static HttpRequestMessage Request(string address, string route, string key, HttpMethod method)
        {
            var endpoint = BuildUri(address, route) ?? throw new InvalidOperationException("Неверный адрес моста.");
            var request = new HttpRequestMessage(method, endpoint);
            request.Headers.Authorization = new System.Net.Http.Headers.AuthenticationHeaderValue("Bearer", key);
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
            if (library.Profile?.NameShared == true) result[ProfileName] = library.Profile.Name ?? "";
            if (library.Profile?.HandleShared == true) result[ProfileHandle] = library.Profile.Handle ?? "";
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

        public static void SeedProfile(LocalProfile profile, Dictionary<string, string> records)
        {
            if (profile == null) return;
            // Existing local profiles fill missing fields on the bridge on first sync.
            if (!string.IsNullOrWhiteSpace(profile.Name) && !records.ContainsKey(ProfileName))
                records[ProfileName] = profile.Name.Trim();
            if (!string.IsNullOrWhiteSpace(profile.Handle) && !records.ContainsKey(ProfileHandle))
                records[ProfileHandle] = profile.Handle.Trim().TrimStart('@').Trim();
        }

        private static bool IsProfileField(string key) => key == ProfileName || key == ProfileHandle;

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
                    case "profile" when IsProfileField(pair.Key):
                        result[pair.Key] = pair.Value;
                        break;
                }
            }
            return result;
        }

        private static string MergeReleasedEpisodes(string baseline, string local, string remote)
        {
            var localTitle = Json.Deserialize<Title>(local);
            var remoteTitle = Json.Deserialize<Title>(remote);
            var previous = baseline == null ? null : Json.Deserialize<Title>(baseline);
            bool updated = false;
            foreach (var part in localTitle.WatchParts ?? new List<WatchPart>())
            {
                var incoming = remoteTitle.Part(part.Season);
                var old = previous?.Part(part.Season);
                if (incoming == null || incoming.Released <= Math.Max(part.Released, old?.Released ?? 0) ||
                    (!string.IsNullOrEmpty(part.CatalogKey) && !string.IsNullOrEmpty(incoming.CatalogKey) &&
                        !string.Equals(part.CatalogKey, incoming.CatalogKey, StringComparison.Ordinal))) continue;

                var count = part.Released;
                part.Released = incoming.Released;
                if (part.Total > 0) part.Total = Math.Max(part.Total, part.Released);
                var incomingEpisodes = remoteTitle.Episodes.Where(e => e.Season == part.Season &&
                    e.Number > count && e.Number <= part.Released).ToArray();
                var numbers = new HashSet<int>(incomingEpisodes.Select(e => e.Number));
                localTitle.Episodes.RemoveAll(e => e.Season == part.Season && numbers.Contains(e.Number));
                localTitle.Episodes.AddRange(incomingEpisodes);
                updated = true;
            }
            if (!updated) return local;
            var order = localTitle.WatchParts.Select((part, index) => (part.Season, index))
                .GroupBy(p => p.Season).ToDictionary(g => g.Key, g => g.First().index);
            localTitle.Episodes = localTitle.Episodes.OrderBy(e => order.TryGetValue(e.Season, out var index) ? index : int.MaxValue)
                .ThenBy(e => e.Season).ThenBy(e => e.Number).ToList();
            return TitleEntry(localTitle);
        }

        public static Dictionary<string, string> Merge(Dictionary<string, string> baseline,
            Dictionary<string, string> local, Dictionary<string, string> remote)
        {
            var result = new Dictionary<string, string>(remote);
            foreach (var entry in local)
            {
                if (!baseline.TryGetValue(entry.Key, out var previous) || previous != entry.Value ||
                    (IsProfileField(entry.Key) && !remote.ContainsKey(entry.Key)))
                    result[entry.Key] = Type(entry.Key) == "title" &&
                        remote.TryGetValue(entry.Key, out var incoming) && incoming != previous && incoming != entry.Value
                        ? MergeReleasedEpisodes(previous, entry.Value, incoming) : entry.Value;
            }
            foreach (var key in baseline.Keys)
            {
                if (!local.ContainsKey(key) && !IsProfileField(key)) result.Remove(key);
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
            if (records.TryGetValue(ProfileName, out var name))
            {
                library.Profile ??= new LocalProfile();
                library.Profile.Name = name;
                library.Profile.NameShared = true;
            }
            if (records.TryGetValue(ProfileHandle, out var handle))
            {
                library.Profile ??= new LocalProfile();
                library.Profile.Handle = handle;
                library.Profile.HandleShared = true;
            }
        }

        private static string Type(string key)
        {
            var split = key.IndexOf('/');
            return split < 0 ? "" : key.Substring(0, split);
        }
    }
}
