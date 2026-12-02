import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../settings/presentation/widgets/pair_with_pc.dart';
import '../../data/user_service.dart';
import '../auth_providers.dart';
import 'login_screen.dart';

/// First run on Android: the shop owner registers the first admin account,
/// then signs in with it on the login screen.
class RegistrationScreen extends ConsumerStatefulWidget {
  const RegistrationScreen({super.key});

  @override
  ConsumerState<RegistrationScreen> createState() => _RegistrationScreenState();
}

class _RegistrationScreenState extends ConsumerState<RegistrationScreen> {
  final _formKey = GlobalKey<FormState>();
  final _firstName = TextEditingController();
  final _lastName = TextEditingController();
  final _email = TextEditingController();
  final _phone = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  String? _error;
  bool _busy = false;
  bool _obscure = true;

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
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !_formKey.currentState!.validate()) return;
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
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      ref.read(pendingLoginUsernameProvider.notifier).set(user.username);
      // The app swaps this screen for the login screen.
      ref.invalidate(needsRegistrationProvider);
      messenger.showSnackBar(
        const SnackBar(content: Text('Admin account created. Please sign in.')),
      );
    } on AuthException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    const gap = SizedBox(height: 12);
    return AuthCard(
      title: 'Create your admin account',
      subtitle:
          'Welcome! Register the account you will use to run the shop. '
          'Keep the password safe — it cannot be recovered.',
      child: Form(
        key: _formKey,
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
                  suffixIcon: IconButton(
                    tooltip: _obscure ? 'Show password' : 'Hide password',
                    icon: Icon(
                      _obscure ? Icons.visibility : Icons.visibility_off,
                    ),
                    onPressed: () => setState(() => _obscure = !_obscure),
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
                onFieldSubmitted: (_) => _submit(),
              ),
              if (_error != null) ...[
                gap,
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
              const SizedBox(height: 20),
              FilledButton.icon(
                key: const Key('regSubmit'),
                onPressed: _busy ? null : _submit,
                icon: _busy
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.how_to_reg),
                label: const Text('Create account'),
              ),
              const SizedBox(height: 12),
              const Divider(),
              const SizedBox(height: 4),
              Text(
                'Already use Katha Pustakam on the shop PC?',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              TextButton.icon(
                key: const Key('regPairWithPc'),
                onPressed: _busy ? null : () => pairWithPc(context, ref),
                icon: const Icon(Icons.qr_code_scanner),
                label: const Text('Pair with your PC instead'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
