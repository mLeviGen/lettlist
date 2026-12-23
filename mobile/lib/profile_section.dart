import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/services.dart';
import 'package:letthub_sdk/letthub_sdk.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'bridge_qr.dart';
import 'library.dart';
import 'themes.dart';
import 'ui_parts.dart';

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
          LettSubpageHeader(title: tr('Профиль'), scrolled: scrolled),
      body: Builder(
        builder: (context) => ListView(
          padding: EdgeInsets.fromLTRB(
            kPageGutter,
            10 + HeaderInset.of(context),
            kPageGutter,
            18 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            ListenableBuilder(
              listenable: library.withSyncStatus,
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
    this.showSectionLabel = true,
    super.key,
  });

  final MobileLibrary library;
  final VoidCallback onOpenBridge;
  final Future<Uint8List?> Function()? onPickAvatar;
  final bool showSectionLabel;

  @override
  State<ProfileSection> createState() => _ProfileSectionState();
}

class ProfileAccountController extends ChangeNotifier {
  ProfileAccountController({required this.library, this.onPickAvatar});

  final MobileLibrary library;
  final Future<Uint8List?> Function()? onPickAvatar;

  bool avatarBusy = false;
  bool syncing = false;
  bool openingPair = false;
  bool devicesBusy = false;

  Future<void> _showSheet(BuildContext context, WidgetBuilder builder) =>
      showAdaptiveModal<void>(context, builder: builder, maxWidth: 460);

  Future<Uint8List?> _pickAvatarBytes() async {
    if (onPickAvatar != null) {
      return onPickAvatar!();
    }
    return device.invokeMethod<Uint8List>('pickAvatar');
  }

  Future<void> changeAvatar(BuildContext context) async {
    if (avatarBusy) return;
    try {
      final bytes = await _pickAvatarBytes();
      if (bytes == null || !context.mounted) return;
      avatarBusy = true;
      notifyListeners();
      await library.uploadProfileAvatar(bytes);
      if (context.mounted) showTopToast(context, tr('Аватар обновлён.'));
    } on ApiException catch (e) {
      if (context.mounted) showTopToast(context, e.localizedMessage, error: true);
    } on FormatException catch (e) {
      if (context.mounted) showTopToast(context, e.message, error: true);
    } on MissingPluginException {
      if (context.mounted) {
        showTopToast(
          context,
          tr('Выбор фото недоступен на этом устройстве.'),
          error: true,
        );
      }
    } on PlatformException catch (e) {
      if (context.mounted) {
        showTopToast(
          context,
          e.message ?? tr('Не удалось выбрать фото.'),
          error: true,
        );
      }
    } on Exception {
      if (context.mounted) {
        showTopToast(
          context,
          tr('Не удалось загрузить аватар.'),
          error: true,
        );
      }
    } finally {
      avatarBusy = false;
      notifyListeners();
    }
  }

  Future<void> removeAvatar(BuildContext context) async {
    if (avatarBusy) return;
    avatarBusy = true;
    notifyListeners();
    try {
      await library.removeProfileAvatar();
      if (context.mounted) showTopToast(context, tr('Аватар удалён.'));
    } on ApiException catch (e) {
      if (context.mounted) showTopToast(context, e.localizedMessage, error: true);
    } on FormatException catch (e) {
      if (context.mounted) showTopToast(context, e.message, error: true);
    } finally {
      avatarBusy = false;
      notifyListeners();
    }
  }

  Future<void> openEditSheet(BuildContext context) {
    final hasAvatar =
        library.profileAvatarBytes != null || library.profileAvatarRev > 0;
    return _showSheet(
      context,
      (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: Text(tr('Изменить аватар')),
              onTap: () {
                Navigator.pop(ctx);
                unawaited(changeAvatar(context));
              },
            ),
            if (hasAvatar)
              ListTile(
                leading: const Icon(Icons.hide_image_outlined),
                title: Text(tr('Удалить аватар')),
                onTap: () {
                  Navigator.pop(ctx);
                  unawaited(removeAvatar(context));
                },
              ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: Text(tr('Изменить имя')),
              onTap: () {
                Navigator.pop(ctx);
                unawaited(editProfileDialog(context));
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Future<void> editProfileDialog(BuildContext context) => showDialog<void>(
    context: context,
    builder: (ctx) =>
        _EditProfileDialog(library: library, hostContext: context),
  );

  Future<void> syncNow(BuildContext context) async {
    if (syncing) return;
    syncing = true;
    notifyListeners();
    try {
      await library.sync();
      if (!context.mounted) return;
      final err = library.syncError;
      showTopToast(
        context,
        err ?? tr('Синхронизация завершена'),
        error: err != null,
      );
    } finally {
      syncing = false;
      notifyListeners();
    }
  }

  Future<void> openPairOfferModal(BuildContext context) async {
    if (openingPair) return;
    openingPair = true;
    notifyListeners();
    try {
      final offer = await library.createLettHubPairOffer();
      if (!context.mounted) return;
      await _showSheet(
        context,
        (_) => _PairOfferModal(
          library: library,
          hostContext: context,
          initialOffer: offer,
        ),
      );
    } on ApiException catch (e) {
      if (context.mounted) showTopToast(context, e.localizedMessage, error: true);
    } on FormatException catch (e) {
      if (context.mounted) showTopToast(context, e.message, error: true);
    } on Exception {
      if (context.mounted) {
        showTopToast(context, tr('Не удалось создать код.'), error: true);
      }
    } finally {
      openingPair = false;
      notifyListeners();
    }
  }

  Future<void> openConnection(BuildContext context) => _showSheet(
    context,
    (ctx) => ListenableBuilder(
      listenable: Listenable.merge([library.withSyncStatus, this]),
      builder: (ctx, _) {
        final lt = ctx.lt;
        final last = library.lastSync;
        String two(int v) => v.toString().padLeft(2, '0');
        final lastText = last == null
            ? tr('Ещё не синхронизировалось')
            : trLastSyncTime('${two(last.hour)}:${two(last.minute)}');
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
                    Expanded(
                      child: Text(
                        tr('Подключение'),
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    LettStatusPill(
                      online: library.online,
                      syncing: syncing || library.busy,
                    ),
                    IconButton(
                      tooltip: tr('Закрыть'),
                      onPressed: () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                kv(tr('Сервер'), library.hubServerUrl),
                kv(tr('Синхронизация'), lastText),
                if (library.syncError != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    library.syncError!,
                    style: TextStyle(color: lt.error, fontSize: 13),
                  ),
                ],
                const SizedBox(height: 14),
                PressScale(
                  child: FilledButton.tonalIcon(
                    onPressed: syncing || library.busy
                        ? null
                        : () => unawaited(syncNow(context)),
                    icon: syncing || library.busy
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.sync_rounded, size: 18),
                    label: Text(
                      syncing || library.busy
                          ? tr('Синхронизирую…')
                          : tr('Синхронизировать'),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                PressScale(
                  child: OutlinedButton.icon(
                    onPressed: openingPair
                        ? null
                        : () => unawaited(openPairOfferModal(context)),
                    icon: const Icon(Icons.qr_code_2_rounded, size: 18),
                    label: Text(
                      openingPair
                          ? tr('Готовлю код…')
                          : tr('Подключить устройство'),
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

  Future<void> openLettHubWeb(BuildContext context) async {
    try {
      await device.invokeMethod<void>('openUrl', library.hubServerUrl);
    } on MissingPluginException {
      if (context.mounted) {
        showTopToast(context, library.hubServerUrl);
      }
    } on PlatformException {
      if (context.mounted) {
        showTopToast(context, tr('Не удалось открыть браузер.'), error: true);
      }
    }
  }

  Future<void> _deleteDevice(BuildContext sheetCtx, String deviceId) async {
    if (devicesBusy) return;
    devicesBusy = true;
    try {
      await library.removeHubDevice(deviceId);
    } on ApiException catch (e) {
      if (sheetCtx.mounted) {
        final msg = e.statusCode == 403
            ? tr('Для удаления устройств откройте «Управлять аккаунтом».')
            : e.localizedMessage;
        showTopToast(sheetCtx, msg, error: true);
      }
    } finally {
      devicesBusy = false;
    }
  }

  Future<void> _cleanInactiveDevices(
    BuildContext sheetCtx,
    List<Device> others,
  ) async {
    if (devicesBusy) return;
    devicesBusy = true;
    try {
      final cutoff = DateTime.now()
          .subtract(const Duration(minutes: 30))
          .millisecondsSinceEpoch;
      var removed = 0;
      String? forbiddenMsg;
      for (final d in others.where((d) => d.lastSeen < cutoff)) {
        try {
          await library.removeHubDevice(d.id);
          removed++;
        } on ApiException catch (e) {
          if (e.statusCode == 403) {
            forbiddenMsg = tr(
              'Для удаления устройств откройте «Управлять аккаунтом».',
            );
            break;
          }
        }
      }
      if (sheetCtx.mounted) {
        showTopToast(
          sheetCtx,
          forbiddenMsg ?? trRemovedDevicesCount(removed),
          error: forbiddenMsg != null,
        );
      }
    } finally {
      devicesBusy = false;
    }
  }

  Future<void> manageDevices(BuildContext context) {
    unawaited(library.fetchHubDevices());
    return _showSheet(
      context,
      (ctx) => ListenableBuilder(
        listenable: library.withSyncStatus,
        builder: (ctx, _) {
          final lt = ctx.lt;
          final all = library.hubDevices ?? const <Device>[];
          final currentDev = all
              .where((d) => d.current || d.id == library.profileDeviceId)
              .firstOrNull;
          final others = [
            for (final d in all)
              if (!d.current && d.id != library.profileDeviceId) d,
          ];

          String seen(int ms) {
            if (ms <= 0) return tr('давно');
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
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
                    child: Text(
                      tr('Устройства'),
                      style: const TextStyle(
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
                        label: Text(tr('Убрать неактивные')),
                        onPressed: () =>
                            unawaited(_cleanInactiveDevices(ctx, others)),
                      ),
                    ),
                  ListTile(
                    leading: Icon(
                      Platform.isWindows || Platform.isLinux || Platform.isMacOS
                          ? Icons.computer_rounded
                          : Icons.smartphone_rounded,
                      color: lt.accent,
                    ),
                    title: Text(
                      currentDev != null && currentDev.name.isNotEmpty
                          ? currentDev.name
                          : library.profileDeviceName,
                    ),
                    subtitle: Text(tr('Это устройство')),
                  ),
                  if (others.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        tr('Других устройств нет'),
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
                      subtitle: Text(trLastSeenOnline(seen(d.lastSeen))),
                      trailing: IconButton(
                        tooltip: tr('Убрать'),
                        icon: Icon(Icons.delete_outline_rounded, color: lt.dim),
                        onPressed: () => unawaited(_deleteDevice(ctx, d.id)),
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

  Future<void> openSignIn(BuildContext context) {
    final allowCameraQr =
        Platform.isAndroid ||
        Platform.isIOS ||
        Platform.environment.containsKey('FLUTTER_TEST');
    return _showSheet(context, (ctx) {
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
                    Expanded(
                      child: Text(
                        tr('Войти'),
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: tr('Закрыть'),
                      onPressed: () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              if (allowCameraQr)
                PressScale(
                  downScale: 0.99,
                  child: ListTile(
                    leading: const Icon(Icons.qr_code_scanner_rounded),
                    title: Text(tr('Сканировать QR')),
                    onTap: () => go(() => _scanAndPair(context)),
                  ),
                ),
              PressScale(
                downScale: 0.99,
                child: ListTile(
                  leading: const Icon(Icons.pin_outlined),
                  title: Text(tr('Ввести 6-значный код')),
                  onTap: () => go(() => _openCodeEntryModal(context)),
                ),
              ),
              PressScale(
                downScale: 0.99,
                child: ListTile(
                  leading: const Icon(Icons.person_outline_rounded),
                  title: Text(tr('Логин и пароль')),
                  onTap: () => go(() => _openAuthModal(context)),
                ),
              ),
            ],
          ),
        ),
      );
    });
  }

  Future<void> _scanAndPair(BuildContext context) async {
    final link = await Navigator.of(context).push<String>(
      MaterialPageRoute<String>(
        builder: (_) => PairQrScanner<String>(
          parse: (raw) => PairQrPayload.parse(raw) != null ? raw : null,
        ),
      ),
    );
    if (link == null || !context.mounted) return;
    final parsed = PairQrPayload.parse(link);
    if (parsed == null) {
      showTopToast(
        context,
        tr('Не удалось распознать QR-код.'),
        error: true,
      );
      return;
    }
    try {
      await library.pairLettHub(
        code: parsed.code,
        secret: parsed.secret,
        serverUrl: parsed.vps ?? library.hubServerUrl,
      );
      if (context.mounted) {
        showTopToast(context, tr('Устройство подключено к профилю'));
      }
    } on ApiException catch (e) {
      if (context.mounted) showTopToast(context, e.localizedMessage, error: true);
    } on FormatException catch (e) {
      if (context.mounted) showTopToast(context, e.message, error: true);
    }
  }

  Future<void> _openCodeEntryModal(BuildContext context) => _showSheet(
    context,
    (_) => _PairCodeEntryModal(library: library, hostContext: context),
  );

  Future<void> _openAuthModal(BuildContext context) => _showSheet(
    context,
    (_) => _AuthModal(library: library, hostContext: context),
  );

  Future<void> logout(BuildContext context) async {
    final confirmed = await showConfirmDialog(
      context,
      title: tr('Выйти из профиля?'),
      message: tr('Локальная библиотека сохранится на этом устройстве.'),
      confirmLabel: tr('Выйти'),
      destructive: true,
    );
    if (!context.mounted || confirmed != true) return;
    await library.disconnect();
    if (context.mounted) showTopToast(context, tr('Вы вышли из профиля'));
  }
}

class _ProfileSectionState extends State<ProfileSection> {
  late final ProfileAccountController _actions = ProfileAccountController(
    library: widget.library,
    onPickAvatar: widget.onPickAvatar,
  );

  @override
  void initState() {
    super.initState();
    _actions.addListener(_onActionsChanged);
  }

  @override
  void dispose() {
    _actions.removeListener(_onActionsChanged);
    _actions.dispose();
    super.dispose();
  }

  void _onActionsChanged() {
    if (mounted) setState(() {});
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
        if (widget.showSectionLabel)
          LettSectionLabel(tr('Профиль и синхронизация')),
        _card(
          lt.surface,
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: kCardInset,
              vertical: 12,
            ),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 12,
              children: [
                Text(
                  tr('Профиль'),
                  style: TextStyle(
                    color: lt.ink,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                PressScale(
                  child: FilledButton(
                    onPressed: () => unawaited(_actions.openSignIn(context)),
                    child: Text(tr('Войти через LettID')),
                  ),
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
        : (handle.isNotEmpty ? '@$handle' : tr('Профиль LettList'));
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
        if (_actions.avatarBusy)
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
        if (widget.showSectionLabel)
          LettSectionLabel(tr('Профиль и синхронизация')),
        _card(
          lt.surface,
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                GestureDetector(
                  onTap: () => unawaited(_actions.changeAvatar(context)),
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
                  tooltip: tr('Изменить'),
                  icon: Icon(Icons.edit_outlined, color: lt.dim, size: 20),
                  onPressed: () => unawaited(_actions.openEditSheet(context)),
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
                  title: Text(tr('Подключение')),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      LettStatusPill(
                        online: library.online,
                        syncing: _actions.syncing || library.busy,
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        color: lt.dim,
                        size: 22,
                      ),
                    ],
                  ),
                  onTap: () => unawaited(_actions.openConnection(context)),
                ),
                Divider(
                  color: lt.ink.withValues(alpha: .06),
                  height: 1,
                  indent: 16,
                  endIndent: 16,
                ),
                ListTile(
                  leading: Icon(Icons.devices_rounded, color: lt.dim),
                  title: Text(tr('Устройства')),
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
                  onTap: () => unawaited(_actions.manageDevices(context)),
                ),
                Divider(
                  color: lt.ink.withValues(alpha: .06),
                  height: 1,
                  indent: 16,
                  endIndent: 16,
                ),
                ListTile(
                  leading: Icon(Icons.open_in_new_rounded, color: lt.dim),
                  title: Text(tr('Управлять аккаунтом')),
                  trailing: Icon(
                    Icons.chevron_right_rounded,
                    color: lt.dim,
                    size: 22,
                  ),
                  onTap: () => unawaited(_actions.openLettHubWeb(context)),
                ),
                Divider(
                  color: lt.ink.withValues(alpha: .06),
                  height: 1,
                  indent: 16,
                  endIndent: 16,
                ),
                ListTile(
                  leading: Icon(Icons.logout_rounded, color: lt.error),
                  title: Text(
                    tr('Выйти'),
                    style: TextStyle(color: lt.error, fontSize: 16),
                  ),
                  onTap: () => unawaited(_actions.logout(context)),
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
      setState(() => _err = tr('Укажи отображаемое имя.'));
      return;
    }
    if (nextDev.isEmpty) {
      setState(() => _err = tr('Укажи имя устройства.'));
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
        showTopToast(widget.hostContext, tr('Профиль обновлён'));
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
          _err = tr('Не удалось сохранить изменения.');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final lt = context.lt;
    return AlertDialog(
      title: Text(tr('Профиль и устройство')),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _nameCtrl,
              enabled: !_saving,
              maxLength: 50,
              decoration: InputDecoration(
                labelText: tr('Отображаемое имя'),
                hintText: tr('Например, Алексей'),
                counterText: '',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _devCtrl,
              enabled: !_saving,
              maxLength: 48,
              decoration: InputDecoration(
                labelText: tr('Имя этого устройства'),
                hintText: tr('ПК / Телефон'),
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
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: Text(tr('Отмена')),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(_saving ? tr('Сохраняю…') : tr('Сохранить')),
        ),
      ],
    );
  }
}

class LettStatusPill extends StatelessWidget {
  const LettStatusPill({
    required this.online,
    required this.syncing,
    super.key,
  });

  final bool online;
  final bool syncing;

  @override
  Widget build(BuildContext context) {
    final lt = context.lt;
    final (Color color, String label) = syncing
        ? (const Color(0xFFFFC107), tr('Синхронизация…'))
        : online
        ? (
            lt.isLight ? const Color(0xff28763b) : const Color(0xff66bb6a),
            tr('Онлайн'),
          )
        : (const Color(0xFFEF5350), tr('Офлайн'));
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
      setState(() => _error = tr('Введите имя пользователя и пароль'));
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
          _register
              ? tr('Профиль создан и синхронизирован')
              : tr('Вход выполнен'),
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
          _error = tr('Вход недоступен. Проверь соединение.');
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
                    _register ? tr('Новый профиль') : tr('Вход в профиль'),
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: tr('Закрыть'),
                  onPressed: _busy ? null : () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            const SizedBox(height: 10),
            SegmentedButton<bool>(
              segments: [
                ButtonSegment<bool>(value: false, label: Text(tr('Вход'))),
                ButtonSegment<bool>(
                  value: true,
                  label: Text(tr('Регистрация')),
                ),
              ],
              selected: {_register},
              onSelectionChanged: _busy
                  ? null
                  : (v) => setState(() {
                      _register = v.first;
                      _error = null;
                    }),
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
              decoration: InputDecoration(
                labelText: tr('Логин'),
                hintText: 'username',
              ),
            ),
            if (_register) ...[
              const SizedBox(height: 10),
              TextField(
                controller: _display,
                enabled: !_busy,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: tr('Отображаемое имя'),
                  hintText: tr('Необязательно'),
                ),
              ),
            ],
            const SizedBox(height: 10),
            TextField(
              controller: _pass,
              enabled: !_busy,
              obscureText: true,
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(labelText: tr('Пароль')),
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!, style: TextStyle(color: lt.error, fontSize: 12.5)),
            ],
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _busy ? null : _submit,
              child: Text(
                _busy
                    ? tr('Подключаюсь…')
                    : (_register ? tr('Создать профиль') : tr('Войти')),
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
      setState(() => _error = tr('Буфер обмена пуст'));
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
        setState(() => _error = tr('Не удалось распознать ссылку'));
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
        showTopToast(
          widget.hostContext,
          tr('Устройство подключено к профилю'),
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
    }
  }

  Future<void> _submit() async {
    final cleanCode = _code.text.replaceAll(RegExp(r'\s+'), '');
    if (cleanCode.length != 6) {
      setState(() => _error = tr('Введите 6-значный код'));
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
        showTopToast(widget.hostContext, tr('Устройство привязано'));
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
                Expanded(
                  child: Text(
                    tr('Подключить по коду'),
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: tr('Закрыть'),
                  onPressed: _busy ? null : () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              tr(
                'Откройте на другом устройстве «Подключение → Подключить устройство» и введите 6-значный код или отсканируйте QR.',
              ),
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
              decoration: InputDecoration(
                labelText: tr('6-значный код'),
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
                  onPressed: _busy ? null : _scanQr,
                  icon: const Icon(Icons.qr_code_scanner_rounded, size: 16),
                  label: Text(tr('Сканировать QR')),
                ),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _pasteFromClipboard,
                  icon: const Icon(Icons.content_paste_rounded, size: 16),
                  label: Text(tr('Вставить из буфера')),
                ),
                FilledButton(
                  onPressed: _busy ? null : _submit,
                  child: Text(_busy ? tr('Подключаю…') : tr('Подключить')),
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
      showTopToast(widget.hostContext, tr('Ссылка привязки скопирована'));
    }
  }

  String _formatCode(String raw) {
    if (raw.length == 6) {
      return '${raw.substring(0, 3)} ${raw.substring(3)}';
    }
    return raw;
  }

  String _expiryText() {
    if (_remainingSec <= 0) return tr('Код истёк — нажмите «Обновить код»');
    final m = _remainingSec ~/ 60;
    final s = (_remainingSec % 60).toString().padLeft(2, '0');
    return trCodeExpiresIn('$m:$s');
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
                Expanded(
                  child: Text(
                    tr('Подключить устройство'),
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: tr('Закрыть'),
                  onPressed: () => Navigator.pop(context),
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
                  onPressed: _copyLink,
                  icon: const Icon(Icons.copy_rounded, size: 17),
                  label: Text(tr('Скопировать ссылку')),
                ),
                FilledButton.tonalIcon(
                  onPressed: _refreshing ? null : _refreshCode,
                  icon: const Icon(Icons.refresh_rounded, size: 17),
                  label: Text(
                    _refreshing ? tr('Обновляю…') : tr('Обновить код'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
