import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/printing/receipt_logo_processor.dart';
import '../../../../core/settings/app_settings_provider.dart';
import '../../../../core/settings/company_logo.dart';
import '../../../../core/tax/tax_rate_provider.dart';
import '../../../settings/presentation/screens/settings_screen.dart';
import '../../../settings/presentation/widgets/business_settings_tab.dart';
import '../../../settings/presentation/widgets/company_logo_picker.dart';
import '../../../settings/presentation/widgets/pair_with_pc.dart';
import '../../data/user_service.dart';
import '../auth_providers.dart';
import 'login_screen.dart';

/// First run on Android: the shop owner sets up the shop in five steps —
/// admin account, business details, tax, logo and description, receipt
/// printer — then signs in with the new account on the login screen.
///
/// Nothing is saved until the last step's "Create account", so leaving
/// half-way leaves the app as it was.
class RegistrationScreen extends ConsumerStatefulWidget {
  const RegistrationScreen({super.key});

  @override
  ConsumerState<RegistrationScreen> createState() => _RegistrationScreenState();
}

class _Step {
  const _Step(this.title, this.subtitle);

  final String title;
  final String subtitle;
}

class _RegistrationScreenState extends ConsumerState<RegistrationScreen> {
  static const _steps = [
    _Step(
      'Create your admin account',
      'Welcome! Register the account you will use to run the shop. '
          'Keep the password safe — it cannot be recovered.',
    ),
    _Step(
      'Your business',
      'Printed at the top of every receipt. Leave a field empty to keep it '
          'off the receipt.',
    ),
    _Step('Tax', 'Do you charge tax on your sales?'),
    _Step(
      'Logo and description',
      'Shown on the Home screen. The logo is also printed on receipts. '
          'You can add or change both later in Settings → Business.',
    ),
    _Step(
      'Receipt printer',
      'Choose the receipt layout and your printer\'s paper size.',
    ),
  ];

  final _accountFormKey = GlobalKey<FormState>();
  final _businessKey = GlobalKey<BusinessSettingsFormState>();
  final _taxFormKey = GlobalKey<FormState>();
  final _firstName = TextEditingController();
  final _lastName = TextEditingController();
  final _email = TextEditingController();
  final _phone = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  final _description = TextEditingController();
  late final TextEditingController _taxRate;
  bool _chargeTax = false;
  Uint8List? _logo;
  int _step = 0;
  String? _error;
  bool _busy = false;
  bool _obscure = true;

  bool get _isLastStep => _step == _steps.length - 1;

  @override
  void initState() {
    super.initState();
    // The owner is asked; the switch starts off. The rate field is
    // pre-filled with the app's default for when it is switched on.
    final rate = ref.read(defaultTaxRateProvider);
    _taxRate = TextEditingController(text: rate > 0 ? '$rate' : '');
  }

  @override
  void dispose() {
    for (final c in [
      _firstName,
      _lastName,
      _email,
      _phone,
      _username,
      _password,
      _confirm,
      _description,
      _taxRate,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  bool _validateStep() => switch (_step) {
    0 => _accountFormKey.currentState!.validate(),
    1 => _businessKey.currentState!.validate(),
    2 => _taxFormKey.currentState!.validate(),
    _ => true,
  };

  void _next() {
    if (_busy || !_validateStep()) return;
    if (_isLastStep) {
      _finish();
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _error = null;
      _step++;
    });
  }

  void _back() {
    if (_busy || _step == 0) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _error = null;
      _step--;
    });
  }

  Future<void> _finish() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final user = await ref
          .read(userServiceProvider)
          .registerAdmin(
            firstName: _firstName.text,
            lastName: _lastName.text,
            email: _email.text,
            phone: _phone.text,
            username: _username.text,
            password: _password.text,
          );

      // The account exists now; a setting that fails to save is reported
      // but does not stop the owner from signing in.
      final problems = <String>[];
      try {
        await _businessKey.currentState!.save();
        await ref
            .read(appSettingsProvider.notifier)
            .update(
              (s) => s.copyWith(
                business: s.business.copyWith(
                  description: _description.text.trim(),
                ),
              ),
            );
      } catch (_) {
        problems.add('business details');
      }
      try {
        await ref
            .read(defaultTaxRateProvider.notifier)
            .setDefaultTaxRate(
              _chargeTax ? int.parse(_taxRate.text.trim()) : 0,
            );
      } catch (_) {
        problems.add('tax rate');
      }
      if (_logo case final logo?) {
        try {
          await saveCompanyLogo(ref, logo);
        } on LogoProcessingException {
          problems.add('logo (the image could not be read)');
        } catch (_) {
          problems.add('logo');
        }
      }

      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      ref.read(pendingLoginUsernameProvider.notifier).set(user.username);
      // The app swaps this screen for the login screen.
      ref.invalidate(needsRegistrationProvider);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            problems.isEmpty
                ? 'Admin account created. Please sign in.'
                : 'Admin account created. Please sign in. Could not save '
                      'the ${problems.join(', ')}; set it in Settings.',
          ),
        ),
      );
    } on AuthException catch (error) {
      // e.g. the user ID is taken: back to the account step to fix it.
      if (mounted) {
        setState(() {
          _error = error.message;
          _step = 0;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final step = _steps[_step];
    final theme = Theme.of(context);

    // Every step stays built (just hidden), so going back keeps what was
    // typed, and the last step can save the earlier ones.
    Widget page(int index, Widget child) =>
        Visibility(visible: _step == index, maintainState: true, child: child);

    return AuthCard(
      title: step.title,
      subtitle: step.subtitle,
      maxWidth: _step == 0 ? 420 : 560,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Step ${_step + 1} of ${_steps.length}',
            key: const Key('regStepLabel'),
            textAlign: TextAlign.center,
            style: theme.textTheme.labelLarge,
          ),
          const SizedBox(height: 8),
          LinearProgressIndicator(value: (_step + 1) / _steps.length),
          const SizedBox(height: 20),
          page(0, _accountStep()),
          page(
            1,
            BusinessSettingsForm(
              key: _businessKey,
              includeRegional: false,
              includeHomeScreen: false,
              showSaveButton: false,
            ),
          ),
          page(2, _taxStep()),
          page(3, _brandingStep()),
          page(4, const PrinterSettingsTab(embedded: true)),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
          ],
          const SizedBox(height: 20),
          // Back on the left, Next on the right; both shrink on a narrow
          // phone instead of overflowing.
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              if (_step > 0)
                Flexible(
                  child: TextButton.icon(
                    key: const Key('regBack'),
                    onPressed: _busy ? null : _back,
                    icon: const Icon(Icons.arrow_back),
                    label: const Text('Back'),
                  ),
                )
              else
                const SizedBox.shrink(),
              const SizedBox(width: 8),
              // Twice Back's share, so "Create account" stays on one line.
              Flexible(
                flex: 2,
                child: FilledButton.icon(
                  key: Key(_isLastStep ? 'regSubmit' : 'regNext'),
                  onPressed: _busy ? null : _next,
                  icon: _busy
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(
                          _isLastStep ? Icons.how_to_reg : Icons.arrow_forward,
                        ),
                  label: Text(_isLastStep ? 'Create account' : 'Next'),
                ),
              ),
            ],
          ),
          if (_step == 0) ...[
            const SizedBox(height: 12),
            const Divider(),
            const SizedBox(height: 4),
            Text(
              'Already use Katha Pustakam on the shop PC?',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium,
            ),
            TextButton.icon(
              key: const Key('regPairWithPc'),
              onPressed: _busy ? null : () => pairWithPc(context, ref),
              icon: const Icon(Icons.qr_code_scanner),
              label: const Text('Pair with your PC instead'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _accountStep() {
    const gap = SizedBox(height: 12);
    return Form(
      key: _accountFormKey,
      autovalidateMode: AutovalidateMode.onUserInteraction,
      child: AutofillGroup(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextFormField(
              key: const Key('regFirstName'),
              controller: _firstName,
              autofocus: true,
              textCapitalization: TextCapitalization.words,
              autofillHints: const [AutofillHints.givenName],
              decoration: const InputDecoration(
                labelText: 'First name',
                prefixIcon: Icon(Icons.badge_outlined),
              ),
              validator: (v) =>
                  UserService.validateRequired(v, 'your first name'),
              textInputAction: TextInputAction.next,
            ),
            gap,
            TextFormField(
              key: const Key('regLastName'),
              controller: _lastName,
              textCapitalization: TextCapitalization.words,
              autofillHints: const [AutofillHints.familyName],
              decoration: const InputDecoration(
                labelText: 'Last name',
                prefixIcon: Icon(Icons.badge_outlined),
              ),
              validator: (v) =>
                  UserService.validateRequired(v, 'your last name'),
              textInputAction: TextInputAction.next,
            ),
            gap,
            TextFormField(
              key: const Key('regEmail'),
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.email],
              decoration: const InputDecoration(
                labelText: 'Email',
                prefixIcon: Icon(Icons.email_outlined),
              ),
              validator: UserService.validateEmail,
              textInputAction: TextInputAction.next,
            ),
            gap,
            TextFormField(
              key: const Key('regPhone'),
              controller: _phone,
              keyboardType: TextInputType.phone,
              autofillHints: const [AutofillHints.telephoneNumber],
              decoration: const InputDecoration(
                labelText: 'Phone',
                prefixIcon: Icon(Icons.phone_outlined),
              ),
              validator: UserService.validatePhone,
              textInputAction: TextInputAction.next,
            ),
            gap,
            TextFormField(
              key: const Key('regUsername'),
              controller: _username,
              autofillHints: const [AutofillHints.newUsername],
              decoration: const InputDecoration(
                labelText: 'User ID',
                helperText: 'You will sign in with this.',
                prefixIcon: Icon(Icons.person_outline),
              ),
              validator: UserService.validateUsername,
              textInputAction: TextInputAction.next,
            ),
            gap,
            TextFormField(
              key: const Key('regPassword'),
              controller: _password,
              obscureText: _obscure,
              autofillHints: const [AutofillHints.newPassword],
              decoration: InputDecoration(
                labelText: 'Password',
                prefixIcon: const Icon(Icons.lock_outline),
                // Out of the keyboard's Next order, so Next goes on to
                // Repeat password instead of this button. Taps still work.
                suffixIcon: ExcludeFocus(
                  child: IconButton(
                    tooltip: _obscure ? 'Show password' : 'Hide password',
                    icon: Icon(
                      _obscure ? Icons.visibility : Icons.visibility_off,
                    ),
                    onPressed: () => setState(() => _obscure = !_obscure),
                  ),
                ),
              ),
              validator: UserService.validatePassword,
              textInputAction: TextInputAction.next,
            ),
            gap,
            TextFormField(
              key: const Key('regConfirmPassword'),
              controller: _confirm,
              obscureText: _obscure,
              decoration: const InputDecoration(
                labelText: 'Repeat password',
                prefixIcon: Icon(Icons.lock_outline),
              ),
              validator: (v) =>
                  v != _password.text ? 'Passwords do not match.' : null,
              onFieldSubmitted: (_) => _next(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _taxStep() {
    return Form(
      key: _taxFormKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SwitchListTile(
            key: const Key('regChargeTax'),
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.percent),
            title: const Text('Charge tax on sales'),
            subtitle: const Text(
              'Adds tax to new products. You can change it per product.',
            ),
            value: _chargeTax,
            onChanged: (value) => setState(() => _chargeTax = value),
          ),
          if (_chargeTax) ...[
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: SizedBox(
                width: 220,
                child: TextFormField(
                  key: const Key('regTaxRate'),
                  controller: _taxRate,
                  decoration: const InputDecoration(
                    labelText: 'Tax rate',
                    prefixIcon: Icon(Icons.percent),
                    suffixText: '%',
                  ),
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  validator: (value) {
                    final rate = int.tryParse(value?.trim() ?? '');
                    return rate == null || rate < 1 || rate > 100
                        ? 'Enter a whole number from 1 to 100.'
                        : null;
                  },
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _brandingStep() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CompanyLogoPicker(
          logo: _logo,
          onChanged: (bytes) => setState(() => _logo = bytes),
        ),
        const SizedBox(height: 16),
        CompanyDescriptionField(controller: _description),
      ],
    );
  }
}
