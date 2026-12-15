import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:luci_mobile/models/client.dart';
import 'package:luci_mobile/services/device_history.dart';
import 'package:luci_mobile/state/app_state_provider.dart';
import 'package:luci_mobile/state/device_history_provider.dart';
import 'package:luci_mobile/state/router_session.dart';

class DeviceHistoryScreen extends ConsumerStatefulWidget {
  const DeviceHistoryScreen({
    super.key,
    required this.session,
    required this.clients,
  });

  final RouterSession session;
  final List<Client> clients;

  @override
  ConsumerState<DeviceHistoryScreen> createState() =>
      _DeviceHistoryScreenState();
}

class _DeviceHistoryScreenState extends ConsumerState<DeviceHistoryScreen> {
  String get _id => widget.session.routerId;
  bool _current() => mounted && ref.read(sessionProvider) == widget.session;

  bool _busy = false;
  bool _onlyNew = false;
  final _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  final _date = DateFormat('dd.MM.yyyy HH:mm');

  Future<void> _change(
    Future<void> Function(DeviceHistoryStore) operation,
  ) async {
    if (!_current() || _busy) return;
    setState(() => _busy = true);
    try {
      final provider = deviceHistoryProvider(_id);
      await operation(ref.read(deviceHistoryStoreProvider));
      if (_current()) ref.invalidate(provider);
    } catch (_) {
      if (mounted && _current()) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Не удалось сохранить изменения. Повторите попытку.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _clear() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Удалить историю?'),
        content: const Text(
          'Все записи этого роутера будут удалены с телефона. Сохранение отключится.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );
    if (confirmed != true || !_current()) return;
    await _change((store) async {
      await store.clear(_id);
      _onlyNew = false;
      if (mounted) _query.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(sessionProvider) != widget.session) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('Подключение изменилось')),
      );
    }
    final history = ref.watch(deviceHistoryProvider(_id));
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('История устройств'),
          actions: [
            if (history.hasError || history.asData?.value != null)
              IconButton(
                tooltip: 'Удалить историю',
                onPressed: _busy ? null : _clear,
                icon: const Icon(Icons.delete_outline),
              ),
          ],
        ),
        body: SafeArea(
          child: history.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (_, _) => Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Не удалось прочитать историю'),
                  TextButton(
                    onPressed: () => ref.invalidate(deviceHistoryProvider(_id)),
                    child: const Text('Повторить'),
                  ),
                ],
              ),
            ),
            data: (value) => value == null ? _start() : _list(value),
          ),
        ),
      ),
    );
  }

  Widget _start() {
    final count = DeviceHistory.online(_id, widget.clients).length;
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Icon(
          Icons.devices_rounded,
          size: 56,
          color: Theme.of(context).colorScheme.primary,
        ),
        const SizedBox(height: 20),
        Text(
          'Кто появился в сети?',
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: 12),
        const Text(
          'Приложение запомнит активные устройства как знакомые. При обновлении списка клиентов оно отметит новые MAC-адреса. Случайный MAC может дать повторную отметку.',
        ),
        const SizedBox(height: 12),
        const Text(
          'До 1000 последних устройств этого роутера хранятся на телефоне. Историю можно удалить в любой момент.',
        ),
        const SizedBox(height: 20),
        Text(
          count == 0
              ? 'Нет активных устройств с MAC-адресом. Вернитесь в «Клиенты» и обновите список.'
              : 'Сейчас в сети — $count',
        ),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: count == 0 || _busy
              ? null
              : () => _change((store) async {
                  await store.observe(
                    _id,
                    widget.clients,
                    current: _current,
                    enable: true,
                  );
                }),
          child: const Text('Запомнить устройства'),
        ),
      ],
    );
  }

  Widget _list(DeviceHistory history) {
    final devices = history.entries
        .where((d) => (!_onlyNew || d.pending) && d.matches(_query.text))
        .toList();
    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: devices.isEmpty ? 2 : devices.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                decoration: const InputDecoration(
                  labelText: 'Имя, IP или MAC',
                  prefixIcon: Icon(Icons.search),
                ),
                controller: _query,
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 8),
              FilterChip(
                label: Text('Только новые (${history.pendingMacs.length})'),
                selected: _onlyNew,
                onSelected: (value) => setState(() => _onlyNew = value),
              ),
              const SizedBox(height: 8),
              const Text('Время указано по обновлениям списка клиентов.'),
              const SizedBox(height: 8),
            ],
          );
        }
        if (devices.isEmpty) return const Text('Нет подходящих устройств');
        final d = devices[index - 1];
        final theme = Theme.of(context);
        return Card(
          key: ValueKey(d.mac),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (d.pending) const Badge(label: Text('Новое')),
                Text(d.name, style: theme.textTheme.titleMedium),
                if (d.name != d.mac) Text(d.mac),
                Text(d.ip),
                const Divider(),
                Text('Впервые — ${_date.format(d.first)}'),
                Text('Последний раз — ${_date.format(d.last)}'),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: _busy
                        ? null
                        : () => _change(
                            (store) =>
                                store.review(_id, d.mac, known: d.pending),
                          ),
                    child: Text(d.pending ? 'Знакомое' : 'Вернуть в новые'),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
