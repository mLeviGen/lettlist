import 'dart:async';

import 'package:flutter/services.dart';
import 'package:letthub_sdk/letthub_sdk.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'bridge_qr.dart';
import 'library.dart';
import 'themes.dart';
import 'ui_parts.dart';
import 'haptics.dart';

String profileInitials(String value) {
  final words = value
      .trim()
      .split(RegExp(r'\s+'))
      .where((word) => word.isNotEmpty)
      .toList();
  if (words.isEmpty) return 'LL';
  return String.fromCharCodes(
    words.length > 1
        ? words.take(2).map((word) => word.runes.first)
        : words.first.runes.take(2),
  ).toUpperCase();
}

class ProfilePage extends StatelessWidget {
  const ProfilePage({
    required this.library,
    required this.onOpenBridge,
    this.onPickAvatar,
    super.key,
  });

  final MobileLibrary library;
  final VoidCallback onOpenBridge;
  final Future<Uint8List?> Function()? onPickAvatar;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: ScrolledHeaderColumn(
      header: (scrolled) =>
          LettSubpageHeader(title: 'Профиль', scrolled: scrolled),
      body: Builder(
        builder: (context) => ListView(
          padding: EdgeInsets.fromLTRB(
            17,
            10 + HeaderInset.of(context),
            17,
            18 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            ListenableBuilder(
              listenable: library,
              builder: (context, _) => ProfileSection(
                library: library,
                onOpenBridge: onOpenBridge,
                onPickAvatar: onPickAvatar,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class ProfileSection extends StatefulWidget {
  const ProfileSection({
    required this.library,
    required this.onOpenBridge,
    this.onPickAvatar,
    super.key,
  });

  final MobileLibrary library;
  final VoidCallback onOpenBridge;
  final Future<Uint8List?> Function()? onPickAvatar;

  @override
  State<ProfileSection> createState() => _ProfileSectionState();
}

class _ProfileSectionState extends State<ProfileSection> {
  bool _avatarBusy = false;
  bool _syncing = false;
  bool _openingPair = false;

  Future<void> _showSheet(WidgetBuilder builder) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    constraints: const BoxConstraints(maxWidth: 520),
    builder: builder,
  );

  Future<Uint8List?> _pickAvatarBytes() async {
    if (widget.onPickAvatar != null) {
      return widget.onPickAvatar!();
    }
    return device.invokeMethod<Uint8List>('pickAvatar');
  }

  Future<void> _changeAvatar() async {
    if (_avatarBusy) return;
    try {
      final bytes = await _pickAvatarBytes();
      if (bytes == null || !mounted) return;
      setState(() => _avatarBusy = true);
      await widget.library.uploadProfileAvatar(bytes);
      if (mounted) showTopToast(context, 'Аватар обновлён.');
    } on ApiException catch (e) {
      if (mounted) showTopToast(context, e.localizedMessage, error: true);
    } on FormatException catch (e) {
      if (mounted) showTopToast(context, e.message, error: true);
    } on MissingPluginException {
      if (mounted) {
        showTopToast(
          context,
          'Выбор фото недоступен на этом устройстве.',
          error: true,
        );
      }
    } on PlatformException catch (e) {
      if (mounted) {
        showTopToast(
          context,
          e.message ?? 'Не удалось выбрать фото.',
          error: true,
        );
      }
    } on Exception {
      if (mounted) {
        showTopToast(context, 'Не удалось загрузить аватар.', error: true);
      }
    } finally {
      if (mounted) setState(() => _avatarBusy = false);
    }
  }

  Future<void> _removeAvatar() async {
    if (_avatarBusy) return;
    setState(() => _avatarBusy = true);
    try {
      await widget.library.removeProfileAvatar();
      if (mounted) showTopToast(context, 'Аватар удалён.');
    } on ApiException catch (e) {
      if (mounted) showTopToast(context, e.localizedMessage, error: true);
    } on FormatException catch (e) {
      if (mounted) showTopToast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _avatarBusy = false);
    }
  }

  Future<void> _openEditSheet() {
    final library = widget.library;
    final hasAvatar =
        library.profileAvatarBytes != null || library.profileAvatarRev > 0;
    return _showSheet(
      (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Изменить аватар'),
              onTap: withHaptic(() {
                Navigator.pop(ctx);
                unawaited(_changeAvatar());
              }),
            ),
            if (hasAvatar)
              ListTile(
                leading: const Icon(Icons.hide_image_outlined),
                title: const Text('Удалить аватар'),
                onTap: withHaptic(() {
                  Navigator.pop(ctx);
                  unawaited(_removeAvatar());
                }),
              ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Изменить имя'),
              onTap: withHaptic(() {
                Navigator.pop(ctx);
                unawaited(_editProfileDialog());
              }),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Future<void> _editProfileDialog() => showDialog<void>(
    context: context,
    builder: (ctx) =>
        _EditProfileDialog(library: widget.library, hostContext: context),
  );

  Future<void> _syncNow() async {
    if (_syncing) return;
    setState(() => _syncing = true);
    try {
      await widget.library.sync();
      if (!mounted) return;
      final err = widget.library.syncError;
      showTopToast(
        context,
        err ?? 'Синхронизация завершена',
        error: err != null,
      );
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _openPairOfferModal() async {
    if (_openingPair) return;
    setState(() => _openingPair = true);
    try {
      final offer = await widget.library.createLettHubPairOffer();
      if (!mounted) return;
      await _showSheet(
        (_) => _PairOfferModal(
          library: widget.library,
          hostContext: context,
          initialOffer: offer,
        ),
      );
    } on ApiException catch (e) {
      if (mounted) showTopToast(context, e.localizedMessage, error: true);
    } on FormatException catch (e) {
      if (mounted) showTopToast(context, e.message, error: true);
    } on Exception {
      if (mounted) {
        showTopToast(context, 'Не удалось создать код.', error: true);
      }
    } finally {
      if (mounted) setState(() => _openingPair = false);
    }
  }

  Future<void> _openConnection() => _showSheet(
    (ctx) => ListenableBuilder(
      listenable: widget.library,
      builder: (ctx, _) {
        final lt = ctx.lt;
        final library = widget.library;
        final last = library.lastSync;
        String two(int v) => v.toString().padLeft(2, '0');
        final lastText = last == null
            ? 'Ещё не синхронизировалось'
            : 'Последняя синхронизация: ${two(last.hour)}:${two(last.minute)}';
        Widget kv(String k, String v) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 112,
                child: Text(k, style: TextStyle(color: lt.dim, fontSize: 13)),
              ),
              Expanded(
                child: SelectableText(
                  v,
                  style: TextStyle(color: lt.ink, fontSize: 13),
                ),
              ),
            ],
          ),
        );
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Подключение',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    _StatusPill(
                      online: library.online,
                      syncing: _syncing || library.busy,
                    ),
                    IconButton(
                      tooltip: 'Закрыть',
                      onPressed: withHaptic(() => Navigator.pop(ctx)),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                kv('Сервер', library.hubServerUrl),
                kv('Синхронизация', lastText),
                if (library.syncError != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    library.syncError!,
                    style: TextStyle(color: lt.error, fontSize: 13),
                  ),
                ],
                const SizedBox(height: 14),
                FilledButton.tonalIcon(
                  onPressed: withHaptic(
                    _syncing || library.busy ? null : _syncNow,
                  ),
                  icon: _syncing || library.busy
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.sync_rounded, size: 18),
                  label: Text(
                    _syncing || library.busy
                        ? 'Синхронизирую…'
                        : 'Синхронизировать',
                  ),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: withHaptic(
                    _openingPair ? null : _openPairOfferModal,
                  ),
                  icon: const Icon(Icons.qr_code_2_rounded, size: 18),
                  label: Text(
                    _openingPair ? 'Готовлю код…' : 'Подключить устройство',
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );

  Future<void> _openLettHubWeb() async {
    try {
      await device.invokeMethod<void>('openUrl', widget.library.hubServerUrl);
    } on MissingPluginException {
      if (mounted) {
        showTopToast(context, widget.library.hubServerUrl);
      }
    } on PlatformException {
      if (mounted) {
        showTopToast(context, 'Не удалось открыть браузер.', error: true);
      }
    }
  }

  bool _devicesBusy = false;

  Future<void> _deleteDevice(BuildContext sheetCtx, String deviceId) async {
    if (_devicesBusy) return;
    _devicesBusy = true;
    try {
      await widget.library.removeHubDevice(deviceId);
    } on ApiException catch (e) {
      if (sheetCtx.mounted) {
        final msg = e.statusCode == 403
            ? 'Для удаления устройств откройте «Управлять аккаунтом».'
            : e.localizedMessage;
        showTopToast(sheetCtx, msg, error: true);
      }
    } finally {
      _devicesBusy = false;
    }
  }

  Future<void> _cleanInactiveDevices(
    BuildContext sheetCtx,
    List<Device> others,
  ) async {
    if (_devicesBusy) return;
    _devicesBusy = true;
    try {
      final cutoff = DateTime.now()
          .subtract(const Duration(minutes: 30))
          .millisecondsSinceEpoch;
      var removed = 0;
      String? forbiddenMsg;
      for (final d in others.where((d) => d.lastSeen < cutoff)) {
        try {
          await widget.library.removeHubDevice(d.id);
          removed++;
        } on ApiException catch (e) {
          if (e.statusCode == 403) {
            forbiddenMsg =
                'Для удаления устройств откройте «Управлять аккаунтом».';
            break;
          }
        }
      }
      if (sheetCtx.mounted) {
        showTopToast(
          sheetCtx,
          forbiddenMsg ?? 'Убрано устройств: $removed',
          error: forbiddenMsg != null,
        );
      }
    } finally {
      _devicesBusy = false;
    }
  }

  Future<void> _manageDevices() {
    unawaited(widget.library.fetchHubDevices());
    return _showSheet(
      (ctx) => ListenableBuilder(
        listenable: widget.library,
        builder: (ctx, _) {
          final lt = ctx.lt;
          final library = widget.library;
          final all = library.hubDevices ?? const <Device>[];
          final currentDev = all
              .where((d) => d.current || d.id == library.profileDeviceId)
              .firstOrNull;
          final others = [
            for (final d in all)
              if (!d.current && d.id != library.profileDeviceId) d,
          ];

          String seen(int ms) {
            if (ms <= 0) return 'давно';
            final dt = DateTime.fromMillisecondsSinceEpoch(ms);
            String two(int v) => v.toString().padLeft(2, '0');
            return '${two(dt.day)}.${two(dt.month)}.${dt.year} ${two(dt.hour)}:${two(dt.minute)}';
          }

          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(ctx).height * 0.75,
              ),
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(8, 16, 8, 8),
                children: [
                  const Padding(
                    padding: EdgeInsets.fromLTRB(12, 0, 12, 4),
                    child: Text(
                      'Устройства',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (others.length > 1)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
                      child: FilledButton.tonalIcon(
                        icon: const Icon(
                          Icons.cleaning_services_rounded,
                          size: 18,
                        ),
                        label: const Text('Убрать неактивные'),
                        onPressed: withHaptic(
                          () => unawaited(_cleanInactiveDevices(ctx, others)),
                        ),
                      ),
                    ),
                  ListTile(
                    leading: Icon(Icons.smartphone_rounded, color: lt.accent),
                    title: Text(
                      currentDev != null && currentDev.name.isNotEmpty
                          ? currentDev.name
                          : library.profileDeviceName,
                    ),
                    subtitle: const Text('Это устройство'),
                  ),
                  if (others.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        'Других устройств нет',
                        style: TextStyle(color: lt.dim),
                      ),
                    ),
                  for (final d in others)
                    ListTile(
                      leading: Icon(
                        d.platform.toLowerCase().contains('android') ||
                                d.platform.toLowerCase().contains('ios')
                            ? Icons.smartphone_rounded
                            : Icons.computer_rounded,
                        color: lt.dim,
                      ),
                      title: Text(d.name.isNotEmpty ? d.name : d.platform),
                      subtitle: Text('Был в сети: ${seen(d.lastSeen)}'),
                      trailing: IconButton(
                        tooltip: 'Убрать',
                        icon: Icon(Icons.delete_outline_rounded, color: lt.dim),
                        onPressed: withHaptic(
                          () => unawaited(_deleteDevice(ctx, d.id)),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _openSignIn() => _showSheet((ctx) {
    void go(Future<void> Function() action) {
      Navigator.pop(ctx);
      unawaited(action());
    }

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(8, 12, 8, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 4, 4),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Войти',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Закрыть',
                    onPressed: withHaptic(() => Navigator.pop(ctx)),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            ListTile(
              leading: const Icon(Icons.qr_code_scanner_rounded),
              title: const Text('Сканировать QR'),
              onTap: withHaptic(() => go(_scanAndPair)),
            ),
            ListTile(
              leading: const Icon(Icons.pin_outlined),
              title: const Text('Ввести 6-значный код'),
              onTap: withHaptic(() => go(_openCodeEntryModal)),
            ),
            ListTile(
              leading: const Icon(Icons.person_outline_rounded),
              title: const Text('Логин и пароль'),
              onTap: withHaptic(() => go(_openAuthModal)),
            ),
          ],
        ),
      ),
    );
  });

  Future<void> _scanAndPair() async {
    final link = await Navigator.of(context).push<String>(
      MaterialPageRoute<String>(
        builder: (_) => PairQrScanner<String>(
          parse: (raw) => PairQrPayload.parse(raw) != null ? raw : null,
        ),
      ),
    );
    if (link == null || !mounted) return;
    final parsed = PairQrPayload.parse(link);
    if (parsed == null) {
      showTopToast(context, 'Не удалось распознать QR-код.', error: true);
      return;
    }
    try {
      await widget.library.pairLettHub(
        code: parsed.code,
        secret: parsed.secret,
        serverUrl: parsed.vps ?? widget.library.hubServerUrl,
      );
      if (mounted) showTopToast(context, 'Устройство подключено к профилю');
    } on ApiException catch (e) {
      if (mounted) showTopToast(context, e.localizedMessage, error: true);
    } on FormatException catch (e) {
      if (mounted) showTopToast(context, e.message, error: true);
    }
  }

  Future<void> _openCodeEntryModal() => _showSheet(
    (_) => _PairCodeEntryModal(library: widget.library, hostContext: context),
  );

  Future<void> _openAuthModal() => _showSheet(
    (_) => _AuthModal(library: widget.library, hostContext: context),
  );

  Future<void> _logout() async {
    final confirmed = await showConfirmDialog(
      context,
      title: 'Выйти из профиля?',
      message: 'Локальная библиотека сохранится на телефоне.',
      confirmLabel: 'Выйти',
      destructive: true,
    );
    if (!mounted || confirmed != true) return;
    await widget.library.disconnect();
    if (mounted) showTopToast(context, 'Вы вышли из профиля');
  }

  @override
  Widget build(BuildContext context) {
    final library = widget.library;
    if (!library.hubConnected) {
      return _buildLoggedOut(context);
    }
    return _buildLoggedIn(context, library);
  }

  Widget _buildLoggedOut(BuildContext context) {
    final lt = context.lt;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text('ПРОФИЛЬ И СИНХРОНИЗАЦИЯ', style: lt.sectionLabelStyle),
        ),
        const SizedBox(height: 10),
        _card(
          lt.surface,
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Профиль',
                    style: TextStyle(
                      color: lt.ink,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                FilledButton(
                  onPressed: withHaptic(_openSignIn),
                  child: const Text('Войти'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildLoggedIn(BuildContext context, MobileLibrary library) {
    final lt = context.lt;
    final name = library.profileName;
    final handle = library.profileHandle;
    final avatarBytes = library.profileAvatarBytes;
    final displayTitle = name.isNotEmpty
        ? name
        : (handle.isNotEmpty ? '@$handle' : 'Профиль LettList');
    final initials = profileInitials(displayTitle);
    final devices = library.hubDevices;
    final otherCount =
        devices
            ?.where((d) => !d.current && d.id != library.profileDeviceId)
            .length ??
        0;
    final deviceCount = devices != null ? otherCount + 1 : 1;

    Widget fallbackAvatar() => Container(
      width: 64,
      height: 64,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [lt.raised, lt.accent],
        ),
      ),
      child: Text(
        initials,
        style: TextStyle(
          color: lt.darkInk,
          fontWeight: FontWeight.w700,
          fontSize: 22,
        ),
      ),
    );

    final avatar = Stack(
      alignment: Alignment.center,
      children: [
        ClipOval(
          child: SizedBox(
            width: 64,
            height: 64,
            child: avatarBytes != null
                ? Image.memory(
                    avatarBytes,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    errorBuilder: (_, _, _) => fallbackAvatar(),
                  )
                : fallbackAvatar(),
          ),
        ),
        if (_avatarBusy)
          const SizedBox(
            width: 28,
            height: 28,
            child: CircularProgressIndicator(strokeWidth: 2.5),
          ),
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text('ПРОФИЛЬ И СИНХРОНИЗАЦИЯ', style: lt.sectionLabelStyle),
        ),
        const SizedBox(height: 10),
        _card(
          lt.surface,
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                GestureDetector(
                  onTap: withHaptic(_changeAvatar),
                  child: avatar,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        displayTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: lt.ink,
                          fontSize: 20,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (handle.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          '@$handle',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: lt.dim, fontSize: 13),
                        ),
                      ],
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Изменить',
                  icon: Icon(Icons.edit_outlined, color: lt.dim, size: 20),
                  onPressed: withHaptic(_openEditSheet),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        _card(
          lt.surface,
          ListTileTheme(
            data: ListTileThemeData(
              contentPadding: const EdgeInsets.symmetric(horizontal: 16),
              horizontalTitleGap: 12,
              minLeadingWidth: 24,
              minTileHeight: 50,
              titleTextStyle: TextStyle(fontSize: 16, color: lt.ink),
            ),
            child: Column(
              children: [
                ListTile(
                  leading: Icon(Icons.wifi_tethering_rounded, color: lt.dim),
                  title: const Text('Подключение'),
                  trailing: _StatusPill(
                    online: library.online,
                    syncing: _syncing || library.busy,
                  ),
                  onTap: withHaptic(_openConnection),
                ),
                Divider(color: lt.ink.withValues(alpha: .06), height: 1),
                ListTile(
                  leading: Icon(Icons.devices_rounded, color: lt.dim),
                  title: const Text('Устройства'),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '$deviceCount',
                        style: TextStyle(color: lt.dim, fontSize: 13),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        color: lt.dim,
                        size: 22,
                      ),
                    ],
                  ),
                  onTap: withHaptic(_manageDevices),
                ),
                Divider(color: lt.ink.withValues(alpha: .06), height: 1),
                ListTile(
                  leading: Icon(Icons.open_in_new_rounded, color: lt.dim),
                  title: const Text('Управлять аккаунтом'),
                  trailing: Icon(
                    Icons.chevron_right_rounded,
                    color: lt.dim,
                    size: 22,
                  ),
                  onTap: withHaptic(_openLettHubWeb),
                ),
                Divider(color: lt.ink.withValues(alpha: .06), height: 1),
                ListTile(
                  leading: Icon(Icons.logout_rounded, color: lt.error),
                  title: Text(
                    'Выйти',
                    style: TextStyle(color: lt.error, fontSize: 16),
                  ),
                  onTap: withHaptic(_logout),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Material _card(Color color, Widget child) => Material(
    color: color,
    borderRadius: BorderRadius.circular(28),
    clipBehavior: Clip.antiAlias,
    child: child,
  );
}

class _EditProfileDialog extends StatefulWidget {
  const _EditProfileDialog({required this.library, required this.hostContext});

  final MobileLibrary library;
  final BuildContext hostContext;

  @override
  State<_EditProfileDialog> createState() => _EditProfileDialogState();
}

class _EditProfileDialogState extends State<_EditProfileDialog> {
  late final _nameCtrl = TextEditingController(
    text: widget.library.profileName,
  );
  late final _devCtrl = TextEditingController(
    text: widget.library.profileDeviceName,
  );
  bool _saving = false;
  String? _err;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _devCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final nextName = _nameCtrl.text.trim();
    final nextDev = _devCtrl.text.trim();
    if (nextName.isEmpty) {
      setState(() => _err = 'Укажи отображаемое имя.');
      return;
    }
    if (nextDev.isEmpty) {
      setState(() => _err = 'Укажи имя устройства.');
      return;
    }
    setState(() {
      _saving = true;
      _err = null;
    });
    try {
      await widget.library.updateProfileAndDevice(
        displayName: nextName,
        deviceName: nextDev,
      );
      if (!mounted) return;
      Navigator.pop(context);
      if (widget.hostContext.mounted) {
        showTopToast(widget.hostContext, 'Профиль обновлён');
      }
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _err = e.localizedMessage;
        });
      }
    } on FormatException catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _err = e.message;
        });
      }
    } on Exception {
      if (mounted) {
        setState(() {
          _saving = false;
          _err = 'Не удалось сохранить изменения.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final lt = context.lt;
    return AlertDialog(
      title: const Text('Профиль и устройство'),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _nameCtrl,
              enabled: !_saving,
              maxLength: 50,
              decoration: const InputDecoration(
                labelText: 'Отображаемое имя',
                hintText: 'Например, Алексей',
                counterText: '',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _devCtrl,
              enabled: !_saving,
              maxLength: 48,
              decoration: const InputDecoration(
                labelText: 'Имя этого устройства',
                hintText: 'ПК / Телефон',
                counterText: '',
              ),
            ),
            if (_err != null) ...[
              const SizedBox(height: 8),
              Text(_err!, style: TextStyle(color: lt.error, fontSize: 12.5)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: withHaptic(_saving ? null : () => Navigator.pop(context)),
          child: const Text('Отмена'),
        ),
        FilledButton(
          onPressed: withHaptic(_saving ? null : _save),
          child: Text(_saving ? 'Сохраняю…' : 'Сохранить'),
        ),
      ],
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.online, required this.syncing});

  final bool online;
  final bool syncing;

  @override
  Widget build(BuildContext context) {
    final lt = context.lt;
    final (Color color, String label) = syncing
        ? (const Color(0xFFFFC107), 'Синхронизация…')
        : online
        ? (
            lt.isLight ? const Color(0xff28763b) : const Color(0xff66bb6a),
            'Онлайн',
          )
        : (const Color(0xFFEF5350), 'Офлайн');
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              color: color,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _AuthModal extends StatefulWidget {
  const _AuthModal({required this.library, required this.hostContext});

  final MobileLibrary library;
  final BuildContext hostContext;

  @override
  State<_AuthModal> createState() => _AuthModalState();
}

class _AuthModalState extends State<_AuthModal> {
  bool _register = false;
  final _user = TextEditingController();
  final _display = TextEditingController();
  final _pass = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _user.dispose();
    _display.dispose();
    _pass.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final username = _user.text.trim();
    final password = _pass.text;
    if (username.isEmpty || password.isEmpty) {
      setState(() => _error = 'Введите имя пользователя и пароль');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final server = widget.library.hubServerUrl;
      if (_register) {
        await widget.library.registerLettHub(
          username: username,
          password: password,
          displayName: _display.text.trim(),
          serverUrl: server,
        );
      } else {
        await widget.library.loginLettHub(
          username: username,
          password: password,
          serverUrl: server,
        );
      }
      if (!mounted) return;
      Navigator.pop(context);
      if (widget.hostContext.mounted) {
        showTopToast(
          widget.hostContext,
          _register ? 'Профиль создан и синхронизирован' : 'Вход выполнен',
        );
      }
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.localizedMessage;
        });
      }
    } on FormatException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.message;
        });
      }
    } on Exception {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Вход недоступен. Проверь соединение.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final lt = context.lt;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        16,
        20,
        16 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    _register ? 'Новый профиль' : 'Вход в профиль',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Закрыть',
                  onPressed: withHaptic(
                    _busy ? null : () => Navigator.pop(context),
                  ),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            const SizedBox(height: 10),
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment<bool>(value: false, label: Text('Вход')),
                ButtonSegment<bool>(value: true, label: Text('Регистрация')),
              ],
              selected: {_register},
              onSelectionChanged: withHapticValue(
                _busy
                    ? null
                    : (v) => setState(() {
                        _register = v.first;
                        _error = null;
                      }),
              ),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: lt.raised,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Icon(Icons.dns_outlined, size: 16, color: lt.dim),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      widget.library.hubServerUrl,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, color: lt.ink),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _user,
              enabled: !_busy,
              autocorrect: false,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: 'Логин',
                hintText: 'username',
              ),
            ),
            if (_register) ...[
              const SizedBox(height: 10),
              TextField(
                controller: _display,
                enabled: !_busy,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'Отображаемое имя',
                  hintText: 'Необязательно',
                ),
              ),
            ],
            const SizedBox(height: 10),
            TextField(
              controller: _pass,
              enabled: !_busy,
              obscureText: true,
              onSubmitted: (_) => _submit(),
              decoration: const InputDecoration(labelText: 'Пароль'),
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!, style: TextStyle(color: lt.error, fontSize: 12.5)),
            ],
            const SizedBox(height: 16),
            FilledButton(
              onPressed: withHaptic(_busy ? null : _submit),
              child: Text(
                _busy
                    ? 'Подключаюсь…'
                    : (_register ? 'Создать профиль' : 'Войти'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PairCodeEntryModal extends StatefulWidget {
  const _PairCodeEntryModal({required this.library, required this.hostContext});

  final MobileLibrary library;
  final BuildContext hostContext;

  @override
  State<_PairCodeEntryModal> createState() => _PairCodeEntryModalState();
}

class _PairCodeEntryModalState extends State<_PairCodeEntryModal> {
  final _code = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _pasteFromClipboard() async {
    final clip = await Clipboard.getData('text/plain');
    final raw = clip?.text?.trim() ?? '';
    if (!mounted) return;
    if (raw.isEmpty) {
      setState(() => _error = 'Буфер обмена пуст');
      return;
    }
    await _applyCodeOrLink(raw);
  }

  Future<void> _scanQr() async {
    final link = await Navigator.of(context).push<String>(
      MaterialPageRoute<String>(
        builder: (_) => PairQrScanner<String>(
          parse: (raw) => PairQrPayload.parse(raw) != null ? raw : null,
        ),
      ),
    );
    if (link == null || !mounted) return;
    await _applyCodeOrLink(link);
  }

  Future<void> _applyCodeOrLink(String raw) async {
    final digits = raw.replaceAll(RegExp(r'\s+'), '');
    if (RegExp(r'^\d{6}$').hasMatch(digits)) {
      _code.text = digits;
      setState(() => _error = null);
      return;
    }
    String? code;
    String? secret;
    String? serverUrl;
    if (RegExp(r'^[A-Za-z0-9_-]{22}$').hasMatch(digits)) {
      secret = digits;
    } else {
      final parsed = PairQrPayload.parse(raw);
      if (parsed == null) {
        setState(() => _error = 'Не удалось распознать ссылку');
        return;
      }
      code = parsed.code;
      secret = parsed.secret;
      serverUrl = parsed.vps;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.library.pairLettHub(
        code: code,
        secret: secret,
        serverUrl: serverUrl ?? widget.library.hubServerUrl,
      );
      if (!mounted) return;
      Navigator.pop(context);
      if (widget.hostContext.mounted) {
        showTopToast(widget.hostContext, 'Устройство подключено к профилю');
      }
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.localizedMessage;
        });
      }
    } on FormatException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.message;
        });
      }
    }
  }

  Future<void> _submit() async {
    final cleanCode = _code.text.replaceAll(RegExp(r'\s+'), '');
    if (cleanCode.length != 6) {
      setState(() => _error = 'Введите 6-значный код');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.library.pairLettHub(
        code: cleanCode,
        serverUrl: widget.library.hubServerUrl,
      );
      if (!mounted) return;
      Navigator.pop(context);
      if (widget.hostContext.mounted) {
        showTopToast(widget.hostContext, 'Устройство привязано');
      }
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.localizedMessage;
        });
      }
    } on FormatException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final lt = context.lt;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        16,
        20,
        16 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Подключить по коду',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                  ),
                ),
                IconButton(
                  tooltip: 'Закрыть',
                  onPressed: withHaptic(
                    _busy ? null : () => Navigator.pop(context),
                  ),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Откройте на другом устройстве «Подключение → Подключить устройство» и введите 6-значный код или отсканируйте QR.',
              style: TextStyle(color: lt.dim, fontSize: 12.5),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _code,
              enabled: !_busy,
              keyboardType: TextInputType.number,
              maxLength: 6,
              textAlign: TextAlign.center,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              style: const TextStyle(
                fontSize: 24,
                letterSpacing: 8,
                fontWeight: FontWeight.w700,
              ),
              decoration: const InputDecoration(
                labelText: '6-значный код',
                hintText: '000000',
                counterText: '',
              ),
              onSubmitted: (_) => _submit(),
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!, style: TextStyle(color: lt.error, fontSize: 12.5)),
            ],
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.end,
              children: [
                OutlinedButton.icon(
                  onPressed: withHaptic(_busy ? null : _scanQr),
                  icon: const Icon(Icons.qr_code_scanner_rounded, size: 16),
                  label: const Text('Сканировать QR'),
                ),
                OutlinedButton.icon(
                  onPressed: withHaptic(_busy ? null : _pasteFromClipboard),
                  icon: const Icon(Icons.content_paste_rounded, size: 16),
                  label: const Text('Вставить из буфера'),
                ),
                FilledButton(
                  onPressed: withHaptic(_busy ? null : _submit),
                  child: Text(_busy ? 'Подключаю…' : 'Подключить'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _PairOfferModal extends StatefulWidget {
  const _PairOfferModal({
    required this.library,
    required this.hostContext,
    required this.initialOffer,
  });

  final MobileLibrary library;
  final BuildContext hostContext;
  final ({String code, String secret, int expiresAt, String pairLink})
  initialOffer;

  @override
  State<_PairOfferModal> createState() => _PairOfferModalState();
}

class _PairOfferModalState extends State<_PairOfferModal> {
  late ({String code, String secret, int expiresAt, String pairLink}) _offer =
      widget.initialOffer;
  bool _refreshing = false;
  Timer? _ticker;
  int _remainingSec = 300;

  @override
  void initState() {
    super.initState();
    _syncRemaining();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) _syncRemaining();
    });
  }

  void _syncRemaining() {
    final leftMs = _offer.expiresAt - DateTime.now().millisecondsSinceEpoch;
    final next = (leftMs / 1000).ceil().clamp(0, 3600);
    if (next != _remainingSec) {
      setState(() => _remainingSec = next);
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  Future<void> _refreshCode() async {
    setState(() => _refreshing = true);
    try {
      final next = await widget.library.createLettHubPairOffer();
      if (!mounted) return;
      setState(() {
        _offer = next;
        _refreshing = false;
      });
      _syncRemaining();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _refreshing = false);
      if (widget.hostContext.mounted) {
        showTopToast(widget.hostContext, e.localizedMessage, error: true);
      }
    } on FormatException catch (e) {
      if (!mounted) return;
      setState(() => _refreshing = false);
      if (widget.hostContext.mounted) {
        showTopToast(widget.hostContext, e.message, error: true);
      }
    }
  }

  Future<void> _copyLink() async {
    await Clipboard.setData(ClipboardData(text: _offer.pairLink));
    if (widget.hostContext.mounted) {
      showTopToast(widget.hostContext, 'Ссылка привязки скопирована');
    }
  }

  String _formatCode(String raw) {
    if (raw.length == 6) {
      return '${raw.substring(0, 3)} ${raw.substring(3)}';
    }
    return raw;
  }

  String _expiryText() {
    if (_remainingSec <= 0) return 'Код истёк — нажмите «Обновить код»';
    final m = _remainingSec ~/ 60;
    final s = (_remainingSec % 60).toString().padLeft(2, '0');
    return 'Код действует 5 минут · осталось $m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final lt = context.lt;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Подключить устройство',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                  ),
                ),
                IconButton(
                  tooltip: 'Закрыть',
                  onPressed: withHaptic(() => Navigator.pop(context)),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
              ),
              child: QrImageView(
                data: _offer.pairLink,
                size: 188,
                version: QrVersions.auto,
              ),
            ),
            const SizedBox(height: 16),
            SelectableText(
              _formatCode(_offer.code),
              style: TextStyle(
                fontSize: 30,
                fontWeight: FontWeight.w700,
                letterSpacing: 4,
                color: lt.accent,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              _expiryText(),
              textAlign: TextAlign.center,
              style: TextStyle(color: lt.dim, fontSize: 12.5),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                OutlinedButton.icon(
                  onPressed: withHaptic(_copyLink),
                  icon: const Icon(Icons.copy_rounded, size: 17),
                  label: const Text('Скопировать ссылку'),
                ),
                FilledButton.tonalIcon(
                  onPressed: withHaptic(_refreshing ? null : _refreshCode),
                  icon: const Icon(Icons.refresh_rounded, size: 17),
                  label: Text(_refreshing ? 'Обновляю…' : 'Обновить код'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
