import 'package:letthub_sdk/letthub_sdk.dart';
import 'package:material_ui/material_ui.dart';

import 'bridge_qr.dart';
import 'library.dart';
import 'themes.dart';
import 'ui_parts.dart';
import 'haptics.dart';

enum _LettHubAuthMode { login, register, pair }

Future<void> openLettHubPage(BuildContext context, MobileLibrary library) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => Theme(
          data: buildLettThemeData(
            themeById('midnight').copyWith(
              accent: const Color(0xff7fd1b9),
              darkInk: const Color(0xff102822),
            ),
          ),
          child: LettHubPage(library: library),
        ),
      ),
    );

class LettHubPage extends StatefulWidget {
  const LettHubPage({required this.library, super.key});

  final MobileLibrary library;

  @override
  State<LettHubPage> createState() => _LettHubPageState();
}

class _LettHubPageState extends State<LettHubPage> {
  _LettHubAuthMode _mode = _LettHubAuthMode.login;
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _displayName = TextEditingController();
  final _pairInput = TextEditingController();
  late final TextEditingController _serverUrl;

  bool _showServer = false;
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _serverUrl = TextEditingController(text: widget.library.hubServerUrl);
  }

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    _displayName.dispose();
    _pairInput.dispose();
    _serverUrl.dispose();
    super.dispose();
  }

  String? _validatedServerUrl() {
    if (!_showServer && _serverUrl.text.trim().isEmpty) {
      return widget.library.hubServerUrl;
    }
    final normalized = ServerUrlValidator.normalize(_serverUrl.text);
    if (normalized != ServerUrlValidator.defaultUrl) {
      setState(() {
        _error = 'Некорректный адрес сервера. Для LettID используется https://hub.lettcups.top.';
      });
      return null;
    }
    return normalized;
  }

  Future<void> _runAuth(Future<void> Function(String serverUrl) action) async {
    final server = _validatedServerUrl();
    if (server == null) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await action(server);
      if (mounted) {
        _password.clear();
        _pairInput.clear();
      }
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _error = e.localizedMessage);
      }
    } on FormatException catch (e) {
      if (mounted) {
        setState(() => _error = e.message);
      }
    } on Exception {
      if (mounted) {
        setState(
          () => _error =
              'Вход недоступен. Проверь соединение и хранилище устройства.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _submitting = false);
      }
    }
  }

  Future<void> _submitPair() async {
    final raw = _pairInput.text.trim();
    if (raw.isEmpty) {
      setState(() {
        _error = 'Введи 6-значный код или ссылку lettudio://pair.';
      });
      return;
    }
    String? code;
    String? secret;
    String? serverOverride;
    if (RegExp(r'^\d{6}$').hasMatch(raw)) {
      code = raw;
    } else if (RegExp(r'^[A-Za-z0-9_-]{22}$').hasMatch(raw)) {
      secret = raw;
    } else {
      final parsed = PairQrPayload.parse(raw);
      if (parsed == null) {
        setState(() {
          _error = 'Неверный формат кода или QR-ссылки сопряжения.';
        });
        return;
      }
      code = parsed.code;
      secret = parsed.secret;
      if (parsed.vps != null) {
        serverOverride = parsed.vps;
        _serverUrl.text = parsed.vps!;
      }
    }
    await _runAuth(
      (server) => widget.library.pairLettHub(
        code: code,
        secret: secret,
        serverUrl: serverOverride ?? server,
      ),
    );
  }

  Future<void> _scanPair() async {
    final link = await Navigator.of(context).push(
      MaterialPageRoute<String>(
        builder: (_) => PairQrScanner<String>(
          parse: (raw) {
            final pair = PairQrPayload.parse(raw);
            return pair?.vps == ServerUrlValidator.defaultUrl ? raw : null;
          },
        ),
      ),
    );
    if (!mounted || link == null) return;
    _pairInput.text = link;
    await _submitPair();
  }

  Future<void> _logout() async {
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await widget.library.disconnectLettHub();
    } finally {
      if (mounted) {
        setState(() => _submitting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final lt = context.lt;
    final library = widget.library;
    return Scaffold(
      body: ScrolledHeaderColumn(
        header: (scrolled) =>
            LettSubpageHeader(title: 'Аккаунт LettID', scrolled: scrolled),
        body: Builder(
          builder: (context) => ListenableBuilder(
            listenable: library,
            builder: (context, _) {
              final connected = library.hubConnected;
              final user = library.hubUser;
              return ListView(
                padding: EdgeInsets.fromLTRB(
                  17,
                  12 + HeaderInset.of(context),
                  17,
                  18 + MediaQuery.paddingOf(context).bottom,
                ),
                children: [
                  Material(
                    color: lt.surface,
                    borderRadius: BorderRadius.circular(24),
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: connected
                          ? _buildConnectedView(lt, library, user)
                          : _buildAuthForm(lt),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildConnectedView(LettTheme lt, MobileLibrary library, User? user) {
    final display = (user?.displayName.isNotEmpty ?? false)
        ? user!.displayName
        : (library.profileName.isNotEmpty
              ? library.profileName
              : 'Аккаунт LettID');
    final handle = user?.username ?? library.profileHandle;
    final avatar = library.profileAvatarBytes;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            CircleAvatar(
              radius: 24,
              backgroundColor: lt.accent,
              foregroundColor: lt.darkInk,
              backgroundImage: avatar != null ? MemoryImage(avatar) : null,
              child: avatar != null ? null : const Icon(Icons.hub_outlined),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    display,
                    style: TextStyle(
                      color: lt.ink,
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (handle.isNotEmpty)
                    Text(
                      '@$handle',
                      style: TextStyle(color: lt.dim, fontSize: 13),
                    ),
                ],
              ),
            ),
            Chip(label: Text(library.connectionStatus)),
          ],
        ),
        const SizedBox(height: 14),
        Text(
          'Сервер: ${library.hubServerUrl}',
          style: TextStyle(color: lt.dim, fontSize: 13),
        ),
        if (library.syncError != null) ...[
          const SizedBox(height: 10),
          Text(
            library.syncError!,
            style: TextStyle(color: lt.error, fontSize: 13),
          ),
        ],
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: withHaptic(
            _submitting || library.busy ? null : library.sync,
          ),
          icon: const Icon(Icons.sync_rounded),
          label: const Text('Синхронизировать сейчас'),
        ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: withHaptic(_submitting ? null : _logout),
          style: OutlinedButton.styleFrom(
            foregroundColor: lt.error,
            side: BorderSide(color: lt.error.withValues(alpha: 0.45)),
          ),
          icon: const Icon(Icons.logout_rounded),
          label: const Text('Выйти из LettHub'),
        ),
      ],
    );
  }

  Widget _buildAuthForm(LettTheme lt) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Единый аккаунт Lett',
                style: TextStyle(
                  color: lt.ink,
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            TextButton.icon(
              onPressed: withHaptic(
                () => setState(() => _showServer = !_showServer),
              ),
              icon: const Icon(Icons.dns_outlined, size: 18),
              label: const Text('Сервер'),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          'Синхронизируй библиотеку, задачи и профиль через LettHub.',
          style: TextStyle(color: lt.dim, fontSize: 13),
        ),
        if (_showServer) ...[
          const SizedBox(height: 12),
          TextField(
            controller: _serverUrl,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: 'Адрес сервера LettHub',
              hintText: ServerUrlValidator.defaultUrl,
            ),
          ),
        ],
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ChoiceChip(
              label: const Text('Вход'),
              selected: _mode == _LettHubAuthMode.login,
              onSelected: withHapticValue(
                (_) => setState(() {
                  _mode = _LettHubAuthMode.login;
                  _error = null;
                }),
              ),
            ),
            ChoiceChip(
              label: const Text('Регистрация'),
              selected: _mode == _LettHubAuthMode.register,
              onSelected: withHapticValue(
                (_) => setState(() {
                  _mode = _LettHubAuthMode.register;
                  _error = null;
                }),
              ),
            ),
            ChoiceChip(
              label: const Text('Код / QR'),
              selected: _mode == _LettHubAuthMode.pair,
              onSelected: withHapticValue(
                (_) => setState(() {
                  _mode = _LettHubAuthMode.pair;
                  _error = null;
                }),
              ),
            ),
          ],
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(_error!, style: TextStyle(color: lt.error, fontSize: 13)),
        ],
        const SizedBox(height: 14),
        if (_mode == _LettHubAuthMode.login) ...[
          TextField(
            controller: _username,
            autocorrect: false,
            decoration: const InputDecoration(labelText: 'Имя пользователя'),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _password,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Пароль'),
          ),
          const SizedBox(height: 14),
          FilledButton(
            onPressed: withHaptic(
              _submitting
                  ? null
                  : () => _runAuth(
                      (server) => widget.library.loginLettHub(
                        username: _username.text,
                        password: _password.text,
                        serverUrl: server,
                      ),
                    ),
            ),
            child: Text(_submitting ? 'Вход…' : 'Войти через LettID'),
          ),
        ] else if (_mode == _LettHubAuthMode.register) ...[
          TextField(
            controller: _username,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: 'Имя пользователя (логин)',
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _displayName,
            decoration: const InputDecoration(
              labelText: 'Отображаемое имя (необязательно)',
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _password,
            obscureText: true,
            decoration: const InputDecoration(
              labelText: 'Пароль (от 8 символов)',
            ),
          ),
          const SizedBox(height: 14),
          FilledButton(
            onPressed: withHaptic(
              _submitting
                  ? null
                  : () => _runAuth(
                      (server) => widget.library.registerLettHub(
                        username: _username.text,
                        password: _password.text,
                        displayName: _displayName.text,
                        serverUrl: server,
                      ),
                    ),
            ),
            child: Text(_submitting ? 'Создание…' : 'Создать аккаунт'),
          ),
        ] else ...[
          TextField(
            controller: _pairInput,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: '6-значный код или ссылка QR',
              hintText: '123456 или lettudio://pair?d=...',
            ),
          ),
          const SizedBox(height: 14),
          FilledButton(
            onPressed: withHaptic(_submitting ? null : _submitPair),
            child: Text(_submitting ? 'Подключение…' : 'Подключить'),
          ),
          TextButton(
            onPressed: withHaptic(_submitting ? null : _scanPair),
            child: const Text('Сканировать QR-код'),
          ),
        ],
      ],
    );
  }
}
