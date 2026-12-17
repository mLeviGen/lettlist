import 'dart:async';

import 'package:flutter/services.dart';

import 'l10n.dart';

/// Вибро-отклик интерфейса. Уровень хранится в настройках (MobileLibrary.vibration)
/// и меняется в окне «Язык и вибро».
class LettHaptics {
  LettHaptics._();

  /// 'off' | 'light' | 'medium' | 'strong'
  static String level = 'medium';

  static const levels = ['off', 'light', 'medium', 'strong'];

  static String normalize(Object? value) =>
      levels.contains(value) ? value as String : 'medium';

  static bool get enabled => level != 'off';

  static Future<void> _impact() => switch (level) {
    'light' => HapticFeedback.lightImpact(),
    'strong' => HapticFeedback.heavyImpact(),
    'off' => Future<void>.value(),
    _ => HapticFeedback.mediumImpact(),
  };

  /// Одиночный отклик — обычное нажатие.
  static void tap() {
    if (!enabled) return;
    unawaited(_impact());
  }

  /// Двойной отклик — например, раскрытие панели «Продолжить».
  static void doubleTap() {
    if (!enabled) return;
    unawaited(() async {
      await _impact();
      await Future<void>.delayed(const Duration(milliseconds: 90));
      await _impact();
    }());
  }
}

String _t(String ru, String en, String uk) => switch (LettL10n.lang) {
  'en' => en,
  'uk' => uk,
  _ => ru,
};

String trVibrationTitle() => _t('Вибрация', 'Vibration', 'Вібрація');

String trLanguageAndVibration() =>
    _t('Язык и вибро', 'Language & vibration', 'Мова та вібро');

String trVibrationStrength() => _t('Сила', 'Strength', 'Сила');

String trVibrationName(String level) => switch (level) {
  'off' => _t('Выкл.', 'Off', 'Вимк.'),
  'light' => _t('Лёгкая', 'Light', 'Легка'),
  'strong' => _t('Сильная', 'Strong', 'Сильна'),
  _ => _t('Средняя', 'Medium', 'Середня'),
};

String trVibrationHint() => _t(
  'Отклик при нажатиях: панель «Продолжить», отметки серий и другие кнопки.',
  'Feedback on taps: the Continue panel, episode marks and other buttons.',
  'Відгук на натискання: панель «Продовжити», позначки серій та інші кнопки.',
);
