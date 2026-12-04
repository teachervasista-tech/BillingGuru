import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/widgets/section_card.dart';
import '../../../core/config/app_platform.dart';
import '../../../core/printing/receipt_printer_dialog.dart';
import '../../../core/sync/sync_outbox.dart';
import '../data/order_service.dart';
import '../domain/restaurant.dart';
import '../../../core/settings/app_settings_provider.dart';
import '../../channels/presentation/channels_settings_section.dart';
import 'order_providers.dart';

final _printerNamesProvider = FutureProvider.autoDispose<List<String>>(
  (ref) => AppPlatform.isDesktop ? listPrinterNames() : Future.value(const []),
);

/// Settings → Restaurant: kitchen stations and their printers, which
/// station cooks each category, and the dining tables.
class RestaurantSettingsTab extends ConsumerWidget {
  const RestaurantSettingsTab({super.key});

  void _reload(WidgetRef ref) {
    ref.invalidate(kitchenStationsProvider);
    ref.invalidate(diningTablesProvider);
    ref.invalidate(categoryStationsProvider);
  }

  Future<void> _editStation(
    BuildContext context,
    WidgetRef ref, [
    KitchenStation? station,
  ]) async {
    final name = TextEditingController(text: station?.name ?? '');
    final printers = await ref.read(_printerNamesProvider.future);
    String? printer = station?.printerName;
    if (!context.mounted) return;
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: Text(station == null ? 'Add station' : 'Edit station'),
          content: SizedBox(
            width: 400,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  key: const Key('stationNameField'),
                  controller: name,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: 'Name (e.g. Kitchen, Tandoor, Bar)',
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String?>(
                  initialValue: printers.contains(printer) || printer == null
                      ? printer
                      : null,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Ticket printer',
                    helperText:
                        'Tickets print here by themselves. Without a printer '
                        'they show on the kitchen screen only.',
                    helperMaxLines: 3,
                  ),
                  items: [
                    const DropdownMenuItem(
                      value: null,
                      child: Text('No printer (kitchen screen only)'),
                    ),
                    for (final p in printers)
                      DropdownMenuItem(
                        value: p,
                        child: Text(p, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (v) => setState(() => printer = v),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const Key('saveStationButton'),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (saved != true || name.text.trim().isEmpty) return;
    await ref
        .read(orderServiceProvider)
        .saveStation(id: station?.id, name: name.text, printerName: printer);
    _reload(ref);
  }

  Future<void> _editTable(
    BuildContext context,
    WidgetRef ref, [
    DiningTable? table,
  ]) async {
    final name = TextEditingController(text: table?.name ?? '');
    final area = TextEditingController(text: table?.area ?? '');
    final seats = TextEditingController(text: '${table?.seats ?? 4}');
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(table == null ? 'Add table' : 'Edit table'),
        content: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                key: const Key('tableNameField'),
                controller: name,
                autofocus: true,
                decoration: const InputDecoration(labelText: 'Name (e.g. T4)'),
              ),
              TextField(
                controller: area,
                decoration: const InputDecoration(
                  labelText: 'Area (optional, e.g. Terrace)',
                ),
              ),
              TextField(
                controller: seats,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Seats'),
              ),
            ],
          ),
        ),
        actions: [
          if (table != null)
            TextButton(
              onPressed: () async {
                await ref.read(orderServiceProvider).removeTable(table.id);
                if (context.mounted) Navigator.pop(context, true);
              },
              child: const Text('Remove'),
            ),
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('saveTableButton'),
            onPressed: () async {
              if (name.text.trim().isNotEmpty) {
                await ref
                    .read(orderServiceProvider)
                    .saveTable(
                      id: table?.id,
                      name: name.text,
                      area: area.text,
                      seats: int.tryParse(seats.text.trim()) ?? 4,
                    );
              }
              if (context.mounted) Navigator.pop(context, true);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (saved == true) _reload(ref);
  }

  Future<void> _addSeveral(BuildContext context, WidgetRef ref) async {
    final count = TextEditingController(text: '10');
    final area = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Add several tables'),
        content: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                key: const Key('tableCountField'),
                controller: count,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'How many (named T1, T2, …)',
                ),
              ),
              TextField(
                controller: area,
                decoration: const InputDecoration(labelText: 'Area (optional)'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('addTablesButton'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Add'),
          ),
        ],
      ),
    );
    final n = int.tryParse(count.text.trim()) ?? 0;
    if (ok != true || n <= 0) return;
    await ref
        .read(orderServiceProvider)
        .addTables(n.clamp(1, 100), area: area.text);
    _reload(ref);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stations = ref.watch(kitchenStationsProvider).value ?? const [];
    final tables = ref.watch(diningTablesProvider).value ?? const [];
    final categories = ref.watch(categoryStationsProvider).value ?? const {};
    // Phones get the setup from the PC.
    final readOnly = SyncOutbox.enabled;
    final theme = Theme.of(context);

    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        if (readOnly)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Text(
              'This phone uses the restaurant setup of the PC. Change it on '
              'the PC.',
              style: theme.textTheme.bodyMedium,
            ),
          ),
        SectionCard(
          title: 'Kitchen stations',
          description:
              'Where dishes are made. Each station gets its own tickets. '
              'With no station, every dish goes on one kitchen ticket.',
          trailing: readOnly
              ? null
              : IconButton(
                  key: const Key('addStationButton'),
                  tooltip: 'Add station',
                  icon: const Icon(Icons.add),
                  onPressed: () => _editStation(context, ref),
                ),
          child: Column(
            children: [
              for (final s in stations)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.soup_kitchen_outlined),
                  title: Text(s.name),
                  subtitle: Text(s.printerName ?? 'Kitchen screen only'),
                  onTap: readOnly ? null : () => _editStation(context, ref, s),
                  trailing: readOnly
                      ? null
                      : IconButton(
                          tooltip: 'Remove',
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () async {
                            await ref
                                .read(orderServiceProvider)
                                .removeStation(s.id);
                            _reload(ref);
                          },
                        ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        SectionCard(
          title: 'Which station makes each category',
          description:
              '"Not for the kitchen" suits drinks from the fridge and '
              'packaged goods: they are billed but get no ticket.',
          child: categories.isEmpty
              ? const Text('No product categories yet.')
              : Column(
                  children: [
                    for (final entry in categories.entries)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                entry.key,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Flexible(
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 240,
                                ),
                                child: DropdownButtonFormField<String?>(
                                  key: Key('categoryStation-${entry.key}'),
                                  initialValue:
                                      entry.value == noKitchenStation ||
                                          stations.any(
                                            (s) => s.id == entry.value,
                                          )
                                      ? entry.value
                                      : null,
                                  isExpanded: true,
                                  items: [
                                    DropdownMenuItem(
                                      value: null,
                                      child: Text(
                                        stations.isEmpty
                                            ? 'Kitchen'
                                            : '${stations.first.name} (default)',
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    for (final s in stations.skip(1))
                                      DropdownMenuItem(
                                        value: s.id,
                                        child: Text(
                                          s.name,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    const DropdownMenuItem(
                                      value: noKitchenStation,
                                      child: Text('Not for the kitchen'),
                                    ),
                                  ],
                                  onChanged: readOnly
                                      ? null
                                      : (value) async {
                                          await ref
                                              .read(orderServiceProvider)
                                              .setCategoryStation(
                                                entry.key,
                                                value,
                                              );
                                          ref.invalidate(
                                            categoryStationsProvider,
                                          );
                                        },
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
        ),
        const SizedBox(height: 16),
        SectionCard(
          title: 'Tables',
          description: '${tables.length} table(s). Tap one to change it.',
          trailing: readOnly
              ? null
              : Wrap(
                  children: [
                    IconButton(
                      key: const Key('addSeveralTablesButton'),
                      tooltip: 'Add several',
                      icon: const Icon(Icons.library_add_outlined),
                      onPressed: () => _addSeveral(context, ref),
                    ),
                    IconButton(
                      key: const Key('addTableButton'),
                      tooltip: 'Add table',
                      icon: const Icon(Icons.add),
                      onPressed: () => _editTable(context, ref),
                    ),
                  ],
                ),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final t in tables)
                ActionChip(
                  key: ValueKey('tableChip-${t.id}'),
                  avatar: const Icon(Icons.table_restaurant, size: 18),
                  label: Text(
                    t.area.isEmpty ? t.name : '${t.name} · ${t.area}',
                  ),
                  onPressed: readOnly
                      ? null
                      : () => _editTable(context, ref, t),
                ),
            ],
          ),
        ),
        if (ref.watch(appFeaturesProvider).ordersEnabled) ...[
          const SizedBox(height: 16),
          ChannelsSettingsSection(readOnly: readOnly),
        ],
      ],
    );
  }
}
