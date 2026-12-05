import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../features/location/models/location_model.dart';
import '../../features/location/providers/location_provider.dart';
import '../../features/location/screens/add_edit_location_screen.dart';
import '../../models/product.dart';
import '../../providers/auth_provider.dart';
import '../../theme/app_colors.dart';
import '../../utils/bidi.dart';

/// ما يكتبه البائع عن منتج «يُشحن من الخارج»، قبل إرساله.
///
/// صنف لا متغيّرات في الشاشة: شاشتا الإضافة والتعديل تحتاجان الحقول
/// نفسها والتحقق نفسه، ونسختان منها تفترقان عند أول تعديل.
class AbroadDraft {
  bool enabled = false;
  String country = 'الصين';
  final minDays = TextEditingController();
  final maxDays = TextEditingController();
  int? receivingLocationId;
  String? receivingLabel;

  /// أطول مدة يقبلها الخادم (ABROAD_MAX_DAYS). تكرارها هنا ليرى البائع
  /// الخطأ قبل الإرسال؛ والخادم يبقى الحكم.
  static const maxAllowedDays = 120;

  /// البلدان الشائعة لتجّار العراق، و«أخرى» تفتح حقلاً حراً.
  static const countries = ['الصين', 'تركيا', 'الإمارات', 'إيران', 'الهند'];

  AbroadDraft();

  factory AbroadDraft.fromProduct(Product p) {
    final d = AbroadDraft();
    final a = p.abroad;
    if (a != null) {
      d.enabled = true;
      d.country = a.country.isEmpty ? 'الصين' : a.country;
      d.minDays.text = '${a.minDays}';
      d.maxDays.text = '${a.maxDays}';
      d.receivingLocationId = p.abroadReceivingLocationId;
      d.receivingLabel = p.abroadReceivingLocationName;
    }
    return d;
  }

  void dispose() {
    minDays.dispose();
    maxDays.dispose();
  }

  /// أول ما ينقص، بالعربية، أو null إن اكتمل.
  String? validate() {
    if (!enabled) return null;
    if (country.trim().isEmpty) return 'اكتب البلد الذي يُشحن منه المنتج';
    final low = int.tryParse(minDays.text.trim());
    final high = int.tryParse(maxDays.text.trim());
    if (low == null || low < 1) return 'أقل مدة للوصول يوم واحد على الأقل';
    if (high == null || high < low) {
      return 'أقصى مدة للوصول لا تكون أقل من أقل مدة';
    }
    if (high > maxAllowedDays) return 'أقصى مدة للوصول $maxAllowedDays يوماً';
    if (receivingLocationId == null) {
      return 'اختر عنوان استلام البضاعة داخل العراق';
    }
    return null;
  }

  /// حقول الطلب كما يقرؤها الخادم (multipart: نصوص فقط). مُطفأ يُرسل
  /// `false` وحدها فيمسح الخادم الباقي.
  Map<String, String> toFields() {
    if (!enabled) return {'ships_from_abroad': 'false'};
    return {
      'ships_from_abroad': 'true',
      'origin_country': country.trim(),
      'abroad_min_days': minDays.text.trim(),
      'abroad_max_days': maxDays.text.trim(),
      'abroad_receiving_location_id': '$receivingLocationId',
    };
  }
}

/// مفتاح «يُشحن من الخارج» وما يظهر تحته حين يُفعَّل.
class AbroadShippingFields extends StatefulWidget {
  final AbroadDraft draft;
  final VoidCallback onChanged;

  const AbroadShippingFields({
    super.key,
    required this.draft,
    required this.onChanged,
  });

  @override
  State<AbroadShippingFields> createState() => _AbroadShippingFieldsState();
}

class _AbroadShippingFieldsState extends State<AbroadShippingFields> {
  late final _otherCountry = TextEditingController(
    text: AbroadDraft.countries.contains(widget.draft.country)
        ? ''
        : widget.draft.country,
  );

  AbroadDraft get d => widget.draft;

  bool get _isOther => !AbroadDraft.countries.contains(d.country);

  @override
  void dispose() {
    _otherCountry.dispose();
    super.dispose();
  }

  void _changed(VoidCallback fn) {
    setState(fn);
    widget.onChanged();
  }

  Future<void> _pickReceivingPoint() async {
    final token = context.read<AuthProvider>().accessToken;
    if (token == null) return;
    await context.read<LocationProvider>().loadMyLocations(token);
    if (!mounted) return;
    final loc = await showModalBottomSheet<LocationModel>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => const _ReceivingPointSheet(),
    );
    if (loc == null || !mounted) return;
    _changed(() {
      d.receivingLocationId = loc.id;
      d.receivingLabel = [loc.name, loc.city]
          .where((s) => s.trim().isNotEmpty)
          .join(' — ');
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text(
            'يُشحن من الخارج',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          subtitle: const Text(
            'طلب مسبق: تطلب البضاعة بعد دفع المشتري، وتصله خلال مدة تحددها',
            style: TextStyle(fontSize: 12),
          ),
          value: d.enabled,
          onChanged: (v) => _changed(() => d.enabled = v),
        ),
        if (d.enabled) ...[
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            initialValue: _isOther ? 'other' : d.country,
            decoration: const InputDecoration(
              labelText: 'يُشحن من',
              border: OutlineInputBorder(),
            ),
            items: [
              for (final c in AbroadDraft.countries)
                DropdownMenuItem(value: c, child: Text(c)),
              const DropdownMenuItem(value: 'other', child: Text('بلد آخر')),
            ],
            onChanged: (v) {
              if (v == null) return;
              _changed(() => d.country = v == 'other' ? _otherCountry.text : v);
            },
          ),
          if (_isOther) ...[
            const SizedBox(height: 12),
            TextFormField(
              controller: _otherCountry,
              textAlign: TextAlign.right,
              maxLength: 40,
              decoration: const InputDecoration(
                labelText: 'اسم البلد',
                border: OutlineInputBorder(),
              ),
              onChanged: (v) => _changed(() => d.country = v),
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  controller: d.minDays,
                  keyboardType: TextInputType.number,
                  textAlign: TextAlign.right,
                  decoration: const InputDecoration(
                    labelText: 'يصل خلال (أقل مدة)',
                    suffixText: 'يوماً',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (_) => widget.onChanged(),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextFormField(
                  controller: d.maxDays,
                  keyboardType: TextInputType.number,
                  textAlign: TextAlign.right,
                  decoration: const InputDecoration(
                    labelText: 'إلى (أقصى مدة)',
                    suffixText: 'يوماً',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (_) => widget.onChanged(),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'أقصى مدة وعدٌ للمشتري: إن تأخّر الطلب عنها أسبوعاً يستطيع إلغاءه '
            'واسترداد ماله كاملاً. اكتب مدة صادقة.',
            style: TextStyle(fontSize: 12, color: AppColors.onSurfaceVariant),
          ),
          const SizedBox(height: 16),
          const Text(
            'أين تصل البضاعة في العراق؟',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 4),
          const Text(
            'عنوان وكيلك أو مستودعك. منه تستلم شركة التوصيل الطلب بعد وصوله.',
            style: TextStyle(fontSize: 12, color: AppColors.onSurfaceVariant),
          ),
          const SizedBox(height: 8),
          InkWell(
            onTap: _pickReceivingPoint,
            borderRadius: BorderRadius.circular(12),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
              decoration: BoxDecoration(
                border: Border.all(
                  color: d.receivingLocationId != null
                      ? AppColors.primary
                      : AppColors.outlineVariant,
                ),
                borderRadius: BorderRadius.circular(12),
                color: d.receivingLocationId != null
                    ? AppColors.primaryFixed
                    : AppColors.surfaceContainerLowest,
              ),
              child: Row(
                children: [
                  Icon(
                    d.receivingLocationId != null
                        ? Icons.warehouse_rounded
                        : Icons.add_location_alt_outlined,
                    color: d.receivingLocationId != null
                        ? AppColors.primary
                        : Colors.grey,
                    size: 22,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      d.receivingLabel ?? 'اضغط لاختيار عنوان الاستلام',
                      style: TextStyle(
                        color: d.receivingLabel != null
                            ? AppColors.onSurface
                            : Colors.grey[600],
                        fontSize: 13,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _ReceivingPointSheet extends StatelessWidget {
  const _ReceivingPointSheet();

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.6,
      minChildSize: 0.4,
      maxChildSize: 0.9,
      builder: (_, scrollController) => Column(
        children: [
          Container(
            width: 40,
            height: 4,
            margin: const EdgeInsets.symmetric(vertical: 12),
            decoration: BoxDecoration(
              color: Colors.grey[300],
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'عنوان الاستلام في العراق',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                ),
                TextButton.icon(
                  onPressed: () => _addNew(context),
                  icon: const Icon(Icons.add_location_alt_rounded, size: 18),
                  label: const Text('عنوان جديد'),
                  style: TextButton.styleFrom(foregroundColor: AppColors.primary),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: Consumer<LocationProvider>(
              builder: (_, provider, _) {
                if (provider.isLoadingLocations) {
                  return const Center(child: CircularProgressIndicator());
                }
                final locations =
                    provider.myLocations.where((l) => l.isActive).toList();
                if (locations.isEmpty) {
                  return Center(
                    child: FilledButton.icon(
                      onPressed: () => _addNew(context),
                      icon: const Icon(Icons.add_location_alt_rounded),
                      label: const Text('أضف عنوان الوكيل أو المستودع'),
                    ),
                  );
                }
                return ListView.separated(
                  controller: scrollController,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  itemCount: locations.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final loc = locations[i];
                    return ListTile(
                      leading: const Icon(Icons.location_on_rounded,
                          color: AppColors.primary),
                      title: Text(loc.name,
                          textDirection: titleDirectionOf(loc.name),
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text(
                        loc.fullAddress.isNotEmpty ? loc.fullAddress : loc.city,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12),
                      ),
                      onTap: () => Navigator.pop(context, loc),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _addNew(BuildContext context) async {
    final ok = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => const AddEditLocationScreen()),
    );
    if (ok == true && context.mounted) {
      final provider = context.read<LocationProvider>();
      if (provider.myLocations.isNotEmpty) {
        Navigator.pop(context, provider.myLocations.first);
      }
    }
  }
}
