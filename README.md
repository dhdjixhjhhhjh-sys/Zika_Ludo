# Zika Ludo — Flutter + Firebase

مشروع مستقل لتطبيق اجتماعي عربي باسم **Zika Ludo**. ليس لعبة لودو تقليدية.

## الموجود حاليًا
- واجهات Flutter أولية لتسجيل الدخول والغرف والمحفظة والملف الشخصي.
- تسجيل دخول Google والهاتف وFacebook عبر Firebase Authentication بعد إعداد مزودي الدخول.
- Cloud Functions لإنشاء ملف المستخدم والمحفظة بعد التسجيل، ومعالجة الهدايا خادميًا، واحتساب VIP والمستويات، وإدارة الحظر.
- صلاحية المالك تعتمد على Firebase Custom Claims (`superAdmin=true`) ولا تُمنح من واجهة العميل.
- وظيفة إرسال الهدايا تسمح للمالك بالإنفاق دون حدّ رصيد مخزّن، بينما يُخصم رصيد المستخدمين العاديين من السيرفر.
- قواعد Firestore وStorage كبداية لحماية الحقول الحساسة.

## مهم قبل الاستخدام
هذه **نسخة تأسيسية قيد التطوير وليست إصدارًا إنتاجيًا مكتملًا**. يلزم اختبار أمني ووظيفي وبناء APK فعلي قبل استقبال مستخدمين أو مدفوعات.

## البناء على GitHub Actions
1. ارفع محتويات هذا المجلد إلى مستودع GitHub جديد (الجذر يحتوي `pubspec.yaml`).
2. افتح Settings → Secrets and variables → Actions.
3. أضف Secret باسم `GOOGLE_SERVICES_JSON_BASE64`، وقيمته محتوى ملف `google-services.json` بعد تحويله إلى Base64. إذا لم تضفه قد ينجح بناء APK لكن Firebase لن يعمل داخل التطبيق.
4. افتح Actions وشغّل **Build Zika Ludo Android APK** أو ادفع تحديثًا إلى `main`.
5. نزّل APK من Artifacts بعد نجاح التشغيل.

## Firebase
راجع `OWNER_SETUP.md` لإعداد Authentication وFirestore وStorage ونشر Functions والقواعد. استخدم مشروع Firebase الخاص بـ Zika Ludo، ولا تضع مفاتيح Admin SDK أو كلمات مرور أو ملفات أسرار في GitHub.

## البناء محليًا
Flutter stable (Dart 3.3+): `flutter pub get` ثم `flutter analyze` ثم `flutter build apk --release`.

اسم العرض: **Zika Ludo**. معرّف Android الذي ينشئه Workflow: `com.zika.zika_ludo`.


## ربط الغرف والرسائل بـ Firebase

تم ربط:
- قائمة الغرف العامة بتحديثات Firestore المباشرة.
- قائمة الغرف الخاصة التي ينتمي إليها المستخدم.
- إنشاء الغرف وحفظ بياناتها في `rooms`.
- رسائل الغرفة في `rooms/{roomId}/messages` مع تحديث مباشر.
- التحقق من PIN الغرف الخاصة من خلال Cloud Function `joinPrivateRoom`، ثم إضافة المستخدم إلى `memberIds`.
- قواعد Firestore تمنع العميل من تعديل الأرصدة والصلاحيات، وتتحقق من هوية مرسل الرسالة.

بعد رفع التعديلات إلى مستودع GitHub، انشر قواعد وفهارس Firestore والدوال من مجلد المشروع باستخدام Firebase CLI:
```bash
firebase deploy --only firestore:rules,firestore:indexes,functions
```

تأكد أن تطبيق Android مسجل في مشروع Firebase نفسه وأن إعدادات Firebase الخاصة بالتطبيق موجودة في GitHub Secret `GOOGLE_SERVICES_JSON_BASE64` حسب قسم البناء أعلاه.

ملاحظة: ربط الغرف والرسائل فقط هو المنفذ هنا. واجهات المحفظة والهدايا والإدارة ما زالت تحتاج ربطًا منفصلًا ببيانات Firebase/Cloud Functions. الرسائل الخاصة تدعم النص والصور والرسائل الصوتية. لا توجد مكالمات خاصة في هذا الإصدار. الصوت الحي للغرف والصور/GIF داخل الغرف ما زالت خارج نطاق هذا الجزء.


## ربط المحفظة والهدايا

- رصيد المحفظة يُقرأ مباشرة من `wallets/{uid}` بتحديثات Firestore الحية، والعميل لا يملك صلاحية الكتابة على وثيقة الرصيد.
- إرسال الهدية من واجهة الغرفة يستدعي Cloud Function `sendGift`؛ القيم المسموحة من 10 إلى 100,000 عملة.
- الخصم من المرسل وإضافة 40% إلى محفظة المستلم وتحديث دعم الغرفة والمستويات وVIP وسجل الهدية تتم في معاملة Firestore واحدة.
- حساب المالك الذي يحمل Custom Claim باسم `superAdmin=true` يمكنه الإهداء دون خصم رصيد مخزّن. لا تمنح هذا الادعاء من التطبيق؛ راجع `OWNER_SETUP.md`.
- واجهة الإهداء الحالية تطلب Firebase UID للمستلم. يجب أن يكون حساب المستلم موجودًا، وفي الغرفة الخاصة يجب أن يكون الطرفان عضوين بها.
- سجل الهدايا المرسلة يُقرأ من `giftLedger` ويظهر في صفحة المحفظة.

انشر التحديثات بعد رفع المشروع: `firebase deploy --only firestore:rules,firestore:indexes,functions`.

## Gift interface
The room gift sheet provides a visual gift catalog, selects recipients from recent room participants, and previews the recipient 40% share. Deploy `getRoomGiftRecipients` together with `sendGift`.


### الهدايا والإطارات
- كتالوج من 25 هدية بقيم مختلفة من 10 إلى 100,000 عملة.
- معاينة متحركة للهدايا في شاشة الاختيار، وتظهر الهدية المرسلة داخل محادثة الغرفة بحركة بسيطة لجميع الأعضاء.
- يتم التحقق من معرف الهدية وقيمتها في Cloud Function قبل خصم الرصيد، وتسجيل الاسم والرمز ونوع الحركة في سجل الهدايا.
- 8 إطارات للصورة الشخصية (كلاسيكي، ذهبي، ملكي، ناري، جليدي، زمردي، قوس قزح، قلوب)، ويتم حفظ الاختيار عبر Cloud Function.
- يجب نشر Cloud Functions بعد التحديث حتى تعمل الهدايا والإطارات على Firebase الفعلي.


## Relationship rings (backend foundation)

The current backend tracks lifetime gift value sent from one user to another. A user can request one of four relationship rings after sending at least 50,000 coins in gifts to that exact recipient: `brotherhood`, `couple`, `best_friends`, or `loyalty`. The recipient must accept. Both users are then linked to the same server-created relationship record. Either participant can end the relationship, which clears the ring fields from both profiles. Wallet and relationship writes are server-only.

Callable functions: `requestRelationshipRing`, `respondRelationshipRing`, and `endRelationshipRing`. The Flutter store exposes matching methods. The relationship request/accept UI and visual ring assets still need to be added; these backend functions are not deployed automatically.

## Profile design status

The old selectable avatar-frame picker was removed from the profile screen to match the approved design. The screen now reserves separate cover and avatar areas and documents that the cover is user-selected. Actual gallery upload/change/delete and the full public profile, supporters, gifts, and ring display remain UI integration work.

## الرسائل الخاصة والرسائل الصوتية

- تمت إضافة تبويب «الخاص» لفتح محادثة فردية بين حسابين، مع رسائل نصية لحظية.
- الرسائل الصوتية تسجل بصيغة AAC داخل ملف M4A، بحد أقصى خمس دقائق، ثم ترفع إلى Firebase Storage وتظهر في المحادثة مع زر تشغيل.
- قواعد Firestore وStorage تقصر قراءة المحادثات وملفاتها على طرفي المحادثة فقط.
- عند إنشاء مجلد Android الأصلي، أضف صلاحية `android.permission.RECORD_AUDIO` إلى `android/app/src/main/AndroidManifest.xml`، واطلب الإذن وقت التشغيل (حزمة `record` تطلبه من النظام).
- بعد تعديل الاعتماديات شغّل `flutter pub get`، ثم اختبر التسجيل والرفع والتشغيل على جهاز Android فعلي، وانشر قواعد Firestore وStorage والفهارس.


## Private messaging additions (no calls)

- One-to-one private conversations with live Firestore message streams.
- Text messages, private image attachments, and AAC voice-note recording/playback (maximum five minutes).
- Server-maintained conversation previews and unread counters; opening a conversation marks it read.
- Sender-only message deletion with server-side media cleanup and a retained deleted-message marker.
- Online/last-seen presence with scheduled stale-presence cleanup.
- FCM device-token registration and push notifications for new private messages (text, image and voice note); tapping a notification opens the private tab.
- No private-call UI, signaling, call history, or Agora dependency is included.
- Android permissions for microphone and notifications are added by the GitHub Actions workflow when it generates the Android runner. The source archive does not include generated Android/iOS runner folders.


## New implementation work in this source package
- Added Agora room-token callable with Secret Manager-backed credentials. Configure `AGORA_APP_ID` and `AGORA_APP_CERTIFICATE` before enabling live room audio.
- Added server-validated room mic-count configuration (5/10/15/20), a 15-room-admin cap, and member mute/mic-lock controls.
- Added profile cover/avatar upload flow backed by Firebase Storage and a callable profile update.
- Added a server-priced shop catalog and transactional wallet purchase/inventory records.
- Added profile relationship request/accept/end controls for the four ring types.

These are source-code integrations, not a claim of successful deployment. Live Agora requires valid project credentials; Firebase deployment requires the owner's project access and configuration.

See `IMPLEMENTATION_STATUS.md` for the latest implementation additions, setup requirements, and validation blockers. The archive is source code, not a prebuilt APK or a deployed Firebase backend.
