import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lettlist/shikimori.dart';
import 'package:lettlist/library.dart';

void main() {
  final franchise = (jsonDecode(
    File('test/fixtures/shikimori_kaguya.json').readAsStringSync(),
  ) as List).cast<Map>().map((item) => item.cast<String, dynamic>()).toList();
  Fields entry(String id) => franchise.firstWhere((item) => item['id'] == id);

  test('first season brings the whole franchise, sequels required', () {
    final plan = shikimoriPlan(entry('37999'), franchise, 'Кагуя');
    final names = [for (final part in plan.parts) part['Name']];
    expect(names, [
      'Сезон 1',
      'Сезон 2',
      'OVA',
      'Сезон 3',
      'Первый поцелуй никогда не заканчивается',
      'Лестница во взрослую жизнь',
      'Фильм',
    ]);
    final required = {
      for (final part in plan.parts) part['Name']: part['Required'],
    };
    expect(required['Сезон 3'], isTrue);
    expect(required['Лестница во взрослую жизнь'], isTrue);
    expect(required['OVA'], isFalse);
    expect(plan.parts.first['Primary'], isTrue);
    expect(plan.episodes.where((e) => e['Season'] == 3).length, 13);
    expect(plan.episodes.first['Key'], 'shiki:37999:1:1');
    // Commercials and trailers are not watch parts.
    expect(plan.parts.any((p) => p['CatalogKey'] == '44270'), isFalse);
  });

  test('a later season leaves earlier ones optional', () {
    final plan = shikimoriPlan(entry('43608'), franchise, 'Кагуя 3');
    final byName = {for (final part in plan.parts) part['Name']: part};
    expect(byName['Сезон 1']!['Required'], isFalse);
    expect(byName['Сезон 3']!['Required'], isTrue);
    expect(byName['Сезон 3']!['Primary'], isTrue);
  });

  test('without franchise data the chosen entry is one season', () {
    final plan = shikimoriPlan(entry('40591'), const [], 'Кагуя 2');
    expect(plan.parts.single['Name'], 'Сезон 1');
    expect(plan.episodes.length, 12);
  });

  test('an old single-season title picks up the other seasons', () {
    final old = <String, dynamic>{
      'Id': 't1',
      'Name': 'Кагуя',
      'CatalogId': 37999,
      'CatalogUrl': 'https://shikimori.io/animes/37999',
      'WatchParts': [
        {
          'Season': 1,
          'Name': 'Сезон 1',
          'Required': true,
          'Primary': true,
          'Released': 12,
          'Total': 12,
        },
      ],
      'Episodes': [
        for (var n = 1; n <= 12; n++)
          {
            'Key': 'shiki:37999:1:$n',
            'Season': 1,
            'Number': n,
            'Name': 'Серия $n',
            'Minutes': 25,
          },
      ],
    };
    final merged = mergeShikimoriFamily(old, franchise)!;
    final parts = (merged['WatchParts'] as List).cast<Fields>();
    expect(parts.map((p) => p['Name']), contains('Сезон 3'));
    expect(parts.first['Primary'], isTrue);
    final keys = [for (final e in merged['Episodes'] as List) e['Key']];
    expect(keys.take(12), [for (var n = 1; n <= 12; n++) 'shiki:37999:1:$n']);
    expect(mergeShikimoriFamily(merged, franchise), isNull);
  });

  test('newly aired episodes appear, old ones are never dropped', () {
    final airing = [
      for (final item in franchise)
        if (item['id'] == '43608')
          {...item, 'status': 'ongoing', 'episodesAired': 11}
        else
          item,
    ];
    final plan = shikimoriPlan(
      airing.firstWhere((e) => e['id'] == '43608'),
      airing,
      '',
    );
    final title = <String, dynamic>{
      'Id': 't2',
      'Name': 'Кагуя 3',
      'WatchParts': [
        for (final part in plan.parts)
          part['CatalogKey'] == '43608' ? {...part, 'Released': 10} : part,
      ],
      'Episodes': plan.episodes,
    };
    final merged = mergeShikimoriFamily(title, airing)!;
    final season3 = (merged['WatchParts'] as List).cast<Fields>().firstWhere(
      (p) => p['CatalogKey'] == '43608',
    );
    expect(season3['Released'], 11);
    expect(season3['Total'], 13);

    final lagging = [
      for (final item in airing)
        item['id'] == '43608' ? {...item, 'episodesAired': 9} : item,
    ];
    final kept = mergeShikimoriFamily(merged, lagging);
    expect(kept, isNull);
  });
}
