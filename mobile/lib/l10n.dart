import 'dart:ui';

/// Runtime language state (`ru`, `en`, `system`).
class LettL10n {
  static bool isEn = false;
  static String mode = 'ru';

  static void setLanguageMode(String nextMode) {
    final normalized = switch (nextMode) {
      'en' || 'ru' || 'system' => nextMode,
      _ => 'ru',
    };
    mode = normalized;
    if (normalized == 'en') {
      isEn = true;
    } else if (normalized == 'ru') {
      isEn = false;
    } else {
      final sys = PlatformDispatcher.instance.locale.languageCode.toLowerCase();
      isEn = sys != 'ru';
    }
  }

  static Locale get locale => Locale(isEn ? 'en' : 'ru');
}

String tr(String ru) {
  if (!LettL10n.isEn) return ru;
  return _enMap[ru] ?? ru;
}

String trLanguageModeName(String modeKey) => switch (modeKey) {
  'ru' => 'Русский',
  'en' => 'English',
  _ => tr('Системный'),
};

String trQueueSubtitle(int watching, int planned) => LettL10n.isEn
    ? '$watching watching  ·  $planned planned'
    : '$watching смотрю  ·  $planned в планах';

String trTasksSubtitle(int open, int done) =>
    LettL10n.isEn ? '$open open  ·  $done done' : '$open открыто  ·  $done выполнено';

String trCountOf(int seen, int total) =>
    LettL10n.isEn ? '$seen of $total' : '$seen из $total';

String trCriteriaHeader(int count, int total) => LettL10n.isEn
    ? 'Rating criteria · $count of $total'
    : 'Критерии оценки · $count из $total';

String trCriteriaAverage(int count, String avg) => LettL10n.isEn
    ? 'Average ($count): ★ $avg / 10'
    : 'Итоговая (среднее по $count): ★ $avg / 10';

String trSyncToast(int updated, int remaining) {
  if (!LettL10n.isEn) {
    if (updated > 0 && remaining > 0) {
      return 'Синхронизация завершена · просчитано время для $updated тайтлов, осталось ещё $remaining.';
    }
    if (updated > 0) {
      return 'Синхронизация завершена · просчитано время для $updated тайтлов.';
    }
    if (remaining > 0) {
      return 'Синхронизация завершена · осталось тайтлов для просчёта: $remaining.';
    }
    return 'Синхронизация завершена.';
  }
  if (updated > 0 && remaining > 0) {
    return 'Sync complete · calculated time for $updated titles, $remaining remaining.';
  }
  if (updated > 0) {
    return 'Sync complete · calculated time for $updated titles.';
  }
  if (remaining > 0) {
    return 'Sync complete · titles remaining to calculate: $remaining.';
  }
  return 'Sync complete.';
}

String trAutofillFound(
  String source,
  String name,
  int episodes,
  int totalMinutes,
) {
  if (!LettL10n.isEn) {
    final details = episodes > 0
        ? ' · $episodes сер.${totalMinutes > 0 ? ' · $totalMinutes мин' : ''}'
        : '';
    return 'Найдено ($source): $name$details';
  }
  final details = episodes > 0
      ? ' · $episodes ep.${totalMinutes > 0 ? ' · $totalMinutes min' : ''}'
      : '';
  return 'Found ($source): $name$details';
}

String trWatchedDateBadge(String date) =>
    LettL10n.isEn ? 'Watched: $date' : 'Просмотрено: $date';

String trDurationMinutes(int minutes) {
  if (!LettL10n.isEn) {
    return minutes >= 60
        ? '${minutes ~/ 60} ч ${(minutes % 60).toString().padLeft(2, '0')} мин'
        : '$minutes мин';
  }
  return minutes >= 60
      ? '${minutes ~/ 60} h ${(minutes % 60).toString().padLeft(2, '0')} min'
      : '$minutes min';
}

String trEpisodeShort(int season, int number, String? partName) {
  final cleanPart = partName?.trim();
  if (cleanPart != null && cleanPart.isNotEmpty) {
    return LettL10n.isEn
        ? '$cleanPart · Episode $number'
        : '$cleanPart · Серия $number';
  }
  if (season == 0) return LettL10n.isEn ? 'Movie' : 'Фильм';
  if (season >= 1900) {
    return LettL10n.isEn ? '$season · Episode $number' : '$season · Серия $number';
  }
  return LettL10n.isEn
      ? 'Season $season · Episode $number'
      : 'Сезон $season · Серия $number';
}

String trSequelHeader(String date) =>
    LettL10n.isEn ? 'Sequel · $date' : 'Продолжение · $date';

String trSubtaskProgress(int done, int total) =>
    LettL10n.isEn ? '$done of $total' : '$done из $total';

String trSeasonLabel(int season) =>
    LettL10n.isEn ? 'Season $season' : 'Сезон $season';

String trEpisodeName(int number) =>
    LettL10n.isEn ? 'Episode $number' : 'Серия $number';

String trSequelDaysLeft(int days) {
  if (!LettL10n.isEn) {
    if (days > 1) return 'через $days дн.';
    if (days == 1) return 'завтра';
    if (days == 0) return 'сегодня';
    return 'уже вышло';
  }
  if (days > 1) return 'in $days days';
  if (days == 1) return 'tomorrow';
  if (days == 0) return 'today';
  return 'released';
}

String trDeleteTitleConfirm(String name) =>
    LettL10n.isEn ? 'Delete "$name"?' : 'Удалить «$name»?';

String trDeleteTaskConfirm(String name) =>
    LettL10n.isEn ? 'Delete task "$name"?' : 'Удалить дело «$name»?';

String trClearFolderConfirmTitle(String name) =>
    LettL10n.isEn ? 'Remove collection "$name"?' : 'Убрать подборку «$name»?';

String trClearFolderConfirmBody(int count) => LettL10n.isEn
    ? 'Collection will be cleared from $count items. The items themselves stay in the list.'
    : 'Подборка будет снята у $count записей. Сами записи останутся в списке.';

String trClearFolderDone(String name) =>
    LettL10n.isEn ? 'Collection "$name" removed.' : 'Подборка «$name» убрана.';

String trDeleteFolderConfirmTitle(String name) =>
    LettL10n.isEn ? 'Delete collection "$name"?' : 'Удалить подборку «$name»?';

String trDeleteFolderConfirmBody(int count) => LettL10n.isEn
    ? 'The collection and all $count items inside will be permanently deleted.'
    : 'Подборка и все $count записей в ней будут удалены без возможности восстановления.';

String trDeleteFolderDone(String name) =>
    LettL10n.isEn ? 'Deleted collection "$name".' : 'Удалена подборка «$name».';

String trAssignedFolderToast(String name) =>
    LettL10n.isEn ? 'Assigned collection "$name".' : 'Назначена подборка «$name».';

String trRenamedFolderToast(String name) => LettL10n.isEn
    ? 'Collection renamed to "$name".'
    : 'Подборка переименована в «$name».';

String trFolderCountLabel(int count) =>
    LettL10n.isEn ? 'Items: $count' : 'Записей: $count';

String trOnlyInSection(String sectionName) => LettL10n.isEn
    ? 'Only in "${tr(sectionName)}"'
    : 'Только в разделе «$sectionName»';

String trShowMoreCount(int chunk, int remaining) => LettL10n.isEn
    ? 'Show $chunk more ($remaining left)'
    : 'Показать ещё $chunk (осталось $remaining)';

String trCatalogUnavailable(String name) => LettL10n.isEn
    ? 'Catalog $name is temporarily unavailable.'
    : 'Каталог $name пока недоступен.';

String trWatchingBadge(int seen, int count) => count > 0
    ? (LettL10n.isEn ? 'Watching · $seen / $count' : 'Смотрю · $seen / $count')
    : tr('Смотрю');

String trMarkedToast(String epLabel) =>
    LettL10n.isEn ? 'Marked: $epLabel.' : 'Отмечено: $epLabel.';

String trWatchTimeViewBadge(int mins) =>
    LettL10n.isEn ? 'Watched · $mins min' : 'Просмотр · $mins мин';

String trFolderSwitchPrompt(String path) => LettL10n.isEn
    ? 'Found library.json in "$path". Open data from this folder or move your current library there?'
    : 'В «$path» найден файл library.json. Открыть данные из этой папки или перенести текущую библиотеку сюда?';

String trReleaseCountOngoing(int count) => LettL10n.isEn
    ? 'Released $count · ongoing'
    : 'Вышло $count · показ продолжается';

String trReleaseCountFinite(int released, int planned) => LettL10n.isEn
    ? 'Released $released of $planned'
    : 'Вышло $released из $planned';

String trReminderAboutSequel(String dateStr) => LettL10n.isEn
    ? 'Sequel reminder: $dateStr.'
    : 'Напоминание о продолжении: $dateStr.';

String trSequelNotificationName(String name, String dateStr) => LettL10n.isEn
    ? 'Upcoming sequel "$name" — $dateStr'
    : 'Скоро продолжение «$name» — $dateStr';

String trHttpErrorStatus(int code) =>
    LettL10n.isEn ? 'Bridge returned error (HTTP $code).' : 'Мост вернул ошибку (HTTP $code).';

String trServerLabel(String url) =>
    LettL10n.isEn ? 'Server: $url' : 'Сервер: $url';

String trSyncAtDate(String date) =>
    LettL10n.isEn ? 'Synced · $date' : 'Синхронизировано · $date';

String trLastSyncTime(String hhmm) =>
    LettL10n.isEn ? 'Last sync: $hhmm' : 'Последняя синхронизация: $hhmm';

String trLastSeenOnline(String when) =>
    LettL10n.isEn ? 'Last seen: $when' : 'Был в сети: $when';

String trRemovedDevicesCount(int count) =>
    LettL10n.isEn ? 'Removed devices: $count' : 'Убрано устройств: $count';

String trCodeExpiresIn(String mmss) => LettL10n.isEn
    ? 'Code valid for 5 min · $mmss left'
    : 'Код действует 5 минут · осталось $mmss';

String trAvailableVersion(String version, {required bool hasApk}) => LettL10n.isEn
    ? (hasApk
          ? 'Version $version available.'
          : 'Version $version available. APK for this device is not ready yet.')
    : (hasApk
          ? 'Доступна версия $version.'
          : 'Доступна версия $version. APK для этого устройства пока отсутствует.');

String trInstalledVersion(String version) => LettL10n.isEn
    ? 'Installed version $version'
    : 'Установлена версия $version';

String trRetroEpisodesCount(int count) =>
    LettL10n.isEn ? '$count ep.' : '$count сер.';

String trRetroMinutesCount(int count) =>
    LettL10n.isEn ? '$count min' : '$count мин';

String trUndatedCompleted(int count) =>
    LettL10n.isEn ? 'Completed without date: $count.' : 'Выполнено без даты: $count.';

const Map<String, String> _enMap = {
  // General & Navigation
  'Очередь': 'Queue',
  'Дела': 'Tasks',
  'Статистика': 'Statistics',
  'Ещё': 'More',
  'Настройки': 'Settings',
  'Язык': 'Language',
  'Системный': 'System',
  'Отмена': 'Cancel',
  'Отменить': 'Cancel',
  'Сохранить': 'Save',
  'Закрыть': 'Close',
  'Удалить': 'Delete',
  'Подтвердить': 'Confirm',
  'Изменить': 'Edit',
  'Добавить': 'Add',
  'Сбросить': 'Reset',
  'Убрать': 'Remove',
  'Открыть': 'Open',
  'Найти': 'Search',
  'Вставить': 'Paste',
  'Выбрать файл…': 'Choose file…',
  'Меню': 'Menu',
  'Назад': 'Back',
  'Вперёд': 'Forward',
  'Свернуть': 'Minimize',
  'Восстановить': 'Restore',
  'Развернуть': 'Maximize',
  'Поверх окон': 'Always on top',
  'Скрыть в трей': 'Minimize to tray',
  'О приложении': 'About',
  'Выход': 'Exit',
  'О LettList': 'About LettList',
  'Единый клиент Windows и Android на Flutter.':
      'Unified Windows and Android client built with Flutter.',
  'Дополнительно': 'More actions',
  'Синхронизировать сейчас': 'Sync now',
  'Открыть папку данных': 'Open data folder',
  'Синхронизировано.': 'Synced.',
  'Синхронизация завершена': 'Sync complete',

  // Statuses & Categories & Kinds
  'Все статусы': 'All statuses',
  'В планах': 'Planned',
  'Смотрю': 'Watching',
  'Просмотрено': 'Completed',
  'Тайтлы': 'Titles',
  'Чтение': 'Reading',
  'Ссылки': 'Links',
  'Сохранённые ссылки': 'Saved links',
  'Аниме': 'Anime',
  'Анимация': 'Animation',
  'Сериал': 'Series',
  'Фильм': 'Movie',
  'Манга': 'Manga',
  'Ранобэ': 'Light novel',
  'Все': 'All',
  'Подборки': 'Collections',
  'Раздел': 'Section',
  'Подборка': 'Collection',
  'Все подборки': 'All collections',
  'Без подборки': 'Uncategorized',
  'Статус': 'Status',

  // Queue & Filters
  'Очередь просмотра': 'Watch Queue',
  'Добавить тайтл': 'Add title',
  'Добавить просмотренный': 'Add watched',
  'Просмотренный тайтл': 'Watched title',
  'Поиск в списке': 'Search library',
  'Название или ссылка': 'Title or link',
  'Найти в списке': 'Search list',
  'Очистить поиск': 'Clear search',
  'Дважды щёлкните по строке, чтобы открыть · Перетаскивайте для порядка · ПКМ для действий':
      'Double-click a row to open · Drag to reorder · Right-click for actions',
  'Очередь пока пуста': 'Queue is empty',
  'Войдите в LettID для синхронизации или добавьте первый тайтл.':
      'Sign in with LettID to sync or add your first title.',
  'Перенеси свою очередь с компьютера': 'Bring your queue from desktop',
  'Укажи адрес и ключ моста или добавь первый тайтл.':
      'Enter bridge address and key or add your first title.',
  'Подключить мост': 'Connect bridge',
  'Ничего не найдено.': 'Nothing found.',
  'В этом списке пока пусто.': 'Nothing here yet.',
  'Сортировка': 'Sort',
  'По порядку': 'Default',
  'Дата (новые)': 'Date (newest)',
  'Дата (старые)': 'Date (oldest)',
  'Оценка (высокие)': 'Rating (highest)',
  'Оценка (низкие)': 'Rating (lowest)',
  'Длиннее (серии)': 'Longest (episodes)',
  'Короче (серии)': 'Shortest (episodes)',
  'Длительность': 'Duration',
  'Любая длит.': 'Any length',
  'Фильм (1 эп.)': 'Movie (1 ep.)',
  'До 13 серий': 'Up to 13 ep.',
  '14–26 серий': '14–26 ep.',
  '27+ серий': '27+ ep.',

  // Context Menus & Collections
  'Действия с подборкой': 'Collection actions',
  'Назначить подборку': 'Assign collection',
  'Переименовать подборку': 'Rename collection',
  'Добавить запись в подборку': 'Add entry to collection',
  'Убрать подборку': 'Remove collection',
  'Удалить подборку и записи': 'Delete collection & items',
  'Введи название подборки.': 'Enter a collection name.',
  'Название подборки': 'Collection name',
  'Открыть карточку': 'Open details',
  'Редактировать тайтл': 'Edit title',
  'Статус: Смотрю': 'Status: Watching',
  'Статус: В планах': 'Status: Planned',
  'Статус: Просмотрено': 'Status: Completed',
  'Дата продолжения': 'Sequel date',
  'Открыть ссылку': 'Open link',
  'Открыть закладку': 'Open bookmark',
  'Удалить из очереди': 'Remove from queue',
  'Тайтл удалён из очереди.': 'Title removed from queue.',
  'Добавлено в очередь.': 'Added to queue.',

  // TitlePage & Rating & Criteria & Notes & Episodes
  'Тайтл': 'Title',
  'Действия с тайтлом': 'Title actions',
  'Найти в каталоге': 'Find in catalog',
  'Сезоны вручную': 'Manual seasons',
  'Настроить сезоны': 'Configure seasons',
  'Изменить карточку': 'Edit card',
  'Оценка': 'Rating',
  'Не оценено': 'Not rated',
  'Убрать оценку': 'Clear rating',
  'Оценка по 5 критериям': 'Rate by 5 criteria',
  'Сюжет': 'Plot',
  'Персонажи': 'Characters',
  'Визуал': 'Visuals',
  'Звук': 'Sound',
  'Темп': 'Pacing',
  'Изменено': 'Modified',
  'Оценка сохранена.': 'Rating saved.',
  'Заметки': 'Notes',
  'Заметки к тайтлу…': 'Title notes…',
  'Заметки сохранены.': 'Notes saved.',
  'Продолжение будет': 'Sequel upcoming',
  'Напомнить за 3 дня до выхода': 'Remind 3 days before release',
  'Продолжение тайтла': 'Title sequel',
  'Укажите дату выхода продолжения — приложение напомнит за 3 дня до неё.':
      'Set the sequel release date — the app will remind you 3 days in advance.',
  'Дата продолжения убрана.': 'Sequel date cleared.',
  'Через неделю': 'In 1 week',
  'Через месяц': 'In 1 month',
  'Через 3 месяца': 'In 3 months',
  'Выбрать дату…': 'Pick date…',
  'Убрать дату': 'Clear date',
  'Эпизоды': 'Episodes',
  'Привяжи каталог или задай количество серий.':
      'Link a catalog or set episode count.',
  'Сезон': 'Season',
  'Серия': 'Episode',
  'Снять отметку': 'Unmark',
  'Серия просмотрена': 'Mark watched',
  'Отметка снята.': 'Unmarked.',
  'Не удалось открыть ссылку.': 'Could not open link.',
  'Список серий обновлён.': 'Episode list updated.',
  'Сезоны сохранены.': 'Seasons saved.',
  'Количество серий в каждом сезоне через запятую, например 12, 24.':
      'Episode counts per season separated by commas, e.g. 12, 24.',
  'Серии по сезонам': 'Episodes per season',
  'Минут на серию (необязательно)': 'Minutes per episode (optional)',
  'Например 24': 'e.g. 24',
  'Укажи от 1 до 1000 серий на сезон и до 5000 всего.':
      'Enter 1 to 1000 episodes per season and up to 5000 total.',
  'Укажи от 0 до 600 минут на серию.':
      'Enter 0 to 600 minutes per episode.',
  'Карточка TVmaze': 'TVmaze page',

  // Continue Card
  'Продолжить просмотр': 'Continue watching',
  'Продолжить': 'Continue',
  'Свернуть панель': 'Collapse panel',
  'Развернуть панель': 'Expand panel',
  'Сведения о тайтле': 'Title details',

  // Add / Edit Title Sheet
  'Новая запись': 'New entry',
  'Запись добавлена.': 'Entry added.',
  'Карточка обновлена.': 'Title updated.',
  'Просмотренный тайтл добавлен.': 'Watched title added.',
  'Добавить вручную': 'Add manually',
  'Название': 'Name',
  'Название тайтла': 'Title name',
  'Заполнить автоматически': 'Autofill from catalog',
  'Сначала введи название тайтла.': 'Enter a title name first.',
  'Ничего не нашлось — проверь название или заполни вручную.':
      'Nothing found — check the title or fill manually.',
  'Каталог временно недоступен.': 'Catalog temporarily unavailable.',
  'Обложка': 'Cover',
  'Ссылка https://... или локальный файл': 'URL https://... or local file',
  'Ссылка на страницу': 'Page URL',
  'Например: очередь': 'e.g. queue',
  'Тип': 'Type',
  'Дата просмотра': 'Watch date',
  '15.12.2026 или до марта 2019': '15.12.2026 or unknown',
  'Выбрать дату': 'Pick date',
  'Оценка (0–10)': 'Rating (0–10)',
  'Например 8.5': 'e.g. 8.5',
  'Серии (необязательно)': 'Episodes (optional)',
  'Например 12': 'e.g. 12',
  'Минуты всего (необязательно)': 'Total minutes (optional)',
  'Например 288': 'e.g. 288',
  'Зачесть в статистику на дату просмотра':
      'Count in statistics on watch date',
  'Введи название тайтла.': 'Enter a title name.',
  'Обложка должна быть ссылкой http(s):// или локальным файлом.':
      'Cover must be an http(s):// link or local file.',
  'Ссылка на страницу должна быть http:// или https://.':
      'Page URL must start with http:// or https://.',
  'Оценка должна быть числом от 0 до 10.':
      'Rating must be a number from 0 to 10.',
  'Укажи корректное число серий.': 'Enter a valid episode count.',
  'Укажи корректное число минут.': 'Enter a valid total minutes.',
  'Поддерживаются PNG, JPEG, WebP или BMP до 10 МБ.':
      'Supports PNG, JPEG, WebP, or BMP up to 10 MB.',
  'В буфере нет изображения или ссылки http(s)://.':
      'Clipboard does not contain an image or http(s):// link.',

  // Catalog
  'Поиск в Shikimori': 'Search Shikimori',
  'Поиск в TVmaze': 'Search TVmaze',
  'Введи хотя бы два символа.': 'Enter at least 2 characters.',
  'Совпадений нет. Попробуй другое название или источник.':
      'No matches. Try another title or source.',
  'Не удалось загрузить список серий.': 'Failed to load episodes.',
  'Данные об аниме · Shikimori': 'Anime data · Shikimori',
  'Данные о сериалах · TVmaze': 'TV data · TVmaze',
  'Закладка': 'Bookmark',
  'Введи название и, если нужно, ссылку HTTP(S).':
      'Enter a title and optional HTTP(S) URL.',

  // Tasks
  'Добавить дело': 'Add task',
  'Новое дело': 'New task',
  'Изменить дело': 'Edit task',
  'Удалить дело': 'Delete task',
  'Что нужно сделать?': 'What needs to be done?',
  'Баннер': 'Banner',
  'Ссылка на обложку (необязательно)': 'Cover URL (optional)',
  'Назначить напоминание': 'Set reminder',
  'Очистить напоминание': 'Clear reminder',
  'Через час': 'In 1 hour',
  'Завтра в 09:00': 'Tomorrow at 09:00',
  'Без напоминания': 'No reminder',
  'Добавьте первое дело и при необходимости назначьте напоминание.':
      'Add your first task and optionally set a reminder.',
  'Выполнено': 'Completed',
  'Действия с делом': 'Task actions',
  'Вернуть в список': 'Reopen',
  'Выполнить дело': 'Complete task',
  'Выполнить': 'Complete',
  'Дело выполнено.': 'Task completed.',
  'Дело возвращено.': 'Task reopened.',
  'Дело удалено.': 'Task deleted.',
  'Дело добавлено.': 'Task added.',
  'Дело обновлено.': 'Task updated.',
  'Введите название дела.': 'Enter a task title.',
  'Введите ссылку на изображение с https:// или http://.':
      'Enter an image URL starting with https:// or http://.',
  'Свернуть подзадачи': 'Collapse subtasks',
  'Показать подзадачи': 'Show subtasks',
  'Добавить подзадачу': 'Add subtask',
  'Новая подзадача…': 'New subtask…',
  'Добавить вложенную подзадачу': 'Add nested subtask',
  'Вложенная подзадача…': 'Nested subtask…',
  'Развернуть ветку': 'Expand branch',
  'Свернуть ветку': 'Collapse branch',
  'Переименовать': 'Rename',
  'Переименовать подзадачу': 'Rename subtask',

  // Statistics
  '7 дней': '7 days',
  'Месяц': 'Month',
  'Год': 'Year',
  'История просмотра и дела': 'Watch history & tasks',
  'Выполнено за период': 'Done in period',
  'Открыто сейчас': 'Open now',
  'Всего выполнено': 'Total completed',
  'История просмотра': 'Watch history',
  'Минуты': 'Minutes',
  'Просмотрено серий': 'Episodes watched',
  'Время просмотра': 'Watch time',
  'Открытий тайтлов': 'Title opens',
  'Недавнее': 'Recent',
  'За этот период записей просмотра нет.': 'No watch records for this period.',
  'Открыта ссылка': 'Link opened',
  'Открыто': 'Opened',

  // Settings & Themes & Updates & Storage
  'Тема': 'Theme',
  'Все темы': 'All themes',
  'Левое меню': 'Navigation rail',
  'Сверху': 'Top',
  'По центру': 'Centered',
  'Приложение': 'Application',
  'Обновления': 'Updates',
  'Проверить релизы на GitHub': 'Check GitHub releases',
  'Проверить обновления': 'Check for updates',
  'Папка данных': 'Data folder',
  'Перенос…': 'Moving…',
  'Изменить…': 'Change…',
  'В папке уже есть данные': 'Folder already contains data',
  'Открыть из папки': 'Open from folder',
  'Перенести текущие': 'Move current',
  'Папка данных изменена и библиотека перенесена.':
      'Data folder changed and library moved.',
  'Открыта библиотека из выбранной папки.':
      'Opened library from selected folder.',
  'Не удалось переключить папку данных.': 'Failed to switch data folder.',
  'Серебро': 'Silver',
  'Индиго': 'Indigo',
  'Сумерки': 'Dusk',
  'Изумруд': 'Emerald',
  'Закат': 'Sunset',
  'Океан': 'Ocean',
  'Сакура': 'Sakura',
  'Мокко': 'Mocha',
  'Лес': 'Forest',
  'Темы': 'Themes',
  'Обновлений нет.': 'Up to date.',
  'Не удалось проверить обновления. Попробуй ещё раз.':
      'Failed to check updates. Try again.',
  'Не удалось открыть браузер.': 'Could not open browser.',
  'Версия приложения недоступна': 'App version unavailable',
  'Читаю версию приложения…': 'Reading app version…',
  'Проверяю…': 'Checking…',
  'Открыть релиз': 'Open release',
  'Скачать APK': 'Download APK',
  'Неверный номер версии.': 'Invalid version number.',
  'Не удалось прочитать опубликованный релиз.': 'Could not parse published release.',
  'GitHub Releases недоступен.': 'GitHub Releases unavailable.',
  'GitHub вернул некорректный релиз.': 'GitHub returned an invalid release.',
  'Не удалось прочитать версию приложения.': 'Could not read app version.',

  // Profile, LettID, LettHub, Bridge, QR
  'Профиль': 'Profile',
  'Профиль и синхронизация': 'Profile & Sync',
  'Аккаунт LettID': 'LettID Account',
  'Профиль LettID': 'LettID Profile',
  'Профиль LettList': 'LettList Profile',
  'Войти через LettID': 'Sign in with LettID',
  'Войти': 'Sign in',
  'Подключено': 'Connected',
  'Подключение': 'Connection',
  'Устройства': 'Devices',
  'Управлять аккаунтом': 'Manage account',
  'Выйти': 'Sign out',
  'Не подключено': 'Not connected',
  'Онлайн': 'Online',
  'Нет связи': 'Offline',
  'Проверка…': 'Checking…',
  'Офлайн': 'Offline',
  'Синхронизация…': 'Syncing…',
  'Синхронизирую…': 'Syncing…',
  'Синхронизировать': 'Sync',
  'Сервер': 'Server',
  'Синхронизация': 'Sync',
  'Ещё не синхронизировалось': 'Never synced',
  'Готовлю код…': 'Generating code…',
  'Подключить устройство': 'Pair device',
  'Аватар обновлён.': 'Avatar updated.',
  'Выбор фото недоступен на этом устройстве.':
      'Photo picker is unavailable on this device.',
  'Не удалось выбрать фото.': 'Could not pick photo.',
  'Не удалось загрузить аватар.': 'Failed to upload avatar.',
  'Аватар удалён.': 'Avatar removed.',
  'Изменить аватар': 'Change avatar',
  'Удалить аватар': 'Delete avatar',
  'Изменить имя': 'Edit name',
  'Не удалось создать код.': 'Failed to create code.',
  'Для удаления устройств откройте «Управлять аккаунтом».':
      'Open "Manage account" to remove devices.',
  'давно': 'long ago',
  'Убрать неактивные': 'Remove inactive',
  'Это устройство': 'This device',
  'Других устройств нет': 'No other devices',
  'Сканировать QR': 'Scan QR',
  'Сканировать QR-код': 'Scan QR code',
  'Ввести 6-значный код': 'Enter 6-digit code',
  'Логин и пароль': 'Username & password',
  'Не удалось распознать QR-код.': 'Could not recognize QR code.',
  'Устройство подключено к профилю': 'Device paired to profile',
  'Устройство привязано': 'Device paired',
  'Выйти из профиля?': 'Sign out of profile?',
  'Локальная библиотека сохранится на этом устройстве.':
      'Your local library stays saved on this device.',
  'Вы вышли из профиля': 'Signed out of profile',
  'Укажи отображаемое имя.': 'Enter a display name.',
  'Укажи имя устройства.': 'Enter a device name.',
  'Профиль обновлён': 'Profile updated',
  'Не удалось сохранить изменения.': 'Failed to save changes.',
  'Профиль и устройство': 'Profile & device',
  'Отображаемое имя': 'Display name',
  'Например, Алексей': 'e.g. Alex',
  'Имя этого устройства': 'Device name',
  'ПК / Телефон': 'Desktop / Phone',
  'Сохраняю…': 'Saving…',
  'Введите имя пользователя и пароль': 'Enter username and password',
  'Профиль создан и синхронизирован': 'Profile created and synced',
  'Вход выполнен': 'Signed in',
  'Вход недоступен. Проверь соединение.':
      'Sign-in unavailable. Check connection.',
  'Вход недоступен. Проверь соединение и хранилище устройства.':
      'Sign-in unavailable. Check connection and device storage.',
  'Новый профиль': 'New profile',
  'Вход в профиль': 'Sign in to profile',
  'Вход': 'Sign in',
  'Вход…': 'Signing in…',
  'Регистрация': 'Register',
  'Логин': 'Username',
  'Необязательно': 'Optional',
  'Пароль': 'Password',
  'Подключаюсь…': 'Connecting…',
  'Подключаю…': 'Pairing…',
  'Подключение…': 'Connecting…',
  'Создать профиль': 'Create profile',
  'Создать аккаунт': 'Create account',
  'Создание…': 'Creating…',
  'Буфер обмена пуст': 'Clipboard is empty',
  'Не удалось распознать ссылку': 'Could not parse link',
  'Введите 6-значный код': 'Enter 6-digit code',
  'Подключить по коду': 'Connect by code',
  'Откройте на другом устройстве «Подключение → Подключить устройство» и введите 6-значный код или отсканируйте QR.':
      'Open "Connection -> Pair device" on another device and enter the 6-digit code or scan the QR.',
  '6-значный код': '6-digit code',
  'Вставить из буфера': 'Paste from clipboard',
  'Подключить': 'Connect',
  'Ссылка привязки скопирована': 'Pairing link copied',
  'Код истёк — нажмите «Обновить код»':
      'Code expired — tap "Refresh code"',
  'Скопировать ссылку': 'Copy link',
  'Обновляю…': 'Refreshing…',
  'Обновить код': 'Refresh code',
  'Выйти из LettHub': 'Sign out of LettHub',
  'Единый аккаунт Lett': 'Unified Lett account',
  'Синхронизируй библиотеку, задачи и профиль через LettHub.':
      'Sync your library, tasks, and profile via LettHub.',
  'Адрес сервера LettHub': 'LettHub server URL',
  'Код / QR': 'Code / QR',
  'Имя пользователя': 'Username',
  'Имя пользователя (логин)': 'Username (login)',
  'Отображаемое имя (необязательно)': 'Display name (optional)',
  'Пароль (от 8 символов)': 'Password (8+ characters)',
  '6-значный код или ссылка QR': '6-digit code or QR link',
  '123456 или lettudio://pair?d=...': '123456 or lettudio://pair?d=...',
  'Некорректный адрес сервера. Для LettID используется https://hub.lettcups.top.':
      'Invalid server URL. LettID uses https://hub.lettcups.top.',
  'Для LettID используется https://hub.lettcups.top.':
      'LettID uses https://hub.lettcups.top.',
  'Введи 6-значный код или ссылку lettudio://pair.':
      'Enter a 6-digit code or lettudio://pair link.',
  'Неверный формат кода или QR-ссылки сопряжения.':
      'Invalid pairing code or QR link format.',
  'Мост LettList': 'LettList Bridge',
  'Подключись по QR-коду, коду с ПК или введи адрес и ключ моста.':
      'Connect via QR code, desktop code, or enter bridge address & key.',
  'Адрес моста': 'Bridge address',
  'Удалённый адрес (необязательно)': 'Remote address (optional)',
  'Ключ моста': 'Bridge key',
  'Показать ключ': 'Show key',
  'Скрыть ключ': 'Hide key',
  'Отключить мост': 'Disconnect bridge',
  'Мост отключён.': 'Bridge disconnected.',
  'Подключить мост?': 'Connect bridge?',
  'Адрес сервера': 'Server URL',
  'Код с ПК': 'Desktop code',
  'Камера недоступна. Разреши доступ к ней в настройках Android.':
      'Camera unavailable. Grant camera permission in Android settings.',
  'Покажи QR-код подключения LettList.': 'Show LettList pairing QR code.',
  'Наведи камеру на QR-код в LettList на ПК.':
      'Point camera at the QR code in LettList desktop.',
  'Сканирование камерой доступно на телефоне. Используйте 6-значный код подключения.':
      'Camera scanning is available on mobile. Use a 6-digit pairing code.',
  'Закрыть меню': 'Close menu',

  // Errors & Storage / Sync internals
  'Нет папки данных.': 'No data folder.',
  'Не удалось открыть список LettList.': 'Could not open LettList library.',
  'Защищённое хранилище LettID недоступно.':
      'Secure LettID storage is unavailable.',
  'Сессия LettHub истекла. Войдите снова.':
      'LettHub session expired. Please sign in again.',
  'Дождись завершения текущей синхронизации.':
      'Wait for the current sync to finish.',
  'Эта библиотека уже привязана к другому LettID.':
      'This library is already linked to another LettID.',
  'Эта библиотека привязана к другому LettID.':
      'This library is linked to another LettID.',
  'Сначала войди в аккаунт LettID.': 'Sign in to LettID first.',
  'Нужен файл PNG или JPEG до 256 КиБ.':
      'Requires a PNG or JPEG file up to 256 KiB.',
  'Эта библиотека синхронизируется через LettID.':
      'This library syncs via LettID.',
  'Укажи хотя бы один адрес HTTP(S) моста.':
      'Specify at least one HTTP(S) bridge address.',
  'Укажи адрес моста в локальной сети и ключ без пробелов.':
      'Specify a local network bridge address and key without spaces.',
  'Сначала подключи мост LettList.': 'Connect LettList bridge first.',
  'Мост отклонил ключ подключения.': 'Bridge rejected connection key.',
  'Этот мост не поддерживает подключение по коду.':
      'This bridge does not support pairing by code.',
  'Сервер не вернул код подключения.': 'Server did not return a pairing code.',
  'Не удалось связаться с мостом для создания кода.':
      'Could not reach bridge to generate a code.',
  'Укажи корректный адрес сервера моста.': 'Enter a valid bridge server URL.',
  'Введи 6-значный код подключения.': 'Enter the 6-digit pairing code.',
  'Не удалось связаться с мостом по этому адресу.':
      'Could not reach bridge at this address.',
  'Код недействителен, уже использован или истёк.':
      'Code is invalid, already used, or expired.',
  'QR-код недействителен или уже использован.':
      'QR code is invalid or already used.',
  'Мост отклонил QR-код.': 'Bridge rejected QR code.',
  'Мост вернул слишком длинный ответ.': 'Bridge response too large.',
  'Мост вернул некорректный ответ.': 'Bridge returned an invalid response.',
  'Мост не вернул ключ подключения.': 'Bridge did not return a key.',
  'Не удалось связаться с мостом.': 'Could not connect to bridge.',
  'Мост не ответил вовремя. Создай новый QR-код.':
      'Bridge timed out. Create a new QR code.',
  'Слишком много попыток. Попробуй позже.': 'Too many attempts. Try later.',
  'Сервер не вернул ключ моста.': 'Server did not return a bridge key.',
  'Сервер не ответил как мост LettList.':
      'Server did not respond like a LettList bridge.',
  'Мост недоступен.': 'Bridge unavailable.',
  'Мост занят другим устройством. Повторим синхронизацию.':
      'Bridge is busy with another device. Will retry sync.',
  'Мост недоступен. Изменения сохранены на телефоне.':
      'Bridge unavailable. Changes saved locally.',
  'Сервер LettHub недоступен. Изменения сохранены на телефоне.':
      'LettHub server unavailable. Changes saved locally.',
  'Список слишком велик.': 'Library is too large.',
  'Телефон не смог сохранить список.': 'Could not save library.',
  'Сервер LettHub вернул некорректный формат библиотеки.':
      'LettHub server returned an invalid library format.',
  'Сервер LettHub вернул некорректный формат записей библиотеки.':
      'LettHub server returned invalid library records.',
  'Напоминание LettList': 'LettList Reminder',
  'Продолжение LettList': 'LettList Sequel',
};
