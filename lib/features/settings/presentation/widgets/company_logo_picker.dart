import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

/// Shows a logo (or a placeholder) with Choose and Remove buttons. Holds no
/// state: the parent decides when [onChanged] bytes are saved.
class CompanyLogoPicker extends StatelessWidget {
  const CompanyLogoPicker({
    super.key,
    required this.logo,
    required this.onChanged,
    this.enabled = true,
  });

  final Uint8List? logo;
  final ValueChanged<Uint8List?> onChanged;
  final bool enabled;

  static const size = 96.0;

  Future<void> _choose() async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: 'Images',
          extensions: ['png', 'jpg', 'jpeg', 'bmp', 'gif', 'webp'],
        ),
      ],
    );
    if (file == null) return;
    onChanged(await file.readAsBytes());
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 16,
      runSpacing: 12,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Container(
          key: const Key('companyLogoPreview'),
          width: size,
          height: size,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: scheme.outlineVariant),
          ),
          child: logo == null
              ? Icon(
                  Icons.add_photo_alternate_outlined,
                  size: 40,
                  color: scheme.onSurfaceVariant,
                )
              : Image.memory(
                  logo!,
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) =>
                      Icon(Icons.broken_image_outlined, color: scheme.error),
                ),
        ),
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            OutlinedButton.icon(
              key: const Key('chooseCompanyLogo'),
              onPressed: enabled ? _choose : null,
              icon: const Icon(Icons.image_outlined),
              label: Text(logo == null ? 'Choose logo' : 'Change logo'),
            ),
            if (logo != null)
              TextButton.icon(
                onPressed: enabled ? () => onChanged(null) : null,
                icon: const Icon(Icons.delete_outline),
                label: const Text('Remove'),
              ),
          ],
        ),
      ],
    );
  }
}
