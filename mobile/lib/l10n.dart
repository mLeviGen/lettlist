import 'dart:ui';

/// Runtime language state (`ru`, `uk`, `en`, `system`).
class LettL10n {
  static String lang = 'ru';
  static String mode = 'ru';

  static bool get isEn => lang == 'en';
  static bool get isUk => lang == 'uk';

  static void setLanguageMode(String nextMode) {
    final normalized = switch (nextMode) {
      'en' || 'uk' || 'ru' || 'system' => nextMode,
      _ => 'ru',
    };
    mode = normalized;
    if (normalized == 'en' || normalized == 'uk' || normalized == 'ru') {
      lang = normalized;
    } else {
      final sys = PlatformDispatcher.instance.locale.languageCode.toLowerCase();
      lang = switch (sys) {
        'uk' => 'uk',
        'ru' => 'ru',
        _ => 'en',
      };
    }
  }

  static Locale get locale => Locale(lang);

  static Set<String> get missingUkKeys =>
      _enMap.keys.where((k) => !_ukMap.containsKey(k)).toSet();
}

String tr(String ru) => switch (LettL10n.lang) {
  'en' => _enMap[ru] ?? ru,
  'uk' => _ukMap[ru] ?? ru,
  _ => ru,
};

String trLanguageModeName(String modeKey) => switch (modeKey) {
  'ru' => 'Русский',
  'uk' => 'Українська',
  'en' => 'English',
  _ => tr('Системный'),
};

String trOptionalPart(String base) => switch (LettL10n.lang) {
  'en' => '$base · optional',
  'uk' => '$base · необов’язково',
  _ => '$base · необязательно',
};

String trQueueSubtitle(int watching, int planned) => switch (LettL10n.lang) {
  'en' => '$watching watching  ·  $planned planned',
  'uk' => '$watching дивлюся  ·  $planned у планах',
  _ => '$watching смотрю  ·  $planned в планах',
};

String trTasksSubtitle(int open, int done) => switch (LettL10n.lang) {
  'en' => '$open open  ·  $done done',
  'uk' => '$open відкрито  ·  $done виконано',
  _ => '$open открыто  ·  $done выполнено',
};

String trCountOf(int seen, int total) => switch (LettL10n.lang) {
  'en' => '$seen of $total',
  'uk' => '$seen з $total',
  _ => '$seen из $total',
};

String trCriteriaHeader(int count, int total) => switch (LettL10n.lang) {
  'en' => 'Rating criteria · $count of $total',
  'uk' => 'Критерії оцінки · $count з $total',
  _ => 'Критерии оценки · $count из $total',
};

String trCriteriaAverage(int count, String avg) => switch (LettL10n.lang) {
  'en' => 'Average ($count): ★ $avg / 10',
  'uk' => 'Підсумкова (середнє з $count): ★ $avg / 10',
  _ => 'Итоговая (среднее по $count): ★ $avg / 10',
};

String trSyncToast(int updated, int remaining) => switch (LettL10n.lang) {
  'en' =>
    updated > 0 && remaining > 0
        ? 'Sync complete · calculated time for $updated titles, $remaining remaining.'
        : updated > 0
        ? 'Sync complete · calculated time for $updated titles.'
        : remaining > 0
        ? 'Sync complete · titles remaining to calculate: $remaining.'
        : 'Sync complete.',
  'uk' =>
    updated > 0 && remaining > 0
        ? 'Синхронізацію завершено · пораховано час для $updated тайтлів, залишилося ще $remaining.'
        : updated > 0
        ? 'Синхронізацію завершено · пораховано час для $updated тайтлів.'
        : remaining > 0
        ? 'Синхронізацію завершено · залишилося тайтлів для підрахунку: $remaining.'
        : 'Синхронізацію завершено.',
  _ =>
    updated > 0 && remaining > 0
        ? 'Синхронизация завершена · просчитано время для $updated тайтлов, осталось ещё $remaining.'
        : updated > 0
        ? 'Синхронизация завершена · просчитано время для $updated тайтлов.'
        : remaining > 0
        ? 'Синхронизация завершена · осталось тайтлов для просчёта: $remaining.'
        : 'Синхронизация завершена.',
};

String trAutofillFound(
  String source,
  String name,
  int episodes,
  int totalMinutes,
) => switch (LettL10n.lang) {
  'en' =>
    'Found ($source): $name${episodes > 0 ? ' · $episodes ep.${totalMinutes > 0 ? ' · $totalMinutes min' : ''}' : ''}',
  'uk' =>
    'Знайдено ($source): $name${episodes > 0 ? ' · $episodes сер.${totalMinutes > 0 ? ' · $totalMinutes хв' : ''}' : ''}',
  _ =>
    'Найдено ($source): $name${episodes > 0 ? ' · $episodes сер.${totalMinutes > 0 ? ' · $totalMinutes мин' : ''}' : ''}',
};

String trWatchedDateBadge(String date) => switch (LettL10n.lang) {
  'en' => 'Watched: $date',
  'uk' => 'Переглянуто: $date',
  _ => 'Просмотрено: $date',
};

String trDurationMinutes(int minutes) => switch (LettL10n.lang) {
  'en' =>
    minutes >= 60
        ? '${minutes ~/ 60} h ${(minutes % 60).toString().padLeft(2, '0')} min'
        : '$minutes min',
  'uk' =>
    minutes >= 60
        ? '${minutes ~/ 60} год ${(minutes % 60).toString().padLeft(2, '0')} хв'
        : '$minutes хв',
  _ =>
    minutes >= 60
        ? '${minutes ~/ 60} ч ${(minutes % 60).toString().padLeft(2, '0')} мин'
        : '$minutes мин',
};

String trEpisodeShort(int season, int number, String? partName) {
  final cleanPart = partName?.trim();
  if (cleanPart != null && cleanPart.isNotEmpty) {
    return switch (LettL10n.lang) {
      'en' => '$cleanPart · Episode $number',
      'uk' => '$cleanPart · Серія $number',
      _ => '$cleanPart · Серия $number',
    };
  }
  if (season == 0) {
    return switch (LettL10n.lang) {
      'en' => 'Movie',
      'uk' => 'Фільм',
      _ => 'Фильм',
    };
  }
  if (season >= 1900) {
    return switch (LettL10n.lang) {
      'en' => '$season · Episode $number',
      'uk' => '$season · Серія $number',
      _ => '$season · Серия $number',
    };
  }
  return switch (LettL10n.lang) {
    'en' => 'Season $season · Episode $number',
    'uk' => 'Сезон $season · Серія $number',
    _ => 'Сезон $season · Серия $number',
  };
}

String trSequelHeader(String date) => switch (LettL10n.lang) {
  'en' => 'Sequel · $date',
  'uk' => 'Продовження · $date',
  _ => 'Продолжение · $date',
};

String trSubtaskProgress(int done, int total) => switch (LettL10n.lang) {
  'en' => '$done of $total',
  'uk' => '$done з $total',
  _ => '$done из $total',
};

String trSeasonLabel(int season) => switch (LettL10n.lang) {
  'en' => 'Season $season',
  'uk' => 'Сезон $season',
  _ => 'Сезон $season',
};

String trEpisodeName(int number) => switch (LettL10n.lang) {
  'en' => 'Episode $number',
  'uk' => 'Серія $number',
  _ => 'Серия $number',
};

String trSequelDaysLeft(int days) => switch (LettL10n.lang) {
  'en' =>
    days > 1
        ? 'in $days days'
        : days == 1
        ? 'tomorrow'
        : days == 0
        ? 'today'
        : 'released',
  'uk' =>
    days > 1
        ? 'через $days дн.'
        : days == 1
        ? 'завтра'
        : days == 0
        ? 'сьогодні'
        : 'вже вийшло',
  _ =>
    days > 1
        ? 'через $days дн.'
        : days == 1
        ? 'завтра'
        : days == 0
        ? 'сегодня'
        : 'уже вышло',
};

String trDeleteTitleConfirm(String name) => switch (LettL10n.lang) {
  'en' => 'Delete "$name"?',
  'uk' => 'Видалити «$name»?',
  _ => 'Удалить «$name»?',
};

String trDeleteTaskConfirm(String name) => switch (LettL10n.lang) {
  'en' => 'Delete task "$name"?',
  'uk' => 'Видалити справу «$name»?',
  _ => 'Удалить дело «$name»?',
};

String trClearFolderConfirmTitle(String name) => switch (LettL10n.lang) {
  'en' => 'Remove collection "$name"?',
  'uk' => 'Прибрати добірку «$name»?',
  _ => 'Убрать подборку «$name»?',
};

String trClearFolderConfirmBody(int count) => switch (LettL10n.lang) {
  'en' =>
    'Collection will be cleared from $count items. The items themselves stay in the list.',
  'uk' =>
    'Добірку буде знято з $count записів. Самі записи залишаться у списку.',
  _ =>
    'Подборка будет снята у $count записей. Сами записи останутся в списке.',
};

String trClearFolderDone(String name) => switch (LettL10n.lang) {
  'en' => 'Collection "$name" removed.',
  'uk' => 'Добірку «$name» прибрано.',
  _ => 'Подборка «$name» убрана.',
};

String trDeleteFolderConfirmTitle(String name) => switch (LettL10n.lang) {
  'en' => 'Delete collection "$name"?',
  'uk' => 'Видалити добірку «$name»?',
  _ => 'Удалить подборку «$name»?',
};

String trDeleteFolderConfirmBody(int count) => switch (LettL10n.lang) {
  'en' =>
    'The collection and all $count items inside will be permanently deleted.',
  'uk' =>
    'Добірку та всі $count записів у ній буде видалено без можливості відновлення.',
  _ =>
    'Подборка и все $count записей в ней будут удалены без возможности восстановления.',
};

String trDeleteFolderDone(String name) => switch (LettL10n.lang) {
  'en' => 'Deleted collection "$name".',
  'uk' => 'Видалено добірку «$name».',
  _ => 'Удалена подборка «$name».',
};

String trAssignedFolderToast(String name) => switch (LettL10n.lang) {
  'en' => 'Assigned collection "$name".',
  'uk' => 'Призначено добірку «$name».',
  _ => 'Назначена подборка «$name».',
};

String trRenamedFolderToast(String name) => switch (LettL10n.lang) {
  'en' => 'Collection renamed to "$name".',
  'uk' => 'Добірку перейменовано на «$name».',
  _ => 'Подборка переименована в «$name».',
};

String trFolderCountLabel(int count) => switch (LettL10n.lang) {
  'en' => 'Items: $count',
  'uk' => 'Записів: $count',
  _ => 'Записей: $count',
};

String trOnlyInSection(String sectionName) => switch (LettL10n.lang) {
  'en' => 'Only in "${tr(sectionName)}"',
  'uk' => 'Лише в розділі «${tr(sectionName)}»',
  _ => 'Только в разделе «$sectionName»',
};

String trShowMoreCount(int chunk, int remaining) => switch (LettL10n.lang) {
  'en' => 'Show $chunk more ($remaining left)',
  'uk' => 'Показати ще $chunk (залишилося $remaining)',
  _ => 'Показать ещё $chunk (осталось $remaining)',
};

String trCatalogUnavailable(String name) => switch (LettL10n.lang) {
  'en' => 'Catalog $name is temporarily unavailable.',
  'uk' => 'Каталог $name поки що недоступний.',
  _ => 'Каталог $name пока недоступен.',
};

String trWatchingBadge(int seen, int count) => count > 0
    ? switch (LettL10n.lang) {
        'en' => 'Watching · $seen / $count',
        'uk' => 'Дивлюся · $seen / $count',
        _ => 'Смотрю · $seen / $count',
      }
    : tr('Смотрю');

String trMarkedToast(String epLabel) => switch (LettL10n.lang) {
  'en' => 'Marked: $epLabel.',
  'uk' => 'Позначено: $epLabel.',
  _ => 'Отмечено: $epLabel.',
};

String trWatchTimeViewBadge(int mins) => switch (LettL10n.lang) {
  'en' => 'Watched · $mins min',
  'uk' => 'Перегляд · $mins хв',
  _ => 'Просмотр · $mins мин',
};

String trFolderSwitchPrompt(String path) => switch (LettL10n.lang) {
  'en' =>
    'Found library.json in "$path". Open data from this folder or move your current library there?',
  'uk' =>
    'У «$path» знайдено файл library.json. Відкрити дані з цієї папки чи перенести поточну бібліотеку туди?',
  _ =>
    'В «$path» найден файл library.json. Открыть данные из этой папки или перенести текущую библиотеку сюда?',
};

String trReleaseCountOngoing(int count) => switch (LettL10n.lang) {
  'en' => 'Released $count · ongoing',
  'uk' => 'Вийшло $count · показ триває',
  _ => 'Вышло $count · показ продолжается',
};

String trReleaseCountFinite(int released, int planned) =>
    switch (LettL10n.lang) {
      'en' => 'Released $released of $planned',
      'uk' => 'Вийшло $released з $planned',
      _ => 'Вышло $released из $planned',
    };

String trReminderAboutSequel(String dateStr) => switch (LettL10n.lang) {
  'en' => 'Sequel reminder: $dateStr.',
  'uk' => 'Нагадування про продовження: $dateStr.',
  _ => 'Напоминание о продолжении: $dateStr.',
};

String trSequelNotificationName(String name, String dateStr) =>
    switch (LettL10n.lang) {
      'en' => 'Upcoming sequel "$name" — $dateStr',
      'uk' => 'Скоро продовження «$name» — $dateStr',
      _ => 'Скоро продолжение «$name» — $dateStr',
    };

String trHttpErrorStatus(int code) => switch (LettL10n.lang) {
  'en' => 'Bridge returned error (HTTP $code).',
  'uk' => 'Міст повернув помилку (HTTP $code).',
  _ => 'Мост вернул ошибку (HTTP $code).',
};

String trServerLabel(String url) => switch (LettL10n.lang) {
  'en' => 'Server: $url',
  'uk' => 'Сервер: $url',
  _ => 'Сервер: $url',
};

String trSyncAtDate(String date) => switch (LettL10n.lang) {
  'en' => 'Synced · $date',
  'uk' => 'Синхронізовано · $date',
  _ => 'Синхронизировано · $date',
};

String trLastSyncTime(String hhmm) => switch (LettL10n.lang) {
  'en' => 'Last sync: $hhmm',
  'uk' => 'Остання синхронізація: $hhmm',
  _ => 'Последняя синхронизация: $hhmm',
};

String trLastSeenOnline(String when) => switch (LettL10n.lang) {
  'en' => 'Last seen: $when',
  'uk' => 'Був у мережі: $when',
  _ => 'Был в сети: $when',
};

String trRemovedDevicesCount(int count) => switch (LettL10n.lang) {
  'en' => 'Removed devices: $count',
  'uk' => 'Прибрано пристроїв: $count',
  _ => 'Убрано устройств: $count',
};

String trCodeExpiresIn(String mmss) => switch (LettL10n.lang) {
  'en' => 'Code valid for 5 min · $mmss left',
  'uk' => 'Код дійсний 5 хвилин · залишилося $mmss',
  _ => 'Код действует 5 минут · осталось $mmss',
};

String trAvailableVersion(String version, {required bool hasApk}) =>
    switch (LettL10n.lang) {
      'en' =>
        hasApk
            ? 'Version $version available.'
            : 'Version $version available. APK for this device is not ready yet.',
      'uk' =>
        hasApk
            ? 'Доступна версія $version.'
            : 'Доступна версія $version. APK для цього пристрою поки що відсутній.',
      _ =>
        hasApk
            ? 'Доступна версия $version.'
            : 'Доступна версия $version. APK для этого устройства пока отсутствует.',
    };

String trInstalledVersion(String version) => switch (LettL10n.lang) {
  'en' => 'Installed version $version',
  'uk' => 'Встановлено версію $version',
  _ => 'Установлена версия $version',
};

String trRetroEpisodesCount(int count) => switch (LettL10n.lang) {
  'en' => '$count ep.',
  'uk' => '$count сер.',
  _ => '$count сер.',
};

String trRetroMinutesCount(int count) => switch (LettL10n.lang) {
  'en' => '$count min',
  'uk' => '$count хв',
  _ => '$count мин',
};

String trUndatedCompleted(int count) => switch (LettL10n.lang) {
  'en' => 'Completed without date: $count.',
  'uk' => 'Виконано без дати: $count.',
  _ => 'Выполнено без даты: $count.',
};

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

const Map<String, String> _ukMap = {
  // General & Navigation
  'Очередь': 'Черга',
  'Дела': 'Справи',
  'Статистика': 'Статистика',
  'Ещё': 'Ще',
  'Настройки': 'Налаштування',
  'Язык': 'Мова',
  'Системный': 'Системна',
  'Отмена': 'Скасувати',
  'Отменить': 'Скасувати',
  'Сохранить': 'Зберегти',
  'Закрыть': 'Закрити',
  'Удалить': 'Видалити',
  'Подтвердить': 'Підтвердити',
  'Изменить': 'Змінити',
  'Добавить': 'Додати',
  'Сбросить': 'Скинути',
  'Убрать': 'Прибрати',
  'Открыть': 'Відкрити',
  'Найти': 'Знайти',
  'Вставить': 'Вставити',
  'Выбрать файл…': 'Вибрати файл…',
  'Меню': 'Меню',
  'Назад': 'Назад',
  'Вперёд': 'Уперед',
  'Свернуть': 'Згорнути',
  'Восстановить': 'Відновити',
  'Развернуть': 'Розгорнути',
  'Поверх окон': 'Поверх вікон',
  'Скрыть в трей': 'Згорнути у трей',
  'О приложении': 'Про застосунок',
  'Выход': 'Вихід',
  'О LettList': 'Про LettList',
  'Единый клиент Windows и Android на Flutter.':
      'Єдиний клієнт Windows та Android на Flutter.',
  'Дополнительно': 'Додатково',
  'Синхронизировать сейчас': 'Синхронізувати зараз',
  'Открыть папку данных': 'Відкрити папку даних',
  'Синхронизировано.': 'Синхронізовано.',
  'Синхронизация завершена': 'Синхронізацію завершено',

  // Statuses & Categories & Kinds
  'Все статусы': 'Усі статуси',
  'В планах': 'У планах',
  'Смотрю': 'Дивлюся',
  'Просмотрено': 'Переглянуто',
  'Тайтлы': 'Тайтли',
  'Чтение': 'Читання',
  'Ссылки': 'Посилання',
  'Сохранённые ссылки': 'Збережені посилання',
  'Аниме': 'Аніме',
  'Анимация': 'Анімація',
  'Сериал': 'Серіал',
  'Фильм': 'Фільм',
  'Манга': 'Манґа',
  'Ранобэ': 'Ранобе',
  'Все': 'Усі',
  'Подборки': 'Добірки',
  'Раздел': 'Розділ',
  'Подборка': 'Добірка',
  'Все подборки': 'Усі добірки',
  'Без подборки': 'Без добірки',
  'Статус': 'Статус',

  // Queue & Filters
  'Очередь просмотра': 'Черга перегляду',
  'Добавить тайтл': 'Додати тайтл',
  'Добавить просмотренный': 'Додати переглянутий',
  'Просмотренный тайтл': 'Переглянутий тайтл',
  'Поиск в списке': 'Пошук у списку',
  'Название или ссылка': 'Назва або посилання',
  'Найти в списке': 'Знайти у списку',
  'Очистить поиск': 'Очистити пошук',
  'Дважды щёлкните по строке, чтобы открыть · Перетаскивайте для порядка · ПКМ для действий':
      'Двічі клацніть по рядку, щоб відкрити · Перетягуйте для порядку · ПКМ для дій',
  'Очередь пока пуста': 'Черга поки що порожня',
  'Войдите в LettID для синхронизации или добавьте первый тайтл.':
      'Увійдіть у LettID для синхронізації або додайте перший тайтл.',
  'Перенеси свою очередь с компьютера': 'Перенеси свою чергу з комп’ютера',
  'Укажи адрес и ключ моста или добавь первый тайтл.':
      'Вкажи адресу та ключ мосту або додай перший тайтл.',
  'Подключить мост': 'Підключити міст',
  'Ничего не найдено.': 'Нічого не знайдено.',
  'В этом списке пока пусто.': 'У цьому списку поки що порожньо.',
  'Сортировка': 'Сортування',
  'По порядку': 'За порядком',
  'Дата (новые)': 'Дата (нові)',
  'Дата (старые)': 'Дата (старі)',
  'Оценка (высокие)': 'Оцінка (високі)',
  'Оценка (низкие)': 'Оцінка (низькі)',
  'Длиннее (серии)': 'Довші (серії)',
  'Короче (серии)': 'Коротші (серії)',
  'Длительность': 'Тривалість',
  'Любая длит.': 'Будь-яка трив.',
  'Фильм (1 эп.)': 'Фільм (1 еп.)',
  'До 13 серий': 'До 13 серій',
  '14–26 серий': '14–26 серій',
  '27+ серий': '27+ серій',

  // Context Menus & Collections
  'Действия с подборкой': 'Дії з добіркою',
  'Назначить подборку': 'Призначити добірку',
  'Переименовать подборку': 'Перейменувати добірку',
  'Добавить запись в подборку': 'Додати запис у добірку',
  'Убрать подборку': 'Прибрати добірку',
  'Удалить подборку и записи': 'Видалити добірку та записи',
  'Введи название подборки.': 'Введи назву добірки.',
  'Название подборки': 'Назва добірки',
  'Открыть карточку': 'Відкрити картку',
  'Редактировать тайтл': 'Редагувати тайтл',
  'Статус: Смотрю': 'Статус: Дивлюся',
  'Статус: В планах': 'Статус: У планах',
  'Статус: Просмотрено': 'Статус: Переглянуто',
  'Дата продолжения': 'Дата продовження',
  'Открыть ссылку': 'Відкрити посилання',
  'Открыть закладку': 'Відкрити закладку',
  'Удалить из очереди': 'Видалити з черги',
  'Тайтл удалён из очереди.': 'Тайтл видалено з черги.',
  'Добавлено в очередь.': 'Додано до черги.',

  // TitlePage & Rating & Criteria & Notes & Episodes
  'Тайтл': 'Тайтл',
  'Действия с тайтлом': 'Дії з тайтлом',
  'Найти в каталоге': 'Знайти в каталозі',
  'Сезоны вручную': 'Сезони вручну',
  'Настроить сезоны': 'Налаштувати сезони',
  'Изменить карточку': 'Змінити картку',
  'Оценка': 'Оцінка',
  'Не оценено': 'Не оцінено',
  'Убрать оценку': 'Прибрати оцінку',
  'Оценка по 5 критериям': 'Оцінка за 5 критеріями',
  'Сюжет': 'Сюжет',
  'Персонажи': 'Персонажі',
  'Визуал': 'Візуал',
  'Звук': 'Звук',
  'Темп': 'Темп',
  'Изменено': 'Змінено',
  'Оценка сохранена.': 'Оцінку збережено.',
  'Заметки': 'Нотатки',
  'Заметки к тайтлу…': 'Нотатки до тайтла…',
  'Заметки сохранены.': 'Нотатки збережено.',
  'Продолжение будет': 'Продовження буде',
  'Напомнить за 3 дня до выхода': 'Нагадати за 3 дні до виходу',
  'Продолжение тайтла': 'Продовження тайтла',
  'Укажите дату выхода продолжения — приложение напомнит за 3 дня до неё.':
      'Вкажіть дату виходу продовження — застосунок нагадає за 3 дні до неї.',
  'Дата продолжения убрана.': 'Дату продовження прибрано.',
  'Через неделю': 'За тиждень',
  'Через месяц': 'За місяць',
  'Через 3 месяца': 'За 3 місяці',
  'Выбрать дату…': 'Вибрати дату…',
  'Убрать дату': 'Прибрати дату',
  'Эпизоды': 'Епізоди',
  'Привяжи каталог или задай количество серий.':
      'Прив’яжи каталог або задай кількість серій.',
  'Сезон': 'Сезон',
  'Серия': 'Серія',
  'Снять отметку': 'Зняти позначку',
  'Серия просмотрена': 'Серію переглянуто',
  'Отметка снята.': 'Позначку знято.',
  'Не удалось открыть ссылку.': 'Не вдалося відкрити посилання.',
  'Список серий обновлён.': 'Список серій оновлено.',
  'Сезоны сохранены.': 'Сезони збережено.',
  'Количество серий в каждом сезоне через запятую, например 12, 24.':
      'Кількість серій у кожному сезоні через кому, наприклад 12, 24.',
  'Серии по сезонам': 'Серії за сезонами',
  'Минут на серию (необязательно)': 'Хвилин на серію (необов’язково)',
  'Например 24': 'Наприклад 24',
  'Укажи от 1 до 1000 серий на сезон и до 5000 всего.':
      'Вкажи від 1 до 1000 серій на сезон і до 5000 загалом.',
  'Укажи от 0 до 600 минут на серию.': 'Вкажи від 0 до 600 хвилин на серію.',
  'Карточка TVmaze': 'Картка TVmaze',

  // Continue Card
  'Продолжить просмотр': 'Продовжити перегляд',
  'Продолжить': 'Продовжити',
  'Свернуть панель': 'Згорнути панель',
  'Развернуть панель': 'Розгорнути панель',
  'Сведения о тайтле': 'Відомості про тайтл',

  // Add / Edit Title Sheet
  'Новая запись': 'Новий запис',
  'Запись добавлена.': 'Запис додано.',
  'Карточка обновлена.': 'Картку оновлено.',
  'Просмотренный тайтл добавлен.': 'Переглянутий тайтл додано.',
  'Добавить вручную': 'Додати вручну',
  'Название': 'Назва',
  'Название тайтла': 'Назва тайтла',
  'Заполнить автоматически': 'Заповнити автоматично',
  'Сначала введи название тайтла.': 'Спочатку введи назву тайтла.',
  'Ничего не нашлось — проверь название или заполни вручную.':
      'Нічого не знайшлося — перевір назву або заповни вручну.',
  'Каталог временно недоступен.': 'Каталог тимчасово недоступний.',
  'Обложка': 'Обкладинка',
  'Ссылка https://... или локальный файл':
      'Посилання https://... або локальний файл',
  'Ссылка на страницу': 'Посилання на сторінку',
  'Например: очередь': 'Наприклад: черга',
  'Тип': 'Тип',
  'Дата просмотра': 'Дата перегляду',
  '15.12.2026 или до марта 2019': '15.12.2026 або до березня 2019',
  'Выбрать дату': 'Вибрати дату',
  'Оценка (0–10)': 'Оцінка (0–10)',
  'Например 8.5': 'Наприклад 8.5',
  'Серии (необязательно)': 'Серії (необов’язково)',
  'Например 12': 'Наприклад 12',
  'Минуты всего (необязательно)': 'Хвилин усього (необов’язково)',
  'Например 288': 'Наприклад 288',
  'Зачесть в статистику на дату просмотра':
      'Зарахувати до статистики на дату перегляду',
  'Введи название тайтла.': 'Введи назву тайтла.',
  'Обложка должна быть ссылкой http(s):// или локальным файлом.':
      'Обкладинка має бути посиланням http(s):// або локальним файлом.',
  'Ссылка на страницу должна быть http:// или https://.':
      'Посилання на сторінку має бути http:// або https://.',
  'Оценка должна быть числом от 0 до 10.':
      'Оцінка має бути числом від 0 до 10.',
  'Укажи корректное число серий.': 'Вкажи коректну кількість серій.',
  'Укажи корректное число минут.': 'Вкажи коректну кількість хвилин.',
  'Поддерживаются PNG, JPEG, WebP или BMP до 10 МБ.':
      'Підтримуються PNG, JPEG, WebP або BMP до 10 МБ.',
  'В буфере нет изображения или ссылки http(s)://.':
      'У буфері немає зображення або посилання http(s)://.',

  // Catalog
  'Поиск в Shikimori': 'Пошук у Shikimori',
  'Поиск в TVmaze': 'Пошук у TVmaze',
  'Введи хотя бы два символа.': 'Введи щонайменше два символи.',
  'Совпадений нет. Попробуй другое название или источник.':
      'Збігів немає. Спробуй іншу назву або джерело.',
  'Не удалось загрузить список серий.': 'Не вдалося завантажити список серій.',
  'Данные об аниме · Shikimori': 'Дані про аніме · Shikimori',
  'Данные о сериалах · TVmaze': 'Дані про серіали · TVmaze',
  'Закладка': 'Закладка',
  'Введи название и, если нужно, ссылку HTTP(S).':
      'Введи назву та, за потреби, посилання HTTP(S).',

  // Tasks
  'Добавить дело': 'Додати справу',
  'Новое дело': 'Нова справа',
  'Изменить дело': 'Змінити справу',
  'Удалить дело': 'Видалити справу',
  'Что нужно сделать?': 'Що потрібно зробити?',
  'Баннер': 'Банер',
  'Ссылка на обложку (необязательно)':
      'Посилання на обкладинку (необов’язково)',
  'Назначить напоминание': 'Призначити нагадування',
  'Очистить напоминание': 'Очистити нагадування',
  'Через час': 'За годину',
  'Завтра в 09:00': 'Завтра о 09:00',
  'Без напоминания': 'Без нагадування',
  'Добавьте первое дело и при необходимости назначьте напоминание.':
      'Додайте першу справу та за потреби призначте нагадування.',
  'Выполнено': 'Виконано',
  'Действия с делом': 'Дії зі справою',
  'Вернуть в список': 'Повернути до списку',
  'Выполнить дело': 'Виконати справу',
  'Выполнить': 'Виконати',
  'Дело выполнено.': 'Справу виконано.',
  'Дело возвращено.': 'Справу повернуто.',
  'Дело удалено.': 'Справу видалено.',
  'Дело добавлено.': 'Справу додано.',
  'Дело обновлено.': 'Справу оновлено.',
  'Введите название дела.': 'Введіть назву справи.',
  'Введите ссылку на изображение с https:// или http://.':
      'Введіть посилання на зображення з https:// або http://.',
  'Свернуть подзадачи': 'Згорнути підзавдання',
  'Показать подзадачи': 'Показати підзавдання',
  'Добавить подзадачу': 'Додати підзавдання',
  'Новая подзадача…': 'Нове підзавдання…',
  'Добавить вложенную подзадачу': 'Додати вкладене підзавдання',
  'Вложенная подзадача…': 'Вкладене підзавдання…',
  'Развернуть ветку': 'Розгорнути гілку',
  'Свернуть ветку': 'Згорнути гілку',
  'Переименовать': 'Перейменувати',
  'Переименовать подзадачу': 'Перейменувати підзавдання',

  // Statistics
  '7 дней': '7 днів',
  'Месяц': 'Місяць',
  'Год': 'Рік',
  'История просмотра и дела': 'Історія перегляду та справи',
  'Выполнено за период': 'Виконано за період',
  'Открыто сейчас': 'Відкрито зараз',
  'Всего выполнено': 'Усього виконано',
  'История просмотра': 'Історія перегляду',
  'Минуты': 'Хвилини',
  'Просмотрено серий': 'Переглянуто серій',
  'Время просмотра': 'Час перегляду',
  'Открытий тайтлов': 'Відкриттів тайтлів',
  'Недавнее': 'Нещодавнє',
  'За этот период записей просмотра нет.':
      'За цей період записів перегляду немає.',
  'Открыта ссылка': 'Відкрито посилання',
  'Открыто': 'Відкрито',

  // Settings & Themes & Updates & Storage
  'Тема': 'Тема',
  'Все темы': 'Усі теми',
  'Левое меню': 'Ліве меню',
  'Сверху': 'Зверху',
  'По центру': 'По центру',
  'Приложение': 'Застосунок',
  'Обновления': 'Оновлення',
  'Проверить релизы на GitHub': 'Перевірити релізи на GitHub',
  'Проверить обновления': 'Перевірити оновлення',
  'Папка данных': 'Папка даних',
  'Перенос…': 'Перенесення…',
  'Изменить…': 'Змінити…',
  'В папке уже есть данные': 'У папці вже є дані',
  'Открыть из папки': 'Відкрити з папки',
  'Перенести текущие': 'Перенести поточні',
  'Папка данных изменена и библиотека перенесена.':
      'Папку даних змінено і бібліотеку перенесено.',
  'Открыта библиотека из выбранной папки.':
      'Відкрито бібліотеку з вибраної папки.',
  'Не удалось переключить папку данных.': 'Не вдалося перемкнути папку даних.',
  'Серебро': 'Срібло',
  'Индиго': 'Індиго',
  'Сумерки': 'Сутінки',
  'Изумруд': 'Смарагд',
  'Закат': 'Захід сонця',
  'Океан': 'Океан',
  'Сакура': 'Сакура',
  'Мокко': 'Моко',
  'Лес': 'Ліс',
  'Темы': 'Теми',
  'Обновлений нет.': 'Оновлень немає.',
  'Не удалось проверить обновления. Попробуй ещё раз.':
      'Не вдалося перевірити оновлення. Спробуй ще раз.',
  'Не удалось открыть браузер.': 'Не вдалося відкрити браузер.',
  'Версия приложения недоступна': 'Версія застосунку недоступна',
  'Читаю версию приложения…': 'Читаю версію застосунку…',
  'Проверяю…': 'Перевіряю…',
  'Открыть релиз': 'Відкрити реліз',
  'Скачать APK': 'Завантажити APK',
  'Неверный номер версии.': 'Неправильний номер версії.',
  'Не удалось прочитать опубликованный релиз.':
      'Не вдалося прочитати опублікований реліз.',
  'GitHub Releases недоступен.': 'GitHub Releases недоступний.',
  'GitHub вернул некорректный релиз.': 'GitHub повернув некоректний реліз.',
  'Не удалось прочитать версию приложения.':
      'Не вдалося прочитати версію застосунку.',

  // Profile, LettID, LettHub, Bridge, QR
  'Профиль': 'Профіль',
  'Профиль и синхронизация': 'Профіль і синхронізація',
  'Аккаунт LettID': 'Акаунт LettID',
  'Профиль LettID': 'Профіль LettID',
  'Профиль LettList': 'Профіль LettList',
  'Войти через LettID': 'Увійти через LettID',
  'Войти': 'Увійти',
  'Подключено': 'Підключено',
  'Подключение': 'Підключення',
  'Устройства': 'Пристрої',
  'Управлять аккаунтом': 'Керувати акаунтом',
  'Выйти': 'Вийти',
  'Не подключено': 'Не підключено',
  'Онлайн': 'Онлайн',
  'Нет связи': 'Немає зв’язку',
  'Проверка…': 'Перевірка…',
  'Офлайн': 'Офлайн',
  'Синхронизация…': 'Синхронізація…',
  'Синхронизирую…': 'Синхронізую…',
  'Синхронизировать': 'Синхронізувати',
  'Сервер': 'Сервер',
  'Синхронизация': 'Синхронізація',
  'Ещё не синхронизировалось': 'Ще не синхронізувалося',
  'Готовлю код…': 'Готую код…',
  'Подключить устройство': 'Підключити пристрій',
  'Аватар обновлён.': 'Аватар оновлено.',
  'Выбор фото недоступен на этом устройстве.':
      'Вибір фото недоступний на цьому пристрої.',
  'Не удалось выбрать фото.': 'Не вдалося вибрати фото.',
  'Не удалось загрузить аватар.': 'Не вдалося завантажити аватар.',
  'Аватар удалён.': 'Аватар видалено.',
  'Изменить аватар': 'Змінити аватар',
  'Удалить аватар': 'Видалити аватар',
  'Изменить имя': 'Змінити ім’я',
  'Не удалось создать код.': 'Не вдалося створити код.',
  'Для удаления устройств откройте «Управлять аккаунтом».':
      'Для видалення пристроїв відкрийте «Керувати акаунтом».',
  'давно': 'давно',
  'Убрать неактивные': 'Прибрати неактивні',
  'Это устройство': 'Цей пристрій',
  'Других устройств нет': 'Інших пристроїв немає',
  'Сканировать QR': 'Сканувати QR',
  'Сканировать QR-код': 'Сканувати QR-код',
  'Ввести 6-значный код': 'Ввести 6-значний код',
  'Логин и пароль': 'Логін і пароль',
  'Не удалось распознать QR-код.': 'Не вдалося розпізнати QR-код.',
  'Устройство подключено к профилю': 'Пристрій підключено до профілю',
  'Устройство привязано': 'Пристрій прив’язано',
  'Выйти из профиля?': 'Вийти з профілю?',
  'Локальная библиотека сохранится на этом устройстве.':
      'Локальна бібліотека збережеться на цьому пристрої.',
  'Вы вышли из профиля': 'Ви вийшли з профілю',
  'Укажи отображаемое имя.': 'Вкажи відображуване ім’я.',
  'Укажи имя устройства.': 'Вкажи назву пристрою.',
  'Профиль обновлён': 'Профіль оновлено',
  'Не удалось сохранить изменения.': 'Не вдалося зберегти зміни.',
  'Профиль и устройство': 'Профіль і пристрій',
  'Отображаемое имя': 'Відображуване ім’я',
  'Например, Алексей': 'Наприклад, Олексій',
  'Имя этого устройства': 'Назва цього пристрою',
  'ПК / Телефон': 'ПК / Телефон',
  'Сохраняю…': 'Зберігаю…',
  'Введите имя пользователя и пароль': 'Введіть ім’я користувача та пароль',
  'Профиль создан и синхронизирован': 'Профіль створено та синхронізовано',
  'Вход выполнен': 'Вхід виконано',
  'Вход недоступен. Проверь соединение.':
      'Вхід недоступний. Перевір з’єднання.',
  'Вход недоступен. Проверь соединение и хранилище устройства.':
      'Вхід недоступний. Перевір з’єднання та сховище пристрою.',
  'Новый профиль': 'Новий профіль',
  'Вход в профиль': 'Вхід у профіль',
  'Вход': 'Вхід',
  'Вход…': 'Вхід…',
  'Регистрация': 'Реєстрація',
  'Логин': 'Логін',
  'Необязательно': 'Необов’язково',
  'Пароль': 'Пароль',
  'Подключаюсь…': 'Підключаюся…',
  'Подключаю…': 'Підключаю…',
  'Подключение…': 'Підключення…',
  'Создать профиль': 'Створити профіль',
  'Создать аккаунт': 'Створити акаунт',
  'Создание…': 'Створення…',
  'Буфер обмена пуст': 'Буфер обміну порожній',
  'Не удалось распознать ссылку': 'Не вдалося розпізнати посилання',
  'Введите 6-значный код': 'Введіть 6-значний код',
  'Подключить по коду': 'Підключити за кодом',
  'Откройте на другом устройстве «Подключение → Подключить устройство» и введите 6-значный код или отсканируйте QR.':
      'Відкрийте на іншому пристрої «Підключення → Підключити пристрій» і введіть 6-значний код або відскануйте QR.',
  '6-значный код': '6-значний код',
  'Вставить из буфера': 'Вставити з буфера',
  'Подключить': 'Підключити',
  'Ссылка привязки скопирована': 'Посилання прив’язки скопійовано',
  'Код истёк — нажмите «Обновить код»':
      'Термін дії коду минув — натисніть «Оновити код»',
  'Скопировать ссылку': 'Скопіювати посилання',
  'Обновляю…': 'Оновлюю…',
  'Обновить код': 'Оновити код',
  'Выйти из LettHub': 'Вийти з LettHub',
  'Единый аккаунт Lett': 'Єдиний акаунт Lett',
  'Синхронизируй библиотеку, задачи и профиль через LettHub.':
      'Синхронізуй бібліотеку, завдання та профіль через LettHub.',
  'Адрес сервера LettHub': 'Адреса сервера LettHub',
  'Код / QR': 'Код / QR',
  'Имя пользователя': 'Ім’я користувача',
  'Имя пользователя (логин)': 'Ім’я користувача (логін)',
  'Отображаемое имя (необязательно)': 'Відображуване ім’я (необов’язково)',
  'Пароль (от 8 символов)': 'Пароль (від 8 символів)',
  '6-значный код или ссылка QR': '6-значний код або посилання QR',
  '123456 или lettudio://pair?d=...': '123456 або lettudio://pair?d=...',
  'Некорректный адрес сервера. Для LettID используется https://hub.lettcups.top.':
      'Некоректна адреса сервера. Для LettID використовується https://hub.lettcups.top.',
  'Для LettID используется https://hub.lettcups.top.':
      'Для LettID використовується https://hub.lettcups.top.',
  'Введи 6-значный код или ссылку lettudio://pair.':
      'Введи 6-значний код або посилання lettudio://pair.',
  'Неверный формат кода или QR-ссылки сопряжения.':
      'Неправильний формат коду або QR-посилання прив’язки.',
  'Мост LettList': 'Міст LettList',
  'Подключись по QR-коду, коду с ПК или введи адрес и ключ моста.':
      'Підключися за QR-кодом, кодом із ПК або введи адресу й ключ мосту.',
  'Адрес моста': 'Адреса мосту',
  'Удалённый адрес (необязательно)': 'Віддалена адреса (необов’язково)',
  'Ключ моста': 'Ключ мосту',
  'Показать ключ': 'Показати ключ',
  'Скрыть ключ': 'Приховати ключ',
  'Отключить мост': 'Відключити міст',
  'Мост отключён.': 'Міст відключено.',
  'Подключить мост?': 'Підключити міст?',
  'Адрес сервера': 'Адреса сервера',
  'Код с ПК': 'Код із ПК',
  'Камера недоступна. Разреши доступ к ней в настройках Android.':
      'Камера недоступна. Дозволь доступ до неї в налаштуваннях Android.',
  'Покажи QR-код подключения LettList.': 'Покажи QR-код підключення LettList.',
  'Наведи камеру на QR-код в LettList на ПК.':
      'Наведи камеру на QR-код у LettList на ПК.',
  'Сканирование камерой доступно на телефоне. Используйте 6-значный код подключения.':
      'Сканування камерою доступне на телефоні. Використовуйте 6-значний код підключення.',
  'Закрыть меню': 'Закрити меню',

  // Errors & Storage / Sync internals
  'Нет папки данных.': 'Немає папки даних.',
  'Не удалось открыть список LettList.': 'Не вдалося відкрити список LettList.',
  'Защищённое хранилище LettID недоступно.':
      'Захищене сховище LettID недоступне.',
  'Сессия LettHub истекла. Войдите снова.':
      'Сесія LettHub завершилася. Увійдіть знову.',
  'Дождись завершения текущей синхронизации.':
      'Дочекайся завершення поточної синхронізації.',
  'Эта библиотека уже привязана к другому LettID.':
      'Цю бібліотеку вже прив’язано до іншого LettID.',
  'Эта библиотека привязана к другому LettID.':
      'Цю бібліотеку прив’язано до іншого LettID.',
  'Сначала войди в аккаунт LettID.': 'Спочатку увійди в акаунт LettID.',
  'Нужен файл PNG или JPEG до 256 КиБ.':
      'Потрібен файл PNG або JPEG до 256 КіБ.',
  'Эта библиотека синхронизируется через LettID.':
      'Ця бібліотека синхронізується через LettID.',
  'Укажи хотя бы один адрес HTTP(S) моста.':
      'Вкажи принаймні одну адресу HTTP(S) мосту.',
  'Укажи адрес моста в локальной сети и ключ без пробелов.':
      'Вкажи адресу мосту в локальній мережі та ключ без пробілів.',
  'Сначала подключи мост LettList.': 'Спочатку підключи міст LettList.',
  'Мост отклонил ключ подключения.': 'Міст відхилив ключ підключення.',
  'Этот мост не поддерживает подключение по коду.':
      'Цей міст не підтримує підключення за кодом.',
  'Сервер не вернул код подключения.': 'Сервер не повернув код підключення.',
  'Не удалось связаться с мостом для создания кода.':
      'Не вдалося зв’язатися з мостом для створення коду.',
  'Укажи корректный адрес сервера моста.':
      'Вкажи коректну адресу сервера мосту.',
  'Введи 6-значный код подключения.': 'Введи 6-значний код підключення.',
  'Не удалось связаться с мостом по этому адресу.':
      'Не вдалося зв’язатися з мостом за цією адресою.',
  'Код недействителен, уже использован или истёк.':
      'Код недійсний, уже використаний або прострочений.',
  'QR-код недействителен или уже использован.':
      'QR-код недійсний або вже використаний.',
  'Мост отклонил QR-код.': 'Міст відхилив QR-код.',
  'Мост вернул слишком длинный ответ.': 'Міст повернув занадто довгу відповідь.',
  'Мост вернул некорректный ответ.': 'Міст повернув некоректну відповідь.',
  'Мост не вернул ключ подключения.': 'Міст не повернув ключ підключення.',
  'Не удалось связаться с мостом.': 'Не вдалося зв’язатися з мостом.',
  'Мост не ответил вовремя. Создай новый QR-код.':
      'Міст не відповів вчасно. Створи новий QR-код.',
  'Слишком много попыток. Попробуй позже.':
      'Занадто багато спроб. Спробуй пізніше.',
  'Сервер не вернул ключ моста.': 'Сервер не повернув ключ мосту.',
  'Сервер не ответил как мост LettList.':
      'Сервер не відповів як міст LettList.',
  'Мост недоступен.': 'Міст недоступний.',
  'Мост занят другим устройством. Повторим синхронизацию.':
      'Міст зайнятий іншим пристроєм. Повторимо синхронізацію.',
  'Мост недоступен. Изменения сохранены на телефоне.':
      'Міст недоступний. Зміни збережено на телефоні.',
  'Сервер LettHub недоступен. Изменения сохранены на телефоне.':
      'Сервер LettHub недоступний. Зміни збережено на телефоні.',
  'Список слишком велик.': 'Список занадто великий.',
  'Телефон не смог сохранить список.': 'Телефон не зміг зберегти список.',
  'Сервер LettHub вернул некорректный формат библиотеки.':
      'Сервер LettHub повернув некоректний формат бібліотеки.',
  'Сервер LettHub вернул некорректный формат записей библиотеки.':
      'Сервер LettHub повернув некоректний формат записів бібліотеки.',
  'Напоминание LettList': 'Нагадування LettList',
  'Продолжение LettList': 'Продовження LettList',
};
