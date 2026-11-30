import 'package:flutter/material.dart';

import '../../theme/app_colors.dart';
import '../../utils/amount_input.dart';
import '../../utils/formatters.dart';

/// ما يختاره المستخدم في ورقة المزايدة التلقائية.
sealed class AutoBidChoice {
  const AutoBidChoice();
}

class SetAutoBid extends AutoBidChoice {
  final double maxAmount;
  const SetAutoBid(this.maxAmount);
}

class StopAutoBid extends AutoBidChoice {
  const StopAutoBid();
}

/// ورقة «مزايدة تلقائية»: يكتب المشتري أعلى ما يقبل دفعه، والمنصّة تزايد
/// عنه خطوةً فوق من يتجاوزه حتى هذا الحد. تُرجع [AutoBidChoice] أو null.
Future<AutoBidChoice?> showAutoBidSheet(
  BuildContext context, {
  required double minimumNextBid,
  required double increment,
  double? currentMax,
}) {
  return showModalBottomSheet<AutoBidChoice>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => AutoBidSheet(
      minimumNextBid: minimumNextBid,
      increment: increment,
      currentMax: currentMax,
    ),
  );
}

class AutoBidSheet extends StatefulWidget {
  final double minimumNextBid;
  final double increment;
  final double? currentMax;

  const AutoBidSheet({
    super.key,
    required this.minimumNextBid,
    required this.increment,
    this.currentMax,
  });

  @override
  State<AutoBidSheet> createState() => _AutoBidSheetState();
}

class _AutoBidSheetState extends State<AutoBidSheet> {
  final _controller = TextEditingController();
  String? _error;

  /// اقتراحات جاهزة: خمس وعشر وعشرون خطوة فوق أقل مزايدة.
  List<double> get _suggestions => [
    5,
    10,
    20,
  ].map((steps) => widget.minimumNextBid + widget.increment * steps).toList();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final value = parseAmount(_controller.text.trim());
    if (value == null || value < widget.minimumNextBid) {
      setState(
        () => _error =
            'الحد يجب أن يكون ${formatIqd(widget.minimumNextBid)} أو أكثر',
      );
      return;
    }
    Navigator.pop(context, SetAutoBid(value));
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 16, 20, 20 + bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.outlineVariant,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 16),
            const Row(
              children: [
                Icon(Icons.bolt, color: AppColors.primaryContainer),
                SizedBox(width: 8),
                Text(
                  'مزايدة تلقائية',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
              ],
            ),
            const SizedBox(height: 8),
            const Text(
              'اكتب أعلى مبلغ تقبل دفعه. كلما تجاوزك أحد نزايد عنك بخطوة واحدة '
              'فقط، ولا نتجاوز حدّك أبداً. قد تفوز بأقل منه بكثير.',
              style: TextStyle(
                color: AppColors.onSurfaceVariant,
                fontSize: 13,
                height: 1.6,
              ),
            ),
            if (widget.currentMax != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.primaryContainer.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  'مفعّلة الآن حتى ${formatIqd(widget.currentMax!)}',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ],
            const SizedBox(height: 16),
            TextField(
              controller: _controller,
              autofocus: true,
              keyboardType: TextInputType.number,
              inputFormatters: const [AmountInputFormatter()],
              textAlign: TextAlign.right,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                hintText: 'أعلى مبلغ',
                suffixText: 'IQD',
                errorText: _error,
                helperText: 'أقل حد مقبول ${formatIqd(widget.minimumNextBid)}',
                filled: true,
                fillColor: AppColors.surfaceContainer,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              children: [
                for (final amount in _suggestions)
                  ActionChip(
                    label: Text(formatIqd(amount)),
                    onPressed: () {
                      _controller.text = amountText(amount);
                      setState(() => _error = null);
                    },
                  ),
              ],
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: 52,
              child: ElevatedButton(
                onPressed: _submit,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primaryContainer,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: Text(
                  widget.currentMax == null ? 'فعّل' : 'حدّث الحد',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
            if (widget.currentMax != null)
              TextButton(
                onPressed: () => Navigator.pop(context, const StopAutoBid()),
                style: TextButton.styleFrom(foregroundColor: AppColors.error),
                child: const Text('أوقف المزايدة التلقائية'),
              ),
          ],
        ),
      ),
    );
  }
}
