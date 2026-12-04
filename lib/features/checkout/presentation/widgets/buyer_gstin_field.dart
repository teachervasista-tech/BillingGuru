import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/tax/gst.dart';
import '../../../cart/presentation/view_models/bill_totals_provider.dart';
import '../../../customers/presentation/customer_providers.dart';

/// Optional buyer GSTIN for a B2B tax invoice. Prefilled from the selected
/// customer's tax ID when that is a valid GSTIN.
class BuyerGstinField extends ConsumerStatefulWidget {
  const BuyerGstinField({super.key});

  @override
  ConsumerState<BuyerGstinField> createState() => _BuyerGstinFieldState();
}

class _BuyerGstinFieldState extends ConsumerState<BuyerGstinField> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text:
          ref.read(buyerGstinOverrideProvider) ??
          ref.read(buyerGstinProvider) ??
          '',
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(selectedCustomerProvider, (_, customer) {
      if (ref.read(buyerGstinOverrideProvider) != null) return;
      final taxId = customer?.taxId?.trim().toUpperCase() ?? '';
      _controller.text = Gstin.isValid(taxId) ? taxId : '';
    });
    final buyer = ref.watch(buyerGstinProvider);
    final problem = Gstin.problem(_controller.text);
    return TextField(
      controller: _controller,
      textCapitalization: TextCapitalization.characters,
      maxLength: 15,
      decoration: InputDecoration(
        labelText: 'Buyer GSTIN (B2B, optional)',
        helperText: buyer != null
            ? '${gstStates[buyer.substring(0, 2)] ?? ''} · business invoice'
            : 'Leave empty for a regular customer bill.',
        errorText: problem,
        counterText: '',
        border: const OutlineInputBorder(),
        isDense: true,
      ),
      onChanged: (value) {
        ref.read(buyerGstinOverrideProvider.notifier).set(value);
        setState(() {});
      },
    );
  }
}
