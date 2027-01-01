import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lettlist/library.dart';

void main() {
  late Directory folder;
  late MobileLibrary library;

  setUp(() async {
    folder = Directory.systemTemp.createTempSync('lettlist-idea-');
    library = MobileLibrary(File('${folder.path}/library.json'));
    await library.load();
  });

  tearDown(() async {
    await library.flush();
    library.dispose();
    folder.deleteSync(recursive: true);
  });

  const five = {
    'plot': 8.0,
    'characters': 7.0,
    'visual': 9.0,
    'sound': 6.0,
    'pacing': 5.0,
  };

  void put([Fields extra = const {}]) => library.putTitleWithStatus({
    ...newTitle('Тайтл'),
    'Id': 't',
    ...extra,
  }, 'done');
  Fields current() => library.title('t')!;

  test('оценка без «Идеи» не меняется сама', () async {
    put({'Rating': 7.0, 'RatingCriteria': five});
    final before = pack(current());
    await library.flush();
    library.dispose();
    library = MobileLibrary(File('${folder.path}/library.json'));
    await library.load();
    expect(pack(current()), before);
    expect(library.titleRating(current()), 7.0);
    expect(library.titleRatingCriteria(current()), five);

    library.saveTitleRating('t', rating: 7.0, criteria: five);
    expect(pack(current()), before);
  });

  test('«Идея» входит в среднее и хранится отдельным полем', () {
    put({'Rating': 7.0, 'RatingCriteria': five});
    library.setTitleRatingCriterion('t', 'idea', 10);
    expect(library.titleRating(current()), 7.5);
    expect(library.titleRatingCriteria(current()), {...five, 'idea': 10.0});
    expect(current()['RatingCriteria'], five);
    expect(current()['RatingIdea'], 10.0);

    library.setTitleRatingCriterion('t', 'idea', null);
    expect(library.titleRating(current()), 7.0);
    expect(current().containsKey('RatingIdea'), isFalse);
  });

  test('можно поставить одну «Идею» и сбросить оценку', () {
    put();
    library.saveTitleRating('t', rating: 9, criteria: {'idea': 9});
    expect(library.titleRatingCriteria(current()), {'idea': 9.0});
    expect(current().containsKey('RatingCriteria'), isFalse);
    library.setTitleRating('t', null);
    expect(library.titleRatingCriteria(current()), isEmpty);
    expect(current().containsKey('RatingIdea'), isFalse);
  });

  test('правка в версии с пятью критериями не теряет «Идею»', () {
    put({'Rating': 7.5, 'RatingCriteria': five, 'RatingIdea': 10.0});
    // Старая версия переписывает RatingCriteria и Rating, остальное сохраняет.
    library.putTitle({
      ...current(),
      'RatingCriteria': {...five, 'plot': 3.0},
      'Rating': 6.0,
    });
    expect(library.titleRatingCriteria(current())['idea'], 10.0);
    expect(library.titleRating(current()), 6.0);

    // Сброс оценки в старой версии оставляет поле, но оценкой оно не считается.
    final cleared = Fields.of(current())
      ..remove('Rating')
      ..remove('RatingCriteria');
    library.putTitle(cleared);
    expect(library.titleRatingCriteria(current()), isEmpty);
  });
}
