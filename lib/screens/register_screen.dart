import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/auth_provider.dart';
import '../providers/chats_provider.dart';
import '../theme/app_colors.dart';
import '../utils/password_strength.dart';
import '../widgets/password_strength_bar.dart';
import '../widgets/gender_picker.dart';
import '../services/legal_service.dart';
import 'interests_selection_screen.dart';
import '../utils/formatters.dart';

class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key});

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  final _formKey = GlobalKey<FormState>();
  final _firstNameController = TextEditingController();
  final _lastNameController = TextEditingController();
  final _emailController = TextEditingController();
  final _phoneController = TextEditingController();
  final _passwordController = TextEditingController();
  final _password2Controller = TextEditingController();
  final _legal = LegalService();

  // الموافقة الإلزامية على الشروط وسياسة الخصوصية قبل إنشاء الحساب.
  bool _acceptedTerms = false;

  // مطلوب في هذه الشاشة، اختياري في الخادم (نسخ أقدم لا ترسله). منه تبدأ
  // الاقتراحات قبل أن يفتح المستخدم أي منتج.
  String _gender = '';
  bool _genderMissing = false;

  bool _obscurePassword = true;
  bool _obscurePassword2 = true;

  /// حكم القوة الحالي — يُعاد حسابه مع كل حرف، ومع كل تغيّر في الاسم أو
  /// الهاتف أو البريد، لأن «تشبه بياناتك» تتبدّل بتبدّلها.
  PasswordVerdict _verdict = const PasswordVerdict(
      strength: PasswordStrength.none, meetsMinimum: false);

  void _rate() {
    setState(() {
      _verdict = ratePassword(
        _passwordController.text,
        personal: [
          _firstNameController.text,
          _lastNameController.text,
          _emailController.text,
          _phoneController.text,
        ],
      );
    });
  }

  /// عينٌ لإظهار كلمة المرور. وزرّ لا أيقونة: مساحة اللمس 48 نقطة، وهي
  /// أصغر ما يُعتمد عليه بإبهام على هاتف.
  Widget _eye(bool obscured, VoidCallback onTap) => IconButton(
        icon: Icon(
          obscured ? Icons.visibility_outlined : Icons.visibility_off_outlined,
          color: AppColors.onSurfaceVariant,
        ),
        tooltip: obscured ? 'إظهار كلمة المرور' : 'إخفاء كلمة المرور',
        onPressed: onTap,
      );

  @override
  void dispose() {
    _firstNameController.dispose();
    _lastNameController.dispose();
    _emailController.dispose();
    _phoneController.dispose();
    _passwordController.dispose();
    _password2Controller.dispose();
    super.dispose();
  }

  Future<void> _handleRegister() async {
    final formOk = _formKey.currentState!.validate();
    setState(() => _genderMissing = _gender.isEmpty);
    if (!formOk || _genderMissing) return;

    // بوابة قانونية: لا يُنشأ الحساب دون موافقة صريحة.
    if (!_acceptedTerms) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('يجب الموافقة على شروط الاستخدام وسياسة الخصوصية'),
        ),
      );
      return;
    }

    final auth = Provider.of<AuthProvider>(context, listen: false);
    final chatsProvider = Provider.of<ChatsProvider>(context, listen: false);
    final success = await auth.register(
      firstName: _firstNameController.text.trim(),
      lastName: _lastNameController.text.trim(),
      email: _emailController.text.trim(),
      phone: _phoneController.text.trim(),
      password: _passwordController.text,
      password2: _password2Controller.text,
      gender: _gender,
      chatsProvider: chatsProvider,
    );

    if (success && mounted) {
      // تسجيل الموافقة على الوثائق الحالية (أفضل جهد — بوابة ConsentGate
      // تلتقط أي إخفاق لاحقاً على أي حال).
      await _legal.accept(lang: 'ar');
    }

    if (success && mounted) {
      // Replace (not push) so popping the interests screen lands back on
      // whatever was under this route — the AuthGate, which by now renders
      // the logged-in shell since auth.isLoggedIn just flipped to true.
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => const InterestsSelectionScreen()),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.surface,
      body: SafeArea(
        child: Consumer<AuthProvider>(
          builder: (context, auth, child) {
            return SingleChildScrollView(
              child: Column(
                children: [
                  // سهم الرجوع: في بداية السطر (اليمين)، ويشير إليه.
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                      child: IconButton(
                        icon: const Icon(Icons.arrow_back_ios,
                            color: AppColors.primary),
                        onPressed: () => Navigator.pop(context),
                      ),
                    ),
                  ),

                  const SizedBox(height: 8),

                  // العنوان
                  const Text(
                    'إنشاء حساب',
                    style: TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.bold,
                      color: AppColors.primary,
                    ),
                  ),

                  const SizedBox(height: 24),

                  // البطاقة البيضاء
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.symmetric(horizontal: 12),
                    padding: const EdgeInsets.fromLTRB(20, 28, 20, 28),
                    decoration: const BoxDecoration(
                      color: AppColors.surfaceContainerLowest,
                      borderRadius: BorderRadius.all(Radius.circular(28)),
                      boxShadow: [
                        BoxShadow(
                          color: Color(0x14000000),
                          blurRadius: 24,
                          offset: Offset(0, 8),
                        ),
                      ],
                    ),
                    child: Form(
                      key: _formKey,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // الاسم الأول
                          TextFormField(
                            controller: _firstNameController,
                            textAlign: TextAlign.right,
                            style: const TextStyle(color: AppColors.onSurface),
                            decoration: _fieldDecoration('الاسم الأول'),
                            validator: (value) {
                              if (value == null || value.trim().isEmpty) {
                                return 'الاسم الأول مطلوب';
                              }
                              return null;
                            },
                          ),
                          const SizedBox(height: 16),

                          // الاسم الثاني
                          TextFormField(
                            controller: _lastNameController,
                            textAlign: TextAlign.right,
                            style: const TextStyle(color: AppColors.onSurface),
                            decoration: _fieldDecoration('الاسم الثاني'),
                            validator: (value) {
                              if (value == null || value.trim().isEmpty) {
                                return 'الاسم الثاني مطلوب';
                              }
                              return null;
                            },
                          ),
                          const SizedBox(height: 16),

                          // الجنس
                          GenderPicker(
                            value: _gender,
                            onChanged: (g) => setState(() {
                              _gender = g;
                              _genderMissing = false;
                            }),
                            errorText: _genderMissing ? 'اختر ذكر أو أنثى' : null,
                          ),
                          const SizedBox(height: 16),

                          // البريد الإلكترونيّ
                          TextFormField(
                            controller: _emailController,
                            keyboardType: TextInputType.emailAddress,
                            textAlign: TextAlign.right,
                            style: const TextStyle(color: AppColors.onSurface),
                            decoration: _fieldDecoration(
                                'البريد الإلكتروني (اختياري)'),
                            validator: (value) {
                              // اختياري: كثير من التجّار بلا بريد يتابعونه،
                              // والرقم هو ما يحمل الهوية والاسترجاع. لكن
                              // إن كُتب فليكن صالحاً — بريد مكسور أسوأ من
                              // لا بريد، إذ يُظنّ أنه وسيلة تواصل.
                              final email = value?.trim() ?? '';
                              if (email.isEmpty) return null;
                              if (!email.contains('@') || !email.contains('.')) {
                                return 'بريد إلكتروني غير صالح';
                              }
                              return null;
                            },
                          ),
                          const SizedBox(height: 16),

                          // رقم الهاتف
                          TextFormField(
                            controller: _phoneController,
                            keyboardType: TextInputType.phone,
                            textAlign: TextAlign.right,
                            textDirection: TextDirection.ltr,
                            style: const TextStyle(color: AppColors.onSurface),
                            decoration: _fieldDecoration('رقم الهاتف'),
                            validator: (value) {
                              final phone = value?.trim() ?? '';
                              if (phone.isEmpty) return 'رقم الهاتف مطلوب';
                              // نفس قاعدة الخادم، مُطبَّقة هنا ليُكتشف الخطأ
                              // قبل الرحلة لا بعدها.
                              if (!isIraqiMobile(phone)) {
                                return 'رقم غير صالح — يبدأ بـ 075 أو 077 أو 078 أو 079';
                              }
                              return null;
                            },
                          ),
                          const SizedBox(height: 16),

                          // كلمة المرور
                          TextFormField(
                            controller: _passwordController,
                            obscureText: _obscurePassword,
                            textAlign: TextAlign.right,
                            style: const TextStyle(color: AppColors.onSurface),
                            onChanged: (_) => _rate(),
                            decoration: _fieldDecoration('كلمة المرور').copyWith(
                              suffixIcon: _eye(
                                _obscurePassword,
                                () => setState(
                                    () => _obscurePassword = !_obscurePassword),
                              ),
                            ),
                            validator: (value) {
                              if (value == null || value.isEmpty) {
                                return 'كلمة المرور مطلوبة';
                              }
                              // نفس حكم الشريط: ما يرفضه الخادم يُوقفه
                              // النموذج هنا، فلا يرسل المستخدم ويُردّ.
                              final v = ratePassword(value, personal: [
                                _firstNameController.text,
                                _lastNameController.text,
                                _emailController.text,
                                _phoneController.text,
                              ]);
                              if (!v.meetsMinimum) {
                                return v.hint ??
                                    'كلمة المرور يجب أن تكون 8 أحرف على الأقل';
                              }
                              return null;
                            },
                          ),
                          PasswordStrengthBar(verdict: _verdict),
                          const SizedBox(height: 16),

                          // تأكيد كلمة المرور
                          TextFormField(
                            controller: _password2Controller,
                            obscureText: _obscurePassword2,
                            textAlign: TextAlign.right,
                            style: const TextStyle(color: AppColors.onSurface),
                            decoration:
                                _fieldDecoration('تأكيد كلمة المرور').copyWith(
                              suffixIcon: _eye(
                                _obscurePassword2,
                                () => setState(() =>
                                    _obscurePassword2 = !_obscurePassword2),
                              ),
                            ),
                            validator: (value) {
                              if (value == null || value.isEmpty) {
                                return 'تأكيد كلمة المرور مطلوب';
                              }
                              if (value != _passwordController.text) {
                                return 'كلمتا المرور غير متطابقتين';
                              }
                              return null;
                            },
                          ),

                          const SizedBox(height: 8),

                          // خانة الموافقة الإلزامية مع روابط للوثائق
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Checkbox(
                                value: _acceptedTerms,
                                onChanged: (v) =>
                                    setState(() => _acceptedTerms = v ?? false),
                                activeColor: AppColors.primary,
                                materialTapTargetSize:
                                    MaterialTapTargetSize.shrinkWrap,
                              ),
                              Expanded(
                                child: Wrap(
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    const Text(
                                      'أوافق على ',
                                      style: TextStyle(
                                        color: AppColors.onSurfaceVariant,
                                        fontSize: 13,
                                      ),
                                    ),
                                    GestureDetector(
                                      onTap: () => _legal.openPage('terms'),
                                      child: const Text(
                                        'شروط الاستخدام',
                                        style: TextStyle(
                                          color: AppColors.primary,
                                          fontWeight: FontWeight.bold,
                                          fontSize: 13,
                                        ),
                                      ),
                                    ),
                                    const Text(
                                      ' و',
                                      style: TextStyle(
                                        color: AppColors.onSurfaceVariant,
                                        fontSize: 13,
                                      ),
                                    ),
                                    GestureDetector(
                                      onTap: () => _legal.openPage('privacy'),
                                      child: const Text(
                                        'سياسة الخصوصية',
                                        style: TextStyle(
                                          color: AppColors.primary,
                                          fontWeight: FontWeight.bold,
                                          fontSize: 13,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),

                          // رسالة الخطأ من الخادم
                          if (auth.errorMessage != null) ...[
                            const SizedBox(height: 16),
                            Text(
                              auth.errorMessage!,
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: AppColors.error),
                            ),
                          ],

                          const SizedBox(height: 24),

                          // زر إنشاء حساب المتدرّج
                          SizedBox(
                            height: 56,
                            child: ElevatedButton(
                              onPressed:
                                  auth.isLoading ? null : _handleRegister,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppColors.primary,
                                foregroundColor: Colors.white,
                                elevation: 2,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                ),
                              ),
                              child: auth.isLoading
                                  ? const SizedBox(
                                      width: 22,
                                      height: 22,
                                      child: CircularProgressIndicator(
                                        color: Colors.white,
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Text(
                                      'إنشاء حساب',
                                      style: TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  const SizedBox(height: 24),

                  // العودة لتسجيل الدخول
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      TextButton(
                        onPressed:
                            auth.isLoading ? null : () => Navigator.pop(context),
                        style: TextButton.styleFrom(
                          padding: EdgeInsets.zero,
                          minimumSize: const Size(0, 0),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: const Text(
                          'سجّل دخولاً',
                          style: TextStyle(
                            color: AppColors.primary,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      const Text(
                        ' لديك حساب؟',
                        style: TextStyle(color: AppColors.onSurfaceVariant),
                      ),
                    ],
                  ),

                  const SizedBox(height: 24),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  // تنسيق موحّد للحقول بزوايا 8px
  InputDecoration _fieldDecoration(String hint) {
    return InputDecoration(
      hintText: hint,
      hintStyle: const TextStyle(color: AppColors.onSurfaceVariant),
      filled: true,
      fillColor: AppColors.surfaceContainerLowest,
      contentPadding:
          const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(
          color: AppColors.outlineVariant.withValues(alpha: 0.6),
        ),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(
          color: AppColors.primaryContainer,
          width: 2,
        ),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: AppColors.error),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: AppColors.error, width: 2),
      ),
    );
  }
}