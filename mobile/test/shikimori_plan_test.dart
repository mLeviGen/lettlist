import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lettlist/catalog.dart';
import 'package:lettlist/library.dart';

void main() {
  final franchise = (jsonDecode(
    File('test/fixtures/shikimori_kaguya.json').readAsStringSync(),
  ) as List)
      .cast<Map>()
      .map((item) => item.cast<String, dynamic>())
      .toList();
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
    expect(
      plan.episodes.where((e) => e['Season'] == 3).length,
      13,
    );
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
}
