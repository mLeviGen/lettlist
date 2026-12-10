# letthub_sdk

Чистый Dart SDK для сервисов аккаунтов и хранилища данных LettHub (без зависимости от Flutter — подходит как для Flutter-приложений экосистемы Lett, так и для консольных/серверных утилит на Dart).

## Подключение

```yaml
dependencies:
  letthub_sdk:
    path: ../LettHub/packages/letthub_sdk # или git-зависимость
```

## Быстрый старт

```dart
import 'package:letthub_sdk/letthub_sdk.dart';

final client = LettHubClient(
  appId: 'lettlist',
  storage: MemorySessionStorage(), // в Flutter замените на SecureSessionStorage
);
await client.init();

await client.login(username: 'alice', password: 'StrongPassword123');
```

## Оптимистичная синхронизация документов (`If-Match` и конфликт `409`)

```dart
final saved = await client.syncDoc(
  name: 'watchlist',
  gzipBody: true,
  merge: (remote) {
    final base = remote?.doc as Map<String, dynamic>? ?? {'items': []};
    return {
      ...base,
      'updatedAt': DateTime.now().millisecondsSinceEpoch,
    };
  },
);
```

## Сопряжение устройств и подтверждение входа

- `PairQrPayload.parse(raw)` / `toUri()` — разбор и сборка QR `lettudio://pair?d=...` (`v1` и `v2`).
- `createLoginRequest()` + `pollLoginRequest(...)` — ожидание подтверждения на новом устройстве.
- `getLoginApproveInfo(token)` + `decideLoginRequest(...)` — подтверждение или отказ с телефона.

## OAuth 2.0 Authorization Code + PKCE

```dart
final pkce = PkceChallenge.generate();
final state = OAuthPkceHelper.generateState();
final authUrl = OAuthPkceHelper.buildAuthorizeUri(
  serverUrl: client.serverUrl,
  clientId: 'myweb',
  redirectUri: 'https://app.example/callback',
  pkce: pkce,
  state: state,
);

// После возврата на redirect_uri:
final cb = OAuthPkceHelper.parseCallbackUri(
  callbackUri,
  expectedState: state,
  expectedIssuer: client.serverUrl,
);
final oauthTokens = await client.exchangeAuthorizationCode(
  code: cb.code,
  redirectUri: 'https://app.example/callback',
  codeVerifier: pkce.verifier,
);
```

## Тесты (включая E2E с Go-сервером)

```sh
dart pub get
dart format --output=none --set-exit-if-changed lib test
dart analyze --fatal-infos
dart test

# С реальным бинарником LettHub:
LETTHUB_E2E_BIN=../../dist/letthub dart test
```
