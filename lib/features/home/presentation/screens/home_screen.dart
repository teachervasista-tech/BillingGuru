import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/widgets/copyright_banner.dart';
import '../../../../app/widgets/responsive.dart';
import '../../../../core/settings/app_settings_provider.dart';
import '../../../../core/settings/company_logo.dart';
import '../../../../app/navigation/app_navigation_shell.dart';

/// Home: the company's logo, name and description (Settings → Business →
/// Home screen). The copyright line is shown here only.
class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  static const defaultDescription =
      'Use the menu to start billing, manage products and see your sales.';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final business = ref.watch(appSettingsProvider.select((s) => s.business));
    final logo = ref.watch(companyLogoProvider).value;
    final description = business.description.trim();

    Widget fallbackLogo() => Image.asset(
      'assets/images/navigation/home.png',
      width: 80,
      height: 80,
      fit: BoxFit.contain,
      errorBuilder: (_, _, _) =>
          Icon(Icons.storefront_outlined, size: 64, color: colorScheme.primary),
    );

    return Scaffold(
      appBar: AppBar(
        leading: ShellMenuButton.maybe(context),
        title: const Text('Home'),
      ),
      bottomNavigationBar: const CopyrightBanner(),
      // Scrolls on short screens and with large text.
      body: Center(
        child: SingleChildScrollView(
          // Full width whatever the logo and text; grows downwards with
          // longer text.
          child: Container(
            key: const Key('homeCard'),
            width: double.infinity,
            margin: Breakpoints.pagePadding(context),
            padding: EdgeInsets.all(Breakpoints.isCompact(context) ? 20 : 32),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: colorScheme.outlineVariant),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (logo == null)
                  fallbackLogo()
                else
                  ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxWidth: 200,
                      maxHeight: 140,
                    ),
                    child: Image.memory(
                      logo,
                      key: const Key('homeCompanyLogo'),
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => fallbackLogo(),
                    ),
                  ),
                const SizedBox(height: 20),
                Text(
                  business.displayName,
                  key: const Key('homeBusinessName'),
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 12),
                Text(
                  description.isEmpty ? defaultDescription : description,
                  key: const Key('homeDescription'),
                  style: theme.textTheme.bodyLarge?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
