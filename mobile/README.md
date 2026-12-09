# Android Client

Mobile companion client using the local sync bridge. Configure the bridge address and key via the cloud icon inside the app. See the [root README](../README.md) for general details.

```text
flutter pub get
flutter analyze
flutter test
flutter build apk --release --split-per-abi
```

ARM64 release APK output: `build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`.
