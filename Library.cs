using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.IO;
using System.Linq;
using System.Web.Script.Serialization;

namespace LettList
{
    internal sealed class Library
    {
        public int Version { get; set; } = 1;
        public List<Title> Titles { get; set; } = new List<Title>();
        public List<WatchEvent> History { get; set; } = new List<WatchEvent>();
        public List<DeskTask> Tasks { get; set; } = new List<DeskTask>();
        public BridgeSettings Bridge { get; set; } = new BridgeSettings();
        public LocalProfile Profile { get; set; } = new LocalProfile();
        public string LettIdOwner { get; set; }
        public string LettIdPendingName { get; set; }
        public Dictionary<string, string> LettIdBaseline { get; set; } = new Dictionary<string, string>();
        public string ThemeId { get; set; } = "silver";
        public bool RailCentered { get; set; }
        public double? WindowWidth { get; set; }
        public double? WindowHeight { get; set; }
        public double? WindowLeft { get; set; }
        public double? WindowTop { get; set; }
        public bool WindowMaximized { get; set; }
        public bool TrackerEnabled { get; set; } = true;
        public List<string> TrackerExcludedSites { get; set; } = new List<string> { "youtube.com", "youtu.be", "youtube-nocookie.com" };
        public string TrackerToken { get; set; }
        public Dictionary<string, List<string>> CollectionOrder { get; set; } = new Dictionary<string, List<string>>();
        public Dictionary<string, List<string>> TitleOrder { get; set; } = new Dictionary<string, List<string>>();
    }

    internal sealed class LocalProfile
    {
        public string Name { get; set; } = "";
        public string Handle { get; set; } = "";
        public bool NameShared { get; set; }
        public bool HandleShared { get; set; }
        public string DeviceId { get; set; }
        public string DeviceName { get; set; } = "";
    }

    internal sealed class Title : INotifyPropertyChanged
    {
        private string poster;
        public event PropertyChangedEventHandler PropertyChanged;
        public string Id { get; set; } = Guid.NewGuid().ToString("N");
        public string Name { get; set; }
        public string Kind { get; set; } = "Сериал";
        public string Year { get; set; }
        public int CatalogId { get; set; }
        public long CatalogChecked { get; set; }
        public bool ManualEpisodes { get; set; }
        public string CatalogUrl { get; set; }
        public string Link { get; set; }
        public string SourceUrl { get; set; }
        public string Collection { get; set; }
        public string Poster
        {
            get => poster;
            set
            {
                if (poster == value) return;
                poster = value;
                PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(Poster)));
            }
        }
        public string PosterSource { get; set; }
        public long PosterChecked { get; set; }
        public string Backdrop { get; set; }
        public string Status { get; set; } = "planned";
        public bool Demo { get; set; }
        public long LastOpened { get; set; }
        public string Notes { get; set; }
        public int Rating { get; set; }
        public long SequelDate { get; set; }
        public bool SequelNotified { get; set; }
        public List<Episode> Episodes { get; set; } = new List<Episode>();
        public List<string> Watched { get; set; } = new List<string>();
        public List<WatchPart> WatchParts { get; set; } = new List<WatchPart>();
        public long WatchPlanChecked { get; set; }

        [ScriptIgnore]
        public IEnumerable<Episode> ReleasedEpisodes => Episodes.Where(e => Part(e.Season) is not WatchPart part || e.Number <= part.Released);
        [ScriptIgnore]
        public IEnumerable<Episode> RequiredEpisodes => ReleasedEpisodes.Where(e => Part(e.Season)?.Required != false);
        [ScriptIgnore]
        public Episode Next => RequiredEpisodes.FirstOrDefault(e => !Watched.Contains(e.Key));
        [ScriptIgnore]
        public int Seen => RequiredEpisodes.Count(e => Watched.Contains(e.Key));
        [ScriptIgnore]
        public int ReleasedCount => RequiredEpisodes.Count();
        [ScriptIgnore]
        public bool WaitsForRelease => WatchParts?.Any(p => p.Required &&
            (p.Total > p.Released || (p.Total == 0 && p.Airing))) == true;
        [ScriptIgnore]
        public int PlannedCount => ReleasedCount + (WatchParts?.Where(p => p.Required).Sum(p => Math.Max(0, p.Total - p.Released)) ?? 0);
        [ScriptIgnore]
        public string ReleaseSummary
        {
            get
            {
                if (!WaitsForRelease) return null;
                return WatchParts.Any(p => p.Required && p.Airing && p.Total == 0)
                    ? $"Вышло {ReleasedCount} · показ продолжается" : $"Вышло {ReleasedCount} из {PlannedCount}";
            }
        }

        [ScriptIgnore]
        public string Category => Kind == "Манга" || Kind == "Ранобэ" ? "Чтение"
            : Kind == "Поиск" ? "Поиски" : Kind == "Ссылка" ? "Ссылки" : "Тайтлы";
        [ScriptIgnore]
        public bool CanHaveCover => Kind != "Поиск" && Kind != "Ссылка";

        [ScriptIgnore]
        public bool IsWatchTitle => Category == "Тайтлы";

        [ScriptIgnore]
        public string Meta => string.IsNullOrEmpty(Year) ? Kind : Kind + " · " + Year;
        [ScriptIgnore]
        public string Progress => PlannedCount == 0 ? "Без списка серий" : $"{Seen} из {ReleasedCount}";

        public WatchPart Part(int season) => WatchParts?.Find(part => part.Season == season);

        public void UpdateWatchStatus(bool started = false)
        {
            if (Next == null && !WaitsForRelease && ReleasedCount > 0) Status = "done";
            else if (started || Status == "done") Status = "watching";
        }

        public void SetWatched(Episode episode, bool watched)
        {
            if (watched)
            {
                if (!Watched.Contains(episode.Key)) Watched.Add(episode.Key);
                UpdateWatchStatus(started: true);
            }
            else
            {
                Watched.Remove(episode.Key);
                Status = "watching";
            }
        }
    }

    internal sealed class WatchPart
    {
        public int Season { get; set; }
        public string Name { get; set; }
        public string Kind { get; set; } = "Сезон";
        public string CatalogKey { get; set; }
        public string CatalogUrl { get; set; }
        public bool Required { get; set; } = true;
        public bool Primary { get; set; }
        public int Released { get; set; }
        public int Total { get; set; }
        public bool Airing { get; set; }
        public int Minutes { get; set; }

        public WatchPart Copy() => (WatchPart)MemberwiseClone();
    }

    internal sealed class Episode
    {
        public string Key { get; set; }
        public int Season { get; set; }
        public int Number { get; set; }
        public string Name { get; set; }
        public string Date { get; set; }
        public int Minutes { get; set; }
        public string PartName { get; set; }
        [ScriptIgnore]
        public string Short => !string.IsNullOrEmpty(PartName) ? $"{PartName} · Серия {Number}"
            : Season == 0 ? "Фильм" : Season >= 1900 ? $"{Season} · Серия {Number}" : $"Сезон {Season} · Серия {Number}";
        [ScriptIgnore]
        public string Label => string.IsNullOrWhiteSpace(Name) ? Short : Short + " — " + Name;

        public static Episode Manual(int season, int number) => new Episode
        {
            Key = $"manual:{season}:{number}", Season = season, Number = number
        };
    }

    internal sealed class WatchEvent
    {
        public string Id { get; set; }
        public string TitleId { get; set; }
        public string TitleName { get; set; }
        public string Action { get; set; }
        public string EpisodeKey { get; set; }
        public string Description { get; set; }
        public int Minutes { get; set; }
        public long At { get; set; }
        public bool Demo { get; set; }
    }

    internal sealed class DeskTask
    {
        public string Id { get; set; } = Guid.NewGuid().ToString("N");
        public string Name { get; set; }
        public long Due { get; set; }
        public bool Notified { get; set; }
        public bool Done { get; set; }
        public int FocusMinutes { get; set; } = 25; // Retained in the bridge record for older clients.
    }

    internal sealed class LibraryStore
    {
        private readonly JavaScriptSerializer json = new JavaScriptSerializer { MaxJsonLength = 16 * 1024 * 1024 };
        private readonly string path;
        public string Folder { get; }
        public string Recovery { get; private set; }

        public LibraryStore(string folder)
        {
            Folder = folder;
            path = Path.Combine(folder, "library.json");
        }

        public Library Load()
        {
            if (!File.Exists(path) && !File.Exists(path + ".bak")) return Samples.Create();
            try { return Read(path); }
            catch (Exception ex) when (IsReadError(ex))
            {
                try
                {
                    var recovered = Read(path + ".bak");
                    if (File.Exists(path)) File.Move(path, path + "." + DateTime.UtcNow.Ticks + ".broken");
                    Recovery = "Восстановлена резервная копия списка.";
                    return recovered;
                }
                catch (Exception backupError) when (IsReadError(backupError))
                {
                    throw new IOException("Не удалось прочитать список и его резервную копию. Данные сохранены в " + Folder, ex);
                }
            }
        }

        private Library Read(string file)
        {
            var library = json.Deserialize<Library>(File.ReadAllText(file));
            if (library == null || library.Version != 1 || library.Titles == null ||
                library.History == null || library.Tasks == null)
                throw new InvalidOperationException("Неизвестный формат данных LettList.");
            return library;
        }

        private static bool IsReadError(Exception error) =>
            error is IOException || error is UnauthorizedAccessException ||
            error is InvalidOperationException || error is ArgumentException;

        public void Save(Library library)
        {
            Directory.CreateDirectory(Folder);
            var temp = path + ".tmp";
            File.WriteAllText(temp, json.Serialize(library));
            if (File.Exists(path)) File.Replace(temp, path, path + ".bak");
            else File.Move(temp, path);
        }
    }
}
