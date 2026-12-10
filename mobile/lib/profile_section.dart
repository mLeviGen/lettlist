import 'package:material_ui/material_ui.dart';

import 'library.dart';
import 'themes.dart';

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

    final online =
        library.connected &&
        library.lastSync != null &&
        library.syncError == null;
    final status = !library.connected
        ? 'Не подключено'
        : online
        ? 'Онлайн'
        : library.syncError == null
        ? 'Проверка…'
        : 'Нет связи';
    final color = online
        ? (lt.isLight ? const Color(0xff28763b) : const Color(0xff74cb82))
        : lt.dim;
    final name = library.profileName;
    final handle = library.profileHandle;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Профиль и синхронизация',
          style: TextStyle(
            color: lt.ink,
            fontSize: 17,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 8),
        _card(
          lt.surface,
          ListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 8,
            ),
            leading: CircleAvatar(
              radius: 25,
              backgroundColor: lt.accent,
              foregroundColor: lt.darkInk,
              child: Text(
                _initials(name),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            title: Text(
              name.isEmpty ? 'Профиль LettList' : name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: lt.ink, fontWeight: FontWeight.w700),
            ),
            subtitle: handle.isEmpty
                ? null
                : Text(
                    '@$handle',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: lt.dim),
                  ),
            trailing: IconButton(
              tooltip: 'Редактировать профиль',
              icon: const Icon(Icons.edit_outlined),
              onPressed: _edit,
            ),
          ),
        ),
        const SizedBox(height: 8),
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
              Column(
                children: [
                  ListTile(
                    leading: Icon(Icons.sensors_rounded, color: lt.dim),
                    title: const Text('Подключение'),
                    trailing: Container(
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: .14),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 5,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.circle, size: 7, color: color),
                          const SizedBox(width: 5),
                          Text(
                            status,
                            style: TextStyle(color: color, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                    onTap: widget.onOpenBridge,
                  ),
                  Divider(color: lt.edge, height: 1),
                  ListTile(
                    leading: Icon(Icons.devices_outlined, color: lt.dim),
                    title: const Text('Устройства'),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (devices != null) Text('${devices.length}'),
                        const Icon(Icons.chevron_right_rounded, size: 20),
                      ],
                    ),
                    onTap: () => _showDevices(devices),
                  ),
                  if (library.connected) ...[
                    Divider(color: lt.edge, height: 1),
                    ListTile(
                      leading: Icon(Icons.logout_rounded, color: lt.error),
                      title: Text('Выйти', style: TextStyle(color: lt.error)),
                      onTap: _disconnect,
                    ),
                  ],
                ],
              ),
            );
          },
        ),
      ],
    );
  }

  Material _card(Color color, Widget child) => Material(
    color: color,
    borderRadius: BorderRadius.circular(22),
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
    var name = library.profileName;
    var handle = library.profileHandle;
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
    if (result != null) await library.setProfile(result.$1, result.$2);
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
                          : Icons.phone_android_outlined,
                    ),
                    title: Text(
                      entry.platform == 'windows' ? 'Windows' : 'Android',
                    ),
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
