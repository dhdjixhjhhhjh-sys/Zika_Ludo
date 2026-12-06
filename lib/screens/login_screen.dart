import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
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
      _showMessage('تعذر تسجيل الدخول. تأكد من الإعدادات والاتصال بالإنترنت.');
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
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 430),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 22),
                  const CircleAvatar(
                    radius: 42,
                    backgroundColor: Color(0xFF7C3AED),
                    child: Icon(Icons.forum_rounded, size: 42, color: Colors.white),
                  ),
                  const SizedBox(height: 18),
                  const Text('Zika Ludo', textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 34, fontWeight: FontWeight.w900, letterSpacing: 2)),
                  const SizedBox(height: 8),
                  Text('أنشئ حسابك وابدأ التواصل', textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white.withValues(alpha: .7))),
                  const SizedBox(height: 30),
                  TextField(
                    controller: _phone,
                    keyboardType: TextInputType.phone,
                    textDirection: TextDirection.ltr,
                    decoration: const InputDecoration(
                      labelText: 'رقم الهاتف مع مفتاح الدولة',
                      hintText: '+201xxxxxxxxx',
                      prefixIcon: Icon(Icons.phone_android),
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    onPressed: _busy ? null : _sendPhoneCode,
                    icon: const Icon(Icons.sms_outlined),
                    label: const Text('إرسال رمز التحقق'),
                  ),
                  if (_verificationId != null) ...[
                    const SizedBox(height: 12),
                    TextField(
                      controller: _code,
                      keyboardType: TextInputType.number,
                      textDirection: TextDirection.ltr,
                      decoration: const InputDecoration(
                        labelText: 'رمز التحقق المرسل SMS',
                        prefixIcon: Icon(Icons.verified_user_outlined),
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 8),
                    FilledButton(
                      onPressed: _busy ? null : _verifyPhoneCode,
                      child: const Text('تأكيد الرقم وإنشاء الحساب'),
                    ),
                  ],
                  const SizedBox(height: 22),
                  const Row(children: [Expanded(child: Divider()), Padding(
                    padding: EdgeInsets.symmetric(horizontal: 12), child: Text('أو'),
                  ), Expanded(child: Divider())]),
                  const SizedBox(height: 16),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _googleSignIn,
                    icon: const Icon(Icons.g_mobiledata, size: 28),
                    label: const Text('المتابعة باستخدام Google'),
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _facebookSignIn,
                    icon: const Icon(Icons.facebook, size: 24),
                    label: const Text('المتابعة باستخدام Facebook'),
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                  ),
                  if (_busy) ...[
                    const SizedBox(height: 18),
                    const Center(child: CircularProgressIndicator()),
                  ],
                  if (_message != null) ...[
                    const SizedBox(height: 16),
                    Text(_message!, textAlign: TextAlign.center,
                      style: const TextStyle(color: Color(0xFFC4B5FD))),
                  ],
                  if (widget.firebaseNotConfigured) ...[
                    const SizedBox(height: 20),
                    const Text('هذه الواجهة جاهزة، لكن يلزم ربط مشروع Firebase وتفعيل مزودي Phone وGoogle وFacebook قبل أن تعمل المصادقة الحقيقية.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.orangeAccent, fontSize: 12)),
                  ],
                  const SizedBox(height: 24),
                  Text('بالمتابعة، أنت توافق على شروط الاستخدام وسياسة الخصوصية.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 11, color: Colors.white.withValues(alpha: .5))),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
