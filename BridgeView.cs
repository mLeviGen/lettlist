using System;
using System.Linq;
using System.Net.Http;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Shapes;
using System.Windows.Threading;
using static LettList.Ui;

namespace LettList
{
    public partial class MainWindow
    {
        private readonly DispatcherTimer bridgePoll = new DispatcherTimer { Interval = TimeSpan.FromSeconds(45) };
        private readonly DispatcherTimer bridgeDebounce = new DispatcherTimer { Interval = TimeSpan.FromSeconds(2) };
        private bool bridgeBusy;
        private string bridgeTag;
        private BridgeSettings bridgeTagSettings;

        private void StartBridge()
        {
            bridgePoll.Tick += (_, __) => SyncBridge();
            bridgeDebounce.Tick += (_, __) => { bridgeDebounce.Stop(); SyncBridge(); };
            Loaded += (_, __) => SyncBridge();
            Activated += (_, __) => ScheduleBridge();
            bridgePoll.Start();
        }

        private void ScheduleBridge()
        {
            if (!BridgeSync.HasEndpoint(library.Bridge) || string.IsNullOrEmpty(library.Bridge?.Key)) return;
            bridgeDebounce.Stop();
            bridgeDebounce.Start();
        }

        private bool CanApplyBridge() =>
            !Application.Current.Windows.OfType<Window>().Any(w => w != this && w.IsVisible);

        private async void SyncBridge(bool report = false)
        {
            var settings = library.Bridge;
            if (!BridgeSync.HasEndpoint(settings) || string.IsNullOrEmpty(settings?.Key))
            {
                if (report) BridgeDialog();
                return;
            }
            if (bridgeBusy)
            {
                if (report) Message("Синхронизация уже идёт.");
                return;
            }
            if (!CanApplyBridge()) return;

            settings.DeviceId = CurrentProfile.DeviceId;
            bridgeBusy = true;
            if (report) Message("Связываюсь с мостом…");
            try
            {
                for (int attempt = 0; attempt < 4; attempt++)
                {
                    var cached = bridgeTagSettings == settings &&
                        BridgeSync.Same(settings.Baseline, BridgeSync.Capture(library)) ? bridgeTag : null;
                    var (remote, tag) = await BridgeSync.Get(settings, cached);
                    if (settings != library.Bridge || !CanApplyBridge()) return;
                    var sent = BridgeSync.Capture(library);
                    if (remote == null)
                    {
                        if (!BridgeSync.Same(settings.Baseline, sent)) ScheduleBridge();
                        if (SavePending() && report)
                        {
                            var where = string.IsNullOrEmpty(BridgeSync.LastConnectedLabel) ? "" : $" · {BridgeSync.LastConnectedLabel}";
                            Message($"Список уже синхронизирован{where}.");
                        }
                        return;
                    }
                    var upload = BridgeSync.Merge(settings.Baseline, sent, remote);
                    BridgeSync.SeedProfile(library.Profile, upload);
                    var agreed = BridgeSync.Normalize(upload);
                    bool published = !BridgeSync.Same(upload, remote);
                    if (published && !await BridgeSync.Put(settings, tag, upload)) continue;
                    if (settings != library.Bridge || !CanApplyBridge()) return;

                    var now = BridgeSync.Capture(library);
                    var combined = BridgeSync.Merge(sent, now, agreed);
                    bool changed = !BridgeSync.Same(now, combined);
                    if (changed)
                    {
                        var id = selected?.Id;
                        var episode = current?.Key;
                        BridgeSync.Apply(library, combined);
                        selected = library.Titles.FirstOrDefault(t => t.Id == id);
                        if (page == "detail")
                        {
                            if (selected == null) page = "queue";
                            else current = selected.Episodes.Find(e => e.Key == episode) ?? selected.Next;
                        }
                    }

                    if (changed || !BridgeSync.Same(settings.Baseline, agreed))
                    {
                        settings.Baseline = agreed;
                        dirty = true;
                    }
                    bridgeTagSettings = settings;
                    bridgeTag = published ? null : tag;
                    var saved = SavePending();
                    if (changed && IsVisible) Render(false);
                    if (!BridgeSync.Same(combined, agreed)) ScheduleBridge();
                    if (report && saved)
                    {
                        var where = string.IsNullOrEmpty(BridgeSync.LastConnectedLabel) ? "" : $" · {BridgeSync.LastConnectedLabel}";
                        Message($"Список синхронизирован{where}.");
                    }
                    return;
                }
                if (report) Message("Другое устройство ещё сохраняет изменения. Попробуйте чуть позже.", true);
            }
            catch (Exception ex) when (ex is HttpRequestException || ex is OperationCanceledException ||
                ex is InvalidOperationException || ex is ArgumentException || ex is FormatException)
            {
                if (report) Message(ex is InvalidOperationException ? ex.Message : "Мост недоступен. Изменения сохранены здесь.", true);
            }
            finally
            {
                bridgeBusy = false;
                if (settings != library.Bridge) ScheduleBridge();
            }
        }

        private void BridgeDialog()
        {
            var dialog = Dialog("Мост LettList", 580, 680, out var panel);
            var closed = false;
            dialog.Closed += (_, __) => closed = true;

            var configured = BridgeSync.HasEndpoint(library.Bridge) && !string.IsNullOrEmpty(library.Bridge?.Key);
            var hasSavedData = configured ||
                !string.IsNullOrWhiteSpace(library.Bridge?.Address) ||
                !string.IsNullOrWhiteSpace(library.Bridge?.RemoteAddress);

            var statusDot = new Ellipse
            {
                Width = 8,
                Height = 8,
                VerticalAlignment = VerticalAlignment.Center,
                Margin = new Thickness(0, 0, 8, 0),
                Fill = Brush(configured && !string.IsNullOrEmpty(BridgeSync.LastConnectedLabel) ? "Accent" : "Quiet")
            };
            var initialStatus = configured
                ? (!string.IsNullOrEmpty(BridgeSync.LastConnectedLabel)
                    ? "На связи · " + BridgeSync.LastConnectedLabel
                    : "Проверка связи…")
                : "Не подключено";
            var statusText = Text(initialStatus, 13, configured && !string.IsNullOrEmpty(BridgeSync.LastConnectedLabel) ? "Ink" : "Dim", true);
            var statusPill = new Border
            {
                Child = Row(statusDot, statusText),
                CornerRadius = new CornerRadius(14),
                Background = Brush("Surface"),
                BorderBrush = Brush("Edge"),
                BorderThickness = new Thickness(1),
                Padding = new Thickness(12, 6, 12, 6),
                HorizontalAlignment = HorizontalAlignment.Left,
                Margin = new Thickness(0, 0, 0, 10)
            };
            panel.Children.Add(statusPill);

            var intro = Text(
                "Укажите домашний и удалённый адреса — приложение само переключится на доступный. Можно вставить ссылку или подключиться по 6-значному коду.",
                13, "Dim", wrap: true);
            intro.Margin = new Thickness(0, 0, 0, 4);
            panel.Children.Add(intro);

            var localAddress = Field(panel, "Дома (локальная сеть)", library.Bridge?.Address ?? "", 512);
            localAddress.ToolTip = "Например: http://192.168.1.10:4535";

            var remoteAddress = Field(panel, "Вне дома (Tailscale / сервер)", library.Bridge?.RemoteAddress ?? "", 512);
            remoteAddress.ToolTip = "Например: http://100.104.16.70:4535";

            var secret = new PasswordBox
            {
                Style = (Style)Application.Current.FindResource("SecretInput"),
                Password = library.Bridge?.Key ?? "",
                MaxLength = 512,
                Margin = new Thickness(0, 0, 0, 10)
            };
            AutomationName(secret, "Ключ моста");
            var caption = Text("Ключ моста", 12, "Dim", true);
            caption.Margin = new Thickness(0, 3, 0, 5);
            panel.Children.Add(caption);
            panel.Children.Add(secret);

            var feedback = FormError(panel);

            void ShowFeedback(string text, bool isError = false)
            {
                feedback.Text = text ?? "";
                feedback.Foreground = Brush(isError ? "Error" : "Ink");
            }

            BridgeSettings CurrentFormSettings()
            {
                var local = localAddress.Text.Trim().TrimEnd('/');
                var remote = remoteAddress.Text.Trim().TrimEnd('/');
                var key = secret.Password.Trim();
                return new BridgeSettings
                {
                    Address = local.Length > 0 ? local : null,
                    RemoteAddress = remote.Length > 0 ? remote : null,
                    Key = key
                };
            }

            var quickRow = new WrapPanel { Margin = new Thickness(0, 4, 0, 6) };

            var pasteButton = Button("Вставить ссылку", () =>
            {
                string clip;
                try
                {
                    clip = Clipboard.GetText();
                }
                catch (ExternalException ex)
                {
                    ShowFeedback("Не удалось прочитать буфер обмена: " + ex.Message, true);
                    return;
                }
                if (!BridgeSync.TryParseLink(clip, out var parsedLocal, out var parsedRemote, out var parsedKey))
                {
                    ShowFeedback("В буфере нет ссылки lettlist://bridge или вывода моста.", true);
                    return;
                }
                if (!string.IsNullOrEmpty(parsedLocal)) localAddress.Text = parsedLocal;
                if (!string.IsNullOrEmpty(parsedRemote)) remoteAddress.Text = parsedRemote;
                if (!string.IsNullOrEmpty(parsedKey)) secret.Password = parsedKey;
                ShowFeedback("Настройки моста вставлены из буфера.");
            });
            pasteButton.Margin = new Thickness(0, 0, 8, 8);
            quickRow.Children.Add(pasteButton);

            var redeemButton = Button("Подключить по коду", () =>
            {
                var suggested = localAddress.Text.Trim();
                if (string.IsNullOrEmpty(suggested)) suggested = remoteAddress.Text.Trim();
                RedeemPairCodeDialog(dialog, suggested, (redeemedKey, redeemedLocal, redeemedRemote) =>
                {
                    if (!string.IsNullOrEmpty(redeemedLocal)) localAddress.Text = redeemedLocal;
                    if (!string.IsNullOrEmpty(redeemedRemote)) remoteAddress.Text = redeemedRemote;
                    if (!string.IsNullOrEmpty(redeemedKey)) secret.Password = redeemedKey;
                    ShowFeedback("Ключ и адреса получены по коду. Нажмите «Проверить и сохранить».");
                });
            });
            redeemButton.Margin = new Thickness(0, 0, 8, 8);
            quickRow.Children.Add(redeemButton);

            if (configured)
            {
                System.Windows.Controls.Button codeButton = null;
                codeButton = Button("Код для телефона (6 цифр)", async () =>
                {
                    var target = CurrentFormSettings();
                    if (!BridgeSync.HasEndpoint(target) || string.IsNullOrWhiteSpace(target.Key))
                        target = library.Bridge;
                    codeButton.IsEnabled = false;
                    ShowFeedback("Создаю одноразовый код…");
                    try
                    {
                        var (code, expiresIn) = await BridgeSync.CreatePairCode(target);
                        if (closed) return;
                        ShowFeedback("");
                        if (!string.IsNullOrEmpty(BridgeSync.LastConnectedLabel))
                        {
                            statusDot.Fill = Brush("Accent");
                            statusText.Text = "На связи · " + BridgeSync.LastConnectedLabel;
                            statusText.Foreground = Brush("Ink");
                        }
                        ShowPairCodeDialog(dialog, code, expiresIn, target);
                    }
                    catch (Exception ex) when (ex is HttpRequestException || ex is OperationCanceledException ||
                        ex is InvalidOperationException || ex is ArgumentException || ex is FormatException)
                    {
                        if (closed) return;
                        ShowFeedback(ex is InvalidOperationException ? ex.Message : "Не удалось получить код: мост недоступен.", true);
                    }
                    finally
                    {
                        if (!closed) codeButton.IsEnabled = true;
                    }
                });
                codeButton.Margin = new Thickness(0, 0, 8, 8);
                quickRow.Children.Add(codeButton);

                var copyLinkButton = Button("Скопировать ссылку", () =>
                {
                    var target = CurrentFormSettings();
                    if (!BridgeSync.HasEndpoint(target) || string.IsNullOrWhiteSpace(target.Key))
                        target = library.Bridge;
                    try
                    {
                        Clipboard.SetText(BridgeSync.ExportLink(target));
                        ShowFeedback("Ссылка подключения скопирована.");
                        Message("Ссылка моста скопирована.");
                    }
                    catch (ExternalException ex)
                    {
                        ShowFeedback("Не удалось скопировать ссылку: " + ex.Message, true);
                    }
                });
                copyLinkButton.Margin = new Thickness(0, 0, 8, 8);
                quickRow.Children.Add(copyLinkButton);
            }

            panel.Children.Add(quickRow);

            var apply = Button("Проверить и сохранить", () =>
            {
                var local = localAddress.Text.Trim().TrimEnd('/');
                var remote = remoteAddress.Text.Trim().TrimEnd('/');
                var key = secret.Password.Trim();

                if (local.Length > 0 && BridgeSync.Endpoint(local) == null)
                {
                    ShowFeedback("Укажите корректный домашний адрес HTTP(S).", true);
                    return;
                }
                if (remote.Length > 0 && BridgeSync.Endpoint(remote) == null)
                {
                    ShowFeedback("Укажите корректный удалённый адрес HTTP(S).", true);
                    return;
                }
                if (local.Length == 0 && remote.Length == 0)
                {
                    ShowFeedback("Укажите хотя бы один адрес моста (Дома или Вне дома).", true);
                    return;
                }
                if (key.Length < 24 || key.Any(c => c < 33 || c > 126))
                {
                    ShowFeedback("Укажите ключ моста (от 24 символов без пробелов).", true);
                    return;
                }

                var previous = library.Bridge;
                var prevLocal = previous?.Address?.Trim().TrimEnd('/') ?? "";
                var prevRemote = previous?.RemoteAddress?.Trim().TrimEnd('/') ?? "";
                var sameKey = string.Equals(previous?.Key, key, StringComparison.Ordinal);
                var sameAddresses = string.Equals(prevLocal, local, StringComparison.OrdinalIgnoreCase) &&
                    string.Equals(prevRemote, remote, StringComparison.OrdinalIgnoreCase);

                if (previous == null || !sameKey || !sameAddresses)
                {
                    var updated = new BridgeSettings
                    {
                        Address = local.Length > 0 ? local : null,
                        RemoteAddress = remote.Length > 0 ? remote : null,
                        Key = key
                    };
                    if (previous != null && sameKey && previous.Baseline != null && SharesBridgeEndpoint(previous, updated))
                        updated.Baseline = previous.Baseline;
                    library.Bridge = updated;
                    bridgeTag = null;
                    bridgeTagSettings = null;
                }

                Save();
                dialog.DialogResult = true;
                SyncBridge(true);
            }, "link", "Accent", "DarkInk");
            apply.IsDefault = true;

            if (hasSavedData)
            {
                var off = Button("Отключить мост", () =>
                {
                    library.Bridge = new BridgeSettings();
                    BridgeSync.ClearLastConnected();
                    bridgeTag = null;
                    bridgeTagSettings = null;
                    Save();
                    dialog.DialogResult = true;
                    Message("Мост отключён.");
                }, background: null, color: "Dim");
                off.HorizontalAlignment = HorizontalAlignment.Left;

                var cancel = Button("Отмена", dialog.Close, background: null);
                cancel.BorderThickness = new Thickness(0);
                cancel.Margin = new Thickness(0, 0, 8, 0);
                var rightActions = Row(cancel, apply);
                rightActions.HorizontalAlignment = HorizontalAlignment.Right;

                var footer = Split(off, rightActions);
                footer.Margin = new Thickness(0, 12, 0, 0);
                panel.Children.Add(footer);
            }
            else
            {
                DialogActions(panel, dialog, apply);
            }

            if (configured)
            {
                var pingTarget = library.Bridge;
                dialog.Loaded += async (_, __) =>
                {
                    var (ok, label, pingError) = await BridgeSync.Ping(pingTarget);
                    if (closed) return;
                    if (ok)
                    {
                        statusDot.Fill = Brush("Accent");
                        statusText.Text = "На связи · " + label;
                        statusText.Foreground = Brush("Ink");
                        statusPill.ToolTip = BridgeSync.LastConnectedAddress;
                    }
                    else
                    {
                        statusDot.Fill = Brush("Quiet");
                        statusText.Text = "Не подключено";
                        statusText.Foreground = Brush("Dim");
                        statusPill.ToolTip = pingError;
                    }
                };
            }

            if (dialog.ShowDialog() == true && page == "settings")
                Render(false, animate: false);
        }

        private static bool SharesBridgeEndpoint(BridgeSettings first, BridgeSettings second)
        {
            var firstAddresses = BridgeSync.Candidates(first).Select(c => c.Address).ToList();
            return BridgeSync.Candidates(second).Any(c =>
                firstAddresses.Any(addr => string.Equals(addr, c.Address, StringComparison.OrdinalIgnoreCase)));
        }

        private void ShowPairCodeDialog(Window owner, string code, int expiresIn, BridgeSettings settings)
        {
            var modal = Dialog("Код для телефона", 450, 340, out var panel);
            modal.Owner = owner;

            var spaced = code.Length == 6 ? code.Substring(0, 3) + " " + code.Substring(3) : code;
            var codeLabel = Text(spaced, 36, "Ink", bold: true);
            codeLabel.HorizontalAlignment = HorizontalAlignment.Center;

            var remaining = Math.Max(1, expiresIn);
            var ttlText = Text(FormatPairCountdown(remaining), 12.5, "Dim");
            ttlText.HorizontalAlignment = HorizontalAlignment.Center;
            ttlText.Margin = new Thickness(0, 6, 0, 0);

            var codeStack = new StackPanel { HorizontalAlignment = HorizontalAlignment.Center };
            codeStack.Children.Add(codeLabel);
            codeStack.Children.Add(ttlText);

            var card = Card(codeStack, 18, "Surface", new Thickness(20, 18, 20, 18), outlined: true);
            card.Margin = new Thickness(0, 4, 0, 12);
            panel.Children.Add(card);

            var hint = Text(
                "Откройте «Подключить по коду» в LettList на другом устройстве и введите адрес сервера и код.",
                13, "Dim", wrap: true);
            hint.Margin = new Thickness(0, 0, 0, 8);
            panel.Children.Add(hint);
            if (!string.IsNullOrEmpty(BridgeSync.LastConnectedAddress))
            {
                var server = Text(BridgeSync.LastConnectedAddress, 13, wrap: true);
                server.Margin = new Thickness(0, 0, 0, 8);
                panel.Children.Add(server);
            }

            var status = FormError(panel);

            var copyCode = Button("Скопировать код", () =>
            {
                try
                {
                    Clipboard.SetText(code);
                    status.Text = "Код скопирован.";
                    status.Foreground = Brush("Ink");
                }
                catch (ExternalException ex)
                {
                    status.Text = "Не удалось скопировать код: " + ex.Message;
                    status.Foreground = Brush("Error");
                }
            }, background: "Accent", color: "DarkInk");
            copyCode.Margin = new Thickness(0, 0, 8, 8);

            var copyLink = Button("Скопировать ссылку", () =>
            {
                try
                {
                    Clipboard.SetText(BridgeSync.ExportLink(settings));
                    status.Text = "Ссылка подключения скопирована.";
                    status.Foreground = Brush("Ink");
                }
                catch (ExternalException ex)
                {
                    status.Text = "Не удалось скопировать ссылку: " + ex.Message;
                    status.Foreground = Brush("Error");
                }
            });
            copyLink.Margin = new Thickness(0, 0, 8, 8);

            var buttons = new WrapPanel { Margin = new Thickness(0, 4, 0, 0) };
            buttons.Children.Add(copyCode);
            buttons.Children.Add(copyLink);
            panel.Children.Add(buttons);

            var done = Button("Готово", modal.Close, background: null);
            done.BorderThickness = new Thickness(0);
            done.IsDefault = true;
            var footer = Row(done);
            footer.HorizontalAlignment = HorizontalAlignment.Right;
            footer.Margin = new Thickness(0, 6, 0, 0);
            panel.Children.Add(footer);

            var countdown = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1) };
            countdown.Tick += (_, __) =>
            {
                remaining--;
                if (remaining <= 0)
                {
                    countdown.Stop();
                    ttlText.Text = "Код истёк · создайте новый";
                    ttlText.Foreground = Brush("Error");
                }
                else
                {
                    ttlText.Text = FormatPairCountdown(remaining);
                }
            };
            modal.Closed += (_, __) => countdown.Stop();
            countdown.Start();

            modal.ShowDialog();
        }

        private static string FormatPairCountdown(int seconds)
        {
            var span = TimeSpan.FromSeconds(Math.Max(0, seconds));
            return $"Действует {(int)span.TotalMinutes}:{span.Seconds:00} · одноразовый код";
        }

        private void RedeemPairCodeDialog(Window owner, string defaultAddress, Action<string, string, string> onRedeemed)
        {
            var modal = Dialog("Подключить по коду", 460, 360, out var panel);
            modal.Owner = owner;
            var closed = false;
            modal.Closed += (_, __) => closed = true;

            var desc = Text(
                "Введите адрес сервера моста и 6-значный код с другого устройства.",
                13, "Dim", wrap: true);
            desc.Margin = new Thickness(0, 0, 0, 4);
            panel.Children.Add(desc);

            var serverField = Field(panel, "Адрес сервера", defaultAddress ?? "", 512);
            serverField.ToolTip = "Например: http://192.168.1.10:4535 или http://100.104.16.70:4535";

            var codeField = Field(panel, "6-значный код", "", 16);
            codeField.ToolTip = "Например: 482 917";

            var error = FormError(panel);

            System.Windows.Controls.Button confirm = null;
            confirm = Button("Подключить", async () =>
            {
                var addr = serverField.Text.Trim().TrimEnd('/');
                var code = codeField.Text.Trim();
                if (BridgeSync.Endpoint(addr) == null)
                {
                    error.Text = "Укажите корректный адрес сервера HTTP(S).";
                    return;
                }
                if (code.Length == 0)
                {
                    error.Text = "Введите 6-значный код.";
                    return;
                }
                confirm.IsEnabled = false;
                error.Text = "";
                try
                {
                    var (key, local, remote) = await BridgeSync.RedeemPairCode(addr, code);
                    if (closed) return;
                    if (string.IsNullOrEmpty(local) && string.IsNullOrEmpty(remote))
                        local = addr;
                    onRedeemed(key, local, remote);
                    modal.Close();
                }
                catch (Exception ex) when (ex is HttpRequestException || ex is OperationCanceledException ||
                    ex is InvalidOperationException || ex is ArgumentException || ex is FormatException)
                {
                    if (closed) return;
                    error.Text = ex is InvalidOperationException ? ex.Message : "Не удалось подключиться к серверу моста.";
                    confirm.IsEnabled = true;
                }
            }, "link", "Accent", "DarkInk");
            confirm.IsDefault = true;

            DialogActions(panel, modal, confirm);
            modal.ShowDialog();
        }
    }
}
