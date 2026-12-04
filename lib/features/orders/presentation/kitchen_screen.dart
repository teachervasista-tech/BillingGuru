import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/navigation/app_navigation_shell.dart';
import '../../../core/printing/receipt_paper_size.dart';
import '../../../core/printing/receipt_printer_dialog.dart';
import '../domain/restaurant.dart';
import 'order_providers.dart';

/// Kitchen display: tickets as columns New → Preparing → Ready. Tap a
/// ticket to move it on; a ticket turns amber after 10 minutes and red
/// after 20.
class KitchenScreen extends ConsumerStatefulWidget {
  const KitchenScreen({super.key});

  @override
  ConsumerState<KitchenScreen> createState() => _KitchenScreenState();
}

class _KitchenScreenState extends ConsumerState<KitchenScreen> {
  String? _stationId;
  Timer? _refresh;
  void Function()? _releaseSync;

  @override
  void initState() {
    super.initState();
    _refresh = Timer.periodic(const Duration(seconds: 3), (_) {
      ref.invalidate(kitchenTicketsProvider);
    });
    _releaseSync = holdFastSync(ref);
  }

  @override
  void dispose() {
    _refresh?.cancel();
    _releaseSync?.call();
    super.dispose();
  }

  Future<void> _setStatus(Kot kot, KotStatus status) async {
    await ref.read(orderServiceProvider).setKotStatus(kot.id, status);
    ref.invalidate(kitchenTicketsProvider);
  }

  Future<void> _print(Kot kot) async {
    final paper = ref.read(receiptPaperSizeProvider);
    await showTextPrintDialog(
      context,
      title: 'Print KOT ${kot.kotNumber}',
      text: formatKot(kot, width: paper.columns),
      paperSize: paper,
    );
  }

  @override
  Widget build(BuildContext context) {
    final stations = ref.watch(kitchenStationsProvider).value ?? const [];
    final ticketsAsync = ref.watch(kitchenTicketsProvider(_stationId));
    final tickets = ticketsAsync.value;

    final columns = [
      (KotStatus.pending, 'New'),
      (KotStatus.preparing, 'Preparing'),
      (KotStatus.ready, 'Ready'),
    ];
    List<Kot> of(KotStatus status) => [
      for (final k in tickets ?? const <Kot>[])
        if (k.status == status) k,
    ];
    final served = (tickets ?? const <Kot>[])
        .where((k) => k.status == KotStatus.served)
        .toList()
        .reversed
        .toList();

    Widget card(Kot kot) => _TicketCard(
      kot: kot,
      // A cancellation only needs to be seen.
      onAdvance: kot.status.next == null
          ? null
          : kot.isCancel
          ? () => _setStatus(kot, KotStatus.served)
          : () => _setStatus(kot, kot.status.next!),
      onBack: kot.status.previous == null
          ? null
          : () => _setStatus(kot, kot.status.previous!),
      onPrint: () => _print(kot),
    );

    return Scaffold(
      appBar: AppBar(
        leading: ShellMenuButton.maybe(context),
        title: const Text('Kitchen'),
        actions: [
          if (stations.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: DropdownButton<String?>(
                key: const Key('kitchenStationFilter'),
                value: _stationId,
                underline: const SizedBox.shrink(),
                items: [
                  const DropdownMenuItem(
                    value: null,
                    child: Text('All stations'),
                  ),
                  for (final s in stations)
                    DropdownMenuItem(value: s.id, child: Text(s.name)),
                ],
                onChanged: (value) => setState(() => _stationId = value),
              ),
            ),
        ],
      ),
      body: tickets == null
          ? Center(
              child: ticketsAsync.hasError
                  ? Text('${ticketsAsync.error}')
                  : const CircularProgressIndicator(),
            )
          : LayoutBuilder(
              builder: (context, constraints) {
                if (constraints.maxWidth >= 840) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final (status, title) in columns)
                        Expanded(
                          child: _Column(
                            title: title,
                            tickets: of(status),
                            card: card,
                          ),
                        ),
                    ],
                  );
                }
                // Narrow: one list, newest work first within each stage.
                return ListView(
                  padding: const EdgeInsets.all(8),
                  children: [
                    for (final (status, title) in columns) ...[
                      _Heading('$title (${of(status).length})'),
                      for (final kot in of(status)) card(kot),
                    ],
                    if (served.isNotEmpty) ...[
                      const _Heading('Recently served'),
                      for (final kot in served.take(5)) card(kot),
                    ],
                  ],
                );
              },
            ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 12, 8, 4),
    child: Text(text, style: Theme.of(context).textTheme.titleMedium),
  );
}

class _Column extends StatelessWidget {
  const _Column({
    required this.title,
    required this.tickets,
    required this.card,
  });

  final String title;
  final List<Kot> tickets;
  final Widget Function(Kot) card;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Heading('$title (${tickets.length})'),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            children: [for (final kot in tickets) card(kot)],
          ),
        ),
      ],
    );
  }
}

class _TicketCard extends StatelessWidget {
  const _TicketCard({
    required this.kot,
    required this.onAdvance,
    required this.onBack,
    required this.onPrint,
  });

  final Kot kot;
  final VoidCallback? onAdvance;
  final VoidCallback? onBack;
  final VoidCallback onPrint;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final minutes = DateTime.now().difference(kot.createdAt).inMinutes;
    final waiting =
        kot.status == KotStatus.pending || kot.status == KotStatus.preparing;
    final ageColor = !waiting
        ? theme.colorScheme.outline
        : minutes >= 20
        ? Colors.red.shade700
        : minutes >= 10
        ? Colors.amber.shade800
        : Colors.green.shade700;
    final next = kot.status.next;
    return Card(
      key: ValueKey('kot-${kot.id}'),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: kot.isCancel ? theme.colorScheme.error : ageColor,
          width: 2,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onAdvance,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${kot.orderLabel} · KOT ${kot.kotNumber}',
                      style: theme.textTheme.titleMedium,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Text(
                    '$minutes min',
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: ageColor,
                    ),
                  ),
                  PopupMenuButton<String>(
                    tooltip: 'Ticket actions',
                    onSelected: (value) => switch (value) {
                      'back' => onBack?.call(),
                      _ => onPrint(),
                    },
                    itemBuilder: (_) => [
                      if (onBack != null)
                        PopupMenuItem(
                          value: 'back',
                          child: Text(
                            'Back to ${kot.status.previous!.label.toLowerCase()}',
                          ),
                        ),
                      const PopupMenuItem(value: 'print', child: Text('Print')),
                    ],
                  ),
                ],
              ),
              if (kot.isCancel)
                Text(
                  'CANCEL',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: theme.colorScheme.error,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              if (kot.stationName != null)
                Text(kot.stationName!, style: theme.textTheme.bodySmall),
              const SizedBox(height: 4),
              for (final line in kot.lines) ...[
                Text(
                  '${line.quantity.abs()} × ${line.productName}',
                  style: theme.textTheme.titleSmall?.copyWith(
                    decoration: kot.isCancel
                        ? TextDecoration.lineThrough
                        : null,
                  ),
                ),
                if (line.notes != null && line.notes!.trim().isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(left: 16),
                    child: Text(
                      line.notes!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontStyle: FontStyle.italic,
                      ),
                    ),
                  ),
              ],
              if (next != null)
                Align(
                  alignment: Alignment.centerRight,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 4, right: 8),
                    child: Text(
                      kot.isCancel
                          ? 'Tap when seen'
                          : 'Tap: ${next.label.toLowerCase()}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.primary,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
