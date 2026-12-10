using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Runtime.InteropServices;
using System.Text.RegularExpressions;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using System.Web.Script.Serialization;
using QRCoder;
using static LettList.Ui;

namespace LettList
{
    public partial class MainWindow
    {
        private static readonly HttpClient QrBridgeClient = new HttpClient(new HttpClientHandler { AllowAutoRedirect = false })
        { Timeout = TimeSpan.FromSeconds(8), MaxResponseContentBufferSize = 4096 };
        private bool creatingBridgeQr;

        private async void ShowBridgeQr()
        {
            if (creatingBridgeQr) return;
            var settings = library.Bridge;
            var server = new[] { settings?.RemoteAddress, settings?.Address }
                .Select(ParseQrBridgeAddress).FirstOrDefault(uri => uri != null);
            if (server == null || string.IsNullOrWhiteSpace(settings?.Key))
            {
                Message("Укажите в настройках моста адрес, доступный телефону, и ключ.", true);
                return;
            }

            creatingBridgeQr = true;
            try
            {
                using var request = new HttpRequestMessage(HttpMethod.Post,
                    server.AbsoluteUri.TrimEnd('/') + "/v1/pair/qr");
                request.Headers.Authorization = new System.Net.Http.Headers.AuthenticationHeaderValue("Bearer", settings.Key.Trim());
                using var response = await QrBridgeClient.SendAsync(request);
                if (response.StatusCode == HttpStatusCode.NotFound || response.StatusCode == HttpStatusCode.MethodNotAllowed)
                    throw new InvalidOperationException("На сервере нужен Python-мост LettList с поддержкой QR.");
                if (response.StatusCode == HttpStatusCode.Unauthorized)
                    throw new InvalidOperationException("Мост отклонил ключ подключения.");
                response.EnsureSuccessStatusCode();
                var offer = new JavaScriptSerializer().Deserialize<BridgeQrOffer>(await response.Content.ReadAsStringAsync());
                if (offer == null || !Regex.IsMatch(offer.token ?? "", @"\A[A-Za-z0-9_-]{43}\z") ||
                    offer.expiresIn <= 0 || offer.expiresIn > 300)
                    throw new InvalidOperationException("Мост вернул некорректный QR-код.");
                if (library.Bridge != settings) return;

                var link = "lettlist://pair?server=" + Uri.EscapeDataString(server.AbsoluteUri.TrimEnd('/')) +
                    "&token=" + Uri.EscapeDataString(offer.token);
                DisplayPairQr(link, server.Authority, TimeSpan.FromSeconds(offer.expiresIn),
                    "На телефоне откройте «Мост LettList» → «Сканировать QR-код».");
            }
            catch (Exception ex) when (ex is HttpRequestException || ex is OperationCanceledException ||
                ex is InvalidOperationException || ex is ArgumentException)
            {
                Message(ex is InvalidOperationException ? ex.Message : "Не удалось создать QR-код. Проверьте адрес моста.", true);
            }
            finally { creatingBridgeQr = false; }
        }

        private static Uri ParseQrBridgeAddress(string value)
        {
            var uri = Links.Parse(value);
            if (uri == null || uri.IsLoopback || uri.UserInfo.Length != 0 || uri.Query.Length != 0 || uri.Fragment.Length != 0)
                return null;
            if (uri.Scheme == "https") return uri;
            if (uri.Host.EndsWith(".local", StringComparison.OrdinalIgnoreCase)) return uri;
            if (!IPAddress.TryParse(uri.Host, out var address)) return null;
            var bytes = address.GetAddressBytes();
            return bytes.Length == 4 && (bytes[0] == 10 || bytes[0] == 192 && bytes[1] == 168 ||
                bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31) ? uri : null;
        }

        private void DisplayPairQr(string link, string labelText, TimeSpan lifetime, string instructions)
        {
            var elapsed = Stopwatch.StartNew();
            var dialog = Dialog("Подключить телефон по QR", 430, 500, out var panel);
            panel.Children.Add(Text(instructions, 14, "Dim", wrap: true));
            var qr = new Image
            {
                Source = BridgeQrImage(link), Width = 224, Height = 224,
                HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(0, 12, 0, 8)
            };
            RenderOptions.SetBitmapScalingMode(qr, BitmapScalingMode.NearestNeighbor);
            AutomationName(qr, "Одноразовый QR-код подключения");
            panel.Children.Add(qr);
            var label = Text(labelText, 14, "Ink", wrap: true);
            label.TextAlignment = TextAlignment.Center;
            panel.Children.Add(label);
            var countdown = Text("", 13, "Dim");
            countdown.HorizontalAlignment = HorizontalAlignment.Center;
            panel.Children.Add(countdown);
            var copy = Button("Скопировать ссылку", () =>
            {
                if (elapsed.Elapsed >= lifetime) return;
                try { Clipboard.SetText(link); }
                catch (ExternalException) { Message("Не удалось скопировать ссылку.", true); }
            }, "link");
            var done = Button("Готово", dialog.Close, background: null);
            var actions = Row(copy, done);
            actions.HorizontalAlignment = HorizontalAlignment.Right;
            actions.Margin = new Thickness(0, 12, 0, 0);
            panel.Children.Add(actions);
            var timer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1) };
            timer.Tick += (_, __) => UpdateTime();
            dialog.Closed += (_, __) => timer.Stop();
            UpdateTime();
            timer.Start();
            dialog.ShowDialog();

            void UpdateTime()
            {
                var seconds = (int)Math.Ceiling((lifetime - elapsed.Elapsed).TotalSeconds);
                if (seconds > 0)
                {
                    countdown.Text = $"Действует {seconds / 60}:{seconds % 60:00} · один вход";
                    return;
                }
                timer.Stop();
                qr.Source = null;
                copy.IsEnabled = false;
                countdown.Text = "Код истёк. Откройте окно заново.";
            }
        }

        private static ImageSource BridgeQrImage(string link)
        {
            using var generator = new QRCodeGenerator();
            using var matrix = generator.CreateQrCode(link, QRCodeGenerator.ECCLevel.M);
            using var renderer = new PngByteQRCode(matrix);
            using var bytes = new MemoryStream(renderer.GetGraphic(6));
            var image = new BitmapImage();
            image.BeginInit();
            image.CacheOption = BitmapCacheOption.OnLoad;
            image.StreamSource = bytes;
            image.EndInit();
            image.Freeze();
            return image;
        }

        private sealed class BridgeQrOffer
        {
            public string token { get; set; }
            public int expiresIn { get; set; }
        }
    }
}
