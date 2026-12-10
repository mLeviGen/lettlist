using System;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Net.Http;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows;
using System.Windows.Controls;
using static LettList.Ui;

namespace LettList
{
    public partial class MainWindow
    {
        private const string UpdateRepository = "mLeviGen/lettlist";
        private const string WindowsAsset = "LettList.exe";
        private static readonly HttpClient UpdateClient = CreateUpdateClient();
        private bool checkingVersion;

        private sealed class ReleaseInfo
        {
            public string tag_name { get; set; }
            public bool draft { get; set; }
            public bool prerelease { get; set; }
            public ReleaseAsset[] assets { get; set; }
        }

        private sealed class ReleaseAsset
        {
            public string name { get; set; }
            public string digest { get; set; }
            public long size { get; set; }
        }

        private static HttpClient CreateUpdateClient()
        {
            var client = new HttpClient(new HttpClientHandler { AllowAutoRedirect = false })
            {
                Timeout = TimeSpan.FromSeconds(20)
            };
            client.DefaultRequestHeaders.UserAgent.ParseAdd("LettList/1.0");
            return client;
        }

        private async void CheckVersion()
        {
            if (checkingVersion) return;
            checkingVersion = true;
            Message("Проверяю обновления…");
            try
            {
                var json = await UpdateClient.GetStringAsync($"https://api.github.com/repos/{UpdateRepository}/releases/latest");
                var release = new JavaScriptSerializer().Deserialize<ReleaseInfo>(json);
                if (release == null || release.draft || release.prerelease ||
                    !Version.TryParse(release.tag_name?.TrimStart('v'), out var version) ||
                    version.Build < 0 || version.Revision >= 0)
                    throw new InvalidDataException("Сервер вернул некорректную версию.");

                if (version <= Installed)
                {
                    Message($"Установлена последняя версия · v{Installed}");
                    return;
                }

                var asset = release.assets?.FirstOrDefault(candidate => candidate.name == WindowsAsset);
                if (asset == null || asset.size <= 0 || asset.size > 100 * 1024 * 1024 ||
                    !Regex.IsMatch(asset.digest ?? "", @"\Asha256:[0-9a-fA-F]{64}\z"))
                    throw new InvalidDataException("В релизе отсутствует проверяемая Windows-сборка.");

                await ShowWindowsUpdate(version, asset);
            }
            catch (Exception ex) when (ex is HttpRequestException || ex is OperationCanceledException ||
                ex is InvalidOperationException || ex is ArgumentException || ex is InvalidDataException)
            {
                Message(ex is InvalidDataException ? ex.Message : "Не удалось проверить обновления.", true);
            }
            finally { checkingVersion = false; }
        }

        private async Task ShowWindowsUpdate(Version version, ReleaseAsset asset)
        {
            var window = Dialog("Обновление LettList", 450, 300, out var panel);
            panel.Children.Add(Text($"Доступна версия {version}", 16));
            var progress = new ProgressBar
            {
                Height = 6, Margin = new Thickness(0, 12, 0, 6), Minimum = 0, Maximum = asset.size,
                Visibility = Visibility.Collapsed
            };
            panel.Children.Add(progress);
            var feedback = FormError(panel);
            using var cancel = new CancellationTokenSource();
            bool handingOff = false;
            Task installation = Task.CompletedTask;
            window.Closed += (_, __) => { if (!handingOff) cancel.Cancel(); };
            Button install = null;
            install = Button("Обновить и перезапустить", () => installation = Install(),
                background: "Accent", color: "DarkInk");
            DialogActions(panel, window, install);
            window.ShowDialog();
            await installation;

            async Task Install()
            {
                install.IsEnabled = false;
                progress.Value = 0;
                progress.Visibility = Visibility.Visible;
                feedback.Text = "";
                string staged = null;
                try
                {
                    using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancel.Token);
                    timeout.CancelAfter(TimeSpan.FromMinutes(5));
                    using var current = Process.GetCurrentProcess();
                    var target = current.MainModule.FileName;
                    staged = Path.Combine(Path.GetDirectoryName(target), $"LettList-update-{Guid.NewGuid():N}.tmp");
                    await DownloadWindowsUpdate(version, asset, staged, value => progress.Value = value, timeout.Token);
                    cancel.Token.ThrowIfCancellationRequested();
                    handingOff = true;
                    if (((App)Application.Current).ExitLettList(this,
                        () => StartUpdateInstaller(current, target, staged, asset.digest.Substring(7))))
                        staged = null;
                    else
                        feedback.Text = "Сохраните изменения и повторите обновление.";
                }
                catch (Exception ex) when (ex is HttpRequestException || ex is IOException || ex is InvalidDataException ||
                    ex is UnauthorizedAccessException || ex is OperationCanceledException ||
                    ex is InvalidOperationException || ex is Win32Exception)
                {
                    if (!cancel.IsCancellationRequested)
                        feedback.Text = ex is InvalidDataException ? ex.Message : "Не удалось установить обновление. Попробуйте ещё раз.";
                }
                finally
                {
                    if (staged != null)
                    {
                        try { File.Delete(staged); }
                        catch (IOException) { }
                        catch (UnauthorizedAccessException) { }
                    }
                    handingOff = false;
                    install.IsEnabled = true;
                }
            }
        }

        private static async Task DownloadWindowsUpdate(Version version, ReleaseAsset asset, string staged,
            Action<long> report, CancellationToken token)
        {
            var url = new Uri($"https://github.com/{UpdateRepository}/releases/download/v{version}/{WindowsAsset}");
            for (int attempt = 0; attempt < 4; attempt++)
            {
                using var response = await UpdateClient.GetAsync(url, HttpCompletionOption.ResponseHeadersRead, token);
                if ((int)response.StatusCode >= 300 && (int)response.StatusCode < 400)
                {
                    var next = response.Headers.Location;
                    if (next == null || !next.IsAbsoluteUri || next.Scheme != Uri.UriSchemeHttps ||
                        !next.IsDefaultPort || next.UserInfo.Length != 0 ||
                        (next.Host != "release-assets.githubusercontent.com" && next.Host != "objects.githubusercontent.com"))
                        throw new InvalidDataException("Ссылка на скачивание не прошла проверку.");
                    url = next;
                    continue;
                }

                response.EnsureSuccessStatusCode();
                if (response.Content.Headers.ContentLength is long length && length != asset.size)
                    throw new InvalidDataException("Загружен файл неверного размера.");
                using (var input = await response.Content.ReadAsStreamAsync())
                using (var output = new FileStream(staged, FileMode.CreateNew, FileAccess.Write, FileShare.None, 64 * 1024, true))
                {
                    var buffer = new byte[64 * 1024];
                    long total = 0;
                    int count;
                    while ((count = await input.ReadAsync(buffer, 0, buffer.Length, token)) != 0)
                    {
                        total += count;
                        if (total > asset.size) throw new InvalidDataException("Загружен файл неверного размера.");
                        await output.WriteAsync(buffer, 0, count, token);
                        report(total);
                    }
                    if (total != asset.size) throw new InvalidDataException("Файл скачался не полностью.");
                }

                using var hash = SHA256.Create();
                using var file = File.OpenRead(staged);
                var actual = BitConverter.ToString(hash.ComputeHash(file)).Replace("-", "");
                var expected = asset.digest.Substring(7);
                if (!actual.Equals(expected, StringComparison.OrdinalIgnoreCase) ||
                    FileVersionInfo.GetVersionInfo(staged).FileVersion != $"{version}.0")
                    throw new InvalidDataException("Файл обновления не прошёл проверку.");
                return;
            }
            throw new InvalidDataException("Слишком много перенаправлений при скачивании.");
        }

        private static void StartUpdateInstaller(Process current, string target, string staged, string digest)
        {
            var shell = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe");
            var encoded = Convert.ToBase64String(Encoding.Unicode.GetBytes(InstallUpdateScript));
            var start = new ProcessStartInfo(shell, "-NoProfile -NonInteractive -EncodedCommand " + encoded)
            {
                UseShellExecute = false, CreateNoWindow = true
            };
            start.EnvironmentVariables["LETTLIST_UPDATE_PID"] = current.Id.ToString();
            start.EnvironmentVariables["LETTLIST_UPDATE_TARGET"] = target;
            start.EnvironmentVariables["LETTLIST_UPDATE_STAGED"] = staged;
            start.EnvironmentVariables["LETTLIST_UPDATE_SHA256"] = digest;
            var args = Environment.GetCommandLineArgs();
            int dataIndex = Array.IndexOf(args, "--data");
            start.EnvironmentVariables["LETTLIST_UPDATE_ARGUMENTS"] = dataIndex >= 0 && dataIndex + 1 < args.Length
                ? "--data " + QuoteUpdateArgument(Path.GetFullPath(args[dataIndex + 1])) : "";
            using var installer = Process.Start(start) ?? throw new InvalidOperationException();
        }

        private static string QuoteUpdateArgument(string path)
        {
            var trimmed = path.TrimEnd('\\');
            return "\"" + trimmed + new string('\\', 2 * (path.Length - trimmed.Length)) + "\"";
        }

        private const string InstallUpdateScript = """
            $ErrorActionPreference = 'Stop'
            $target = $env:LETTLIST_UPDATE_TARGET
            $staged = $env:LETTLIST_UPDATE_STAGED
            $backup = $staged + '.bak'
            $replaced = $false
            function Start-LettList {
                $info = New-Object Diagnostics.ProcessStartInfo
                $info.FileName = $target
                $info.Arguments = $env:LETTLIST_UPDATE_ARGUMENTS
                $info.WorkingDirectory = [IO.Path]::GetDirectoryName($target)
                $info.UseShellExecute = $false
                [Diagnostics.Process]::Start($info)
            }
            try {
                $parent = Get-Process -Id ([int]$env:LETTLIST_UPDATE_PID) -ErrorAction SilentlyContinue
                if ($parent -and -not $parent.WaitForExit(30000)) { throw 'LettList is still running.' }
                if ((Get-FileHash -LiteralPath $staged).Hash -ne $env:LETTLIST_UPDATE_SHA256) { throw 'Invalid update hash.' }
                [IO.File]::Replace($staged, $target, $backup)
                $replaced = $true
                $app = Start-LettList
                if (-not $app -or $app.WaitForExit(2000)) { throw 'LettList did not start.' }
                Remove-Item -LiteralPath $backup -ErrorAction SilentlyContinue
            } catch {
                if ($replaced) { [IO.File]::Replace($backup, $target, $null) }
                if (-not ($parent -and -not $parent.HasExited)) { $null = Start-LettList }
                Add-Type -AssemblyName System.Windows.Forms
                [void][Windows.Forms.MessageBox]::Show('Не удалось установить обновление.', 'LettList')
            } finally {
                Remove-Item -LiteralPath $staged -ErrorAction SilentlyContinue
            }
            """;
    }
}
