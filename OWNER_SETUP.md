# إعداد Zika Ludo — خطوات المالك

## ما تم تجهيزه
- مشروع Flutter الأساسي مع إضافات Firebase Authentication / Firestore / Storage / Functions.
- قواعد Firestore وStorage مقفلة افتراضياً، ولا تسمح للعميل بتعديل الأرصدة أو VIP أو الصلاحيات.
- Cloud Functions لمعالجة الهدايا بمعاملة ذرية، احتساب VIP من إجمالي الدعم المرسل، ونقاط Level القابلة للتعديل، والحظر ومنح VIP والمكافأة كل ساعة.
- حساب المالك في بيانات العرض يبدأ Level 0 وVIP 0؛ هذا ليس إنشاء حساب مالك حقيقي ولا يمنح صلاحية إدارية.

## مطلوب مرة واحدة داخل حسابك
1. أنشئ مشروعاً في Firebase Console وأضف تطبيق Android بمعرّف الحزمة `com.zika.zika_ludo` (يمكن تغييره لاحقاً).
2. فعّل Authentication: Phone وGoogle وFacebook، وأكمل إعدادات Google/Meta ومفاتيح SHA.
3. أنشئ Firestore Database وStorage في المنطقة المناسبة.
4. ثبّت Node.js 20 وFirebase CLI، ثم من جذر المشروع نفّذ: `firebase login` ثم `firebase use --add` واختر مشروعك.
5. شغّل `flutter create .` لإنشاء مجلدات Android/iOS، وضع `google-services.json` في `android/app/` واتبع إعداد FlutterFire لإضافة `firebase_options.dart`.
6. نفّذ `flutterfire configure` ثم `flutter pub get`.
7. من `functions/`: `npm install` ثم `npm run build`.
8. انشر القواعد والوظائف: `firebase deploy --only firestore:rules,firestore:indexes,storage,functions`.
9. أنشئ حسابك عبر تسجيل الدخول أولاً، ثم امنح UID الخاص بك Custom Claim باسم `superAdmin=true` من بيئة موثوقة باستخدام Firebase Admin SDK. لا تضع مفتاح Admin SDK داخل التطبيق أو GitHub.
10. أنشئ مستند `users/{UID}` و`wallets/{UID}` لحسابك بقيم `isOwner:true`, `level:0`, `vipLevel:0`, `levelPoints:0`, `supportSpentCoins:0`, `isBanned:false`, ورصيد العملات المطلوب. لا تضع UID في الكود العام.
11. أنشئ `levelConfig/default` بالقيم `{ "thresholds": [0,1000,5000,15000,30000,60000,100000,200000], "ownerLevelPointsPerCoin": 1 }`. هذه قيم بداية قابلة للتعديل من لوحة المالك لاحقاً.
12. أنشئ `levelConfig/rewards` بالقيم `{ "coinsPerHour": 100, "maxAccrualHours": 24 }`. سقف 24 ساعة اختيار آمن مؤقت، ويمكن تغييره بعد قرارك.

## حدود النسخة الحالية
هذه حزمة مصدر وليست تطبيقاً منشوراً. لم يتم تشغيل Flutter analyzer أو بناء APK في بيئة الإنشاء لعدم توفر Flutter SDK، ولم يتم نشر Firebase لعدم توفر دخولك ومفاتيح مشروعك. تسجيل الدخول يحتاج إعدادات Firebase/Google/Meta. الغرف والرسائل الخاصة النصية والصور والرسائل الصوتية مربوطة بالكود في الأجزاء المذكورة في README، لكنها تحتاج اختباراً عملياً بعد إعداد مشروع Firebase. الصوت الحي داخل الغرف ما زال يحتاج مزوداً مثل LiveKit/Agora ومفاتيح خادم؛ لا توجد مكالمات خاصة في هذا الإصدار. لا تستخدم عملات مدفوعة أو معاملات مالية قبل مراجعة أمنية وقانونية.


## Private messaging, voice notes, notifications and presence

The private-message module now includes one-to-one text messages, image attachments, AAC voice notes (up to five minutes), unread counters, own-message deletion, online/last-seen presence and FCM push notifications. Private calls are intentionally not part of this version.

### Required Firebase setup

1. Enable Firebase Authentication providers used by the app, Firestore, Cloud Storage, Cloud Functions, and Firebase Cloud Messaging.
2. Deploy Firestore and Storage rules/indexes from this repository.
3. Install Functions dependencies and build them from `functions/` (`npm install`, then `npm run build`).
4. Deploy Cloud Functions after installing dependencies and building the Functions TypeScript source.
5. Add the Firebase-generated `google-services.json` to `android/app/` and `GoogleService-Info.plist` to the iOS Runner target. Enable FCM for both apps.
6. Ensure Android app permissions include `android.permission.RECORD_AUDIO`, `android.permission.INTERNET`, and `android.permission.POST_NOTIFICATIONS` (for Android 13+). Ensure iOS `Info.plist` includes `NSMicrophoneUsageDescription` and `NSPhotoLibraryUsageDescription`.
7. The current archive is a Flutter source package and does not include generated `android/` or `ios/` platform folders. Generate platform runners with `flutter create .` in a Flutter SDK environment before building a device APK or iOS app.

### What still requires external project configuration

- Firebase platform files and generated Android/iOS runners must be added by the project owner/build environment.
- Push delivery requires valid Firebase platform registration and device permission. Foreground notifications appear in-app; background delivery is handled by FCM.
- Voice recording and playback must be tested on a physical device after adding the Android/iOS microphone permission descriptions.


## Room voice (Agora)
1. Create an Agora project with an App ID and App Certificate. Never put the certificate in Flutter, GitHub source, or a chat message.
2. In the Firebase project, set secrets with `firebase functions:secrets:set AGORA_APP_ID` and `firebase functions:secrets:set AGORA_APP_CERTIFICATE`.
3. Deploy Functions, Firestore rules, and Storage rules using `firebase deploy --only functions,firestore:rules,storage`.
4. Add Android microphone permission (the GitHub workflow adds RECORD_AUDIO) and test on two physical devices.

## Firebase deployment prerequisites
- Install Firebase CLI and authenticate with an account that has deployment access.
- Run `firebase use --add` and select the intended project; this repository intentionally does not contain a project ID or service-account key.
- Configure Android `google-services.json` and iOS `GoogleService-Info.plist` from the Firebase console.
- Set the `GOOGLE_SERVICES_JSON_BASE64` GitHub Actions secret only for the Android build workflow.
- Grant the owner account its `superAdmin=true` custom claim using a trusted Admin SDK environment. Do not set this claim from the app.


## Completed source integrations in this package
- Agora SDK dependency and server-side room token endpoint; add Agora secrets before testing voice.
- Room presence count, mic choices (5/10/15/20), room admin add/remove (maximum 15), and owner/admin moderation endpoint.
- Shop purchase + inventory + activation endpoints. Purchases debit the Firestore wallet transactionally.
- Cover/avatar uploads use Storage under `profile-media/{uid}/...`; profile media URL is updated only by a callable.
- Profile gift summary callable aggregates duplicate gifts and top three supporters.
- Ring request/accept/end UI uses the existing relationship Cloud Functions.

## Required validation still outstanding
Run `npm ci && npm run build` in `functions`, then `flutter pub get`, `flutter analyze`, and `flutter build apk --release` in the repository root. Deploy only after setting the Firebase project and Agora secrets. This environment may not have access to the package registries or your Firebase project.
