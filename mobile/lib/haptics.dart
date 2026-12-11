import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/services.dart';

/// Vibration strength from settings: 0 off, 1 light, 2 normal, 3 strong.
/// Same scale and feel as Lettudio.
int hapticStrength = 2;

const _device = MethodChannel('app.lettcups.lettlist/device');

/// The gesture kind and the chosen strength are sent separately, as in Lettudio:
/// kind 0 is a selection tick, 1 a light confirmation, 2 a medium one.
void _haptic(int kind, {bool soft = false}) {
  if (hapticStrength <= 0) return;
  bool mobile;
  try {
    mobile = Platform.isAndroid || Platform.isIOS;
  } catch (_) {
    mobile = false;
  }
  if (!mobile) return;
  if (Platform.isAndroid) {
    unawaited(
      _device
          .invokeMethod<void>('haptic', {
            'kind': kind.clamp(0, 2),
            'strength': hapticStrength.clamp(1, 3),
            if (soft) 'soft': true,
          })
          .timeout(const Duration(seconds: 2))
          .catchError((Object _) {}),
    );
    return;
  }
  final level = soft
      ? 0
      : (hapticStrength == 1
            ? (kind == 0 ? 0 : 1)
            : (hapticStrength == 2 ? 2 : 3));
  switch (level) {
    case 0:
      HapticFeedback.selectionClick();
    case 1:
      HapticFeedback.lightImpact();
    case 2:
      HapticFeedback.mediumImpact();
    default:
      HapticFeedback.heavyImpact();
  }
}

/// Taps on buttons, rows, chips and menu items.
void hapticSelection() => _haptic(0);

/// Softer tick, for repeated steps.
void hapticTick() => _haptic(0, soft: true);

/// Tab switches, pull to refresh, opening sheets.
void hapticLight() => _haptic(1);

/// Long presses and actions that change data: marking watched, deleting.
void hapticMedium() => _haptic(2);

/// Wraps a tap callback so it vibrates first. Null stays null, so disabled
/// buttons keep looking disabled.
VoidCallback? withHaptic(
  VoidCallback? callback, [
  void Function() feel = hapticSelection,
]) {
  if (callback == null) return null;
  return () {
    feel();
    callback();
  };
}

/// Same for callbacks that receive a value (switches, checkboxes, menus, tabs).
void Function(T)? withHapticValue<T>(
  void Function(T)? callback, [
  void Function() feel = hapticSelection,
]) {
  if (callback == null) return null;
  return (value) {
    feel();
    callback(value);
  };
}

/// Non-null variant of [withHaptic] for parameters that require a callback.
VoidCallback tapHaptic(
  VoidCallback callback, [
  void Function() feel = hapticSelection,
]) => () {
  feel();
  callback();
};

/// Non-null variant of [withHapticValue].
void Function(T) valueHaptic<T>(
  void Function(T) callback, [
  void Function() feel = hapticSelection,
]) => (value) {
  feel();
  callback(value);
};
