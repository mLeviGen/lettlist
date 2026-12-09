using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;

namespace LettList
{
    internal sealed class TrackerEvent
    {
        public string pageUrl { get; set; }
        public string frameUrl { get; set; }
        public string pageTitle { get; set; }
        public int? season { get; set; }
        public int? episode { get; set; }
        public double deltaSeconds { get; set; }
        public double currentTime { get; set; }
        public double duration { get; set; }
        public bool ended { get; set; }
        public string @event { get; set; }
        public string kind { get; set; }
        public string type { get; set; }
    }

    internal sealed class TrackerServer : IDisposable
    {
        public const int Port = 4536;
        private const int MaxHeaderBytes = 16 * 1024;
        private const int MaxBodyBytes = 64 * 1024;
        private const int ReadTimeoutMs = 3000;

        private readonly Func<string> getToken;
        private readonly Func<object> getStatus;
        private readonly Func<TrackerEvent, object> onEvent;
        private readonly object gate = new object();
        private TcpListener listener;
        private CancellationTokenSource cts;

        public bool IsRunning { get; private set; }
        public string LastError { get; private set; }

        public TrackerServer(Func<string> getToken, Func<object> getStatus, Func<TrackerEvent, object> onEvent)
        {
            this.getToken = getToken;
            this.getStatus = getStatus;
            this.onEvent = onEvent;
        }

        public void Start()
        {
            lock (gate)
            {
                if (IsRunning) return;
                LastError = null;
                var tcp = new TcpListener(IPAddress.Loopback, Port);
                try
                {
                    tcp.Start();
                }
                catch (SocketException ex)
                {
                    LastError = ex.Message;
                    IsRunning = false;
                    return;
                }
                catch (ObjectDisposedException ex)
                {
                    LastError = ex.Message;
                    IsRunning = false;
                    return;
                }

                listener = tcp;
                cts = new CancellationTokenSource();
                IsRunning = true;
                var token = cts.Token;
                _ = Task.Run(() => AcceptLoopAsync(tcp, token));
            }
        }

        public void Stop()
        {
            TcpListener activeListener;
            CancellationTokenSource activeCts;
            lock (gate)
            {
                IsRunning = false;
                activeListener = listener;
                activeCts = cts;
                listener = null;
                cts = null;
            }

            try { activeCts?.Cancel(); } catch { }
            try { activeListener?.Stop(); } catch { }
            try { activeCts?.Dispose(); } catch { }
        }

        public void Dispose() => Stop();

        public static string GenerateToken()
        {
            var bytes = new byte[24];
            using (var rng = new RNGCryptoServiceProvider())
                rng.GetBytes(bytes);
            return Convert.ToBase64String(bytes).Replace('+', '-').Replace('/', '_').TrimEnd('=');
        }

        public static bool SameToken(string a, string b)
        {
            if (string.IsNullOrEmpty(a) || string.IsNullOrEmpty(b)) return false;
            var left = Encoding.UTF8.GetBytes(a);
            var right = Encoding.UTF8.GetBytes(b);
            if (left.Length != right.Length) return false;
            int diff = 0;
            for (int i = 0; i < left.Length; i++)
                diff |= left[i] ^ right[i];
            return diff == 0;
        }

        private async Task AcceptLoopAsync(TcpListener activeListener, CancellationToken token)
        {
            while (!token.IsCancellationRequested)
            {
                TcpClient client;
                try
                {
                    client = await activeListener.AcceptTcpClientAsync().ConfigureAwait(false);
                }
                catch (ObjectDisposedException)
                {
                    break;
                }
                catch (InvalidOperationException)
                {
                    break;
                }
                catch (SocketException ex)
                {
                    if (!token.IsCancellationRequested)
                    {
                        LastError = ex.Message;
                        IsRunning = false;
                    }
                    break;
                }

                _ = Task.Run(() => HandleClientAsync(client, token));
            }
        }

        private async Task HandleClientAsync(TcpClient client, CancellationToken serverToken)
        {
            using (client)
            using (var timeoutCts = CancellationTokenSource.CreateLinkedTokenSource(serverToken))
            {
                timeoutCts.CancelAfter(ReadTimeoutMs);
                using (timeoutCts.Token.Register(() => { try { client.Close(); } catch { } }))
                {
                    try
                    {
                        using var stream = client.GetStream();
                        stream.ReadTimeout = ReadTimeoutMs;
                        stream.WriteTimeout = ReadTimeoutMs;
                        await ProcessRequestAsync(stream, timeoutCts.Token).ConfigureAwait(false);
                    }
                    catch (Exception ex) when (ex is IOException || ex is SocketException ||
                        ex is ObjectDisposedException || ex is OperationCanceledException)
                    {
                        // Connection closed, timed out, or server stopped.
                    }
                    catch
                    {
                        // Guard against crashing the host application.
                    }
                }
            }
        }

        private async Task ProcessRequestAsync(NetworkStream stream, CancellationToken token)
        {
            using var buffer = new MemoryStream();
            var chunk = new byte[4096];
            int headerEnd = -1;

            while (headerEnd < 0)
            {
                int read = await stream.ReadAsync(chunk, 0, chunk.Length, token).ConfigureAwait(false);
                if (read <= 0) return;
                buffer.Write(chunk, 0, read);
                headerEnd = FindHeaderEnd(buffer.GetBuffer(), (int)buffer.Length);
                if (headerEnd < 0 && buffer.Length > MaxHeaderBytes)
                {
                    await WriteResponseAsync(stream, 431, "Request Header Fields Too Large",
                        "{\"ok\":false,\"error\":\"headers_too_large\"}", token).ConfigureAwait(false);
                    return;
                }
            }

            if (headerEnd > MaxHeaderBytes)
            {
                await WriteResponseAsync(stream, 431, "Request Header Fields Too Large",
                    "{\"ok\":false,\"error\":\"headers_too_large\"}", token).ConfigureAwait(false);
                return;
            }

            var headerText = Encoding.ASCII.GetString(buffer.GetBuffer(), 0, headerEnd);
            var lines = headerText.Split(new[] { "\r\n" }, StringSplitOptions.None);
            if (lines.Length == 0)
            {
                await WriteResponseAsync(stream, 400, "Bad Request",
                    "{\"ok\":false,\"error\":\"bad_request\"}", token).ConfigureAwait(false);
                return;
            }

            var requestParts = lines[0].Split(' ');
            if (requestParts.Length < 2)
            {
                await WriteResponseAsync(stream, 400, "Bad Request",
                    "{\"ok\":false,\"error\":\"bad_request\"}", token).ConfigureAwait(false);
                return;
            }

            var method = requestParts[0].ToUpperInvariant();
            var target = requestParts[1];
            int queryIndex = target.IndexOf('?');
            var path = queryIndex >= 0 ? target.Substring(0, queryIndex) : target;

            var headers = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            for (int i = 1; i < lines.Length; i++)
            {
                int colon = lines[i].IndexOf(':');
                if (colon <= 0) continue;
                var name = lines[i].Substring(0, colon).Trim();
                var value = lines[i].Substring(colon + 1).Trim();
                headers[name] = value;
            }

            int contentLength = 0;
            if (headers.TryGetValue("Content-Length", out var rawLength))
            {
                if (!int.TryParse(rawLength, NumberStyles.None, CultureInfo.InvariantCulture, out contentLength) ||
                    contentLength < 0)
                {
                    await WriteResponseAsync(stream, 400, "Bad Request",
                        "{\"ok\":false,\"error\":\"bad_content_length\"}", token).ConfigureAwait(false);
                    return;
                }
                if (contentLength > MaxBodyBytes)
                {
                    await WriteResponseAsync(stream, 413, "Payload Too Large",
                        "{\"ok\":false,\"error\":\"payload_too_large\"}", token).ConfigureAwait(false);
                    return;
                }
            }

            var bodyBytes = contentLength == 0 ? Array.Empty<byte>() : new byte[contentLength];
            if (contentLength > 0)
            {
                int bodyOffset = headerEnd + 4;
                int alreadyRead = Math.Max(0, (int)buffer.Length - bodyOffset);
                int copied = Math.Min(alreadyRead, contentLength);
                if (copied > 0)
                    Buffer.BlockCopy(buffer.GetBuffer(), bodyOffset, bodyBytes, 0, copied);

                int totalBody = copied;
                while (totalBody < contentLength)
                {
                    int read = await stream.ReadAsync(bodyBytes, totalBody, contentLength - totalBody, token).ConfigureAwait(false);
                    if (read <= 0)
                    {
                        await WriteResponseAsync(stream, 400, "Bad Request",
                            "{\"ok\":false,\"error\":\"incomplete_body\"}", token).ConfigureAwait(false);
                        return;
                    }
                    totalBody += read;
                }
            }

            if (method == "OPTIONS")
            {
                await WriteResponseAsync(stream, 204, "No Content", null, token).ConfigureAwait(false);
                return;
            }

            string provided = null;
            if (headers.TryGetValue("X-LettList-Token", out var headerToken) && !string.IsNullOrWhiteSpace(headerToken))
            {
                provided = headerToken.Trim();
            }
            else if (headers.TryGetValue("Authorization", out var auth) &&
                auth.StartsWith("Bearer ", StringComparison.OrdinalIgnoreCase))
            {
                provided = auth.Substring(7).Trim();
            }

            var expected = getToken?.Invoke();
            if (!SameToken(expected, provided))
            {
                await WriteResponseAsync(stream, 401, "Unauthorized",
                    "{\"ok\":false,\"error\":\"unauthorized\"}", token).ConfigureAwait(false);
                return;
            }

            if (method == "GET" && string.Equals(path, "/v1/tracker/ping", StringComparison.Ordinal))
            {
                var status = getStatus?.Invoke() ?? new { ok = true };
                await WriteJsonAsync(stream, 200, "OK", status, token).ConfigureAwait(false);
                return;
            }

            if (method == "POST" && string.Equals(path, "/v1/tracker/heartbeat", StringComparison.Ordinal))
            {
                var bodyText = Encoding.UTF8.GetString(bodyBytes);
                var ev = ParseEvent(bodyText);
                if (ev == null)
                {
                    await WriteResponseAsync(stream, 400, "Bad Request",
                        "{\"ok\":false,\"error\":\"invalid_json\"}", token).ConfigureAwait(false);
                    return;
                }

                try
                {
                    var result = onEvent?.Invoke(ev) ?? new { ok = true };
                    await WriteJsonAsync(stream, 200, "OK", result, token).ConfigureAwait(false);
                }
                catch
                {
                    await WriteResponseAsync(stream, 500, "Internal Server Error",
                        "{\"ok\":false,\"error\":\"internal_error\"}", token).ConfigureAwait(false);
                }
                return;
            }

            await WriteResponseAsync(stream, 404, "Not Found",
                "{\"ok\":false,\"error\":\"not_found\"}", token).ConfigureAwait(false);
        }

        private static int FindHeaderEnd(byte[] data, int length)
        {
            for (int i = 0; i <= length - 4; i++)
            {
                if (data[i] == '\r' && data[i + 1] == '\n' && data[i + 2] == '\r' && data[i + 3] == '\n')
                    return i;
            }
            return -1;
        }

        private static Task WriteJsonAsync(NetworkStream stream, int code, string reason, object payload, CancellationToken token)
        {
            var serializer = new JavaScriptSerializer { MaxJsonLength = MaxBodyBytes * 4 };
            return WriteResponseAsync(stream, code, reason, serializer.Serialize(payload), token);
        }

        private static async Task WriteResponseAsync(NetworkStream stream, int code, string reason, string jsonBody, CancellationToken token)
        {
            var bodyBytes = jsonBody == null ? Array.Empty<byte>() : Encoding.UTF8.GetBytes(jsonBody);
            var sb = new StringBuilder();
            sb.Append("HTTP/1.1 ").Append(code).Append(' ').Append(reason).Append("\r\n");
            sb.Append("Access-Control-Allow-Origin: *\r\n");
            sb.Append("Access-Control-Allow-Headers: Content-Type, X-LettList-Token, Authorization\r\n");
            sb.Append("Access-Control-Allow-Methods: GET, POST, OPTIONS\r\n");
            sb.Append("Access-Control-Allow-Private-Network: true\r\n");
            if (jsonBody != null)
                sb.Append("Content-Type: application/json; charset=utf-8\r\n");
            sb.Append("Content-Length: ").Append(bodyBytes.Length).Append("\r\n");
            sb.Append("Connection: close\r\n");
            sb.Append("\r\n");
            var headerBytes = Encoding.ASCII.GetBytes(sb.ToString());
            await stream.WriteAsync(headerBytes, 0, headerBytes.Length, token).ConfigureAwait(false);
            if (bodyBytes.Length > 0)
                await stream.WriteAsync(bodyBytes, 0, bodyBytes.Length, token).ConfigureAwait(false);
            await stream.FlushAsync(token).ConfigureAwait(false);
        }

        private static TrackerEvent ParseEvent(string jsonText)
        {
            if (string.IsNullOrWhiteSpace(jsonText)) return null;
            Dictionary<string, object> dict;
            try
            {
                var serializer = new JavaScriptSerializer { MaxJsonLength = MaxBodyBytes * 2 };
                dict = serializer.Deserialize<Dictionary<string, object>>(jsonText);
            }
            catch (Exception ex) when (ex is ArgumentException || ex is InvalidOperationException)
            {
                return null;
            }
            if (dict == null) return null;

            var evName = ReadString(dict, "event");
            var kind = ReadString(dict, "kind");
            var type = ReadString(dict, "type");
            return new TrackerEvent
            {
                pageUrl = ReadString(dict, "pageUrl"),
                frameUrl = ReadString(dict, "frameUrl"),
                pageTitle = ReadString(dict, "pageTitle"),
                season = ReadNullableInt(dict, "season"),
                episode = ReadNullableInt(dict, "episode"),
                deltaSeconds = ReadDouble(dict, "deltaSeconds"),
                currentTime = ReadDouble(dict, "currentTime"),
                duration = ReadDouble(dict, "duration"),
                ended = ReadBool(dict, "ended"),
                @event = evName ?? kind ?? type,
                kind = kind ?? evName ?? type,
                type = type ?? evName ?? kind
            };
        }

        private static string ReadString(Dictionary<string, object> dict, string key) =>
            dict.TryGetValue(key, out var raw) && raw is string s ? s : null;

        private static int? ReadNullableInt(Dictionary<string, object> dict, string key)
        {
            if (!dict.TryGetValue(key, out var raw) || raw == null) return null;
            if (raw is int i) return i;
            if (raw is long l && l >= int.MinValue && l <= int.MaxValue) return (int)l;
            if (raw is decimal m && m >= int.MinValue && m <= int.MaxValue) return (int)Math.Round(m);
            if (raw is double d && !double.IsNaN(d) && !double.IsInfinity(d) && d >= int.MinValue && d <= int.MaxValue)
                return (int)Math.Round(d);
            if (raw is string s && int.TryParse(s.Trim(), NumberStyles.Integer, CultureInfo.InvariantCulture, out var parsed))
                return parsed;
            return null;
        }

        private static double ReadDouble(Dictionary<string, object> dict, string key)
        {
            if (!dict.TryGetValue(key, out var raw) || raw == null) return 0;
            if (raw is double d) return double.IsNaN(d) || double.IsInfinity(d) ? 0 : d;
            if (raw is int i) return i;
            if (raw is long l) return l;
            if (raw is decimal m) return (double)m;
            if (raw is float f) return float.IsNaN(f) || float.IsInfinity(f) ? 0 : f;
            if (raw is string s && double.TryParse(s.Trim(), NumberStyles.Float, CultureInfo.InvariantCulture, out var parsed) &&
                !double.IsNaN(parsed) && !double.IsInfinity(parsed))
                return parsed;
            return 0;
        }

        private static bool ReadBool(Dictionary<string, object> dict, string key)
        {
            if (!dict.TryGetValue(key, out var raw) || raw == null) return false;
            if (raw is bool b) return b;
            if (raw is string s && bool.TryParse(s.Trim(), out var parsed)) return parsed;
            return false;
        }
    }
}
