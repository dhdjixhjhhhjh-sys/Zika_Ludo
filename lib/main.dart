
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'models/zika_models.dart';
import 'screens/login_screen.dart';
import 'screens/zika_home.dart';
import 'services/zika_store.dart';

final GlobalKey<NavigatorState> zikaNavigatorKey = GlobalKey<NavigatorState>();

@pragma('vm:entry-point')
Future<void> zikaFirebaseMessagingBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp();
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  var firebaseReady = false;
  try {
    await Firebase.initializeApp();
    firebaseReady = true;
  } catch (error) {
    debugPrint('Firebase is not configured yet: $error');
  }
  if (firebaseReady) {
    FirebaseMessaging.onBackgroundMessage(zikaFirebaseMessagingBackgroundHandler);
    FirebaseMessaging.onMessage.listen((message) {
      final context = zikaNavigatorKey.currentContext;
      if (context == null) return;
      final title = message.notification?.title ?? 'Zika Ludo';
      final body = message.notification?.body ?? 'لديك إشعار جديد';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$title: $body')),
      );
    });
  }
  runApp(ZikaApp(firebaseReady: firebaseReady));
}

class ZikaApp extends StatefulWidget {
  const ZikaApp({super.key, required this.firebaseReady});
  final bool firebaseReady;

  @override
  State<ZikaApp> createState() => _ZikaAppState();
}

class _ZikaAppState extends State<ZikaApp> {
  late final ZikaStore store = ZikaStore();

  @override
  Widget build(BuildContext context) => MaterialApp(
        navigatorKey: zikaNavigatorKey,
        debugShowCheckedModeBanner: false,
        title: 'Zika Ludo',
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xFF7C3AED),
            brightness: Brightness.dark,
          ),
          scaffoldBackgroundColor: const Color(0xFF100D1B),
          useMaterial3: true,
        ),
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: widget.firebaseReady
              ? StreamBuilder<User?>(
                  stream: FirebaseAuth.instance.authStateChanges(),
                  builder: (context, snapshot) {
                    if (snapshot.connectionState == ConnectionState.waiting) {
                      return const _LoadingScreen();
                    }
                    if (snapshot.data == null) return const LoginScreen();
                    return ZikaHome(
                      store: store,
                      onChanged: () => setState(() {}),
                    );
                  },
                )
              : const LoginScreen(firebaseNotConfigured: true),
        ),
      );
}

class _LoadingScreen extends StatelessWidget {
  const _LoadingScreen();

  @override
  Widget build(BuildContext context) => const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
}
