import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'haptics.dart';
import 'library.dart';
import 'poster_cache.dart';
import 'themes.dart';
import 'ui_parts.dart';

/// Сводка очереди просмотра: сколько тайтлов, серий и времени осталось.

String _t(String ru, String en, String uk) => switch (LettL10n.lang) {
  'en' => en,
  'uk' => uk,
  _ => ru,
};

String _plural(int n, String one, String few, String many) {
  final mod10 = n % 10;
  final mod100 = n % 100;
  if (mod10 == 1 && mod100 != 11) return one;
  if (mod10 >= 2 && mod10 <= 4 && (mod100 < 12 || mod100 > 14)) return few;
  return many;
}

String trEpisodesCount(int n) => switch (LettL10n.lang) {
  'en' => '$n ${n == 1 ? 'episode' : 'episodes'}',
  'uk' => '$n ${_plural(n, 'серія', 'серії', 'серій')}',
  _ => '$n ${_plural(n, 'серия', 'серии', 'серий')}',
};

String trTitlesCount(int n) => switch (LettL10n.lang) {
  'en' => '$n ${n == 1 ? 'title' : 'titles'}',
  'uk' => '$n ${_plural(n, 'тайтл', 'тайтли', 'тайтлів')}',
  _ => '$n ${_plural(n, 'тайтл', 'тайтла', 'тайтлов')}',
};

/// «12 ч 30 мин», «3 д 4 ч» — коротко, для плашек.
String trShortDuration(int minutes) {
  final d = minutes ~/ (60 * 24);
  final h = (minutes % (60 * 24)) ~/ 60;
  final m = minutes % 60;
  final (dd, hh, mm) = switch (LettL10n.lang) {
    'en' => ('d', 'h', 'min'),
    'uk' => ('д', 'год', 'хв'),
    _ => ('д', 'ч', 'мин'),
  };
  if (d > 0) return h > 0 ? '$d $dd $h $hh' : '$d $dd';
  if (h > 0) return m > 0 ? '$h $hh $m $mm' : '$h $hh';
  return '$m $mm';
}

// ───────────────────────── Сводка очереди ─────────────────────────

class QueueTitleInfo {
  const QueueTitleInfo({
    required this.title,
    required this.status,
    required this.seen,
    required this.total,
    required this.left,
    required this.minutesLeft,
    required this.waitsForRelease,
  });

  final Fields title;
  final String status;
  final int seen;
  final int total;
  final int left;
  final int minutesLeft;
  final bool waitsForRelease;
}

class QueueStats {
  const QueueStats({
    required this.watching,
    required this.planned,
    required this.episodesLeft,
    required this.minutesLeft,
    required this.minutesEstimated,
    required this.waiting,
    required this.items,
  });

  final int watching;
  final int planned;
  final int episodesLeft;
  final int minutesLeft;

  /// Часть серий без длительности — время посчитано примерно.
  final bool minutesEstimated;
  final int waiting;
  final List<QueueTitleInfo> items;

  bool get isEmpty => watching == 0 && planned == 0;

  static QueueStats of(MobileLibrary library) {
    var watching = 0;
    var planned = 0;
    var episodesLeft = 0;
    var minutesLeft = 0;
    var estimated = false;
    var waiting = 0;
    final items = <QueueTitleInfo>[];
    for (final title in library.titles) {
      if (category(title) != 'Тайтлы') continue;
      final id = title['Id'] as String?;
      if (id == null) continue;
      final status = library.status(id);
      if (status != 'watching' && status != 'planned') continue;
      if (status == 'watching') {
        watching++;
      } else {
        planned++;
      }
      final required = library.requiredEpisodes(title);
      var seen = 0;
      var left = 0;
      var known = 0;
      var knownCount = 0;
      var unknown = 0;
      for (final ep in required) {
        final minutes = (ep['Minutes'] as num?)?.toInt() ?? 0;
        if (library.watched(id, '${ep['Key']}')) {
          seen++;
          continue;
        }
        left++;
        if (minutes > 0) {
          known += minutes;
          knownCount++;
        } else {
          unknown++;
        }
      }
      var titleMinutes = known;
      if (unknown > 0) {
        estimated = true;
        final avg = knownCount > 0 ? known ~/ knownCount : 24;
        titleMinutes += unknown * avg;
      }
      final waits = library.waitsForRelease(title);
      if (waits) waiting++;
      episodesLeft += left;
      minutesLeft += titleMinutes;
      items.add(
        QueueTitleInfo(
          title: title,
          status: status,
          seen: seen,
          total: required.length,
          left: left,
          minutesLeft: titleMinutes,
          waitsForRelease: waits,
        ),
      );
    }
    items.sort((a, b) {
      final byStatus = (a.status == 'watching' ? 0 : 1).compareTo(
        b.status == 'watching' ? 0 : 1,
      );
      if (byStatus != 0) return byStatus;
      return a.minutesLeft.compareTo(b.minutesLeft);
    });
    return QueueStats(
      watching: watching,
      planned: planned,
      episodesLeft: episodesLeft,
      minutesLeft: minutesLeft,
      minutesEstimated: estimated,
      waiting: waiting,
      items: items,
    );
  }
}

/// Строка плашек под заголовком очереди. Нажатие открывает подробности.
class QueueSummaryBar extends StatelessWidget {
  const QueueSummaryBar({
    required this.library,
    this.onOpenTitle,
    this.scrollPadding,
    super.key,
  });

  final MobileLibrary library;
  final void Function(BuildContext context, Fields title)? onOpenTitle;

  /// Если задано — плашки в одну строку с горизонтальной прокруткой
  /// (телефон), иначе переносятся (ПК).
  final EdgeInsets? scrollPadding;

  @override
  Widget build(BuildContext context) {
    final lt = context.lt;
    final stats = QueueStats.of(library);
    final pills = <Widget>[
      _pill(
        context,
        Icons.play_circle_outline_rounded,
        '${stats.watching} ${_t('смотрю', 'watching', 'дивлюся')}',
      ),
      _pill(
        context,
        Icons.bookmark_outline_rounded,
        '${stats.planned} ${_t('в планах', 'planned', 'у планах')}',
      ),
      if (stats.episodesLeft > 0) ...[
        _pill(
          context,
          Icons.movie_outlined,
          _t(
            'осталось ${trEpisodesCount(stats.episodesLeft)}',
            '${trEpisodesCount(stats.episodesLeft)} left',
            'залишилось ${trEpisodesCount(stats.episodesLeft)}',
          ),
        ),
        _pill(
          context,
          Icons.schedule_rounded,
          '${stats.minutesEstimated ? '≈ ' : ''}${trShortDuration(stats.minutesLeft)}',
        ),
      ],
      if (stats.waiting > 0)
        _pill(
          context,
          Icons.hourglass_empty_rounded,
          '${stats.waiting} ${_t('ждут серий', 'awaiting episodes', 'чекають серій')}',
        ),
    ];
    final infoIcon = Icon(
      Icons.info_outline_rounded,
      size: 15,
      color: lt.quiet,
    );
    final bar = Semantics(
      button: true,
      label: _t('Об очереди', 'Queue info', 'Про чергу'),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: stats.isEmpty
              ? null
              : () {
                  LettHaptics.tap();
                  unawaited(
                    showQueueInfo(context, library, onOpenTitle: onOpenTitle),
                  );
                },
          child: Padding(
            padding: scrollPadding != null
                ? const EdgeInsets.symmetric(vertical: 2)
                : const EdgeInsets.fromLTRB(0, 2, 5, 2),
            child: scrollPadding != null
                ? SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: scrollPadding,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (var i = 0; i < pills.length; i++) ...[
                          if (i > 0) const SizedBox(width: 6),
                          pills[i],
                        ],
                        if (!stats.isEmpty) ...[
                          const SizedBox(width: 6),
                          infoIcon,
                        ],
                      ],
                    ),
                  )
                : Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [...pills, if (!stats.isEmpty) infoIcon],
                  ),
          ),
        ),
      ),
    );
    // На ПК подсветка наведения — только по ширине плашек, а не на всю
    // строку.
    if (scrollPadding != null) return bar;
    return Align(alignment: AlignmentDirectional.centerStart, child: bar);
  }

  Widget _pill(BuildContext context, IconData icon, String label) {
    final lt = context.lt;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: lt.surface,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: lt.edge),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: lt.dim),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: lt.dim,
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> showQueueInfo(
  BuildContext context,
  MobileLibrary library, {
  void Function(BuildContext context, Fields title)? onOpenTitle,
}) {
  return showAdaptiveModal<void>(
    context,
    maxWidth: 520,
    builder: (sheetContext) => ListenableBuilder(
      listenable: library,
      builder: (context, _) =>
          _QueueInfoSheet(stats: QueueStats.of(library), onOpen: (title) {
            Navigator.of(sheetContext).pop();
            onOpenTitle?.call(context, title);
          }),
    ),
  );
}

class _QueueInfoSheet extends StatelessWidget {
  const _QueueInfoSheet({required this.stats, required this.onOpen});

  final QueueStats stats;
  final ValueChanged<Fields> onOpen;

  @override
  Widget build(BuildContext context) {
    final lt = context.lt;
    final totalTitles = stats.watching + stats.planned;
    final perDay = stats.minutesLeft > 0 ? (stats.minutesLeft / 60).ceil() : 0;
    Widget metric(String value, String label) => Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          color: lt.raised,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: lt.edge),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: lt.ink,
                fontSize: 17,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 2),
            Text(label, style: TextStyle(color: lt.dim, fontSize: 11.5)),
          ],
        ),
      ),
    );

    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 4),
            child: Text(
              _t('Об очереди', 'Queue info', 'Про чергу'),
              style: TextStyle(
                color: lt.ink,
                fontSize: 19,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
            child: Text(
              '${trTitlesCount(totalTitles)} · '
              '${stats.watching} ${_t('смотрю', 'watching', 'дивлюся')} · '
              '${stats.planned} ${_t('в планах', 'planned', 'у планах')}',
              style: TextStyle(color: lt.dim, fontSize: 13),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                metric(
                  '${stats.episodesLeft}',
                  _t('серий осталось', 'episodes left', 'серій залишилось'),
                ),
                const SizedBox(width: 8),
                metric(
                  '${stats.minutesEstimated ? '≈ ' : ''}${trShortDuration(stats.minutesLeft)}',
                  _t('до конца очереди', 'to finish the queue', 'до кінця черги'),
                ),
                const SizedBox(width: 8),
                metric(
                  '${stats.waiting}',
                  _t('ждут новых серий', 'awaiting episodes', 'чекають нових серій'),
                ),
              ],
            ),
          ),
          if (perDay > 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
              child: Text(
                _t(
                  'По часу в день — примерно $perDay ${_plural(perDay, 'день', 'дня', 'дней')}.',
                  'At an hour a day — about $perDay ${perDay == 1 ? 'day' : 'days'}.',
                  'По годині на день — приблизно $perDay ${_plural(perDay, 'день', 'дні', 'днів')}.',
                ),
                style: TextStyle(color: lt.quiet, fontSize: 12),
              ),
            ),
          const SizedBox(height: 10),
          Flexible(
            child: ListView.builder(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
              itemCount: stats.items.length,
              itemBuilder: (context, index) {
                final item = stats.items[index];
                final title = item.title;
                final progress = item.total > 0 ? item.seen / item.total : 0.0;
                return InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => onOpen(title),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 7,
                    ),
                    child: Row(
                      children: [
                        CachedPoster(
                          url: title['Poster'] as String?,
                          width: 30,
                          height: 40,
                          radius: 6,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${title['Name'] ?? ''}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: lt.ink,
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 4),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(3),
                                child: LinearProgressIndicator(
                                  value: progress,
                                  minHeight: 3,
                                  backgroundColor: lt.edge,
                                  color: lt.accent,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              item.total > 0
                                  ? '${item.seen} / ${item.total}'
                                  : tr(statuses[item.status] ?? ''),
                              style: TextStyle(color: lt.dim, fontSize: 12),
                            ),
                            if (item.minutesLeft > 0)
                              Text(
                                trShortDuration(item.minutesLeft),
                                style: TextStyle(
                                  color: lt.quiet,
                                  fontSize: 11.5,
                                ),
                              )
                            else if (item.waitsForRelease)
                              Text(
                                _t('ждёт серий', 'awaiting', 'чекає серій'),
                                style: TextStyle(
                                  color: lt.quiet,
                                  fontSize: 11.5,
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
