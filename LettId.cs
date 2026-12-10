using System;
using System.Collections.Generic;
using System.IO;
using System.Net;
using System.Net.Http;
using System.Security.Cryptography;
using System.Text;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows;
using System.Windows.Controls;
using static LettList.Ui;

namespace LettList
{
    public partial class MainWindow
    {
        private static readonly Uri Hub = new Uri("https://hub.lettcups.top");
        private const string HubLibrary = "/api/data/lettlist/docs/library";
        private static readonly HttpClient HubClient = new HttpClient(new HttpClientHandler
        {
            AllowAutoRedirect = false,
            AutomaticDecompression = DecompressionMethods.GZip | DecompressionMethods.Deflate
        }) { Timeout = TimeSpan.FromSeconds(10), MaxResponseContentBufferSize = 16 * 1024 * 1024 };
        private static readonly JavaScriptSerializer HubJson = new JavaScriptSerializer { MaxJsonLength = 16 * 1024 * 1024 };
        private HubSession lettId;
        private string HubSessionFile => Path.Combine(store.Folder, "lettid.dpapi");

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

        private static async Task<T> ReadHub<T>(HttpResponseMessage response)
        {
            response.EnsureSuccessStatusCode();
            return HubJson.Deserialize<T>(await response.Content.ReadAsStringAsync());
        }

        private static bool HubFailure(Exception ex) =>
            ex is HttpRequestException || ex is OperationCanceledException || ex is IOException ||
            ex is CryptographicException || ex is InvalidOperationException || ex is ArgumentException ||
            ex is UnauthorizedAccessException;

        private static void ValidateTokens(HubSession session)
        {
            if (string.IsNullOrWhiteSpace(session?.accessToken) || string.IsNullOrWhiteSpace(session.refreshToken) ||
                session.accessExpiresAt <= 0) throw new InvalidOperationException("LettHub вернул неполную сессию.");
        }

        private async Task<bool> RefreshLettId(HubSession session)
        {
            using var response = await HubRequest(HttpMethod.Post, "/api/auth/token",
                new { grantType = "refresh_token", session.refreshToken });
            if (lettId != session) return false;
            if (response.StatusCode == HttpStatusCode.Unauthorized)
            {
                lettId = null;
                File.Delete(HubSessionFile);
                Message("Сессия LettID истекла. Войдите снова.", true);
                if (page == "settings") Render(false, animate: false);
                if (IsActive && CanApplyBridge()) _ = Dispatcher.BeginInvoke(new Action(ShowLettId));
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

        private async void SyncLettId(bool report = false)
        {
            var session = lettId;
            if (session == null) { if (report) ShowLettId(); return; }
            if (bridgeBusy || !CanApplyBridge()) return;
            bridgeBusy = true;
            try
            {
                if (session.accessExpiresAt <= DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() + 30000 &&
                    !await RefreshLettId(session)) return;
                var pendingName = library.LettIdPendingName;
                using var profile = pendingName == null
                    ? await HubRequest(HttpMethod.Get, "/api/me", token: session.accessToken)
                    : await HubRequest(new HttpMethod("PATCH"), "/api/me", new { displayName = pendingName }, session.accessToken);
                bool profileChanged = false;
                if (profile.IsSuccessStatusCode)
                {
                    var user = await ReadHub<HubUser>(profile);
                    if (session != lettId || !CanApplyBridge()) return;
                    if (user?.id != session.user.id) throw new InvalidOperationException("Профиль LettID изменился.");
                    profileChanged = user.displayName != session.user.displayName || user.username != session.user.username;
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
                            response.Headers.ETag?.Tag ?? (document?.version ?? 0).ToString(System.Globalization.CultureInfo.InvariantCulture));
                        if (write.StatusCode == HttpStatusCode.Conflict) continue;
                        if (write.StatusCode == HttpStatusCode.Unauthorized && !refreshed)
                        {
                            if (!await RefreshLettId(session)) return;
                            refreshed = true;
                            continue;
                        }
                        write.EnsureSuccessStatusCode();
                    }
                    if (session != lettId || !CanApplyBridge()) return;
                    var normalized = BridgeSync.Normalize(next);
                    var now = BridgeSync.Capture(library);
                    var visible = BridgeSync.Merge(sent, now, normalized);
                    bool changed = !BridgeSync.Same(now, visible);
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
                    SavePending();
                    if ((changed || (profileChanged && page == "settings")) && IsVisible) Render(false);
                    if (!BridgeSync.Same(visible, normalized)) ScheduleBridge();
                    if (report) Message("Синхронизировано через LettID.");
                    return;
                }
                if (report) Message("Библиотека изменилась на другом устройстве. Повторите синхронизацию.", true);
            }
            catch (Exception ex) when (HubFailure(ex))
            {
                if (report) Message("Синхронизация LettID недоступна. Изменения сохранены на этом ПК.", true);
            }
            finally { bridgeBusy = false; }
        }

        private async Task<HubPairCode> CreateLettIdPairCode()
        {
            var session = lettId;
            if (session == null || bridgeBusy) return null;
            bridgeBusy = true;
            try
            {
                if (session.accessExpiresAt <= DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() + 30000 &&
                    !await RefreshLettId(session)) return null;
                using var response = await HubRequest(HttpMethod.Post, "/api/pair/code", new { }, session.accessToken);
                var offer = await ReadHub<HubPairCode>(response);
                if (offer == null || !System.Text.RegularExpressions.Regex.IsMatch(offer.code ?? "", "^[0-9]{6}$") ||
                    !System.Text.RegularExpressions.Regex.IsMatch(offer.secret ?? "", "^[A-Za-z0-9_-]{22}$"))
                    throw new InvalidOperationException("LettHub вернул некорректный код.");
                return lettId == session ? offer : null;
            }
            finally { bridgeBusy = false; }
        }

        private void ShowLettId()
        {
            var window = Dialog("LettID", 470, 450, out var panel);
            var feedback = FormError(panel);
            var accent = new System.Windows.Media.SolidColorBrush(
                System.Windows.Media.Color.FromRgb(127, 209, 185));
            if (lettId != null)
            {
                var displayName = Field(panel, "Отображаемое имя",
                    library.LettIdPendingName ?? lettId.user.displayName, 50);
                panel.Children.Add(Text("@" + lettId.user.username, 14, "Dim"));
                panel.Children.Add(Button("Сохранить имя", () =>
                {
                    var name = displayName.Text.Trim();
                    if (string.IsNullOrEmpty(name) || System.Linq.Enumerable.Any(name, char.IsControl))
                    {
                        feedback.Text = "Введите отображаемое имя.";
                        return;
                    }
                    library.LettIdPendingName = name;
                    if (!Save()) return;
                    window.Close();
                    if (page == "settings") Render(false, animate: false);
                    SyncLettId(true);
                }));
                panel.Children.Add(Button("Синхронизировать", () => { window.Close(); SyncLettId(true); }));
                panel.Children.Add(Button("Подключить телефон по QR", async () =>
                {
                    if (bridgeBusy)
                    {
                        feedback.Text = "Дождитесь окончания синхронизации.";
                        return;
                    }
                    try
                    {
                        var offer = await CreateLettIdPairCode();
                        if (!window.IsVisible || offer == null) return;
                        var lifetime = offer.expiresAt - DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
                        if (lifetime <= 0 || lifetime > 600000)
                        {
                            feedback.Text = "Код истёк. Создайте новый.";
                            return;
                        }
                        var payload = HubJson.Serialize(new
                        {
                            v = 2, vps = Hub.GetLeftPart(UriPartial.Authority),
                            offer.code, k = offer.secret, app = "lettlist"
                        });
                        var encoded = Convert.ToBase64String(Encoding.UTF8.GetBytes(payload))
                            .TrimEnd('=').Replace('+', '-').Replace('/', '_');
                        window.Close();
                        DisplayPairQr("lettudio://pair?d=" + encoded, "Код LettID · " + offer.code,
                            TimeSpan.FromMilliseconds(lifetime),
                            "На телефоне откройте «Ещё» → «Войти через LettID» → «Код / QR».");
                    }
                    catch (Exception ex) when (HubFailure(ex))
                    {
                        if (window.IsVisible) feedback.Text = "Не удалось создать QR-код LettID.";
                    }
                }));
                panel.Children.Add(Button("Выйти из LettID", async () =>
                {
                    if (bridgeBusy) return;
                    var session = lettId;
                    try
                    {
                        File.Delete(HubSessionFile);
                        lettId = null;
                        window.Close();
                        if (page == "settings") Render(false, animate: false);
                        using var response = await HubRequest(HttpMethod.Post, "/api/auth/logout", token: session.accessToken);
                    }
                    catch (Exception ex) when (HubFailure(ex)) { Message("Не удалось завершить сеанс LettID.", true); }
                }));
            }
            else
            {
                var name = Field(panel, "Имя пользователя", "", 64);
                var password = new PasswordBox { Style = (Style)FindResource("SecretInput"), MaxLength = 512 };
                AutomationName(password, "Пароль");
                panel.Children.Add(password);
                var code = Field(panel, "Код привязки устройства", "", 64);
                bool submitting = false;
                bool closed = false;
                window.Closed += (_, __) => closed = true;
                var login = Button("Войти через LettID", () => Submit(false));
                login.Background = accent;
                login.Foreground = System.Windows.Media.Brushes.Black;
                DialogActions(panel, window, login);
                panel.Children.Add(Button("Подключить по коду", () => Submit(true)));

                async void Submit(bool pair)
                {
                    if (submitting) return;
                    submitting = true;
                    feedback.Text = "";
                    try
                    {
                        var device = new { id = CurrentProfile.DeviceId, name = Environment.MachineName, platform = "windows" };
                        var input = code.Text.Trim();
                        object body = new { username = name.Text.Trim(), password = password.Password, app = "lettlist", device };
                        if (pair)
                            body = input.Length == 6
                                ? (object)new { code = input, app = "lettlist", device }
                                : new { secret = input, app = "lettlist", device };
                        using var response = await HubRequest(HttpMethod.Post, pair ? "/api/pair/redeem" : "/api/auth/login", body);
                        var session = await ReadHub<HubSession>(response);
                        ValidateTokens(session);
                        if (string.IsNullOrEmpty(session.user?.id)) throw new InvalidOperationException();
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
                        window.Close();
                        if (page == "settings") Render(false, animate: false);
                        SyncLettId(true);
                    }
                    catch (Exception ex) when (HubFailure(ex))
                    {
                        if (!closed) feedback.Text = "Не удалось войти. Проверьте данные и соединение.";
                    }
                    finally { submitting = false; }
                }
            }
            window.ShowDialog();
        }
    }
}
