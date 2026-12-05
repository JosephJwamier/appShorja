import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:image_picker/image_picker.dart';
import '../config/api_config.dart';
import '../models/user.dart';
import 'api_client.dart';

/// رفضُ دخولٍ يشرح الخادم سببه وعلاجه للمستخدم — مثل كلمة مرور صحيحة لم
/// تعد السياسة تقبلها. رسالته تُعرض كما هي بدل «فشل تسجيل الدخول»، وإلا ظنّ
/// صاحب الحساب أنه أخطأ الكتابة وأعاد المحاولة بلا نهاية.
class LoginRefusedException implements Exception {
  final String message;
  const LoginRefusedException(this.message);

  @override
  String toString() => message;
}

class AuthService {
  final _client = ApiClient.instance;

  /// [identifier] رقم هاتف في الواجهة الجديدة، لكن LoginView يقبل أيضاً
  /// اسم مستخدم أو بريداً — فالحسابات القديمة تبقى قادرة على الدخول.
  Future<({User user, String accessToken, String refreshToken})> login({
    required String identifier,
    required String password,
  }) async {
    final response = await _client.post(
      '/auth/login/',
      body: {'username': identifier, 'password': password},
      auth: false,
    );

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      return (
        user: User.fromJson(data['user']),
        accessToken: data['tokens']['access'] as String,
        refreshToken: data['tokens']['refresh'] as String,
      );
    }
    if (response.statusCode == 403) {
      final body = _tryDecode(response.body);
      if (body?['code'] == 'password_reset_required' && body?['error'] is String) {
        throw LoginRefusedException(body!['error'] as String);
      }
    }
    throw Exception('فشل تسجيل الدخول');
  }

  static Map<String, dynamic>? _tryDecode(String body) {
    try {
      final decoded = jsonDecode(body);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  /// التسجيل بلا اسم مستخدم: الخادم يولّده من الرقم. الاسم الأول
  /// والأخير يُعرّفان صاحب الحساب، والرقم يُدخله إليه.
  Future<({User user, String accessToken, String refreshToken})> register({
    required String firstName,
    required String lastName,
    required String email,
    required String phone,
    required String password,
    required String password2,
    String gender = '',
  }) async {
    final response = await _client.post(
      '/auth/register/',
      body: {
        'first_name': firstName,
        'last_name': lastName,
        'email': email,
        'phone': phone,
        'password': password,
        'password2': password2,
        if (gender.isNotEmpty) 'gender': gender,
      },
      auth: false,
    );

    if (response.statusCode == 201 || response.statusCode == 200) {
      final data = jsonDecode(response.body);
      return (
        user: User.fromJson(data['user']),
        accessToken: data['tokens']['access'] as String,
        refreshToken: data['tokens']['refresh'] as String,
      );
    } else {
      try {
        final errorData = jsonDecode(response.body) as Map<String, dynamic>;
        final firstField = errorData.entries.first;
        final firstError = (firstField.value as List).first;
        throw Exception(firstError.toString());
      } catch (_) {
        throw Exception('فشل إنشاء الحساب');
      }
    }
  }

  /// Parses a Django error body into a single readable message, checking the
  /// common shapes this backend uses (`error`, `message`, or field-level
  /// validation errors).
  String _extractError(http.Response response, String fallback) {
    try {
      final body = jsonDecode(response.body);
      if (body is Map<String, dynamic>) {
        if (body['error'] != null) return body['error'].toString();
        if (body['message'] != null) return body['message'].toString();
        final firstField = body.entries.first;
        final value = firstField.value;
        final firstError = value is List ? value.first : value;
        return firstError.toString();
      }
    } catch (_) {
      // fall through
    }
    return fallback;
  }

  // accessToken is kept on every method below for call-site compatibility —
  // ApiClient tracks the live token itself (and silently refreshes it on a
  // 401), so it's no longer read directly here.

  /// Multipart (not the shared ApiClient's JSON PATCH) since avatar upload
  /// needs a file field — same reasoning as StoreService.updateStore
  /// (see StoreService's note on bypassing ApiClient directly). Text fields
  /// go through fine as regular multipart fields either way.
  /// The `code` of an error body: 'proof_required' asks for the password or a
  /// WhatsApp code (core/identity_proof.py).
  String? _errorCode(http.Response response) {
    try {
      final body = jsonDecode(response.body);
      return body is Map<String, dynamic> ? body['code'] as String? : null;
    } catch (_) {
      return null;
    }
  }

  Future<({bool success, String message, String? code, User? user})>
      updateProfile({
    required String accessToken,
    String? username,
    String? firstName,
    String? lastName,
    String? email,
    String? phone,
    String? bio,
    DateTime? dateOfBirth,
    String? gender,
    XFile? avatar,
    Map<String, String> proof = const {},
  }) async {
    final uri = Uri.parse('${ApiConfig.baseUrl}/auth/profile/update/');
    final request = http.MultipartRequest('PATCH', uri);
    request.headers['Authorization'] = 'Bearer $accessToken';

    request.fields.addAll(proof);
    if (username != null) request.fields['username'] = username;
    if (firstName != null) request.fields['first_name'] = firstName;
    if (lastName != null) request.fields['last_name'] = lastName;
    if (email != null) request.fields['email'] = email;
    if (phone != null) request.fields['phone'] = phone;
    if (bio != null) request.fields['bio'] = bio;
    if (gender != null) request.fields['gender'] = gender;
    if (dateOfBirth != null) {
      request.fields['date_of_birth'] =
          dateOfBirth.toIso8601String().split('T').first;
    }
    if (avatar != null) {
      final bytes = await avatar.readAsBytes();
      request.files.add(
        http.MultipartFile.fromBytes(
          'avatar',
          bytes,
          filename: avatar.name,
          contentType: MediaType('image', 'jpeg'),
        ),
      );
    }

    final streamedResponse = await ApiClient.instance.sendMultipart(request);
    final response = await http.Response.fromStream(streamedResponse);

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      return (
        success: true,
        message: 'تم تحديث البيانات',
        code: null,
        user: User.fromJson(data),
      );
    }
    return (
      success: false,
      code: _errorCode(response),
      message: _extractError(response, 'تعذّر تحديث البيانات'),
      user: null,
    );
  }

  Future<({bool success, String message})> changePassword({
    required String accessToken,
    required String oldPassword,
    required String newPassword,
    required String newPassword2,
  }) async {
    final response = await _client.post(
      '/auth/change-password/',
      body: {
        'old_password': oldPassword,
        'new_password': newPassword,
        'new_password2': newPassword2,
      },
    );
    if (response.statusCode == 200) {
      // الخادم أخرج كل الأجهزة الأخرى وأعطى هذا الجهاز زوجاً جديداً؛ التوكن
      // القديم في الذاكرة صار مُبطلاً، فلا بد من حفظ الجديد.
      try {
        final data = jsonDecode(utf8.decode(response.bodyBytes));
        final access = data is Map ? data['access'] : null;
        final refresh = data is Map ? data['refresh'] : null;
        if (access is String && refresh is String) {
          ApiClient.instance.adoptTokens(access, refresh);
        }
      } catch (_) {
        // جسم غير متوقّع: التغيير نجح على أي حال، وأسوأ ما يحدث تسجيل
        // دخول من جديد حين تنتهي صلاحية التوكن الحالي.
      }
      return (success: true, message: 'تم تغيير كلمة المرور بنجاح');
    }
    return (success: false, message: _extractError(response, 'تعذّر تغيير كلمة المرور'));
  }

  /// Sends a fresh 6-digit email verification code.
  Future<({bool success, String message})> sendEmailVerificationCode({
    required String accessToken,
  }) async {
    final response = await _client.post('/auth/resend-verification/');
    if (response.statusCode == 200) {
      return (success: true, message: 'تم إرسال رمز التحقق إلى بريدك');
    }
    return (success: false, message: _extractError(response, 'تعذّر إرسال رمز التحقق'));
  }

  Future<({bool success, String message})> verifyEmailCode({
    required String accessToken,
    required String code,
  }) async {
    final response = await _client.post(
      '/auth/verify-email/',
      body: {'code': code},
    );
    if (response.statusCode == 200) {
      return (success: true, message: 'تم تفعيل بريدك الإلكتروني');
    }
    return (success: false, message: _extractError(response, 'رمز غير صحيح'));
  }

  /// الملف الشخصي للمستخدم الحالي.
  ///
  /// يُستعمل حين تُستعاد جلسة برمز بلا مستخدم محفوظ — فالخادم هو المصدر
  /// الوحيد الباقي للاسم والصورة. يُرجع null بدل أن يرمي: هذا استرجاع
  /// في الخلفية لا فعل طلبه المستخدم، وفشله لا يستحق شاشة خطأ.
  Future<User?> fetchProfile({required String accessToken}) async {
    final response = await _client.get('/auth/profile/');
    if (response.statusCode != 200) return null;
    return User.fromJson(jsonDecode(response.body) as Map<String, dynamic>);
  }

  /// يطلب من الخادم إرسال رمز تحقّق عبر واتساب (Wevlix).
  ///
  /// الخادم هو من ينادي المزوّد بمفتاحه السرّي — بعد أن كانت Firebase
  /// ترسل من الجهاز مباشرة. الفارق أن كل رسالة صارت تمرّ بخادمنا فيحدّها
  /// ويسجّلها، وهي رسائل تُدفع نقداً.
  ///
  /// [alreadySent] تعني أن رمزاً سارياً موجوداً ولم تُرسَل رسالة ثانية.
  Future<({bool success, String message, bool alreadySent})> sendPhoneCode({
    required String phone,
  }) async {
    final response = await _client.post(
      '/auth/phone/send-code/',
      body: {'phone': phone},
      auth: false,
    );
    if (response.statusCode == 200) {
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      return (
        success: true,
        message: data['message'] as String? ?? 'أُرسل رمز التحقّق',
        alreadySent: data['already_sent'] as bool? ?? false,
      );
    }
    return (
      success: false,
      message: _extractError(response, 'تعذّر إرسال رمز التحقّق'),
      alreadySent: false,
    );
  }

  /// يوثّق رقم الحساب الحالي بالرمز الذي وصل عبر واتساب.
  Future<({bool success, String message})> verifyPhoneCode({
    required String accessToken,
    required String phone,
    required String code,
  }) async {
    final response = await _client.post(
      '/auth/phone/verify-code/',
      body: {'phone': phone, 'code': code},
    );
    if (response.statusCode == 200) {
      return (success: true, message: 'تم توثيق رقم هاتفك');
    }
    return (success: false, message: _extractError(response, 'تعذّر توثيق الرقم'));
  }

  /// يعيد تعيين كلمة المرور بالرمز — الطريق الوحيد لمن لا بريد له.
  ///
  /// يردّ الجواب نفسه سواء كان الرقم مسجّلاً أم لا، فلا يصلح لمعرفة أي
  /// الأرقام تملك حسابات.
  Future<({bool success, String message})> resetPasswordByCode({
    required String phone,
    required String code,
    required String newPassword,
  }) async {
    final response = await _client.post(
      '/auth/reset-password-code/',
      body: {'phone': phone, 'code': code, 'new_password': newPassword},
      auth: false,
    );
    if (response.statusCode == 200) {
      return (
        success: true,
        message: _tryMessage(response) ?? 'تم تغيير كلمة المرور',
      );
    }
    return (
      success: false,
      message: _extractError(response, 'تعذّر تغيير كلمة المرور'),
    );
  }

  Future<({bool success, String message})> requestPasswordResetCode({
    required String email,
  }) async {
    final response = await _client.post(
      '/auth/reset-password/',
      body: {'email': email},
      auth: false,
    );
    // 503 تعني أن بريد المنصّة مُطفأ: جوابٌ عن قدرة الخادم لا عن وجود
    // الحساب، فإظهاره لا يكشف شيئاً. وطمسه خلف الرسالة العامّة كان يدفع
    // المستخدم إلى خطوة إدخال رمزٍ لن يصل أبداً.
    if (response.statusCode == 503) {
      return (
        success: false,
        message: _tryMessage(response) ??
            'الاسترجاع بالبريد غير متاح حالياً — استخدم رقم هاتفك',
      );
    }
    // بقيّة الحالات تُوحَّد عن قصد: جوابٌ واحد لبريد مسجّل وغير مسجّل، فلا
    // يصلح هذا النموذج لمعرفة أي العناوين لها حسابات.
    final message = response.statusCode == 200
        ? _tryMessage(response) ?? 'إذا كان البريد مسجّلاً ستصلك رسالة برمز التحقق'
        : 'إذا كان البريد مسجّلاً ستصلك رسالة برمز التحقق';
    return (success: true, message: message);
  }

  Future<({bool success, String message})> confirmPasswordReset({
    required String email,
    required String code,
    required String newPassword,
    required String newPassword2,
  }) async {
    final response = await _client.post(
      '/auth/reset-password-confirm/',
      body: {
        'email': email,
        'code': code,
        'new_password': newPassword,
        'new_password2': newPassword2,
      },
      auth: false,
    );
    if (response.statusCode == 200) {
      return (success: true, message: 'تم تغيير كلمة المرور — يمكنك تسجيل الدخول الآن');
    }
    return (success: false, message: _extractError(response, 'رمز غير صحيح أو منتهي'));
  }

  String? _tryMessage(http.Response response) {
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return body['message'] as String?;
    } catch (_) {
      return null;
    }
  }

  /// Send FCM token to Django backend so server can push notifications to this device
  Future<void> updateFcmToken({
    required String accessToken,
    required String fcmToken,
  }) async {
    try {
      await _client.post('/users/update-fcm-token/', body: {'fcm_token': fcmToken});
    } catch (_) {
      // Non-critical — silently ignore failures
    }
  }

  /// Remove FCM token from backend on logout
  Future<void> removeFcmToken({required String accessToken}) async {
    try {
      await _client.post('/users/remove-fcm-token/');
    } catch (_) {
      // Non-critical
    }
  }

  /// Saves the categories picked on the (skippable) onboarding screen.
  /// Passing an empty list just clears them — this call is best-effort and
  /// never blocks the user from entering the app.
  Future<void> saveInterests({
    required String accessToken,
    required List<int> categoryIds,
  }) async {
    try {
      await _client.post(
        '/users/interests/',
        body: {'category_ids': categoryIds},
      );
    } catch (_) {
      // Non-critical — onboarding must never get stuck on a network error
    }
  }

  /// Permanently deletes (deactivates) the current user's account. The
  /// backend refuses with an explanatory message while a wallet balance or
  /// an open reservation/dispute still exists.
  Future<({bool success, String message, String? code})> deleteAccount({
    required String accessToken,
    Map<String, String> proof = const {},
  }) async {
    final response =
        await _client.post('/users/delete-account/', body: proof);
    if (response.statusCode == 200) {
      return (success: true, message: 'تم حذف الحساب بنجاح', code: null);
    }
    return (
      success: false,
      message: _extractError(response, 'تعذّر حذف الحساب'),
      code: _errorCode(response),
    );
  }

  /// Mint a Firebase Auth custom token for the current Django user, so the
  /// client can sign in to Firebase Auth with the same identity and talk to
  /// Firestore directly (realtime chat).
  Future<String?> getFirebaseToken({required String accessToken}) async {
    try {
      final response = await _client.post('/auth/firebase-token/');
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        return data['firebase_token'] as String?;
      }
      return null;
    } catch (_) {
      return null;
    }
  }
}
