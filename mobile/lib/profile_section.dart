import 'package:material_ui/material_ui.dart';

import 'letthub_sheet.dart';
import 'library.dart';
import 'themes.dart';

class ProfilePage extends StatelessWidget {
  const ProfilePage({
    required this.library,
    required this.onOpenBridge,
    super.key,
  });

  final MobileLibrary library;
  final VoidCallback onOpenBridge;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Профиль')),
    body: SafeArea(
      top: false,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(17, 10, 17, 18),
        children: [
          ListenableBuilder(
            listenable: library,
            builder: (context, _) =>
                ProfileSection(library: library, onOpenBridge: onOpenBridge),
          ),
        ],
      ),
    ),
  );
}

class ProfileSection extends StatefulWidget {
  const ProfileSection({
    required this.library,
    required this.onOpenBridge,
    super.key,
  });

  final MobileLibrary library;
  final VoidCallback onOpenBridge;

  @override
  State<ProfileSection> createState() => _ProfileSectionState();
}

class _ProfileSectionState extends State<ProfileSection> {
  int? _revision;
  Future<List<({String id, String platform})>?>? _devices;

  @override
  Widget build(BuildContext context) {
    final library = widget.library;
    final lt = context.lt;
    if (_revision != library.profileConnectionRevision) {
      _revision = library.profileConnectionRevision;
      _devices = library.connected ? library.profileDevices() : null;
    }

    final online = library.online;
    final status = library.connectionStatus;
    final color = online
        ? (lt.isLight ? const Color(0xff28763b) : const Color(0xff66bb6a))
        : lt.dim;
    final name = library.profileName;
    final handle = library.profileHandle;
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
          ListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 12,
            ),
            horizontalTitleGap: 14,
            leading: CircleAvatar(
              radius: 28,
              backgroundColor: lt.accent,
              foregroundColor: lt.darkInk,
              child: Text(
                _initials(name),
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            title: Text(
              name.isEmpty ? 'Профиль LettList' : name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: lt.ink,
                fontSize: 20,
                fontWeight: FontWeight.w600,
              ),
            ),
            subtitle: handle.isEmpty
                ? null
                : Text(
                    '@$handle',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: lt.dim, fontSize: 13),
                  ),
            trailing: IconButton(
              tooltip: 'Редактировать профиль',
              icon: Icon(Icons.edit_outlined, color: lt.dim, size: 20),
              onPressed: _edit,
            ),
          ),
        ),
        const SizedBox(height: 12),
        FutureBuilder(
          future: _devices,
          builder: (context, snapshot) {
            final devices =
                library.connected &&
                    snapshot.connectionState == ConnectionState.done
                ? snapshot.data
                : null;
            return _card(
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
                      leading: Icon(
                        Icons.wifi_tethering_rounded,
                        color: lt.dim,
                      ),
                      title: const Text('Подключение'),
                      trailing: Container(
                        decoration: BoxDecoration(
                          color: online
                              ? color.withValues(alpha: .18)
                              : lt.raised,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.circle, size: 8, color: color),
                            const SizedBox(width: 6),
                            Text(
                              status,
                              style: TextStyle(
                                color: color,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                      onTap: widget.onOpenBridge,
                    ),
                    Divider(color: lt.ink.withValues(alpha: .06), height: 1),
                    ListTile(
                      leading: Icon(Icons.hub_outlined, color: lt.dim),
                      title: const Text('Аккаунт LettID'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            library.hubConnected
                                ? (library.hubUser?.username.isNotEmpty == true
                                      ? '@${library.hubUser!.username}'
                                      : 'Подключено')
                                : 'Войти',
                            style: TextStyle(color: lt.dim, fontSize: 12),
                          ),
                          Icon(
                            Icons.chevron_right_rounded,
                            color: lt.dim,
                            size: 22,
                          ),
                        ],
                      ),
                      onTap: () => openLettHubPage(context, library),
                    ),
                    Divider(color: lt.ink.withValues(alpha: .06), height: 1),
                    ListTile(
                      leading: Icon(Icons.devices_rounded, color: lt.dim),
                      title: const Text('Устройства'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (devices != null)
                            Text(
                              '${devices.length}',
                              style: TextStyle(color: lt.dim, fontSize: 12),
                            ),
                          Icon(
                            Icons.chevron_right_rounded,
                            color: lt.dim,
                            size: 22,
                          ),
                        ],
                      ),
                      onTap: () => _showDevices(devices),
                    ),
                    if (library.connected) ...[
                      Divider(color: lt.ink.withValues(alpha: .06), height: 1),
                      ListTile(
                        leading: Icon(Icons.logout_rounded, color: lt.error),
                        title: Text(
                          'Выйти',
                          style: TextStyle(color: lt.error, fontSize: 16),
                        ),
                        onTap: _disconnect,
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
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

  static String _initials(String value) {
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

  Future<void> _edit() async {
    final library = widget.library;
    final initialName = library.profileName;
    final initialHandle = library.profileHandle;
    var name = initialName;
    var handle = initialHandle;
    final result = await showDialog<(String, String)>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Редактировать профиль'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                initialValue: name,
                maxLength: 50,
                decoration: const InputDecoration(
                  labelText: 'Отображаемое имя',
                  counterText: '',
                ),
                onChanged: (value) => name = value,
              ),
              const SizedBox(height: 8),
              TextFormField(
                initialValue: handle,
                readOnly: library.hubConnected,
                maxLength: 32,
                decoration: const InputDecoration(
                  labelText: 'Имя пользователя',
                  prefixText: '@',
                  counterText: '',
                ),
                onChanged: (value) => handle = value,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, (name, handle)),
            child: const Text('Сохранить'),
          ),
        ],
      ),
    );
    if (result != null) {
      await library.setProfile(
        result.$1 == initialName ? null : result.$1,
        result.$2 == initialHandle ? null : result.$2,
      );
    }
  }

  Future<void> _showDevices(
    List<({String id, String platform})>? devices,
  ) async {
    final others = devices
        ?.where((entry) => entry.id != widget.library.profileDeviceId)
        .toList();
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Устройства'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.phone_android_rounded),
                title: Text('Это устройство'),
                subtitle: Text('Android'),
              ),
              if (others != null && others.isNotEmpty)
                for (final entry in others)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      entry.platform == 'windows'
                          ? Icons.desktop_windows_outlined
                          : entry.platform == 'linux'
                          ? Icons.computer_outlined
                          : Icons.phone_android_outlined,
                    ),
                    title: Text(switch (entry.platform) {
                      'windows' => 'Windows',
                      'android' => 'Android',
                      'linux' => 'Linux',
                      _ => entry.platform,
                    }),
                  )
              else
                Text(
                  devices == null
                      ? 'Общий список с моста недоступен.'
                      : 'Других активных устройств пока нет.',
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Закрыть'),
          ),
        ],
      ),
    );
  }

  Future<void> _disconnect() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Выйти из моста?'),
        content: const Text('Локальная библиотека сохранится на телефоне.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Выйти'),
          ),
        ],
      ),
    );
    if (mounted && confirmed == true) await widget.library.disconnect();
  }
}
