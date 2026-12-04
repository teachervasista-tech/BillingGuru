import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/app_platform.dart';
import '../../../core/database/database_provider.dart';
import '../../../core/sync/sync_outbox.dart';
import '../../orders/domain/restaurant.dart';
import '../../orders/presentation/order_providers.dart';
import '../connectors/channel_connector.dart';
import '../connectors/urbanpiper_connector.dart';
import '../data/channel_inbox.dart';
import '../data/channel_service.dart';
import '../data/payout_service.dart';
import '../domain/sales_channel.dart';

final channelServiceProvider = Provider<ChannelService>(
  (ref) => ChannelService(database: ref.watch(appDatabaseProvider)),
);

final payoutServiceProvider = Provider<PayoutService>(
  (ref) => PayoutService(database: ref.watch(appDatabaseProvider)),
);

final salesChannelsProvider = FutureProvider.autoDispose<List<SalesChannel>>(
  (ref) => ref.watch(channelServiceProvider).channels(),
);

final channelPricesProvider = FutureProvider.autoDispose
    .family<Map<String, ChannelPrice>, String>(
      (ref, channelId) => ref.watch(channelServiceProvider).prices(channelId),
    );

final payoutReportProvider = FutureProvider.autoDispose
    .family<PayoutReport, ({DateTime from, DateTime to})>(
      (ref, range) => ref
          .watch(payoutServiceProvider)
          .report(from: range.from, to: range.to),
    );

final connectorSettingsProvider = FutureProvider<ConnectorSettings>(
  (ref) => ConnectorSettings.load(ref.watch(appDatabaseProvider)),
);

/// The configured connector, or null when none is set up.
final channelConnectorProvider = Provider<ChannelConnector?>((ref) {
  final settings = ref.watch(connectorSettingsProvider).value;
  if (settings == null || !settings.enabled) return null;
  return switch (settings.provider) {
    'urbanpiper' => UrbanPiperConnector(settings),
    _ => null,
  };
});

final channelInboxProvider = Provider<ChannelInbox>(
  (ref) => ChannelInbox(
    database: ref.watch(appDatabaseProvider),
    orders: ref.watch(orderServiceProvider),
  ),
);

/// Last problem reading orders from the connector (shown on Orders).
final connectorErrorProvider = NotifierProvider<ConnectorError, String?>(
  ConnectorError.new,
);

class ConnectorError extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String? message) => state = message;
}

/// Reads new orders from the connector every [interval] while watched (on
/// the PC only: phones get them through sync).
final channelPollerProvider = Provider<void>((ref) {
  final connector = ref.watch(channelConnectorProvider);
  if (connector == null || !AppPlatform.isDesktop || SyncOutbox.enabled) {
    return;
  }
  var busy = false;
  Future<void> poll() async {
    if (busy) return;
    busy = true;
    try {
      final incoming = await connector.fetchNewOrders();
      final inbox = ref.read(channelInboxProvider);
      var added = 0;
      for (final order in incoming) {
        if (await inbox.ingest(order) != null) added++;
      }
      if (!ref.mounted) return;
      ref.read(connectorErrorProvider.notifier).set(null);
      if (added > 0) {
        unawaited(SystemSound.play(SystemSoundType.alert));
        ref.invalidate(openOrdersProvider);
      }
    } catch (error) {
      if (ref.mounted) {
        ref.read(connectorErrorProvider.notifier).set('$error');
      }
    } finally {
      busy = false;
    }
  }

  final timer = Timer.periodic(interval, (_) => poll());
  unawaited(poll());
  ref.onDispose(timer.cancel);
});

const interval = Duration(seconds: 20);

/// Open online orders waiting to be accepted.
final incomingOrdersProvider =
    Provider.autoDispose<AsyncValue<List<RestaurantOrder>>>(
      (ref) => ref
          .watch(openOrdersProvider)
          .whenData(
            (orders) => [
              for (final o in orders)
                if (o.channelStatus == ChannelOrderStatus.incoming) o,
            ],
          ),
    );
