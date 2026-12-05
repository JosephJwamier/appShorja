import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

/// القيم كما يحفظها الخادم (User.GENDER_CHOICES) وأسماؤها.
const Map<String, String> kGenderLabels = {'male': 'ذكر', 'female': 'أنثى'};

/// زرّان متجاوران «ذكر / أنثى» — في التسجيل وإعدادات الحساب وبطاقة
/// الرئيسية. لا اختيار ثالث: الحقل نفسه اختياري لمن لم يُجب.
class GenderPicker extends StatelessWidget {
  /// 'male' أو 'female' أو '' لم يُختر بعد.
  final String value;
  final ValueChanged<String>? onChanged;
  final String? errorText;

  const GenderPicker({
    super.key,
    required this.value,
    required this.onChanged,
    this.errorText,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            for (final e in kGenderLabels.entries) ...[
              if (e.key != kGenderLabels.keys.first) const SizedBox(width: 10),
              Expanded(
                child: _Option(
                  label: e.value,
                  icon: e.key == 'male' ? Icons.male_rounded : Icons.female_rounded,
                  selected: value == e.key,
                  hasError: errorText != null,
                  onTap: onChanged == null ? null : () => onChanged!(e.key),
                ),
              ),
            ],
          ],
        ),
        if (errorText != null)
          Padding(
            padding: const EdgeInsets.only(top: 6, right: 12),
            child: Text(
              errorText!,
              style: const TextStyle(color: AppColors.error, fontSize: 12),
            ),
          ),
      ],
    );
  }
}

class _Option extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final bool hasError;
  final VoidCallback? onTap;

  const _Option({
    required this.label,
    required this.icon,
    required this.selected,
    required this.hasError,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final border = selected
        ? AppColors.primary
        : (hasError ? AppColors.error : AppColors.outlineVariant.withValues(alpha: 0.6));
    return Material(
      color: selected
          ? AppColors.primary.withValues(alpha: 0.10)
          : AppColors.surfaceContainerLowest,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: border, width: selected ? 2 : 1),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: SizedBox(
          height: 48,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon,
                  size: 20,
                  color: selected ? AppColors.primary : AppColors.onSurfaceVariant),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontWeight: selected ? FontWeight.bold : FontWeight.w500,
                  color: selected ? AppColors.primary : AppColors.onSurface,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
