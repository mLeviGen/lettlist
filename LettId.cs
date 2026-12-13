using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Microsoft.Win32;
using static LettList.Ui;

namespace LettList
{
    public partial class MainWindow
    {
        private static readonly Uri Hub = new Uri("https://hub.lettcups.top");
        private const string HubLibrary = "/api/data/lettlist/docs/library";
        private const int MaxHubAvatarBytes = 256 * 1024;
        private static readonly HttpClient HubClient = new HttpClient(new HttpClientHandler
        {
            AllowAutoRedirect = false,
            AutomaticDecompression = DecompressionMethods.GZip | DecompressionMethods.Deflate
        }) { Timeout = TimeSpan.FromSeconds(10), MaxResponseContentBufferSize = 16 * 1024 * 1024 };
        private static readonly JavaScriptSerializer HubJson = new JavaScriptSerializer { MaxJsonLength = 16 * 1024 * 1024 };
        private HubSession lettId;
        private BitmapSource hubAvatar;
        private long hubAvatarLoadedRev;
        private DateTime? lettIdLastSync;
        private string lettIdSyncError;
        private HubDevice[] hubDevices;
        private bool hubAvatarBusy;
        private string HubSessionFile => Path.Combine(store.Folder, "lettid.dpapi");
        private string HubAvatarFile => Path.Combine(store.Folder, "lettid-avatar.bin");

        private sealed class HubSession
        {
            public string accessToken { get; set; }
            public string refreshToken { get; set; }
            public long accessExpiresAt { get; set; }
            public HubUser user { get; set; }
        }

        private sealed class HubUser
        {
            public string id { get; set; }
            public string username { get; set; }
            public string displayName { get; set; }
            public long avatarRev { get; set; }
        }

        private sealed class HubDevice
        {
            public string id { get; set; }
            public string name { get; set; }
            public string platform { get; set; }
            public long lastSeen { get; set; }
            public bool current { get; set; }
            public string[] apps { get; set; }
        }

        private sealed class HubDoc
        {
            public int version { get; set; }
            public BridgeSnapshot doc { get; set; }
        }

        private sealed class HubPairCode
        {
            public string code { get; set; }
            public string secret { get; set; }
            public long expiresAt { get; set; }
        }

        private sealed class HubAvatarReply
        {
            public long avatarRev { get; set; }
        }

        private sealed class HubErrorReply
        {
            public string error { get; set; }
        }

        private void StoreLettId(HubSession session)
        {
            Directory.CreateDirectory(store.Folder);
            var temp = HubSessionFile + ".tmp";
            File.WriteAllBytes(temp, ProtectedData.Protect(
                Encoding.UTF8.GetBytes(HubJson.Serialize(session)), null, DataProtectionScope.CurrentUser));
            if (File.Exists(HubSessionFile)) File.Replace(temp, HubSessionFile, null);
            else File.Move(temp, HubSessionFile);
        }

        private void StartLettId()
        {
            try
            {
                if (File.Exists(HubSessionFile))
                {
                    var restored = HubJson.Deserialize<HubSession>(Encoding.UTF8.GetString(
                        ProtectedData.Unprotect(File.ReadAllBytes(HubSessionFile), null, DataProtectionScope.CurrentUser)));
                    if (restored?.user?.id == library.LettIdOwner)
                    {
                        ValidateTokens(restored);
                        lettId = restored;
                        LoadCachedLettIdAvatar();
                        UpdateTitleBarProfilePill();
                    }
                }
            }
            catch (Exception ex) when (HubFailure(ex)) { Message("Откройте аккаунт LettID для повторного входа.", true); }
            bridgePoll.Tick += (_, __) => SyncLettId();
            bridgeDebounce.Tick += (_, __) => { bridgeDebounce.Stop(); SyncLettId(); };
            Loaded += (_, __) => SyncLettId();
            Activated += (_, __) => ScheduleBridge();
            bridgePoll.Start();
        }

        private static async Task<HttpResponseMessage> HubRequest(HttpMethod method, string path,
            object body = null, string token = null, string expected = null)
        {
            using var request = new HttpRequestMessage(method, new Uri(Hub, path));
            if (token != null)
                request.Headers.Authorization = new System.Net.Http.Headers.AuthenticationHeaderValue("Bearer", token);
            if (expected != null) request.Headers.TryAddWithoutValidation("If-Match", expected);
            if (body != null) request.Content = new StringContent(HubJson.Serialize(body), Encoding.UTF8, "application/json");
            return await HubClient.SendAsync(request);
        }

        private static async Task<HttpResponseMessage> HubRawRequest(HttpMethod method, string path,
            byte[] content, string contentType, string token)
        {
            using var request = new HttpRequestMessage(method, new Uri(Hub, path));
            if (token != null)
                request.Headers.Authorization = new System.Net.Http.Headers.AuthenticationHeaderValue("Bearer", token);
            request.Content = new ByteArrayContent(content);
            request.Content.Headers.ContentType = new System.Net.Http.Headers.MediaTypeHeaderValue(contentType);
            return await HubClient.SendAsync(request);
        }

        private static async Task<T> ReadHub<T>(HttpResponseMessage response)
        {
            if (!response.IsSuccessStatusCode)
                throw new InvalidOperationException(await ReadHubErrorAsync(response));
            return HubJson.Deserialize<T>(await response.Content.ReadAsStringAsync());
        }

        private static async Task<string> ReadHubErrorAsync(HttpResponseMessage response)
        {
            try
            {
                var body = await response.Content.ReadAsStringAsync();
                var err = HubJson.Deserialize<HubErrorReply>(body)?.error;
                if (!string.IsNullOrWhiteSpace(err)) return LocalizeHubError(err);
            }
            catch (Exception ex) when (ex is HttpRequestException || ex is ArgumentException || ex is InvalidOperationException) { }
            return $"Ошибка сервера ({(int)response.StatusCode}).";
        }

        private static string LocalizeHubError(string code) => code switch
        {
            "invalid_credentials" => "Неверное имя пользователя или пароль.",
            "username_taken" => "Это имя пользователя уже занято.",
            "weak_password" => "Пароль должен быть не короче 8 символов и не совпадать с логином.",
            "invalid_code" => "Код или QR недействителен, либо срок его действия истёк.",
            "invalid_image" => "Допускаются только PNG или JPEG до 256 КиБ.",
            "rate_limited" => "Слишком много попыток. Подождите немного.",
            "unauthorized" or "invalid_grant" => "Сессия истекла. Войдите снова.",
            "forbidden" => "Недостаточно прав для этого действия.",
            _ => $"Ошибка сервера ({code})."
        };

        private static bool HubFailure(Exception ex) =>
            ex is HttpRequestException || ex is OperationCanceledException || ex is IOException ||
            ex is CryptographicException || ex is InvalidOperationException || ex is ArgumentException ||
            ex is UnauthorizedAccessException;

        private static void ValidateTokens(HubSession session)
        {
            if (string.IsNullOrWhiteSpace(session?.accessToken) || string.IsNullOrWhiteSpace(session.refreshToken) ||
                session.accessExpiresAt <= 0) throw new InvalidOperationException("LettHub вернул неполную сессию.");
        }

        private async Task<bool> EnsureValidLettIdToken(HubSession session)
        {
            if (session == null) return false;
            if (session.accessExpiresAt <= DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() + 30000)
                return await RefreshLettId(session);
            return true;
        }

        private static string DetectAvatarMime(byte[] bytes)
        {
            if (bytes == null || bytes.Length == 0 || bytes.Length > MaxHubAvatarBytes) return null;
            if (bytes.Length >= 8 &&
                bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47 &&
                bytes[4] == 0x0D && bytes[5] == 0x0A && bytes[6] == 0x1A && bytes[7] == 0x0A)
                return "image/png";
            if (bytes.Length >= 3 && bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF)
                return "image/jpeg";
            return null;
        }

        private static bool IsValidAvatarBytes(byte[] bytes) => DetectAvatarMime(bytes) != null;

        private static BitmapSource DecodeAvatar(byte[] bytes)
        {
            if (!IsValidAvatarBytes(bytes)) return null;
            using var stream = new MemoryStream(bytes, writable: false);
            var image = new BitmapImage();
            image.BeginInit();
            image.CacheOption = BitmapCacheOption.OnLoad;
            image.DecodePixelWidth = 128;
            image.StreamSource = stream;
            image.EndInit();
            image.Freeze();
            return image;
        }

        private static (byte[] Bytes, string Mime) PrepareAvatarBytes(string filePath)
        {
            var info = new FileInfo(filePath);
            if (!info.Exists || info.Length == 0 || info.Length > 20 * 1024 * 1024)
                throw new InvalidOperationException("Выберите изображение размером до 20 МиБ.");
            var raw = File.ReadAllBytes(filePath);
            using var stream = new MemoryStream(raw, writable: false);
            var decoder = BitmapDecoder.Create(stream, BitmapCreateOptions.PreservePixelFormat, BitmapCacheOption.OnLoad);
            var frame = decoder.Frames.FirstOrDefault() ?? throw new InvalidOperationException("Не удалось прочитать изображение.");
            var rawMime = DetectAvatarMime(raw);
            if (rawMime != null && frame.PixelWidth <= 256 && frame.PixelHeight <= 256)
                return (raw, rawMime);

            int side = Math.Min(frame.PixelWidth, frame.PixelHeight);
            if (side <= 0) throw new InvalidOperationException("Некорректный размер изображения.");
            BitmapSource source = frame;
            if (frame.PixelWidth != frame.PixelHeight)
            {
                source = new CroppedBitmap(source, new Int32Rect(
                    (frame.PixelWidth - side) / 2,
                    (frame.PixelHeight - side) / 2,
                    side, side));
            }
            if (side > 256)
            {
                var scale = 256.0 / side;
                source = new TransformedBitmap(source, new ScaleTransform(scale, scale));
            }
            foreach (var quality in new[] { 88, 75, 60, 45 })
            {
                var encoder = new JpegBitmapEncoder { QualityLevel = quality };
                encoder.Frames.Add(BitmapFrame.Create(source));
                using var outStream = new MemoryStream();
                encoder.Save(outStream);
                var encoded = outStream.ToArray();
                if (IsValidAvatarBytes(encoded)) return (encoded, "image/jpeg");
            }
            throw new InvalidOperationException("Не удалось сжать изображение до 256 КиБ.");
        }

        private void WriteCachedLettIdAvatar(byte[] bytes)
        {
            Directory.CreateDirectory(store.Folder);
            var temp = HubAvatarFile + ".tmp";
            File.WriteAllBytes(temp, bytes);
            if (File.Exists(HubAvatarFile)) File.Replace(temp, HubAvatarFile, null);
            else File.Move(temp, HubAvatarFile);
        }

        private void LoadCachedLettIdAvatar()
        {
            var rev = lettId?.user?.avatarRev ?? 0;
            if (rev <= 0) return;
            try
            {
                if (!File.Exists(HubAvatarFile)) return;
                var decoded = DecodeAvatar(File.ReadAllBytes(HubAvatarFile));
                if (decoded != null)
                {
                    hubAvatar = decoded;
                    hubAvatarLoadedRev = rev;
                }
                else File.Delete(HubAvatarFile);
            }
            catch (Exception ex) when (HubFailure(ex) || ex is NotSupportedException || ex is COMException)
            {
                hubAvatar = null;
                hubAvatarLoadedRev = 0;
            }
        }

        private bool ClearLettIdAvatar()
        {
            bool changed = hubAvatar != null || hubAvatarLoadedRev != 0;
            hubAvatar = null;
            hubAvatarLoadedRev = 0;
            try { if (File.Exists(HubAvatarFile)) File.Delete(HubAvatarFile); }
            catch (Exception ex) when (ex is IOException || ex is UnauthorizedAccessException) { }
            return changed;
        }

        private async Task<bool> SyncLettIdAvatar(HubSession session, long avatarRev)
        {
            if (avatarRev <= 0) return ClearLettIdAvatar();
            if (hubAvatar != null && hubAvatarLoadedRev == avatarRev) return false;
            try
            {
                using var request = new HttpRequestMessage(HttpMethod.Get, new Uri(Hub, "/api/me/avatar"));
                request.Headers.Authorization = new System.Net.Http.Headers.AuthenticationHeaderValue("Bearer", session.accessToken);
                if (hubAvatar != null && hubAvatarLoadedRev > 0)
                    request.Headers.TryAddWithoutValidation("If-None-Match", "\"" + hubAvatarLoadedRev.ToString(CultureInfo.InvariantCulture) + "\"");
                using var response = await HubClient.SendAsync(request);
                if (session != lettId || !CanApplyBridge()) return false;
                if (response.StatusCode == HttpStatusCode.NotModified)
                {
                    hubAvatarLoadedRev = avatarRev;
                    return false;
                }
                if (response.StatusCode == HttpStatusCode.NotFound) return ClearLettIdAvatar();
                if (!response.IsSuccessStatusCode) return false;
                var bytes = await response.Content.ReadAsByteArrayAsync();
                if (session != lettId || !CanApplyBridge()) return false;
                var decoded = DecodeAvatar(bytes);
                if (decoded == null) return false;
                WriteCachedLettIdAvatar(bytes);
                hubAvatar = decoded;
                hubAvatarLoadedRev = avatarRev;
                return true;
            }
            catch (Exception ex) when (HubFailure(ex) || ex is NotSupportedException || ex is COMException)
            {
                return false;
            }
        }

        private async Task<bool> RefreshLettId(HubSession session)
        {
            using var response = await HubRequest(HttpMethod.Post, "/api/auth/token",
                new { grantType = "refresh_token", session.refreshToken });
            if (lettId != session) return false;
            if (response.StatusCode == HttpStatusCode.Unauthorized)
            {
                lettId = null;
                hubDevices = null;
                lettIdLastSync = null;
                lettIdSyncError = "Сессия истекла";
                if (File.Exists(HubSessionFile)) File.Delete(HubSessionFile);
                ClearLettIdAvatar();
                UpdateTitleBarProfilePill();
                Message("Сессия LettID истекла. Войдите снова.", true);
                if (page == "settings") Render(false, animate: false);
                if (IsActive && CanApplyBridge()) _ = Dispatcher.BeginInvoke(new Action(ShowSignInModal));
                return false;
            }
            var refreshed = await ReadHub<HubSession>(response);
            if (lettId != session) return false;
            ValidateTokens(refreshed);
            refreshed.user = session.user;
            session.accessToken = refreshed.accessToken;
            session.refreshToken = refreshed.refreshToken;
            session.accessExpiresAt = refreshed.accessExpiresAt;
            StoreLettId(session);
            return true;
        }

        private async Task FetchLettIdDevices(HubSession session = null)
        {
            session ??= lettId;
            if (session == null) return;
            try
            {
                if (!await EnsureValidLettIdToken(session) || lettId != session) return;
                using var response = await HubRequest(HttpMethod.Get, "/api/devices", token: session.accessToken);
                if (!response.IsSuccessStatusCode || lettId != session) return;
                var loaded = HubJson.Deserialize<HubDevice[]>(await response.Content.ReadAsStringAsync());
                if (lettId == session && loaded != null)
                    hubDevices = loaded;
            }
            catch (Exception ex) when (HubFailure(ex)) { }
        }

        private async Task<(bool Ok, string Error)> DeleteLettIdDeviceAsync(string deviceId)
        {
            var session = lettId;
            if (session == null || string.IsNullOrEmpty(deviceId)) return (false, null);
            try
            {
                if (!await EnsureValidLettIdToken(session) || lettId != session) return (false, null);
                var path = "/api/devices/" + Uri.EscapeDataString(deviceId);
                using var response = await HubRequest(HttpMethod.Delete, path, token: session.accessToken);
                if (response.StatusCode == HttpStatusCode.Unauthorized)
                {
                    if (!await RefreshLettId(session) || lettId != session) return (false, "Сессия истекла.");
                    using var retry = await HubRequest(HttpMethod.Delete, path, token: session.accessToken);
                    return await HandleDeleteDeviceResponse(retry, session, deviceId);
                }
                return await HandleDeleteDeviceResponse(response, session, deviceId);
            }
            catch (Exception ex) when (HubFailure(ex))
            {
                return (false, "Не удалось удалить устройство.");
            }
        }

        private async Task<(bool Ok, string Error)> HandleDeleteDeviceResponse(HttpResponseMessage response, HubSession session, string deviceId)
        {
            if (response.StatusCode == HttpStatusCode.Forbidden)
                return (false, "Для удаления устройств нужен доступ account — удалите в «Управлять аккаунтом».");
            if (!response.IsSuccessStatusCode && response.StatusCode != HttpStatusCode.NotFound)
                return (false, await ReadHubErrorAsync(response));
            if (lettId == session && hubDevices != null)
                hubDevices = hubDevices.Where(d => d.id != deviceId).ToArray();
            return (true, null);
        }

        private async void SyncLettId(bool report = false) => await SyncLettIdAsync(report);

        private async Task SyncLettIdAsync(bool report = false)
        {
            var session = lettId;
            if (session == null) { if (report) ShowSignInModal(); return; }
            if (bridgeBusy || !CanApplyBridge()) return;
            var wasOnline = lettIdLastSync != null && string.IsNullOrEmpty(lettIdSyncError);
            int deviceCount = ProfileDeviceCount;
            bool profileChanged = false, avatarChanged = false;
            bridgeBusy = true;
            if (report) UpdateProfileSyncIndicators();
            try
            {
                if (!await EnsureValidLettIdToken(session)) return;
                var pendingName = library.LettIdPendingName;
                using var profile = pendingName == null
                    ? await HubRequest(HttpMethod.Get, "/api/me", token: session.accessToken)
                    : await HubRequest(new HttpMethod("PATCH"), "/api/me", new { displayName = pendingName }, session.accessToken);
                if (profile.IsSuccessStatusCode)
                {
                    var user = await ReadHub<HubUser>(profile);
                    if (session != lettId || !CanApplyBridge()) return;
                    if (user?.id != session.user.id) throw new InvalidOperationException("Профиль LettID изменился.");
                    profileChanged = user.displayName != session.user.displayName ||
                        user.username != session.user.username || user.avatarRev != session.user.avatarRev;
                    if (profileChanged)
                    {
                        session.user = user;
                        StoreLettId(session);
                    }
                    if (pendingName != null && pendingName == library.LettIdPendingName)
                    {
                        library.LettIdPendingName = null;
                        dirty = true;
                    }
                    avatarChanged = await SyncLettIdAvatar(session, user.avatarRev);
                    if (session != lettId || !CanApplyBridge()) return;
                }
                bool refreshed = false;
                for (int attempt = 0; attempt < 4; attempt++)
                {
                    using var response = await HubRequest(HttpMethod.Get, HubLibrary, token: session.accessToken);
                    if (session != lettId || !CanApplyBridge()) return;
                    if (response.StatusCode == HttpStatusCode.Unauthorized && !refreshed)
                    {
                        if (!await RefreshLettId(session)) return;
                        refreshed = true;
                        continue;
                    }
                    var document = response.StatusCode == HttpStatusCode.NotFound
                        ? null : await ReadHub<HubDoc>(response);
                    var remote = document == null ? new Dictionary<string, string>() :
                        document.doc?.records ?? throw new InvalidOperationException("Некорректная библиотека LettHub.");
                    if (session != lettId || !CanApplyBridge()) return;
                    var sent = BridgeSync.Capture(library);
                    var baseline = library.LettIdBaseline ?? new Dictionary<string, string>();
                    var next = BridgeSync.Merge(baseline, sent, remote);
                    if (!BridgeSync.Same(next, remote))
                    {
                        using var write = await HubRequest(HttpMethod.Put, HubLibrary,
                            new { doc = new BridgeSnapshot { records = next } }, session.accessToken,
                            response.Headers.ETag?.Tag ?? (document?.version ?? 0).ToString(CultureInfo.InvariantCulture));
                        if (write.StatusCode == HttpStatusCode.Conflict) continue;
                        if (write.StatusCode == HttpStatusCode.Unauthorized && !refreshed)
                        {
                            if (!await RefreshLettId(session)) return;
                            refreshed = true;
                            continue;
                        }
                        if (!write.IsSuccessStatusCode)
                            throw new InvalidOperationException(await ReadHubErrorAsync(write));
                    }
                    if (session != lettId || !CanApplyBridge()) return;
                    var normalized = BridgeSync.Normalize(next);
                    var now = BridgeSync.Capture(library);
                    var visible = BridgeSync.Merge(sent, now, normalized);
                    bool changed = !BridgeSync.Same(now, visible);
                    var visiblePage = page;
                    bool refreshPage = changed && SyncChangesVisiblePage(now, visible);
                    if (changed)
                    {
                        var titleId = selected?.Id;
                        var episode = current?.Key;
                        BridgeSync.Apply(library, visible);
                        selected = library.Titles.Find(t => t.Id == titleId);
                        if (page == "detail")
                        {
                            if (selected == null) page = "queue";
                            else current = selected.Episodes.Find(e => e.Key == episode) ?? selected.Next;
                        }
                    }
                    if (changed || !BridgeSync.Same(baseline, normalized))
                    {
                        library.LettIdBaseline = normalized;
                        dirty = true;
                    }
                    lettIdLastSync = DateTime.Now;
                    lettIdSyncError = null;
                    SavePending();
                    await FetchLettIdDevices(session);
                    if (refreshPage && IsVisible && (page == visiblePage || page == "queue" && selected == null))
                        Render(false);
                    if (!BridgeSync.Same(visible, normalized)) ScheduleBridge();
                    if (report) Message("Синхронизировано через LettID.");
                    return;
                }
                lettIdSyncError = "Конфликт синхронизации";
                if (report) Message("Библиотека изменилась на другом устройстве. Повторите синхронизацию.", true);
            }
            catch (Exception ex) when (HubFailure(ex))
            {
                lettIdSyncError = "Нет связи с сервером LettHub";
                if (report) Message("Синхронизация LettID недоступна. Изменения сохранены на этом ПК.", true);
            }
            finally
            {
                bridgeBusy = false;
                bool profileUpdated = profileChanged || avatarChanged;
                if (profileUpdated) UpdateTitleBarProfilePill();
                if (page == "settings" && IsVisible && CanApplyBridge())
                {
                    bool isOnline = lettIdLastSync != null && string.IsNullOrEmpty(lettIdSyncError);
                    if (profileUpdated && session == lettId) Render(false);
                    else if (report || wasOnline != isOnline || deviceCount != ProfileDeviceCount)
                        UpdateProfileSyncIndicators();
                }
            }
        }

        private bool SyncChangesVisiblePage(Dictionary<string, string> before, Dictionary<string, string> after)
        {
            var title = selected?.Id;
            bool Relevant(string key) => page switch
            {
                "detail" => title != null && (key == "title/" + title || key == "status/" + title ||
                    key.StartsWith("mark/" + title + "/", StringComparison.Ordinal)),
                "tasks" => key.StartsWith("task/", StringComparison.Ordinal),
                "stats" => key.StartsWith("event/", StringComparison.Ordinal) || IsQueueRecord(key),
                "queue" => IsQueueRecord(key),
                _ => false
            };

            bool IsQueueRecord(string key) => key.StartsWith("title/", StringComparison.Ordinal) ||
                key.StartsWith("status/", StringComparison.Ordinal) || key.StartsWith("mark/", StringComparison.Ordinal);

            return before.Keys.Concat(after.Keys).Distinct().Any(key =>
            {
                if (!Relevant(key)) return false;
                before.TryGetValue(key, out var previous);
                after.TryGetValue(key, out var next);
                return previous != next;
            });
        }

        private async Task<HubPairCode> CreateLettIdPairCode()
        {
            var session = lettId;
            if (session == null || bridgeBusy) return null;
            bridgeBusy = true;
            try
            {
                if (!await EnsureValidLettIdToken(session)) return null;
                using var response = await HubRequest(HttpMethod.Post, "/api/pair/code", new { }, session.accessToken);
                var offer = await ReadHub<HubPairCode>(response);
                if (offer == null || !Regex.IsMatch(offer.code ?? "", "^[0-9]{6}$") ||
                    !Regex.IsMatch(offer.secret ?? "", "^[A-Za-z0-9_-]{22}$"))
                    throw new InvalidOperationException("LettHub вернул некорректный код.");
                return lettId == session ? offer : null;
            }
            finally { bridgeBusy = false; }
        }

        private async void PickAndUploadLettIdAvatar()
        {
            var session = lettId;
            if (session == null || hubAvatarBusy) return;
            var picker = new OpenFileDialog
            {
                Title = "Выберите аватар",
                Filter = "Изображения|*.png;*.jpg;*.jpeg;*.webp;*.bmp|Все файлы|*.*"
            };
            if (picker.ShowDialog(this) != true) return;
            hubAvatarBusy = true;
            try
            {
                var (bytes, mime) = await Task.Run(() => PrepareAvatarBytes(picker.FileName));
                if (lettId != session || !await EnsureValidLettIdToken(session)) return;
                using var response = await HubRawRequest(HttpMethod.Put, "/api/me/avatar", bytes, mime, session.accessToken);
                var reply = await ReadHub<HubAvatarReply>(response);
                if (lettId != session) return;
                var decoded = DecodeAvatar(bytes);
                if (decoded != null)
                {
                    WriteCachedLettIdAvatar(bytes);
                    hubAvatar = decoded;
                    hubAvatarLoadedRev = reply?.avatarRev ?? (session.user.avatarRev + 1);
                    session.user.avatarRev = hubAvatarLoadedRev;
                    StoreLettId(session);
                }
                UpdateTitleBarProfilePill();
                if (page == "settings") Render(false, animate: false);
                Message("Аватар обновлён.");
            }
            catch (Exception ex) when (HubFailure(ex) || ex is NotSupportedException || ex is COMException)
            {
                Message(ex is InvalidOperationException ? ex.Message : "Не удалось загрузить аватар.", true);
            }
            finally { hubAvatarBusy = false; }
        }

        private async void DeleteLettIdAvatar()
        {
            var session = lettId;
            if (session == null || hubAvatarBusy) return;
            hubAvatarBusy = true;
            try
            {
                if (!await EnsureValidLettIdToken(session) || lettId != session) return;
                using var response = await HubRequest(HttpMethod.Delete, "/api/me/avatar", token: session.accessToken);
                if (!response.IsSuccessStatusCode && response.StatusCode != HttpStatusCode.NotFound)
                    throw new InvalidOperationException(await ReadHubErrorAsync(response));
                if (lettId != session) return;
                ClearLettIdAvatar();
                session.user.avatarRev = 0;
                StoreLettId(session);
                UpdateTitleBarProfilePill();
                if (page == "settings") Render(false, animate: false);
                Message("Аватар удалён.");
            }
            catch (Exception ex) when (HubFailure(ex))
            {
                Message("Не удалось удалить аватар.", true);
            }
            finally { hubAvatarBusy = false; }
        }

        private void ConfirmAndLogoutLettId()
        {
            var modal = LettudioDialog("Выйти из профиля?", 380, 220, out var panel);
            var hint = Text("Локальная библиотека сохранится на этом ПК.", 13.5, "Dim", wrap: true);
            hint.Margin = new Thickness(0, 2, 0, 14);
            panel.Children.Add(hint);

            var confirm = StadiumButton("Выйти", async () =>
            {
                modal.Close();
                await LogoutLettId();
            }, background: "Error", color: "DarkInk");
            confirm.Padding = new Thickness(18, 0, 18, 0);
            DialogActions(panel, modal, confirm);
            modal.ShowDialog();
        }

        private async Task LogoutLettId()
        {
            var session = lettId;
            if (session == null) return;
            try
            {
                if (File.Exists(HubSessionFile)) File.Delete(HubSessionFile);
                ClearLettIdAvatar();
                lettId = null;
                hubDevices = null;
                lettIdLastSync = null;
                lettIdSyncError = null;
                UpdateTitleBarProfilePill();
                if (page == "settings") Render(false, animate: false);
                Message("Вы вышли из профиля");
                using var response = await HubRequest(HttpMethod.Post, "/api/auth/logout", token: session.accessToken);
            }
            catch (Exception ex) when (HubFailure(ex)) { }
        }

        private void ShowLettId()
        {
            if (lettId == null) ShowSignInModal();
            else ShowConnectionDialog();
        }

        private void ShowSignInModal()
        {
            var modal = LettudioDialog("Войти через LettID", 420, 320, out var panel, bodyPadding: new Thickness(0, 4, 0, 10));
            panel.Children.Add(ProfileRow("Ввести 6-значный код", "pin", Ui.Icon("chevron", 20, "Dim"), () =>
            {
                modal.Close();
                ShowPairCodeEntryModal();
            }));
            panel.Children.Add(ProfileRow("Логин и пароль", "person", Ui.Icon("chevron", 20, "Dim"), () =>
            {
                modal.Close();
                ShowAuthModal();
            }));
            modal.ShowDialog();
        }

        private void ShowAuthModal()
        {
            var register = false;
            var modal = LettudioDialog("Аккаунт LettID", 450, 580, out var panel, out var titleBlock);

            var loginTab = Button("Вход", null, background: "Accent", color: "DarkInk");
            loginTab.Style = (Style)Application.Current.FindResource("StadiumPill");
            loginTab.Height = 34;
            loginTab.BorderThickness = new Thickness(0);
            var regTab = Button("Регистрация", null, background: null, color: "Dim");
            regTab.Style = (Style)Application.Current.FindResource("StadiumPill");
            regTab.Height = 34;
            regTab.BorderThickness = new Thickness(0);

            var modeGrid = new Grid();
            modeGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            modeGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            modeGrid.Children.Add(loginTab);
            modeGrid.Children.Add(regTab);
            Grid.SetColumn(regTab, 1);

            var modeSwitch = new Border
            {
                Background = Brush("Surface"),
                CornerRadius = new CornerRadius(19),
                Padding = new Thickness(3),
                Margin = new Thickness(0, 4, 0, 14),
                Child = modeGrid
            };
            panel.Children.Add(modeSwitch);

            var serverRow = Row(Ui.Icon("connection", 16, "Dim"), Text(Hub.GetLeftPart(UriPartial.Authority), 12.5, "Ink"));
            ((FrameworkElement)serverRow.Children[0]).Margin = new Thickness(0, 0, 8, 0);
            var serverBadge = Card(serverRow, radius: 12, color: "Surface", padding: new Thickness(12, 8, 12, 8), outlined: false);
            serverBadge.Margin = new Thickness(0, 0, 0, 6);
            panel.Children.Add(serverBadge);

            var usernameField = Field(panel, "Логин", "", 64);
            usernameField.Background = Brush("Surface");

            var displayGroup = new StackPanel { Visibility = Visibility.Collapsed };
            var displayNameField = Field(displayGroup, "Отображаемое имя (необязательно)", "", 50);
            displayNameField.Background = Brush("Surface");
            panel.Children.Add(displayGroup);

            var passCaption = Text("Пароль", 12, "Dim", true);
            passCaption.Margin = new Thickness(0, 8, 0, 5);
            panel.Children.Add(passCaption);
            var passwordBox = new PasswordBox
            {
                Style = (Style)FindResource("SecretInput"),
                Background = Brush("Surface"),
                MaxLength = 512,
                Margin = new Thickness(0, 0, 0, 8)
            };
            AutomationName(passwordBox, "Пароль");
            panel.Children.Add(passwordBox);

            var feedback = FormError(panel);
            Button submit = null;
            bool submitting = false;
            bool closed = false;
            modal.Closed += (_, __) => closed = true;

            void ApplyMode(bool isReg)
            {
                if (submitting) return;
                register = isReg;
                feedback.Text = "";
                displayGroup.Visibility = register ? Visibility.Visible : Visibility.Collapsed;
                loginTab.Background = register ? Brushes.Transparent : Brush("Accent");
                loginTab.Foreground = Brush(register ? "Dim" : "DarkInk");
                regTab.Background = register ? Brush("Accent") : Brushes.Transparent;
                regTab.Foreground = Brush(register ? "DarkInk" : "Dim");
                if (titleBlock != null) titleBlock.Text = register ? "Новый аккаунт LettID" : "Аккаунт LettID";
                if (submit != null) submit.Content = register ? "Создать аккаунт" : "Войти";
            }

            loginTab.Click += (_, __) => ApplyMode(false);
            regTab.Click += (_, __) => ApplyMode(true);

            submit = StadiumButton("Войти", async () =>
            {
                if (submitting) return;
                var user = usernameField.Text.Trim();
                var pass = passwordBox.Password;
                if (string.IsNullOrEmpty(user) || string.IsNullOrEmpty(pass))
                {
                    feedback.Text = "Введите имя пользователя и пароль.";
                    return;
                }
                submitting = true;
                submit.IsEnabled = false;
                submit.Content = "Подключаюсь…";
                feedback.Text = "";
                try
                {
                    var device = new { id = CurrentProfile.DeviceId, name = CurrentDeviceName, platform = "windows" };
                    var display = displayNameField.Text.Trim();
                    object body = register && display.Length > 0
                        ? new { username = user, password = pass, displayName = display, app = "lettlist", device }
                        : new { username = user, password = pass, app = "lettlist", device };
                    using var response = await HubRequest(HttpMethod.Post,
                        register ? "/api/auth/register" : "/api/auth/login", body);
                    var session = await ReadHub<HubSession>(response);
                    ValidateTokens(session);
                    if (string.IsNullOrEmpty(session.user?.id))
                        throw new InvalidOperationException("LettHub не вернул профиль.");
                    if (closed || (library.LettIdOwner != null && library.LettIdOwner != session.user.id))
                    {
                        using var revoke = await HubRequest(HttpMethod.Post, "/api/auth/logout", token: session.accessToken);
                        if (!closed) feedback.Text = "Эта локальная библиотека уже привязана к другому LettID.";
                        return;
                    }
                    library.LettIdOwner = session.user.id;
                    if (!Save()) return;
                    StoreLettId(session);
                    lettId = session;
                    modal.Close();
                    UpdateTitleBarProfilePill();
                    if (page == "settings") Render(false, animate: false);
                    Message(register ? "Профиль создан и синхронизирован" : "Вход выполнен");
                    SyncLettId();
                }
                catch (Exception ex) when (HubFailure(ex))
                {
                    if (!closed) feedback.Text = ex is InvalidOperationException ? ex.Message : "Не удалось войти. Проверьте соединение.";
                }
                finally
                {
                    submitting = false;
                    if (!closed)
                    {
                        submit.IsEnabled = true;
                        submit.Content = register ? "Создать аккаунт" : "Войти";
                    }
                }
            }, background: "Accent", color: "DarkInk", height: 40);
            submit.Margin = new Thickness(0, 14, 0, 0);
            submit.IsDefault = true;
            panel.Children.Add(submit);
            modal.ShowDialog();
        }

        private static bool TryParseLettIdPairInput(string raw, out string code, out string secret)
        {
            code = null;
            secret = null;
            var trimmed = (raw ?? "").Trim();
            if (trimmed.Length == 0) return false;
            var compact = Regex.Replace(trimmed, @"\s+", "");
            if (Regex.IsMatch(compact, @"^\d{6}$"))
            {
                code = compact;
                return true;
            }
            if (Regex.IsMatch(compact, @"^[A-Za-z0-9_-]{22}$"))
            {
                secret = compact;
                return true;
            }
            if (!Uri.TryCreate(trimmed, UriKind.Absolute, out var uri) ||
                !string.Equals(uri.Scheme, "lettudio", StringComparison.OrdinalIgnoreCase) ||
                !string.Equals(uri.Host, "pair", StringComparison.OrdinalIgnoreCase))
                return false;
            var d = System.Web.HttpUtility.ParseQueryString(uri.Query)["d"];
            if (string.IsNullOrEmpty(d)) return false;
            try
            {
                var padded = d.Replace('-', '+').Replace('_', '/');
                padded = padded.PadRight(padded.Length + (4 - padded.Length % 4) % 4, '=');
                var json = Encoding.UTF8.GetString(Convert.FromBase64String(padded));
                var map = HubJson.Deserialize<Dictionary<string, object>>(json);
                if (map == null) return false;
                if (map.TryGetValue("code", out var c) && c is string cs && Regex.IsMatch(cs, @"^\d{6}$"))
                    code = cs;
                if (map.TryGetValue("k", out var k) && k is string ks && Regex.IsMatch(ks, @"^[A-Za-z0-9_-]{16,128}$"))
                    secret = ks;
                return code != null || secret != null;
            }
            catch (Exception ex) when (ex is FormatException || ex is ArgumentException)
            {
                return false;
            }
        }

        private void ShowPairCodeEntryModal()
        {
            var modal = LettudioDialog("Подключить по коду", 450, 420, out var panel);
            var hint = Text(
                "Откройте на другом устройстве «Подключение → Подключить устройство» и введите 6-значный код или вставьте ссылку.",
                13, "Dim", wrap: true);
            hint.Margin = new Thickness(0, 0, 0, 8);
            panel.Children.Add(hint);

            var codeField = Field(panel, "6-значный код или ссылка", "", 512);
            codeField.Background = Brush("Surface");
            codeField.Height = 46;
            codeField.HorizontalContentAlignment = HorizontalAlignment.Center;
            codeField.FontSize = 24;
            codeField.FontWeight = FontWeights.Bold;

            var feedback = FormError(panel);
            bool submitting = false;
            bool closed = false;
            modal.Closed += (_, __) => closed = true;
            Button submit = null;

            async Task RedeemRawAsync(string rawInput)
            {
                if (submitting) return;
                if (!TryParseLettIdPairInput(rawInput, out var code, out var secret))
                {
                    feedback.Text = "Введите 6-значный код или ссылку lettudio://pair.";
                    return;
                }
                submitting = true;
                if (submit != null)
                {
                    submit.IsEnabled = false;
                    submit.Content = "Подключаю…";
                }
                feedback.Text = "";
                try
                {
                    var device = new { id = CurrentProfile.DeviceId, name = CurrentDeviceName, platform = "windows" };
                    object body = !string.IsNullOrEmpty(secret)
                        ? new { secret, app = "lettlist", device }
                        : new { code, app = "lettlist", device };
                    using var response = await HubRequest(HttpMethod.Post, "/api/pair/redeem", body);
                    var session = await ReadHub<HubSession>(response);
                    ValidateTokens(session);
                    if (string.IsNullOrEmpty(session.user?.id))
                        throw new InvalidOperationException("LettHub не вернул профиль.");
                    if (closed || (library.LettIdOwner != null && library.LettIdOwner != session.user.id))
                    {
                        using var revoke = await HubRequest(HttpMethod.Post, "/api/auth/logout", token: session.accessToken);
                        if (!closed) feedback.Text = "Эта локальная библиотека уже привязана к другому LettID.";
                        return;
                    }
                    library.LettIdOwner = session.user.id;
                    if (!Save()) return;
                    StoreLettId(session);
                    lettId = session;
                    modal.Close();
                    UpdateTitleBarProfilePill();
                    if (page == "settings") Render(false, animate: false);
                    Message("Устройство привязано");
                    SyncLettId();
                }
                catch (Exception ex) when (HubFailure(ex))
                {
                    if (!closed) feedback.Text = ex is InvalidOperationException ? ex.Message : "Не удалось подключиться по коду.";
                }
                finally
                {
                    submitting = false;
                    if (!closed && submit != null)
                    {
                        submit.IsEnabled = true;
                        submit.Content = "Подключить";
                    }
                }
            }

            var paste = StadiumButton("Вставить из буфера", async () =>
            {
                string clip;
                try { clip = Clipboard.GetText()?.Trim() ?? ""; }
                catch (ExternalException) { feedback.Text = "Не удалось прочитать буфер обмена."; return; }
                if (string.IsNullOrEmpty(clip))
                {
                    feedback.Text = "Буфер обмена пуст.";
                    return;
                }
                var compact = Regex.Replace(clip, @"\s+", "");
                if (Regex.IsMatch(compact, @"^\d{6}$"))
                {
                    codeField.Text = compact;
                    feedback.Text = "";
                    return;
                }
                await RedeemRawAsync(clip);
            }, "copy", background: null, outlined: true);
            paste.Margin = new Thickness(0, 0, 8, 0);

            submit = StadiumButton("Подключить", async () => await RedeemRawAsync(codeField.Text), background: "Accent", color: "DarkInk");
            submit.Padding = new Thickness(18, 0, 18, 0);
            submit.IsDefault = true;

            var footer = Row(paste, submit);
            footer.HorizontalAlignment = HorizontalAlignment.Right;
            footer.Margin = new Thickness(0, 12, 0, 0);
            panel.Children.Add(footer);
            modal.ShowDialog();
        }

        private void ShowProfileEditMenu()
        {
            if (lettId == null) return;
            var modal = LettudioDialog("Изменить", 340, 320, out var panel, bodyPadding: new Thickness(0, 4, 0, 10));
            panel.Children.Add(ProfileRow("Изменить аватар", "camera", new Border(), () =>
            {
                modal.Close();
                PickAndUploadLettIdAvatar();
            }));
            if (hubAvatar != null || (lettId.user?.avatarRev ?? 0) > 0)
            {
                panel.Children.Add(ProfileRow("Удалить аватар", "delete", new Border(), () =>
                {
                    modal.Close();
                    DeleteLettIdAvatar();
                }));
            }
            panel.Children.Add(ProfileRow("Изменить имя", "edit", new Border(), () =>
            {
                modal.Close();
                ShowEditProfileAndDeviceDialog();
            }));
            modal.ShowDialog();
        }

        private void ShowEditProfileAndDeviceDialog()
        {
            var session = lettId;
            if (session == null) return;
            var modal = LettudioDialog("Профиль и устройство", 420, 380, out var panel);
            var currentDisplay = library.LettIdPendingName ?? session.user.displayName ?? session.user.username;
            var nameField = Field(panel, "Отображаемое имя", currentDisplay, 50);
            nameField.Background = Brush("Surface");
            var deviceField = Field(panel, "Имя этого устройства", CurrentDeviceName, 48);
            deviceField.Background = Brush("Surface");
            var feedback = FormError(panel);

            bool saving = false;
            bool closed = false;
            modal.Closed += (_, __) => closed = true;
            Button saveBtn = null;

            saveBtn = StadiumButton("Сохранить", async () =>
            {
                if (saving) return;
                var nextName = nameField.Text.Trim();
                var nextDevice = deviceField.Text.Trim();
                if (string.IsNullOrEmpty(nextName) || nextName.Any(char.IsControl))
                {
                    feedback.Text = "Введите отображаемое имя.";
                    return;
                }
                if (string.IsNullOrEmpty(nextDevice) || nextDevice.Any(char.IsControl))
                {
                    feedback.Text = "Введите имя этого устройства.";
                    return;
                }
                saving = true;
                saveBtn.IsEnabled = false;
                saveBtn.Content = "Сохраняю…";
                feedback.Text = "";
                try
                {
                    if (!await EnsureValidLettIdToken(session) || lettId != session) return;
                    if (!string.Equals(nextName, currentDisplay, StringComparison.Ordinal))
                    {
                        using var patch = await HubRequest(new HttpMethod("PATCH"), "/api/me",
                            new { displayName = nextName }, session.accessToken);
                        var updated = await ReadHub<HubUser>(patch);
                        if (lettId != session) return;
                        session.user = updated;
                        library.LettIdPendingName = null;
                        StoreLettId(session);
                    }
                    if (!string.Equals(nextDevice, CurrentProfile.DeviceName, StringComparison.Ordinal))
                    {
                        using var devPut = await HubRequest(HttpMethod.Put, "/api/devices/current",
                            new { name = nextDevice }, session.accessToken);
                        if (!devPut.IsSuccessStatusCode)
                            throw new InvalidOperationException(await ReadHubErrorAsync(devPut));
                        CurrentProfile.DeviceName = nextDevice;
                        dirty = true;
                        await FetchLettIdDevices(session);
                    }
                    SavePending();
                    if (!closed) modal.Close();
                    UpdateTitleBarProfilePill();
                    if (page == "settings") Render(false, animate: false);
                    Message("Профиль обновлён.");
                }
                catch (Exception ex) when (HubFailure(ex))
                {
                    if (!closed) feedback.Text = ex is InvalidOperationException ? ex.Message : "Не удалось сохранить изменения.";
                }
                finally
                {
                    saving = false;
                    if (!closed)
                    {
                        saveBtn.IsEnabled = true;
                        saveBtn.Content = "Сохранить";
                    }
                }
            }, background: "Accent", color: "DarkInk");
            saveBtn.Padding = new Thickness(18, 0, 18, 0);
            saveBtn.IsDefault = true;
            DialogActions(panel, modal, saveBtn);
            modal.ShowDialog();
        }

        private void ShowConnectionDialog()
        {
            if (lettId == null) return;
            var statusSlot = new ContentControl();
            var modal = LettudioDialog("Подключение", 450, 460, out var panel, headerTrailing: statusSlot);
            var closed = false;
            modal.Closed += (_, __) => closed = true;

            TextBox SelectableValue(string initial) => new TextBox
            {
                Text = initial ?? "",
                IsReadOnly = true,
                BorderThickness = new Thickness(0),
                Background = Brushes.Transparent,
                Foreground = Brush("Ink"),
                FontSize = 13,
                Padding = new Thickness(0),
                TextWrapping = TextWrapping.Wrap,
                VerticalAlignment = VerticalAlignment.Center
            };

            var serverText = SelectableValue(Hub.GetLeftPart(UriPartial.Authority));
            var lastSyncText = SelectableValue("");
            var errorText = Text("", 13, "Error", wrap: true);
            errorText.Margin = new Thickness(0, 6, 0, 0);

            Grid KvRow(string label, UIElement value)
            {
                var grid = new Grid { Margin = new Thickness(0, 4, 0, 4) };
                grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(110) });
                grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                grid.Children.Add(Text(label, 13, "Dim"));
                grid.Children.Add(value);
                Grid.SetColumn(value, 1);
                return grid;
            }

            Button syncBtn = null;
            Button pairBtn = null;

            void RefreshModal()
            {
                if (closed) return;
                statusSlot.Content = ProfileStatusPill();
                lastSyncText.Text = lettIdLastSync == null
                    ? "Ещё не синхронизировалось"
                    : $"Последняя синхронизация: {lettIdLastSync.Value:HH:mm}";
                errorText.Text = lettIdSyncError ?? "";
                errorText.Visibility = string.IsNullOrEmpty(lettIdSyncError) ? Visibility.Collapsed : Visibility.Visible;
                if (syncBtn != null)
                {
                    syncBtn.IsEnabled = !bridgeBusy;
                    var row = syncBtn.Content as StackPanel;
                    if (row?.Children.Count > 1 && row.Children[1] is TextBlock tb)
                        tb.Text = bridgeBusy ? "Синхронизирую…" : "Синхронизировать";
                }
            }

            panel.Children.Add(KvRow("Сервер LettID", serverText));
            panel.Children.Add(KvRow("Синхронизация", lastSyncText));
            panel.Children.Add(errorText);

            syncBtn = StadiumButton("Синхронизировать", async () =>
            {
                if (bridgeBusy) return;
                syncBtn.IsEnabled = false;
                var syncTask = SyncLettIdAsync(true);
                RefreshModal();
                await syncTask;
                RefreshModal();
            }, "sync", "Accent", "DarkInk", height: 40);
            syncBtn.Margin = new Thickness(0, 14, 0, 8);
            panel.Children.Add(syncBtn);

            pairBtn = StadiumButton("Подключить устройство", async () =>
            {
                if (bridgeBusy)
                {
                    errorText.Text = "Дождитесь окончания синхронизации.";
                    errorText.Visibility = Visibility.Visible;
                    return;
                }
                pairBtn.IsEnabled = false;
                try
                {
                    var offer = await CreateLettIdPairCode();
                    if (closed || offer == null) return;
                    modal.Close();
                    ShowLettIdPairOfferDialog(offer);
                }
                catch (Exception ex) when (HubFailure(ex))
                {
                    if (!closed)
                    {
                        errorText.Text = ex is InvalidOperationException ? ex.Message : "Не удалось создать код.";
                        errorText.Visibility = Visibility.Visible;
                    }
                }
                finally
                {
                    if (!closed) pairBtn.IsEnabled = true;
                }
            }, "qr", background: null, outlined: true, height: 40);
            panel.Children.Add(pairBtn);

            RefreshModal();
            modal.ShowDialog();
        }

        private void ShowLettIdPairOfferDialog(HubPairCode initialOffer)
        {
            var currentOffer = initialOffer;
            var modal = LettudioDialog("Подключить устройство", 430, 540, out var panel);
            var closed = false;
            modal.Closed += (_, __) => closed = true;

            var qrImage = new Image
            {
                Width = 188,
                Height = 188
            };
            RenderOptions.SetBitmapScalingMode(qrImage, BitmapScalingMode.NearestNeighbor);
            AutomationName(qrImage, "QR-код привязки LettID");

            var qrCard = new Border
            {
                Background = Brushes.White,
                CornerRadius = new CornerRadius(14),
                Padding = new Thickness(14),
                HorizontalAlignment = HorizontalAlignment.Center,
                Margin = new Thickness(0, 6, 0, 16),
                Child = qrImage
            };
            panel.Children.Add(qrCard);

            var codeText = Text("", 30, "Accent", bold: true);
            codeText.HorizontalAlignment = HorizontalAlignment.Center;
            codeText.Margin = new Thickness(0, 0, 0, 6);
            panel.Children.Add(codeText);

            var expiryText = Text("", 12.5, "Dim");
            expiryText.HorizontalAlignment = HorizontalAlignment.Center;
            expiryText.Margin = new Thickness(0, 0, 0, 16);
            panel.Children.Add(expiryText);

            var feedback = FormError(panel);

            string BuildPairLink(HubPairCode offer)
            {
                var payload = HubJson.Serialize(new
                {
                    v = 2,
                    vps = Hub.GetLeftPart(UriPartial.Authority),
                    offer.code,
                    k = offer.secret,
                    user = lettId?.user?.username,
                    app = "lettlist"
                });
                var encoded = Convert.ToBase64String(Encoding.UTF8.GetBytes(payload))
                    .TrimEnd('=').Replace('+', '-').Replace('/', '_');
                return "lettudio://pair?d=" + encoded;
            }

            string currentLink = "";

            void ApplyOffer(HubPairCode offer)
            {
                currentOffer = offer;
                currentLink = BuildPairLink(offer);
                qrImage.Source = BridgeQrImage(currentLink);
                codeText.Text = offer.code?.Length == 6
                    ? offer.code.Substring(0, 3) + " " + offer.code.Substring(3)
                    : (offer.code ?? "");
                UpdateRemaining();
            }

            void UpdateRemaining()
            {
                var leftMs = currentOffer.expiresAt - DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
                var sec = (int)Math.Ceiling(leftMs / 1000.0);
                if (sec <= 0)
                {
                    expiryText.Text = "Код истёк — нажмите «Обновить код»";
                    expiryText.Foreground = Brush("Error");
                }
                else
                {
                    expiryText.Text = $"Код действует 5 минут · осталось {sec / 60}:{sec % 60:00}";
                    expiryText.Foreground = Brush("Dim");
                }
            }

            var copyBtn = StadiumButton("Скопировать ссылку", () =>
            {
                try
                {
                    Clipboard.SetText(currentLink);
                    feedback.Text = "Ссылка привязки скопирована";
                    feedback.Foreground = Brush("Ink");
                }
                catch (ExternalException)
                {
                    feedback.Text = "Не удалось скопировать ссылку.";
                    feedback.Foreground = Brush("Error");
                }
            }, "copy", background: null, outlined: true);
            copyBtn.Margin = new Thickness(0, 0, 8, 0);

            Button refreshBtn = null;
            refreshBtn = StadiumButton("Обновить код", async () =>
            {
                refreshBtn.IsEnabled = false;
                feedback.Text = "";
                try
                {
                    var next = await CreateLettIdPairCode();
                    if (!closed && next != null) ApplyOffer(next);
                }
                catch (Exception ex) when (HubFailure(ex))
                {
                    if (!closed)
                    {
                        feedback.Text = "Не удалось обновить код.";
                        feedback.Foreground = Brush("Error");
                    }
                }
                finally
                {
                    if (!closed) refreshBtn.IsEnabled = true;
                }
            }, "sync", "Accent", "DarkInk");

            var actions = Row(copyBtn, refreshBtn);
            actions.HorizontalAlignment = HorizontalAlignment.Center;
            panel.Children.Add(actions);

            ApplyOffer(initialOffer);
            var timer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1) };
            timer.Tick += (_, __) => UpdateRemaining();
            modal.Closed += (_, __) => timer.Stop();
            timer.Start();
            modal.ShowDialog();
        }

        private void ShowLettIdDevicesDialog()
        {
            if (lettId == null) return;
            var modal = LettudioDialog("Устройства", 440, 620, out var panel, titleSize: 16, bodyPadding: new Thickness(8, 2, 8, 12));
            var closed = false;
            modal.Closed += (_, __) => closed = true;

            var feedback = FormError(panel);
            feedback.Margin = new Thickness(12, 0, 12, 6);
            feedback.Visibility = Visibility.Collapsed;

            var listPanel = new StackPanel();
            panel.Children.Add(listPanel);

            var busy = false;

            string FormatSeen(long ms)
            {
                if (ms <= 0) return "давно";
                var dt = DateTimeOffset.FromUnixTimeMilliseconds(ms).ToLocalTime().DateTime;
                return dt.ToString("dd.MM.yyyy HH:mm", CultureInfo.InvariantCulture);
            }

            void ShowInfo(string message, bool isError = false)
            {
                if (closed) return;
                feedback.Text = message ?? "";
                feedback.Foreground = Brush(isError ? "Error" : "Ink");
                feedback.Visibility = string.IsNullOrEmpty(message) ? Visibility.Collapsed : Visibility.Visible;
            }

            FrameworkElement DeviceTile(string iconName, string iconColor, double iconOpacity, string title, string subtitle, Button trailing = null)
            {
                var leading = Ui.Icon(iconName, 22, iconColor);
                leading.Opacity = iconOpacity;
                leading.Margin = new Thickness(0, 0, 16, 0);
                var stack = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
                stack.Children.Add(Text(title, 14.5));
                var sub = Text(subtitle, 12.5, "Dim");
                sub.Margin = new Thickness(0, 2, 0, 0);
                stack.Children.Add(sub);
                var left = Row(leading, stack);
                UIElement row = trailing == null ? (UIElement)left : Split(left, trailing);
                return new Border
                {
                    MinHeight = 56,
                    Padding = new Thickness(14, 7, 8, 7),
                    Child = row
                };
            }

            void Populate()
            {
                if (closed) return;
                listPanel.Children.Clear();
                var all = hubDevices ?? Array.Empty<HubDevice>();
                var currentDev = all.FirstOrDefault(d => d.current || d.id == CurrentProfile.DeviceId);
                var others = all.Where(d => !d.current && d.id != CurrentProfile.DeviceId).ToArray();

                if (others.Length > 1)
                {
                    Button cleanBtn = null;
                    cleanBtn = StadiumButton("Убрать неактивные", async () =>
                    {
                        if (busy) return;
                        busy = true;
                        cleanBtn.IsEnabled = false;
                        ShowInfo("");
                        var cutoff = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() - 30L * 60 * 1000;
                        int removed = 0;
                        string err = null;
                        foreach (var stale in others.Where(d => d.lastSeen < cutoff).ToArray())
                        {
                            var (ok, delErr) = await DeleteLettIdDeviceAsync(stale.id);
                            if (ok) removed++;
                            else if (delErr != null)
                            {
                                err = delErr;
                                break;
                            }
                        }
                        busy = false;
                        if (closed) return;
                        Populate();
                        if (page == "settings" && IsVisible) Render(false, animate: false);
                        if (err != null) ShowInfo(err, isError: true);
                        else ShowInfo($"Убрано устройств: {removed}");
                    }, "clean", "Accent", "DarkInk");
                    cleanBtn.Margin = new Thickness(12, 4, 12, 8);
                    cleanBtn.IsEnabled = !busy;
                    listPanel.Children.Add(cleanBtn);
                }

                listPanel.Children.Add(DeviceTile("computer", "Accent", 1.0,
                    !string.IsNullOrWhiteSpace(currentDev?.name) ? currentDev.name : CurrentDeviceName,
                    "Это устройство"));

                if (others.Length == 0)
                {
                    var empty = Text("Других устройств нет", 13, "Dim");
                    empty.Margin = new Thickness(14, 8, 14, 6);
                    listPanel.Children.Add(empty);
                    return;
                }

                foreach (var d in others)
                {
                    var plat = (d.platform ?? "").ToLowerInvariant();
                    var icon = plat.Contains("android") || plat.Contains("ios") ? "phone" : "computer";
                    var title = !string.IsNullOrWhiteSpace(d.name) ? d.name : (d.platform ?? "Устройство");
                    var deviceId = d.id;
                    Button delBtn = null;
                    delBtn = Button("Убрать", async () =>
                    {
                        if (busy) return;
                        busy = true;
                        delBtn.IsEnabled = false;
                        ShowInfo("");
                        var (ok, delErr) = await DeleteLettIdDeviceAsync(deviceId);
                        busy = false;
                        if (closed) return;
                        if (!ok && delErr != null) ShowInfo(delErr, isError: true);
                        Populate();
                        if (page == "settings" && IsVisible) Render(false, animate: false);
                    }, "delete", null, "Dim", iconOnly: true);
                    delBtn.Width = 36;
                    delBtn.Height = 36;
                    delBtn.Content = Ui.Icon("delete", 19, "Dim");
                    delBtn.BorderThickness = new Thickness(0);
                    delBtn.VerticalAlignment = VerticalAlignment.Center;
                    delBtn.IsEnabled = !busy;
                    listPanel.Children.Add(DeviceTile(icon, "Ink", 0.85, title, "Был в сети: " + FormatSeen(d.lastSeen), delBtn));
                }
            }

            Populate();

            modal.Loaded += async (_, __) =>
            {
                await FetchLettIdDevices();
                Populate();
                if (page == "settings" && IsVisible) Render(false, animate: false);
            };
            modal.ShowDialog();
        }
    }
}
