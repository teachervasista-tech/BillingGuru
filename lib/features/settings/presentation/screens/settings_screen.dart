import 'package:billing_guru/core/config/app_platform.dart';
import 'package:billing_guru/core/settings/app_settings_provider.dart';
import 'package:billing_guru/core/currency/currency_provider.dart';
import 'package:billing_guru/core/currency/currency.dart';
import 'package:billing_guru/core/tax/tax_rate_provider.dart';
import 'package:billing_guru/core/printing/receipt_paper_size.dart';
import 'package:billing_guru/core/printing/receipt_printer_service.dart';
import 'package:billing_guru/core/printing/receipt_business_details_provider.dart';
import 'package:billing_guru/core/printing/receipt_template.dart';
import 'package:billing_guru/core/printing/receipt_template_provider.dart';
import 'package:billing_guru/features/checkout/domain/payment.dart';
import 'package:billing_guru/features/checkout/domain/payment_option.dart';
import 'package:billing_guru/features/checkout/domain/sale.dart';
import 'package:billing_guru/features/checkout/domain/sale_item.dart';
import 'package:billing_guru/features/checkout/presentation/providers/payment_options_provider.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../orders/presentation/restaurant_settings_tab.dart';
import '../../../expenses/presentation/widgets/expense_categories_tab.dart';
import '../../../auth/presentation/auth_providers.dart';
import '../../../auth/presentation/widgets/users_settings_tab.dart';
import '../../../products/presentation/widgets/product_categories_tab.dart';
import '../widgets/phone_pairing_tab.dart';
import '../widgets/phone_sync_tab.dart';
import '../widgets/business_settings_tab.dart';
import '../widgets/gst_settings_card.dart';
import '../widgets/data_settings_tab.dart';
import '../widgets/modules_settings_tab.dart';
import '../widgets/receipt_logo_card.dart';
import '../../../../app/widgets/responsive.dart';
import '../../../../app/navigation/app_navigation_shell.dart';

/// A Settings tab: label, icon, content and who may see it.
class SettingsTab {
  const SettingsTab(this.label, this.icon, this.content, this.permission);

  final String label;
  final IconData icon;
  final Widget content;
  final Permission permission;
}

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen>
    with TickerProviderStateMixin {
  TabController? _controller;
  List<String> _labels = const [];

  /// Remembered by label so the same tab stays selected when another tab
  /// appears or disappears (e.g. turning Expenses off in Modules).
  String? _selectedLabel;

  void _onTabChanged() {
    final controller = _controller;
    if (controller == null || controller.index >= _labels.length) return;
    _selectedLabel = _labels[controller.index];
  }

  TabController _controllerFor(List<SettingsTab> tabs) {
    final labels = [for (final tab in tabs) tab.label];
    final existing = _controller;
    if (existing != null && listEquals(labels, _labels)) return existing;

    final selected = labels.indexOf(_selectedLabel ?? '');
    existing?.removeListener(_onTabChanged);
    // Dispose after this frame: the old TabBar may still reference it.
    if (existing != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => existing.dispose());
    }
    _labels = labels;
    final controller = TabController(
      length: labels.length,
      initialIndex: selected < 0 ? 0 : selected,
      vsync: this,
    )..addListener(_onTabChanged);
    _selectedLabel = labels[controller.index];
    return _controller = controller;
  }

  @override
  void dispose() {
    _controller?.removeListener(_onTabChanged);
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final features = ref.watch(appFeaturesProvider);
    final user = ref.watch(currentUserProvider);
    const system = Permission.configureSystem;
    final all = [
      // Installer: system setup.
      const SettingsTab(
        'Business',
        Icons.storefront_outlined,
        BusinessSettingsTab(),
        system,
      ),
      // Installer and admin.
      const SettingsTab(
        'Tax',
        Icons.percent,
        _TaxAndCurrencyTab(),
        Permission.manageTax,
      ),
      // Everyone; the logo card inside is installer only.
      const SettingsTab(
        'Printer',
        Icons.receipt_long_outlined,
        PrinterSettingsTab(),
        Permission.configureReceipt,
      ),
      // Always shown, whether or not the PoS uses the payment screen.
      const SettingsTab(
        'Payment options',
        Icons.payments_outlined,
        _PaymentOptionsTab(),
        system,
      ),
      // Installer only: which screens the shop uses.
      const SettingsTab(
        'Modules',
        Icons.apps_outlined,
        ModulesSettingsTab(),
        Permission.configureModules,
      ),
      // Installer and admin (restore and backup folder: installer only).
      const SettingsTab(
        'Data',
        Icons.storage_outlined,
        DataSettingsTab(),
        Permission.backupData,
      ),
      // Installer and admin: phones that bill into this PC.
      if (AppPlatform.isDesktop)
        const SettingsTab(
          'Phone pairing',
          Icons.qr_code_2,
          PhonePairingTab(),
          Permission.manageUsers,
        )
      else
        const SettingsTab(
          'Sync',
          Icons.sync,
          PhoneSyncTab(),
          Permission.backupData,
        ),
      // Installer and admin: accounts.
      const SettingsTab(
        'Users',
        Icons.group_outlined,
        UsersSettingsTab(),
        Permission.manageUsers,
      ),
      // Admin: catalog and expense structure.
      const SettingsTab(
        'Product categories',
        Icons.label_outline,
        ProductCategoriesTab(),
        Permission.manageCategories,
      ),
      if (features.restaurantEnabled)
        const SettingsTab(
          'Restaurant',
          Icons.table_restaurant_outlined,
          RestaurantSettingsTab(),
          Permission.manageCategories,
        ),
      if (features.expensesEnabled)
        const SettingsTab(
          'Expense categories',
          Icons.category_outlined,
          ExpenseCategoriesTab(),
          Permission.manageCategories,
        ),
    ];
    final tabs = [
      for (final tab in all)
        if (user?.can(tab.permission) ?? false) tab,
    ];
    if (tabs.isEmpty) {
      return Scaffold(
        appBar: AppBar(
          leading: ShellMenuButton.maybe(context),
          title: const Text('Settings'),
        ),
        body: const Center(child: Text('No settings are available to you.')),
      );
    }

    final controller = _controllerFor(tabs);

    return Scaffold(
      appBar: AppBar(
        leading: ShellMenuButton.maybe(context),
        title: const Text('Settings'),
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(color: Theme.of(context).dividerColor),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
              child: TabBar(
                controller: controller,
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                tabs: [
                  for (final tab in tabs)
                    if (Breakpoints.iconsOnlyNavigation(context))
                      Tooltip(
                        message: tab.label,
                        child: Tab(icon: Icon(tab.icon)),
                      )
                    else
                      Tab(icon: Icon(tab.icon), text: tab.label),
                ],
              ),
            ),
          ),
          Expanded(
            child: TabBarView(
              controller: controller,
              children: [for (final tab in tabs) tab.content],
            ),
          ),
        ],
      ),
    );
  }
}

class _TaxAndCurrencyTab extends StatelessWidget {
  const _TaxAndCurrencyTab();

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(24),
      children: const [
        TaxRateSettingsCard(),
        SizedBox(height: 16),
        GstSettingsCard(),
      ],
    );
  }
}

class _PaymentOptionsTab extends ConsumerWidget {
  const _PaymentOptionsTab();

  Future<void> _edit(
    BuildContext context,
    WidgetRef ref, [
    PaymentOption? existing,
  ]) async {
    final nameController = TextEditingController(text: existing?.name ?? '');
    final upiController = TextEditingController(text: existing?.upiId ?? '');
    var method = existing?.method ?? PaymentMethod.digital;
    final formKey = GlobalKey<FormState>();

    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: Text(
            existing == null ? 'Add payment option' : 'Edit payment option',
          ),
          content: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: nameController,
                  autofocus: true,
                  decoration: const InputDecoration(labelText: 'Name'),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'Enter a name'
                      : null,
                ),
                const SizedBox(height: 16),
                DropdownButtonFormField<PaymentMethod>(
                  initialValue: method,
                  decoration: const InputDecoration(labelText: 'Recorded as'),
                  items: [
                    for (final value in PaymentMethod.tillMethods)
                      DropdownMenuItem(value: value, child: Text(value.label)),
                  ],
                  onChanged: (value) {
                    if (value != null) setState(() => method = value);
                  },
                ),
                if (method == PaymentMethod.upi) ...[
                  const SizedBox(height: 16),
                  TextFormField(
                    key: const Key('upiIdField'),
                    controller: upiController,
                    decoration: const InputDecoration(
                      labelText: 'UPI ID for the QR code (optional)',
                      hintText: 'shopname@okhdfcbank',
                      helperText:
                          'Checkout shows a QR code with the bill amount.',
                    ),
                    validator: (value) {
                      final text = value?.trim() ?? '';
                      return text.isEmpty || PaymentOption.isValidUpiId(text)
                          ? null
                          : 'Enter a UPI ID like name@bank';
                    },
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                if (formKey.currentState!.validate()) {
                  Navigator.of(context).pop(true);
                }
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );

    final name = nameController.text;
    final upiId = upiController.text;
    // The dialog's exit animation still renders the field after the future
    // completes, so dispose the controllers once it has finished.
    Future<void>.delayed(const Duration(milliseconds: 500), () {
      nameController.dispose();
      upiController.dispose();
    });
    if (saved != true) return;

    final notifier = ref.read(paymentOptionsProvider.notifier);
    if (existing == null) {
      await notifier.add(name, method, upiId: upiId);
    } else {
      await notifier.update(existing.id, name, method, upiId: upiId);
    }

    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Payment option "${name.trim()}" saved')),
    );
  }

  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    PaymentOption option,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete payment option'),
        content: Text('Delete "${option.name}"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await ref.read(paymentOptionsProvider.notifier).delete(option.id);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final options = ref.watch(paymentOptionsProvider);

    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Payment options',
                  style: Theme.of(context).textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                if (options.isEmpty)
                  const Text('No payment options. Add one to enable checkout.'),
                for (final option in options)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(option.name),
                    subtitle: Text(
                      option.hasUpiQr
                          ? 'Recorded as ${option.method.label} · QR to ${option.upiId}'
                          : 'Recorded as ${option.method.label}',
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Edit',
                          icon: const Icon(Icons.edit_outlined),
                          onPressed: () => _edit(context, ref, option),
                        ),
                        IconButton(
                          tooltip: 'Delete',
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () => _delete(context, ref, option),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.icon(
                    onPressed: () => _edit(context, ref),
                    icon: const Icon(Icons.add),
                    label: const Text('Add payment option'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Settings → Printer. With [embedded] (phone registration) it is a plain
/// column for a scrolling parent, and leaves out the logo card (the logo is
/// chosen in an earlier registration step).
class PrinterSettingsTab extends ConsumerStatefulWidget {
  const PrinterSettingsTab({super.key, this.embedded = false});

  final bool embedded;

  @override
  ConsumerState<PrinterSettingsTab> createState() {
    return _PrinterSettingsTabState();
  }
}

class _PrinterSettingsTabState extends ConsumerState<PrinterSettingsTab> {
  bool _isSaving = false;

  Future<void> _selectTemplate(ReceiptTemplate template) async {
    setState(() {
      _isSaving = true;
    });

    try {
      await ref.read(receiptTemplateProvider.notifier).selectTemplate(template);
    } catch (error) {
      debugPrint('Unable to save the receipt template: $error');
    } finally {
      if (mounted) {
        setState(() {
          _isSaving = false;
        });
      }
    }
  }

  Future<void> _showReceiptPreview(
    ReceiptTemplate template,
    AppCurrency currency,
    int taxRate,
    String businessDetails,
    ReceiptPaperSize paperSize,
  ) async {
    final sale = _sampleSale(taxRate);
    final receipt = ReceiptFormatter.format(
      sale,
      currency,
      template: template,
      businessDetails: businessDetails,
      paperSize: paperSize,
    );

    showDialog<void>(
      context: context,
      builder: (context) {
        final scheme = Theme.of(context).colorScheme;

        return Dialog(
          clipBehavior: Clip.antiAlias,
          insetPadding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460, maxHeight: 640),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  color: scheme.primaryContainer,
                  padding: const EdgeInsets.fromLTRB(20, 14, 8, 14),
                  child: Row(
                    children: [
                      Icon(
                        Icons.receipt_long,
                        color: scheme.onPrimaryContainer,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          '${template.label} receipt preview',
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(
                                fontWeight: FontWeight.bold,
                                color: scheme.onPrimaryContainer,
                              ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close',
                        icon: const Icon(Icons.close),
                        color: scheme.onPrimaryContainer,
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: Container(
                    width: double.infinity,
                    color: scheme.surfaceContainerHighest,
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 24,
                        vertical: 24,
                      ),
                      child: Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 24,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(4),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x33000000),
                                blurRadius: 12,
                                offset: Offset(0, 4),
                              ),
                            ],
                          ),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              receipt,
                              softWrap: false,
                              style: const TextStyle(
                                fontFamily: 'Consolas',
                                fontFamilyFallback: [
                                  'Courier New',
                                  'Menlo',
                                  'monospace',
                                ],
                                fontSize: 13,
                                height: 1.35,
                                color: Color(0xFF212121),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Close'),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Sale _sampleSale(int taxRate) {
    const invoiceNumber = 'BG-1042';
    const subtotalCents = 3250;
    final taxCents = subtotalCents * taxRate ~/ 100;

    return Sale(
      id: 'receipt-preview',
      invoiceNumber: invoiceNumber,
      items: const [
        SaleItem(
          id: 'preview-1',
          saleId: 'receipt-preview',
          productId: 'Coffee beans',
          productName: 'Coffee beans',
          quantity: 2,
          unitPriceCents: 1250,
          totalCents: 2500,
        ),
        SaleItem(
          id: 'preview-2',
          saleId: 'receipt-preview',
          productId: 'Pastry',
          productName: 'Pastry',
          quantity: 1,
          unitPriceCents: 750,
          totalCents: 750,
        ),
      ],
      subtotalCents: subtotalCents,
      discountCents: 0,
      taxCents: taxCents,
      totalCents: subtotalCents + taxCents,
      paymentMethod: PaymentMethod.card,
      createdAt: DateTime.now(),
      syncStatus: 'synced',
    );
  }

  @override
  Widget build(BuildContext context) {
    final selectedTemplate = ref.watch(receiptTemplateProvider);
    final paperSize = ref.watch(receiptPaperSizeProvider);
    final currency = ref.watch(currencyProvider);
    final taxRate = ref.watch(defaultTaxRateProvider);
    final businessDetailsAsync = ref.watch(receiptBusinessDetailsProvider);
    final canConfigureSystem =
        ref.watch(currentUserProvider)?.can(Permission.configureSystem) ??
        false;

    final children = [
      if (canConfigureSystem && !widget.embedded) ...[
        const ReceiptLogoCard(),
        const SizedBox(height: 16),
      ],
      Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Bill receipt template',
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Text(
                'Choose a layout for bill receipt previews and printing.',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              Align(
                alignment: Alignment.centerLeft,
                child: ConstrainedBox(
                  // Shrinks on phones/large text; long labels ellipsize.
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: DropdownButtonFormField<ReceiptTemplate>(
                    isExpanded: true,
                    key: ValueKey(selectedTemplate),
                    initialValue: selectedTemplate,
                    decoration: const InputDecoration(
                      labelText: 'Receipt layout',
                      prefixIcon: Icon(Icons.receipt_long_outlined),
                    ),
                    items: ReceiptTemplate.values.map((template) {
                      return DropdownMenuItem(
                        value: template,
                        child: Text(template.label),
                      );
                    }).toList(),
                    onChanged: _isSaving
                        ? null
                        : (template) {
                            if (template != null) {
                              _selectTemplate(template);
                            }
                          },
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                selectedTemplate.description,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              Align(
                alignment: Alignment.centerLeft,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: DropdownButtonFormField<ReceiptPaperSize>(
                    isExpanded: true,
                    key: ValueKey(paperSize),
                    initialValue: paperSize,
                    decoration: const InputDecoration(
                      labelText: 'Printer size',
                      prefixIcon: Icon(Icons.print_outlined),
                    ),
                    items: ReceiptPaperSize.values.map((size) {
                      return DropdownMenuItem(
                        value: size,
                        child: Text(size.label),
                      );
                    }).toList(),
                    onChanged: (size) {
                      if (size != null) {
                        ref
                            .read(receiptPaperSizeProvider.notifier)
                            .select(size);
                      }
                    },
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.icon(
                  onPressed: businessDetailsAsync.asData == null
                      ? null
                      : () => _showReceiptPreview(
                          selectedTemplate,
                          currency,
                          taxRate,
                          businessDetailsAsync.asData!.value,
                          paperSize,
                        ),
                  icon: const Icon(Icons.visibility_outlined),
                  label: const Text('Preview receipt'),
                ),
              ),
            ],
          ),
        ),
      ),
    ];
    if (widget.embedded) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      );
    }
    return ListView(padding: const EdgeInsets.all(24), children: children);
  }
}

class TaxRateSettingsCard extends ConsumerStatefulWidget {
  const TaxRateSettingsCard({super.key});

  @override
  ConsumerState<TaxRateSettingsCard> createState() {
    return _TaxRateSettingsCardState();
  }
}

class _TaxRateSettingsCardState extends ConsumerState<TaxRateSettingsCard> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _taxRateController;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _taxRateController = TextEditingController(
      text: ref.read(defaultTaxRateProvider).toString(),
    );
  }

  @override
  void dispose() {
    _taxRateController.dispose();
    super.dispose();
  }

  Future<void> _saveTaxRate() async {
    if (!_formKey.currentState!.validate()) {
      return;
    }

    setState(() {
      _isSaving = true;
    });

    try {
      await ref
          .read(defaultTaxRateProvider.notifier)
          .setDefaultTaxRate(int.parse(_taxRateController.text.trim()));
    } catch (error) {
      debugPrint('Unable to save the default tax percentage: $error');
    } finally {
      if (mounted) {
        setState(() {
          _isSaving = false;
        });
      }
    }
  }

  String? _validateTaxRate(String? value) {
    final rate = int.tryParse(value?.trim() ?? '');

    if (rate == null || rate < 0 || rate > 100) {
      return 'Enter a whole number from 0 to 100.';
    }

    return null;
  }

  @override
  Widget build(BuildContext context) {
    final currentRate = ref.watch(defaultTaxRateProvider);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Tax percentage',
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Text(
                'Default for new products. Existing products keep their own tax rates. Current default: $currentRate%.',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              Align(
                alignment: Alignment.centerLeft,
                child: SizedBox(
                  width: 220,
                  child: TextFormField(
                    controller: _taxRateController,
                    decoration: const InputDecoration(
                      labelText: 'Default tax rate',
                      prefixIcon: Icon(Icons.percent),
                      suffixText: '%',
                    ),
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: false,
                    ),
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    textInputAction: TextInputAction.done,
                    validator: _validateTaxRate,
                    onFieldSubmitted: (_) {
                      if (!_isSaving) {
                        _saveTaxRate();
                      }
                    },
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.icon(
                  onPressed: _isSaving ? null : _saveTaxRate,
                  icon: const Icon(Icons.save_outlined),
                  label: const Text('Save tax rate'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
