import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../app/theme.dart';
import '../../../../app/widgets/section_card.dart';
import '../../../../core/currency/currency.dart';
import '../../../../core/printing/receipt_logo_processor.dart';
import '../../../../core/settings/app_settings_provider.dart';
import '../../../../core/settings/company_logo.dart';
import '../../../checkout/domain/invoice_sequence.dart';
import 'company_logo_picker.dart';

/// Settings → Business: business identity, Home screen logo and
/// description, regional and numbering settings.
class BusinessSettingsTab extends StatelessWidget {
  const BusinessSettingsTab({super.key});

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(24),
    children: const [BusinessSettingsForm()],
  );
}

/// The Business settings as a column of cards. Registration on a phone
/// shows it without the Regional and Home screen sections and without its
/// own save button, and saves it through [BusinessSettingsFormState.save].
class BusinessSettingsForm extends ConsumerStatefulWidget {
  const BusinessSettingsForm({
    super.key,
    this.includeRegional = true,
    this.includeHomeScreen = true,
    this.showSaveButton = true,
  });

  final bool includeRegional;
  final bool includeHomeScreen;
  final bool showSaveButton;

  @override
  ConsumerState<BusinessSettingsForm> createState() =>
      BusinessSettingsFormState();
}

class BusinessSettingsFormState extends ConsumerState<BusinessSettingsForm> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _description;
  bool _logoBusy = false;
  late final TextEditingController _name;
  late final TextEditingController _addressLine1;
  late final TextEditingController _addressLine2;
  late final TextEditingController _city;
  late final TextEditingController _state;
  late final TextEditingController _postalCode;
  late final TextEditingController _phone;
  late final TextEditingController _taxId;
  late final TextEditingController _lowStock;
  late AppSettings _draft;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _draft = ref.read(appSettingsProvider);
    final business = _draft.business;
    _name = TextEditingController(text: business.name);
    _addressLine1 = TextEditingController(text: business.addressLine1);
    _addressLine2 = TextEditingController(text: business.addressLine2);
    _city = TextEditingController(text: business.city);
    _state = TextEditingController(text: business.state);
    _postalCode = TextEditingController(text: business.postalCode);
    _phone = TextEditingController(text: business.phone);
    _taxId = TextEditingController(text: business.taxId);
    _description = TextEditingController(text: business.description);
    _lowStock = TextEditingController(text: '${_draft.lowStockThreshold}');
  }

  @override
  void dispose() {
    for (final controller in _businessControllers) {
      controller.dispose();
    }
    _lowStock.dispose();
    _description.dispose();
    super.dispose();
  }

  List<TextEditingController> get _businessControllers => [
    _name,
    _addressLine1,
    _addressLine2,
    _city,
    _state,
    _postalCode,
    _phone,
    _taxId,
  ];

  /// Checks the fields and shows their errors.
  bool validate() => _formKey.currentState!.validate();

  /// Saves the form. Starts from the settings as they are now, so other
  /// settings saved meanwhile (e.g. the receipt logo) are kept.
  Future<void> save() async {
    final current = ref.read(appSettingsProvider);
    await ref
        .read(appSettingsProvider.notifier)
        .save(
          current.copyWith(
            business: current.business.copyWith(
              name: _name.text.trim(),
              addressLine1: _addressLine1.text.trim(),
              addressLine2: _addressLine2.text.trim(),
              city: _city.text.trim(),
              state: _state.text.trim(),
              postalCode: _postalCode.text.trim(),
              phone: _phone.text.trim(),
              taxId: _taxId.text.trim(),
              description: widget.includeHomeScreen
                  ? _description.text.trim()
                  : null,
            ),
            currencyCode: _draft.currencyCode,
            financialYearStartMonth: _draft.financialYearStartMonth,
            invoiceSequence: _draft.invoiceSequence,
            colorThemeId: _draft.colorThemeId,
            lowStockThreshold: int.parse(_lowStock.text.trim()),
          ),
        );
  }

  Future<void> _saveFromButton() async {
    if (!validate()) return;
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await save();
      messenger.showSnackBar(
        const SnackBar(content: Text('Business settings saved')),
      );
    } catch (error) {
      messenger.showSnackBar(
        SnackBar(content: Text('Unable to save settings: $error')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// The logo is saved straight away (it is a file, not a form field).
  Future<void> _changeLogo(Uint8List? bytes) async {
    setState(() => _logoBusy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      if (bytes == null) {
        await removeCompanyLogo(ref);
      } else {
        await saveCompanyLogo(ref, bytes);
        messenger.showSnackBar(
          const SnackBar(
            content: Text('Logo saved. It is also printed on receipts.'),
          ),
        );
      }
    } on LogoProcessingException catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(error.message)));
    } catch (error) {
      messenger.showSnackBar(
        SnackBar(content: Text('Unable to save the logo: $error')),
      );
    } finally {
      if (mounted) setState(() => _logoBusy = false);
    }
  }

  Widget _field(
    String key,
    TextEditingController controller,
    String label,
    IconData icon, {
    String? Function(String?)? validator,
    TextInputType? keyboardType,
  }) {
    return TextFormField(
      key: Key(key),
      controller: controller,
      decoration: InputDecoration(labelText: label, prefixIcon: Icon(icon)),
      keyboardType: keyboardType,
      textInputAction: TextInputAction.next,
      validator: validator,
    );
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final sequence = InvoiceSequenceReset.parse(_draft.invoiceSequence);

    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionCard(
            title: 'Business details',
            description:
                'Printed at the top of every receipt. Leave a field empty to '
                'keep it off the receipt.',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _field(
                  'businessNameField',
                  _name,
                  'Business name',
                  Icons.storefront_outlined,
                  validator: (value) => (value ?? '').trim().isEmpty
                      ? 'Enter the business name.'
                      : null,
                ),
                const SizedBox(height: 12),
                _field(
                  'businessAddressLine1Field',
                  _addressLine1,
                  'Address line 1',
                  Icons.home_outlined,
                ),
                const SizedBox(height: 12),
                _field(
                  'businessAddressLine2Field',
                  _addressLine2,
                  'Address line 2',
                  Icons.home_outlined,
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 16,
                  runSpacing: 12,
                  children: [
                    SizedBox(
                      width: 240,
                      child: _field(
                        'businessCityField',
                        _city,
                        'City',
                        Icons.location_city_outlined,
                      ),
                    ),
                    SizedBox(
                      width: 240,
                      child: _field(
                        'businessStateField',
                        _state,
                        'State',
                        Icons.map_outlined,
                      ),
                    ),
                    SizedBox(
                      width: 200,
                      child: _field(
                        'businessPostalCodeField',
                        _postalCode,
                        'Postal code',
                        Icons.markunread_mailbox_outlined,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 16,
                  runSpacing: 12,
                  children: [
                    SizedBox(
                      width: 240,
                      child: _field(
                        'businessPhoneField',
                        _phone,
                        'Phone',
                        Icons.phone_outlined,
                        keyboardType: TextInputType.phone,
                      ),
                    ),
                    SizedBox(
                      width: 240,
                      child: _field(
                        'businessTaxIdField',
                        _taxId,
                        'Tax ID',
                        Icons.badge_outlined,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (widget.includeHomeScreen) ...[
            const SizedBox(height: 16),
            SectionCard(
              title: 'Home screen',
              description:
                  'Your logo and a few words about the business, shown on the '
                  'Home screen. The logo is also printed on receipts.',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  CompanyLogoPicker(
                    logo: ref.watch(companyLogoProvider).value,
                    enabled: !_logoBusy,
                    onChanged: _changeLogo,
                  ),
                  const SizedBox(height: 16),
                  CompanyDescriptionField(controller: _description),
                ],
              ),
            ),
          ],
          if (widget.includeRegional) ...[
            const SizedBox(height: 16),
            SectionCard(
              title: 'Regional',
              child: Wrap(
                spacing: 16,
                runSpacing: 16,
                children: [
                  SizedBox(
                    width: 240,
                    child: DropdownButtonFormField<String>(
                      // Large text: shorten the value, don't overflow.
                      isExpanded: true,
                      initialValue: AppCurrency.fromCode(_draft.currencyCode)
                          .code,
                      decoration: const InputDecoration(
                        labelText: 'Currency',
                        prefixIcon: Icon(Icons.payments_outlined),
                      ),
                      items: [
                        for (final currency in AppCurrency.supported)
                          DropdownMenuItem(
                            value: currency.code,
                            child: Text(currency.displayName),
                          ),
                      ],
                      onChanged: (code) => setState(
                        () => _draft = _draft.copyWith(currencyCode: code),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 240,
                    child: DropdownButtonFormField<int>(
                      isExpanded: true,
                      initialValue: _draft.financialYearStartMonth,
                      decoration: const InputDecoration(
                        labelText: 'Financial year starts in',
                        prefixIcon: Icon(Icons.calendar_month_outlined),
                      ),
                      items: [
                        for (var month = 1; month <= 12; month++)
                          DropdownMenuItem(
                            value: month,
                            child: Text(
                              DateFormat.MMMM().format(DateTime(2000, month)),
                            ),
                          ),
                      ],
                      onChanged: (month) => setState(
                        () => _draft = _draft.copyWith(
                          financialYearStartMonth: month,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 16),
          SectionCard(
            title: 'Invoice numbering',
            description:
                'How often the invoice counter restarts at 1. '
                'Next invoice looks like ${sequence.format(now, 1)}.',
            child: SegmentedButton<InvoiceSequenceReset>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(
                  value: InvoiceSequenceReset.daily,
                  label: Text('Daily'),
                ),
                ButtonSegment(
                  value: InvoiceSequenceReset.monthly,
                  label: Text('Monthly'),
                ),
                ButtonSegment(
                  value: InvoiceSequenceReset.yearly,
                  label: Text('Yearly'),
                ),
              ],
              selected: {sequence},
              onSelectionChanged: (selection) => setState(
                () => _draft = _draft.copyWith(
                  invoiceSequence: selection.first.code,
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          SectionCard(
            title: 'Inventory',
            child: Align(
              alignment: Alignment.centerLeft,
              child: SizedBox(
                width: 240,
                child: TextFormField(
                  controller: _lowStock,
                  decoration: const InputDecoration(
                    labelText: 'Low-stock threshold',
                    prefixIcon: Icon(Icons.warning_amber_outlined),
                    helperText: 'Products at or below this are flagged.',
                    helperMaxLines: 2,
                  ),
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  validator: (value) => int.tryParse(value ?? '') == null
                      ? 'Enter a whole number.'
                      : null,
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          SectionCard(
            title: 'Appearance',
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final theme in AppColorTheme.options)
                  ChoiceChip(
                    avatar: CircleAvatar(backgroundColor: theme.seed),
                    label: Text(theme.label),
                    selected: _draft.colorThemeId == theme.id,
                    onSelected: (_) => setState(
                      () => _draft = _draft.copyWith(colorThemeId: theme.id),
                    ),
                  ),
              ],
            ),
          ),
          if (widget.showSaveButton) ...[
            const SizedBox(height: 16),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.icon(
                onPressed: _saving ? null : _saveFromButton,
                icon: const Icon(Icons.save_outlined),
                label: const Text('Save business settings'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// A short description of the business, shown on the Home screen.
class CompanyDescriptionField extends StatelessWidget {
  const CompanyDescriptionField({super.key, required this.controller});

  final TextEditingController controller;

  static const maxLength = 200;

  @override
  Widget build(BuildContext context) => TextFormField(
    key: const Key('businessDescriptionField'),
    controller: controller,
    maxLength: maxLength,
    minLines: 2,
    maxLines: 4,
    textCapitalization: TextCapitalization.sentences,
    decoration: const InputDecoration(
      labelText: 'About the business',
      hintText: 'e.g. Fresh groceries and daily needs since 1998',
      prefixIcon: Icon(Icons.info_outline),
      alignLabelWithHint: true,
    ),
  );
}
