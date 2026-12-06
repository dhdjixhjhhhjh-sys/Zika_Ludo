import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_facebook_auth/flutter_facebook_auth.dart';
import 'package:google_sign_in/google_sign_in.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, this.firebaseNotConfigured = false});
  final bool firebaseNotConfigured;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _phone = TextEditingController();
  final _code = TextEditingController();
  String? _verificationId;
  bool _busy = false;
  String? _message;

  @override
  void dispose() {
    _phone.dispose();
    _code.dispose();
    super.dispose();
  }

  void _showMessage(String value) {
    if (!mounted) return;
    setState(() => _message = value);
  }

  Future<void> _run(Future<void> Function() action) async {
    if (widget.firebaseNotConfigured) {
      _showMessage('تسجيل الحساب يحتاج إعداد Firebase أولاً. راجع ملف README.');
      return;
    }
    setState(() { _busy = true; _message = null; });
    try {
      await action();
    } on FirebaseAuthException catch (e) {
      _showMessage(_authError(e));
    } catch (e) {
      debugPrint('Zika Ludo sign-in error: $e');
      _showMessage('تعذر تسجيل الدخول: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _authError(FirebaseAuthException e) {
    switch (e.code) {
      case 'invalid-phone-number': return 'رقم الهاتف غير صحيح. استخدم مفتاح الدولة مثل +20.';
      case 'invalid-verification-code': return 'رمز التحقق غير صحيح.';
      case 'account-exists-with-different-credential': return 'هذا الرقم أو البريد مرتبط بطريقة دخول أخرى.';
      case 'too-many-requests': return 'محاولات كثيرة. حاول مرة أخرى لاحقًا.';
      case 'network-request-failed': return 'تحقق من اتصال الإنترنت.';
      case 'operation-not-allowed': return 'طريقة تسجيل الدخول غير مفعّلة في إعدادات Firebase Authentication.';
      case 'app-not-authorized': return 'هذا التطبيق غير مسجل أو غير معتمد لدى Firebase. راجع اسم الحزمة وبصمة SHA.';
      case 'invalid-credential': return 'بيانات الدخول غير صالحة. تحقق من إعداد مزود تسجيل الدخول.';
      case 'web-context-cancelled': return 'تم إلغاء تسجيل الدخول.';
      case 'captcha-check-failed': return 'تعذر التحقق من أمان رقم الهاتف. حاول مرة أخرى.';
      case 'quota-exceeded': return 'تم تجاوز حد رسائل التحقق. حاول لاحقًا.';
      default: return e.message ?? 'حدث خطأ أثناء تسجيل الحساب.';
    }
  }

  Future<void> _sendPhoneCode() => _run(() async {
    final phone = _phone.text.trim();
    if (!phone.startsWith('+') || phone.length < 8) {
      _showMessage('اكتب رقم الهاتف بمفتاح الدولة، مثال: +201xxxxxxxxx');
      return;
    }
    await FirebaseAuth.instance.verifyPhoneNumber(
      phoneNumber: phone,
      timeout: const Duration(seconds: 60),
      verificationCompleted: (credential) async {
        await FirebaseAuth.instance.signInWithCredential(credential);
      },
      verificationFailed: (error) => _showMessage(_authError(error)),
      codeSent: (verificationId, resendToken) {
        if (!mounted) return;
        setState(() {
          _verificationId = verificationId;
          _message = 'تم إرسال رمز التحقق برسالة SMS.';
        });
      },
      codeAutoRetrievalTimeout: (verificationId) {
        _verificationId = verificationId;
      },
    );
  });

  Future<void> _verifyPhoneCode() => _run(() async {
    if (_verificationId == null) {
      _showMessage('اطلب رمز التحقق أولاً.');
      return;
    }
    final credential = PhoneAuthProvider.credential(
      verificationId: _verificationId!,
      smsCode: _code.text.trim(),
    );
    await FirebaseAuth.instance.signInWithCredential(credential);
  });

  Future<void> _googleSignIn() => _run(() async {
    final account = await GoogleSignIn().signIn();
    if (account == null) return;
    final tokens = await account.authentication;
    final credential = GoogleAuthProvider.credential(
      accessToken: tokens.accessToken,
      idToken: tokens.idToken,
    );
    await FirebaseAuth.instance.signInWithCredential(credential);
  });

  Future<void> _facebookSignIn() => _run(() async {
    final result = await FacebookAuth.instance.login(permissions: ['email', 'public_profile']);
    if (result.status != LoginStatus.success || result.accessToken == null) {
      if (result.status != LoginStatus.cancelled) {
        _showMessage(result.message ?? 'تعذر تسجيل الدخول عبر Facebook.');
      }
      return;
    }
    final credential = FacebookAuthProvider.credential(result.accessToken!.tokenString);
    await FirebaseAuth.instance.signInWithCredential(credential);
  });

  @override
  Widget build(BuildContext context) {
    const gold = Color(0xFFFFC928);
    const deepPurple = Color(0xFF100526);
    final fieldBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(18),
      borderSide: const BorderSide(color: Color(0xFF7042A8)),
    );

    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF321064), deepPurple, Color(0xFF090416)],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 430),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SizedBox(height: 4),
                    Center(
                      child: SizedBox(
                        width: 270,
                        height: 270,
                        child: SvgPicture.asset(
                          'assets/zika_ludo_logo.svg',
                          fit: BoxFit.contain,
                        ),
                      ),
                    ),
                    const SizedBox(height: 2),
                    const Text(
                      'أهلاً بيك في Zika Ludo',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Color(0xFFFFD95B),
                        fontSize: 25,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'العب، اتكلم، واتواصل مع أصحابك',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Color(0xFFD8C8F4), fontSize: 14),
                    ),
                    const SizedBox(height: 26),
                    TextField(
                      controller: _phone,
                      keyboardType: TextInputType.phone,
                      textDirection: TextDirection.ltr,
                      style: const TextStyle(color: Colors.white),
                      decoration: InputDecoration(
                        labelText: 'رقم الهاتف مع مفتاح الدولة',
                        hintText: '+201xxxxxxxxx',
                        hintStyle: const TextStyle(color: Color(0xFF9C88B8)),
                        labelStyle: const TextStyle(color: Color(0xFFE5D9F7)),
                        prefixIcon: const Icon(Icons.phone_android, color: gold),
                        filled: true,
                        fillColor: const Color(0xFF211039),
                        border: fieldBorder,
                        enabledBorder: fieldBorder,
                        focusedBorder: fieldBorder.copyWith(
                          borderSide: const BorderSide(color: gold, width: 1.8),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [Color(0xFFFFE477), Color(0xFFFFB800), Color(0xFFE68A00)],
                        ),
                        borderRadius: BorderRadius.circular(18),
                        boxShadow: const [
                          BoxShadow(color: Color(0x66FFB800), blurRadius: 18, offset: Offset(0, 6)),
                        ],
                      ),
                      child: FilledButton.icon(
                        onPressed: _busy ? null : _sendPhoneCode,
                        icon: const Icon(Icons.sms_outlined),
                        label: const Text('إرسال رمز التحقق'),
                        style: FilledButton.styleFrom(
                          backgroundColor: Colors.transparent,
                          foregroundColor: const Color(0xFF321044),
                          disabledBackgroundColor: Colors.transparent,
                          disabledForegroundColor: const Color(0xFF6C5A39),
                          shadowColor: Colors.transparent,
                          minimumSize: const Size.fromHeight(54),
                          textStyle: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                        ),
                      ),
                    ),
                    if (_verificationId != null) ...[
                      const SizedBox(height: 14),
                      TextField(
                        controller: _code,
                        keyboardType: TextInputType.number,
                        textDirection: TextDirection.ltr,
                        style: const TextStyle(color: Colors.white),
                        decoration: InputDecoration(
                          labelText: 'رمز التحقق المرسل SMS',
                          labelStyle: const TextStyle(color: Color(0xFFE5D9F7)),
                          prefixIcon: const Icon(Icons.verified_user_outlined, color: gold),
                          filled: true,
                          fillColor: const Color(0xFF211039),
                          border: fieldBorder,
                          enabledBorder: fieldBorder,
                          focusedBorder: fieldBorder.copyWith(
                            borderSide: const BorderSide(color: gold, width: 1.8),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      FilledButton(
                        onPressed: _busy ? null : _verifyPhoneCode,
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFF7629C7),
                          foregroundColor: Colors.white,
                          minimumSize: const Size.fromHeight(52),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                        ),
                        child: const Text('تأكيد الرقم وإنشاء الحساب'),
                      ),
                    ],
                    const SizedBox(height: 22),
                    const Row(children: [
                      Expanded(child: Divider(color: Color(0xFF68458B))),
                      Padding(
                        padding: EdgeInsets.symmetric(horizontal: 14),
                        child: Text('أو تابع باستخدام', style: TextStyle(color: Color(0xFFBCA8D8))),
                      ),
                      Expanded(child: Divider(color: Color(0xFF68458B))),
                    ]),
                    const SizedBox(height: 16),
                    OutlinedButton.icon(
                      onPressed: _busy ? null : _googleSignIn,
                      icon: const Icon(Icons.g_mobiledata, size: 28, color: Colors.white),
                      label: const Text('المتابعة باستخدام Google'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: const BorderSide(color: Color(0xFF9874C2)),
                        backgroundColor: const Color(0xFF24113C),
                        minimumSize: const Size.fromHeight(52),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                      ),
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: _busy ? null : _facebookSignIn,
                      icon: const Icon(Icons.facebook, size: 24, color: Color(0xFF83B9FF)),
                      label: const Text('المتابعة باستخدام Facebook'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: const BorderSide(color: Color(0xFF9874C2)),
                        backgroundColor: const Color(0xFF24113C),
                        minimumSize: const Size.fromHeight(52),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                      ),
                    ),
                    if (_busy) ...[
                      const SizedBox(height: 18),
                      const Center(child: CircularProgressIndicator(color: gold)),
                    ],
                    if (_message != null) ...[
                      const SizedBox(height: 16),
                      Text(_message!, textAlign: TextAlign.center,
                        style: const TextStyle(color: Color(0xFFFFD95B))),
                    ],
                    if (widget.firebaseNotConfigured) ...[
                      const SizedBox(height: 20),
                      const Text(
                        'واجهة الدخول جاهزة، لكن يلزم إكمال إعداد Firebase وتفعيل طرق تسجيل الدخول لتعمل المصادقة.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Color(0xFFFFC46B), fontSize: 12),
                      ),
                    ],
                    const SizedBox(height: 22),
                    const Text(
                      'بالمتابعة، أنت توافق على شروط الاستخدام وسياسة الخصوصية.',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 11, color: Color(0xFF9D8AB6)),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}