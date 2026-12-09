# LettList для Android

Мобильный клиент использует тот же мост, что и LettList для Windows. Адрес и ключ настраиваются через значок облака. Подробности подключения есть в [основном README](../README.md).

```text
flutter pub get
flutter analyze
flutter test
flutter build apk --release --split-per-abi
```

APK для телефона на ARM64 находится в `build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`. Сборка подписана для локальной тестовой установки.
