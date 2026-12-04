import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../app/widgets/section_card.dart';
import '../../../core/currency/currency_formatter.dart';
import '../../../core/currency/currency_provider.dart';
import '../../../core/currency/money_input.dart';
import '../../../core/database/database_provider.dart';
import '../../../core/export/csv_export.dart';
import '../../../core/tax/gst.dart';
import '../../products/data/models/product.dart';
import '../../products/data/models/product_mapper.dart';
import '../connectors/channel_connector.dart';
import '../domain/sales_channel.dart';
import 'channel_providers.dart';

/// Settings → Restaurant: online ordering apps, what they keep, dish prices
/// on each, their menu files, and the order connector.
class ChannelsSettingsSection extends ConsumerWidget {
  const ChannelsSettingsSection({required this.readOnly, super.key});

  /// Paired phones use the PC's setup.
  final bool readOnly;

  String _rates(SalesChannel c) => [
    'commission ${formatRateBp(c.commissionBp)}',
    if (c.feeCents > 0) 'fee ${MoneyInput.format(c.feeCents)}',
    'TDS ${formatRateBp(c.tdsBp)}',
    if (c.tcsBp > 0) 'TCS ${formatRateBp(c.tcsBp)}',
    c.ecoPaysGst ? 'app pays GST' : 'shop charges GST',
    'paid in ${c.payoutDays} day(s)',
  ].join(' · ');

  Future<void> _exportMenu(
    BuildContext context,
    WidgetRef ref,
    SalesChannel channel,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final rows = await ref.read(channelServiceProvider).menuRows(channel.id);
    final message = await CsvExport.save(
      suggestedName:
          'menu-${channel.name.toLowerCase().replaceAll(RegExp('[^a-z0-9]+'), '-')}'
          '-${DateFormat('yyyyMMdd').format(DateTime.now())}.csv',
      rows: rows,
    );
    if (message != null) {
      messenger.showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _addChannel(BuildContext context, WidgetRef ref) async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Add ordering app'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Name'),
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('Add'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name == null || name.trim().isEmpty) return;
    final channel = await ref.read(channelServiceProvider).addChannel(name);
    ref.invalidate(salesChannelsProvider);
    if (context.mounted) await _edit(context, ref, channel);
  }

  Future<void> _edit(
    BuildContext context,
    WidgetRef ref,
    SalesChannel channel,
  ) async {
    final updated = await showDialog<SalesChannel>(
      context: context,
      builder: (_) => ChannelEditDialog(channel: channel),
    );
    if (updated == null) return;
    await ref.read(channelServiceProvider).saveChannel(updated);
    ref.invalidate(salesChannelsProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final channels = ref.watch(salesChannelsProvider).value ?? const [];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionCard(
          key: const Key('channelsSection'),
          title: 'Online ordering apps',
          description:
              'Zomato, Swiggy and others. Set what each keeps from an order '
              'so Payments → Online payouts can check what they paid.',
          trailing: readOnly
              ? null
              : IconButton(
                  key: const Key('addChannelButton'),
                  tooltip: 'Add app',
                  icon: const Icon(Icons.add),
                  onPressed: () => _addChannel(context, ref),
                ),
          child: Column(
            children: [
              for (final c in channels)
                ListTile(
                  key: ValueKey('channel-${c.id}'),
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    Icons.delivery_dining,
                    color: c.isActive ? null : Theme.of(context).disabledColor,
                  ),
                  title: Text(c.isActive ? c.name : '${c.name} (off)'),
                  subtitle: Text(_rates(c)),
                  onTap: readOnly ? null : () => _edit(context, ref, c),
                  trailing: PopupMenuButton<String>(
                    tooltip: 'More',
                    onSelected: (value) async {
                      switch (value) {
                        case 'prices':
                          await showDialog<void>(
                            context: context,
                            builder: (_) => ChannelPricesDialog(
                              channel: c,
                              readOnly: readOnly,
                            ),
                          );
                        case 'menu':
                          await _exportMenu(context, ref, c);
                      }
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: 'prices',
                        child: Text('Prices on this app'),
                      ),
                      PopupMenuItem(
                        value: 'menu',
                        child: Text('Save menu file'),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        if (!readOnly) ...[
          const SizedBox(height: 16),
          const ConnectorSettingsCard(),
        ],
      ],
    );
  }
}

/// Rates and GST of one app.
class ChannelEditDialog extends StatefulWidget {
  const ChannelEditDialog({required this.channel, super.key});

  final SalesChannel channel;

  @override
  State<ChannelEditDialog> createState() => _ChannelEditDialogState();
}

class _ChannelEditDialogState extends State<ChannelEditDialog> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.channel.name);
  late final _commission = TextEditingController(
    text: _pct(widget.channel.commissionBp),
  );
  late final _fee = TextEditingController(
    text: widget.channel.feeCents == 0
        ? ''
        : MoneyInput.format(widget.channel.feeCents),
  );
  late final _feeGst = TextEditingController(
    text: _pct(widget.channel.feeGstBp),
  );
  late final _tds = TextEditingController(text: _pct(widget.channel.tdsBp));
  late final _tcs = TextEditingController(text: _pct(widget.channel.tcsBp));
  late final _gstin = TextEditingController(text: widget.channel.ecoGstin);
  late final _days = TextEditingController(
    text: '${widget.channel.payoutDays}',
  );
  late bool _ecoPaysGst = widget.channel.ecoPaysGst;
  late bool _active = widget.channel.isActive;

  static String _pct(int bp) => formatRateBp(bp).replaceAll('%', '');

  @override
  void dispose() {
    for (final c in [
      _name,
      _commission,
      _fee,
      _feeGst,
      _tds,
      _tcs,
      _gstin,
      _days,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  String? _rate(String? v) =>
      parseRateBp(v ?? '') == null ? 'Enter a percentage (0–100).' : null;

  Widget _pctField(TextEditingController c, String label, {Key? key}) =>
      TextFormField(
        key: key,
        controller: c,
        decoration: InputDecoration(labelText: label, suffixText: '%'),
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        validator: _rate,
      );

  void _save() {
    if (!_form.currentState!.validate()) return;
    Navigator.pop(
      context,
      widget.channel.copyWith(
        name: _name.text.trim(),
        commissionBp: parseRateBp(_commission.text),
        feeCents: MoneyInput.parse(_fee.text) ?? 0,
        feeGstBp: parseRateBp(_feeGst.text),
        tdsBp: parseRateBp(_tds.text),
        tcsBp: parseRateBp(_tcs.text),
        ecoGstin: _gstin.text.trim().toUpperCase(),
        ecoPaysGst: _ecoPaysGst,
        payoutDays: int.tryParse(_days.text.trim()) ?? 7,
        isActive: _active,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.channel.name),
      content: SizedBox(
        width: 420,
        child: Form(
          key: _form,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  controller: _name,
                  decoration: const InputDecoration(labelText: 'Name'),
                  validator: (v) =>
                      (v ?? '').trim().isEmpty ? 'Enter a name.' : null,
                ),
                _pctField(
                  _commission,
                  'Commission on food value',
                  key: const Key('channelCommissionField'),
                ),
                TextFormField(
                  controller: _fee,
                  decoration: const InputDecoration(
                    labelText: 'Fixed fee per order (optional)',
                  ),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  inputFormatters: MoneyInput.formatters,
                  validator: MoneyInput.optionalValidator,
                ),
                _pctField(_feeGst, 'GST on commission and fee'),
                _pctField(_tds, 'TDS (income tax, sec. 194-O)'),
                _pctField(_tcs, 'TCS (GST, sec. 52)'),
                TextFormField(
                  controller: _days,
                  decoration: const InputDecoration(
                    labelText: 'Pays out within (days)',
                  ),
                  keyboardType: TextInputType.number,
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _ecoPaysGst,
                  onChanged: (v) => setState(() => _ecoPaysGst = v),
                  title: const Text('The app pays the GST on food'),
                  subtitle: const Text(
                    'Restaurant service through an app (sec. 9(5)): bills '
                    'carry no GST and appear in GSTR-1 table 14.',
                  ),
                ),
                TextFormField(
                  controller: _gstin,
                  decoration: const InputDecoration(
                    labelText: "App's GSTIN in your state",
                    helperText: 'Printed on its tax invoices; for GSTR-1.',
                  ),
                  textCapitalization: TextCapitalization.characters,
                  validator: (v) =>
                      (v ?? '').trim().isEmpty ? null : Gstin.problem(v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _active,
                  onChanged: (v) => setState(() => _active = v),
                  title: const Text('Taking orders from this app'),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('saveChannelButton'),
          onPressed: _save,
          child: const Text('Save'),
        ),
      ],
    );
  }
}

/// Dish prices and availability on one app (blank = the shop price).
class ChannelPricesDialog extends ConsumerStatefulWidget {
  const ChannelPricesDialog({
    required this.channel,
    required this.readOnly,
    super.key,
  });

  final SalesChannel channel;
  final bool readOnly;

  @override
  ConsumerState<ChannelPricesDialog> createState() =>
      _ChannelPricesDialogState();
}

class _ChannelPricesDialogState extends ConsumerState<ChannelPricesDialog> {
  List<Product>? _products;
  final _controllers = <String, TextEditingController>{};
  final _available = <String, bool>{};
  final _search = TextEditingController();
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final db = await ref.read(appDatabaseProvider).database;
    final rows = await db.query(
      'products',
      where: "is_active = 1 AND COALESCE(kind, 'item') = 'item'",
      orderBy: 'category COLLATE NOCASE, name COLLATE NOCASE',
    );
    final prices = await ref
        .read(channelServiceProvider)
        .prices(widget.channel.id);
    if (!mounted) return;
    setState(() {
      _products = rows.map(ProductMapper.fromMap).toList();
      for (final p in _products!) {
        final price = prices[p.id];
        _controllers[p.id] = TextEditingController(
          text: price?.priceCents == null
              ? ''
              : MoneyInput.format(price!.priceCents!),
        );
        _available[p.id] = price?.available ?? true;
      }
    });
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    _search.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final service = ref.read(channelServiceProvider);
    for (final p in _products ?? const <Product>[]) {
      await service.setPrice(
        widget.channel.id,
        p.id,
        priceCents: MoneyInput.parse(_controllers[p.id]!.text),
        available: _available[p.id] ?? true,
      );
    }
    ref.invalidate(channelPricesProvider);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final currency = ref.watch(currencyProvider);
    final products = _products;
    final query = _search.text.trim().toLowerCase();
    return AlertDialog(
      title: Text('Prices on ${widget.channel.name}'),
      content: SizedBox(
        width: 520,
        height: 480,
        child: products == null
            ? const Center(child: CircularProgressIndicator())
            : Column(
                children: [
                  Text(
                    'Leave a price blank to use the shop price. Many shops '
                    'charge more on apps to cover the commission.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  TextField(
                    controller: _search,
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      hintText: 'Search',
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                  Expanded(
                    child: ListView(
                      children: [
                        for (final p in products)
                          if (query.isEmpty ||
                              p.name.toLowerCase().contains(query))
                            ListTile(
                              key: ValueKey('channelPrice-${p.id}'),
                              contentPadding: EdgeInsets.zero,
                              title: Text(p.name),
                              subtitle: Text(
                                'Shop ${CurrencyFormatter.formatCents(p.priceCents, currency: currency)}',
                              ),
                              trailing: SizedBox(
                                width: 200,
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: TextField(
                                        key: ValueKey(
                                          'channelPriceField-${p.id}',
                                        ),
                                        controller: _controllers[p.id],
                                        readOnly: widget.readOnly,
                                        decoration: const InputDecoration(
                                          hintText: 'Shop price',
                                          isDense: true,
                                        ),
                                        keyboardType:
                                            const TextInputType.numberWithOptions(
                                              decimal: true,
                                            ),
                                        inputFormatters: MoneyInput.formatters,
                                      ),
                                    ),
                                    Tooltip(
                                      message: 'Can be ordered',
                                      child: Checkbox(
                                        value: _available[p.id] ?? true,
                                        onChanged: widget.readOnly
                                            ? null
                                            : (v) => setState(
                                                () => _available[p.id] =
                                                    v ?? true,
                                              ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                      ],
                    ),
                  ),
                ],
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(widget.readOnly ? 'Close' : 'Cancel'),
        ),
        if (!widget.readOnly)
          FilledButton(
            key: const Key('saveChannelPricesButton'),
            onPressed: _saving ? null : _save,
            child: const Text('Save prices'),
          ),
      ],
    );
  }
}

/// Order connector (UrbanPiper): off until the shop has an account.
class ConnectorSettingsCard extends ConsumerStatefulWidget {
  const ConnectorSettingsCard({super.key});

  @override
  ConsumerState<ConnectorSettingsCard> createState() =>
      _ConnectorSettingsCardState();
}

class _ConnectorSettingsCardState extends ConsumerState<ConnectorSettingsCard> {
  final _feed = TextEditingController();
  final _user = TextEditingController();
  final _key = TextEditingController();
  final _location = TextEditingController();
  final _prep = TextEditingController();
  String _provider = '';
  bool _loaded = false;

  @override
  void dispose() {
    for (final c in [_feed, _user, _key, _location, _prep]) {
      c.dispose();
    }
    super.dispose();
  }

  void _fill(ConnectorSettings s) {
    if (_loaded) return;
    _loaded = true;
    _provider = s.provider;
    _feed.text = s.feedUrl;
    _user.text = s.apiUser;
    _key.text = s.apiKey;
    _location.text = s.locationRef;
    _prep.text = '${s.prepMinutes}';
  }

  Future<void> _save() async {
    final messenger = ScaffoldMessenger.of(context);
    final settings = ConnectorSettings(
      provider: _provider,
      feedUrl: _feed.text,
      apiUser: _user.text,
      apiKey: _key.text,
      locationRef: _location.text,
      prepMinutes: int.tryParse(_prep.text.trim()) ?? 20,
    );
    await settings.save(ref.read(appDatabaseProvider));
    ref.invalidate(connectorSettingsProvider);
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          settings.provider.isEmpty
              ? 'Connector off.'
              : settings.enabled
              ? 'Saved. New orders are checked every 20 seconds.'
              : 'Saved, but the connector stays off until every field is '
                    'filled in.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(connectorSettingsProvider);
    if (async.value case final s?) _fill(s);
    final on = _provider.isNotEmpty;
    return SectionCard(
      key: const Key('connectorSection'),
      title: 'Receive orders automatically',
      description:
          'Through an order aggregator that relays Zomato, Swiggy and other '
          'apps. New orders appear on the Orders screen to accept or '
          'reject. Without it, type online orders in with New online order.',
      child: !_loaded
          ? const LinearProgressIndicator()
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DropdownButtonFormField<String>(
                  key: const Key('connectorProviderField'),
                  initialValue: _provider,
                  decoration: const InputDecoration(labelText: 'Connector'),
                  items: const [
                    DropdownMenuItem(value: '', child: Text('Off')),
                    DropdownMenuItem(
                      value: 'urbanpiper',
                      child: Text('UrbanPiper'),
                    ),
                  ],
                  onChanged: (v) => setState(() => _provider = v ?? ''),
                ),
                if (on) ...[
                  TextField(
                    controller: _feed,
                    decoration: const InputDecoration(
                      labelText: 'New orders address (feed URL)',
                      helperText:
                          'Where new orders are read from; see the setup '
                          'guide.',
                    ),
                  ),
                  TextField(
                    controller: _user,
                    decoration: const InputDecoration(
                      labelText: 'API username',
                    ),
                  ),
                  TextField(
                    controller: _key,
                    obscureText: true,
                    decoration: const InputDecoration(labelText: 'API key'),
                  ),
                  TextField(
                    controller: _location,
                    decoration: const InputDecoration(
                      labelText: 'Store (location) id',
                    ),
                  ),
                  TextField(
                    controller: _prep,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Usual preparation time (minutes)',
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton(
                    key: const Key('saveConnectorButton'),
                    onPressed: _save,
                    child: const Text('Save'),
                  ),
                ),
              ],
            ),
    );
  }
}
