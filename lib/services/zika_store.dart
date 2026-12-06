import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'dart:io';
import 'dart:typed_data';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import '../models/zika_models.dart';

/// Firebase-backed room and messaging data access for the signed-in account.
class ZikaStore {
  ZikaStore() {
    final authUser = FirebaseAuth.instance.currentUser;
    final initial = ZikaUser(
      id: authUser?.uid ?? '',
      name: authUser?.displayName ?? 'مستخدم جديد',
      coins: 0,
      level: 0,
    );
    users = [initial];
    currentUser = initial;
    rooms = [];
    messages = {};
  }

  /// Loads the signed-in user's server-owned profile and wallet.
  /// Call after FirebaseAuth has restored or established the session.
  Future<void> loadAuthenticatedUser() async {
    final authUser = _auth.currentUser;
    if (authUser == null) throw StateError('يجب تسجيل الدخول أولاً');
    final profileRef = _db.collection('users').doc(authUser.uid);
    final walletRef = _db.collection('wallets').doc(authUser.uid);
    // Auth onCreate provisions both documents asynchronously. Allow cold starts
    // enough time, and never continue with a half-created account.
    DocumentSnapshot<Map<String, dynamic>>? profileSnapshot;
    DocumentSnapshot<Map<String, dynamic>>? walletSnapshot;
    for (var attempt = 0; attempt < 10; attempt++) {
      final results = await Future.wait([profileRef.get(), walletRef.get()]);
      profileSnapshot = results[0];
      walletSnapshot = results[1];
      if (profileSnapshot.exists && walletSnapshot.exists) break;
      if (attempt < 9) {
        await Future.delayed(const Duration(seconds: 1));
      }
    }
    if (profileSnapshot == null ||
        walletSnapshot == null ||
        !profileSnapshot.exists ||
        !walletSnapshot.exists) {
      throw StateError(
        'لم يكتمل إنشاء ملف الحساب والمحفظة من Firebase. حاول تسجيل الدخول مرة أخرى.',
      );
    }
    final profile = profileSnapshot.data() ?? {};
    final wallet = walletSnapshot.data() ?? {};
    final token = await authUser.getIdTokenResult(true);
    final user = ZikaUser(
      id: authUser.uid,
      name: (profile['displayName'] ?? authUser.displayName ?? 'مستخدم').toString(),
      coins: (wallet['coins'] as num?)?.toInt() ?? 0,
      level: (profile['level'] as num?)?.toInt() ?? 0,
      vipLevel: (profile['vipLevel'] as num?)?.toInt() ?? 0,
      isOwner: token.claims?['superAdmin'] == true,
      isBanned: profile['isBanned'] == true,
    )..supportSpentCoins = (profile['supportSpentCoins'] as num?)?.toInt() ?? 0;
    currentUser = user;
    currentProfileFrame = (profile['profileFrame'] ?? 'none').toString();
    users = [user];
  }

  late List<ZikaUser> users;
  late ZikaUser currentUser;
  late List<ZikaRoom> rooms;
  late Map<String, List<ZikaMessage>> messages;
  final List<GiftRecord> gifts = [];
  final List<String> ledger = [];
  bool get isAdmin => currentUser.isOwner;
  String currentProfileFrame = 'none';

  ZikaRoom? createRoom(String name, {bool private = false, String pin = ''}) {
    final clean = name.trim();
    if (clean.isEmpty || clean.length > 100 || (private && !RegExp(r'^\d{6}$').hasMatch(pin))) return null;
    final room = ZikaRoom(id: 'r${DateTime.now().microsecondsSinceEpoch}', name: clean, ownerId: currentUser.id, isPrivate: private, pin: pin);
    rooms.insert(0, room);
    messages[room.id] = [];
    return room;
  }

  bool sendMessage(ZikaRoom room, String text) {
    if (text.trim().isEmpty || currentUser.isBanned) return false;
    messages.putIfAbsent(room.id, () => []).add(ZikaMessage(sender: currentUser.name, text: text.trim(), time: DateTime.now()));
    return true;
  }

  String? get currentUid => _auth.currentUser?.uid;

  final FirebaseFirestore _db = FirebaseFirestore.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;
  final FirebaseFunctions _functions = FirebaseFunctions.instanceFor(region: 'europe-west1');

  Stream<List<ZikaRoom>> watchPublicRooms() => _db.collection('rooms')
      .where('isPrivate', isEqualTo: false)
      .orderBy('updatedAt', descending: true)
      .limit(100)
      .snapshots()
      .map((snapshot) => snapshot.docs.map(ZikaRoom.fromFirestore).toList());

  Stream<List<ZikaRoom>> watchMyPrivateRooms() {
    final uid = _auth.currentUser?.uid;
    if (uid == null) return Stream.value(const <ZikaRoom>[]);
    return _db.collection('rooms')
        .where('isPrivate', isEqualTo: true)
        .where('memberIds', arrayContains: uid)
        .orderBy('updatedAt', descending: true)
        .limit(100)
        .snapshots()
        .map((snapshot) => snapshot.docs.map(ZikaRoom.fromFirestore).toList());
  }

  Stream<List<ZikaMessage>> watchMessages(String roomId) => _db
      .collection('rooms').doc(roomId).collection('messages')
      .orderBy('createdAt')
      .limitToLast(200)
      .snapshots()
      .map((snapshot) => snapshot.docs.map(ZikaMessage.fromFirestore).toList());

  Future<ZikaRoom> createRoomOnFirebase(String name, {bool private = false, String pin = ''}) async {
    final user = _auth.currentUser;
    if (user == null) throw StateError('يجب تسجيل الدخول أولاً');
    final clean = name.trim();
    if (clean.isEmpty || clean.length > 100 || (private && !RegExp(r'^\d{6}$').hasMatch(pin))) {
      throw ArgumentError('تأكد من اسم الغرفة ورمز الدخول المكون من 6 أرقام');
    }
    final result=await _functions.httpsCallable('createRoom').call({'title':clean,'isPrivate':private,'pin':private?pin:null});
    final roomId=(result.data as Map)['roomId'] as String;
    return ZikaRoom(id: roomId, name: clean, ownerId: user.uid, isPrivate: private);
  }

  Future<bool> joinPrivateRoom(String roomId, String pin) async {
    try {
      final callable = _functions.httpsCallable('joinPrivateRoom');
      final result = await callable.call({'roomId': roomId, 'pin': pin});
      return result.data is Map && result.data['ok'] == true;
    } on FirebaseFunctionsException {
      return false;
    }
  }

  Future<void> sendMessageToFirebase(ZikaRoom room, String text) async {
    final user = _auth.currentUser;
    final clean = text.trim();
    if (user == null) throw StateError('يجب تسجيل الدخول أولاً');
    if (clean.isEmpty) return;
    if (clean.length > 4000) throw ArgumentError('الرسالة أطول من الحد المسموح');
    final profile = await _db.collection('users').doc(user.uid).get();
    if (profile.data()?['isBanned'] == true) throw StateError('هذا الحساب موقوف');
    final activeItems = Map<String, dynamic>.from((profile.data()?['activeShopItems'] as Map?) ?? const {});
    await _db.collection('rooms').doc(room.id).collection('messages').add({
      'senderId': user.uid,
      'senderName': (profile.data()?['displayName'] ?? user.displayName ?? 'مستخدم').toString(),
      'text': clean,
      'type': 'text',
      'cosmetics': activeItems,
      'createdAt': FieldValue.serverTimestamp(),
    });
  }

  /// Admin-only live user directory; Firestore rules enforce the owner claim.
  Stream<List<ZikaUser>> watchAdminUsers() => _db.collection('users')
      .orderBy('createdAt', descending: true).limit(100).snapshots()
      .map((snapshot) => snapshot.docs.map((doc) {
        final data = doc.data();
        return ZikaUser(
          id: doc.id,
          name: (data['displayName'] ?? 'مستخدم').toString(),
          coins: 0,
          level: (data['level'] as num?)?.toInt() ?? 0,
          vipLevel: (data['vipLevel'] as num?)?.toInt() ?? 0,
          isOwner: data['isOwner'] == true,
          isBanned: data['isBanned'] == true,
        );
      }).toList());

  Future<void> renameUserOnFirebase(String targetUid, String newName) async {
    final callable = _functions.httpsCallable('renameUser');
    await callable.call({'targetUid': targetUid, 'newName': newName.trim()});
  }

  Future<void> setUserBanOnFirebase(String targetUid, bool banned) async {
    final callable = _functions.httpsCallable('setUserBan');
    await callable.call({'targetUid': targetUid, 'banned': banned});
  }

  /// Live wallet balance; the server remains the only writer.
  Stream<int> watchWallet() {
    final uid = _auth.currentUser?.uid;
    if (uid == null) return Stream.value(0);
    return _db.collection('wallets').doc(uid).snapshots().map(
      (doc) => (doc.data()?['coins'] as num?)?.toInt() ?? 0,
    );
  }

  /// Gift history for the signed-in sender, newest first.
  Stream<List<Map<String, dynamic>>> watchMyGiftLedger() {
    final uid = _auth.currentUser?.uid;
    if (uid == null) return Stream.value(const <Map<String, dynamic>>[]);
    return _db.collection('giftLedger')
        .where('fromUid', isEqualTo: uid)
        .orderBy('createdAt', descending: true)
        .limit(50)
        .snapshots()
        .map((snapshot) => snapshot.docs.map((doc) => doc.data()).toList());
  }

  /// Loads safe recipient labels for people active in this room.
  Future<List<Map<String, String>>> getRoomGiftRecipients(String roomId) async {
    final callable = _functions.httpsCallable('getRoomGiftRecipients');
    final result = await callable.call({'roomId': roomId});
    final data = Map<String, dynamic>.from(result.data as Map);
    final raw = (data['recipients'] as List? ?? const []);
    return raw.whereType<Map>().map((item) => {
      'uid': (item['uid'] ?? '').toString(),
      'displayName': (item['displayName'] ?? 'مستخدم').toString(),
    }).where((item) => item['uid']!.isNotEmpty).toList();
  }

  /// Calls the trusted Cloud Function; never edits balances on the device.
  Future<Map<String, dynamic>> sendGiftOnFirebase({
    required ZikaRoom room,
    required String recipientUid,
    required int amount,
    required String giftId,
  }) async {
    if (recipientUid.trim().isEmpty) throw ArgumentError('أدخل معرف المستلم');
    if (amount < 10 || amount > 100000) {
      throw ArgumentError('قيمة الهدية من 10 إلى 100,000 عملة');
    }
    final callable = _functions.httpsCallable('sendGift');
    final result = await callable.call({
      'roomId': room.id,
      'toUid': recipientUid.trim(),
      'amount': amount,
      'giftId': giftId,
    });
    if (result.data is! Map) throw StateError('استجابة غير متوقعة من الخادم');
    return Map<String, dynamic>.from(result.data as Map);
  }

  Future<Map<String, dynamic>> requestRelationshipRing({required String toUid, required String ringType}) async {
    const allowed = {'brotherhood', 'couple', 'best_friends', 'loyalty'};
    if (!allowed.contains(ringType)) throw ArgumentError('نوع الخاتم غير صحيح');
    final result = await _functions.httpsCallable('requestRelationshipRing').call({'toUid': toUid, 'ringType': ringType});
    return Map<String, dynamic>.from(result.data as Map);
  }

  Future<Map<String, dynamic>> respondRelationshipRing({required String requestId, required bool accept}) async {
    final result = await _functions.httpsCallable('respondRelationshipRing').call({'requestId': requestId, 'accept': accept});
    return Map<String, dynamic>.from(result.data as Map);
  }

  Future<void> endRelationshipRing(String relationshipId) async {
    await _functions.httpsCallable('endRelationshipRing').call({'relationshipId': relationshipId});
  }


  Future<void> registerPrivateDeviceToken(String token) async {
    if (token.isEmpty) return;
    await _functions.httpsCallable('registerPrivateDeviceToken').call({'token': token});
  }

  Future<void> setPrivatePresence(bool online) async {
    if (_auth.currentUser == null) return;
    await _functions.httpsCallable('setPrivatePresence').call({'online': online});
  }

  Future<void> markPrivateConversationRead(String conversationId) async {
    await _functions.httpsCallable('markPrivateConversationRead').call({'conversationId': conversationId});
  }

  // ---------------- Private conversations and voice notes ----------------
  String _conversationId(String a, String b) {
    final ids = [a, b]..sort();
    return '${ids[0]}__${ids[1]}';
  }

  Stream<List<Map<String, dynamic>>> watchPrivateContacts() {
    final uid = _auth.currentUser?.uid;
    if (uid == null) return Stream.value(const <Map<String, dynamic>>[]);
    return _db.collection('users').orderBy('displayName').limit(200).snapshots().map(
      (snap) => snap.docs.where((doc) => doc.id != uid).map((doc) => {
        'uid': doc.id,
        'displayName': (doc.data()['displayName'] ?? 'مستخدم').toString(),
        'photoUrl': (doc.data()['photoUrl'] ?? '').toString(),
        'isOnline': doc.data()['isOnline'] == true,
        'lastSeenAt': doc.data()['lastSeenAt'],
      }).toList(),
    );
  }

  Stream<List<Map<String, dynamic>>> watchPrivateConversations() {
    final uid = _auth.currentUser?.uid;
    if (uid == null) return Stream.value(const <Map<String, dynamic>>[]);
    return _db.collection('conversations').where('participantIds', arrayContains: uid)
      .orderBy('updatedAt', descending: true).limit(100).snapshots().map(
        (snap) => snap.docs.map((doc) => {'id': doc.id, ...doc.data()}).toList(),
      );
  }

  Future<String> openPrivateConversation(String otherUid) async {
    final uid = _auth.currentUser?.uid;
    if (uid == null) throw StateError('يجب تسجيل الدخول أولاً');
    if (otherUid.isEmpty || otherUid == uid) throw ArgumentError('لا يمكن بدء محادثة مع نفسك');
    final target = await _db.collection('users').doc(otherUid).get();
    if (!target.exists || target.data()?['isBanned'] == true) throw StateError('هذا المستخدم غير متاح للمحادثة');
    final id = _conversationId(uid, otherUid);
    final ref = _db.collection('conversations').doc(id);
    await _db.runTransaction((tx) async {
      final snap = await tx.get(ref);
      if (!snap.exists) {
        tx.set(ref, {
          'participantIds': [uid, otherUid],
          'createdAt': FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
          'lastMessage': '',
          'lastMessageType': 'text',
          'lastSenderUid': '',
          'lastMessageAt': null,
          'unreadCounts': {uid: 0, otherUid: 0},
        });
      }
    });
    return id;
  }

  Stream<List<Map<String, dynamic>>> watchPrivateMessages(String conversationId) =>
    _db.collection('conversations').doc(conversationId).collection('messages')
      .orderBy('createdAt').limitToLast(300).snapshots().map(
        (snap) => snap.docs.map((doc) => {'id': doc.id, ...doc.data()}).toList(),
      );

  Future<void> sendPrivateText(String conversationId, String text) async {
    final uid = _auth.currentUser?.uid;
    final clean = text.trim();
    if (uid == null) throw StateError('يجب تسجيل الدخول أولاً');
    if (clean.isEmpty) return;
    if (clean.length > 4000) throw ArgumentError('الرسالة أطول من الحد المسموح');
    final convo = _db.collection('conversations').doc(conversationId);
    final userRef = _db.collection('users').doc(uid);
    await _db.runTransaction((tx) async {
      final snap = await tx.get(convo);
      final userSnap = await tx.get(userRef);
      final ids = List<String>.from(snap.data()?['participantIds'] ?? const []);
      if (!snap.exists || !ids.contains(uid) || ids.length != 2 || !userSnap.exists || userSnap.data()?['isBanned'] == true) {
        throw StateError('المحادثة غير متاحة لك');
      }
      final cosmetics = Map<String, dynamic>.from((userSnap.data()?['activeShopItems'] as Map?) ?? const {});
      final msg = convo.collection('messages').doc();
      tx.set(msg, {'senderUid': uid, 'type': 'text', 'text': clean,
        'cosmetics': cosmetics, 'createdAt': FieldValue.serverTimestamp()});
    });
  }

  Future<String> recordVoiceNote() async {
    final dir = await getTemporaryDirectory();
    return '${dir.path}/zika_voice_${DateTime.now().microsecondsSinceEpoch}.m4a';
  }

  Future<void> sendPrivateVoice(String conversationId, String localPath,
      {required int durationMs}) async {
    final uid = _auth.currentUser?.uid;
    if (uid == null) throw StateError('يجب تسجيل الدخول أولاً');
    if (durationMs < 500 || durationMs > 300000) throw ArgumentError('مدة الرسالة الصوتية يجب ألا تتجاوز 5 دقائق');
    final convo = _db.collection('conversations').doc(conversationId);
    final convoSnap = await convo.get();
    final ids = List<String>.from(convoSnap.data()?['participantIds'] ?? const []);
    if (!convoSnap.exists || !ids.contains(uid) || ids.length != 2) {
      throw StateError('المحادثة غير متاحة لك');
    }
    final file = File(localPath);
    if (!await file.exists()) throw StateError('ملف التسجيل غير موجود');
    if (await file.length() >= 10 * 1024 * 1024) throw StateError('حجم التسجيل أكبر من المسموح');
    final userSnap = await _db.collection('users').doc(uid).get();
    final cosmetics = Map<String,dynamic>.from((userSnap.data()?['activeShopItems'] as Map?) ?? const {});
    final msg = convo.collection('messages').doc();
    final storageRef = FirebaseStorage.instance.ref('dm-audio/$conversationId/$uid/${msg.id}.m4a');
    try {
      await storageRef.putFile(file, SettableMetadata(contentType: 'audio/mp4'));
      await msg.set({'senderUid': uid, 'type': 'audio', 'audioPath': storageRef.fullPath,
        'durationMs': durationMs, 'cosmetics': cosmetics, 'createdAt': FieldValue.serverTimestamp()});
    } catch (_) {
      await storageRef.delete().catchError((_) {});
      rethrow;
    }
    try { await file.delete(); } catch (_) { /* Temporary-file cleanup must not invalidate a sent message. */ }
  }

  Future<void> deletePrivateMessage(String conversationId, String messageId) async {
    await _functions.httpsCallable('deletePrivateMessage').call({
      'conversationId': conversationId, 'messageId': messageId,
    });
  }

  Future<void> sendPrivateImage(String conversationId, String localPath) async {
    final uid = _auth.currentUser?.uid;
    if (uid == null) throw StateError('يجب تسجيل الدخول أولاً');
    final convo = _db.collection('conversations').doc(conversationId);
    final convoSnap = await convo.get();
    final ids = List<String>.from(convoSnap.data()?['participantIds'] ?? const []);
    if (!convoSnap.exists || !ids.contains(uid) || ids.length != 2) {
      throw StateError('المحادثة غير متاحة لك');
    }
    final file = File(localPath);
    if (!await file.exists()) throw StateError('الصورة غير موجودة');
    if (await file.length() >= 8 * 1024 * 1024) throw StateError('حجم الصورة أكبر من 8 ميجابايت');
    final userSnap = await _db.collection('users').doc(uid).get();
    final cosmetics = Map<String,dynamic>.from((userSnap.data()?['activeShopItems'] as Map?) ?? const {});
    final msg = convo.collection('messages').doc();
    final storageRef = FirebaseStorage.instance.ref('dm-media/$conversationId/$uid/${msg.id}.jpg');
    try {
      await storageRef.putFile(file, SettableMetadata(contentType: 'image/jpeg'));
      await msg.set({'senderUid': uid, 'type': 'image', 'mediaPath': storageRef.fullPath,
        'cosmetics': cosmetics, 'createdAt': FieldValue.serverTimestamp()});
    } catch (_) {
      await storageRef.delete().catchError((_) {});
      rethrow;
    }
  }

  Future<Uint8List?> getPrivateMediaBytes(String storagePath) async {
    if (!(storagePath.startsWith('dm-audio/') || storagePath.startsWith('dm-media/'))) {
      throw ArgumentError('مسار الملف غير صحيح');
    }
    return FirebaseStorage.instance.ref(storagePath).getData(8 * 1024 * 1024);
  }

  Future<String> downloadPrivateMedia(String storagePath) async {
    if (!(storagePath.startsWith('dm-audio/') || storagePath.startsWith('dm-media/'))) {
      throw ArgumentError('مسار الملف غير صحيح');
    }
    final dir = await getTemporaryDirectory();
    final extension = storagePath.startsWith('dm-audio/') ? 'm4a' : 'jpg';
    final local = File('${dir.path}/zika_media_${DateTime.now().microsecondsSinceEpoch}.$extension');
    await FirebaseStorage.instance.ref(storagePath).writeToFile(local);
    return local.path;
  }



  Future<void> joinRoomOnFirebase(String roomId) async => _functions.httpsCallable('joinRoom').call({'roomId':roomId});
  Future<void> heartbeatRoom(String roomId) async => _functions.httpsCallable('heartbeatRoom').call({'roomId':roomId});
  Future<void> leaveRoomOnFirebase(String roomId) async => _functions.httpsCallable('leaveRoom').call({'roomId':roomId});
  Stream<int> watchRoomOnlineCount(String roomId)=>_db.collection('rooms').doc(roomId).collection('presence').snapshots().map((s)=>s.size);
  Future<Map<String,dynamic>> getMyProfileGiftSummary() async {final result=await _functions.httpsCallable('getMyProfileGiftSummary').call();return Map<String,dynamic>.from(result.data as Map);}
  Future<Map<String,dynamic>> getPublicProfile(String targetUid) async {final result=await _functions.httpsCallable('getPublicProfile').call({'targetUid':targetUid});return Map<String,dynamic>.from(result.data as Map);}

  Future<String> uploadProfileImage(XFile picked, {required bool cover}) async {
    final uid = _auth.currentUser?.uid;
    if (uid == null) throw StateError('يجب تسجيل الدخول أولاً');
    final kind = cover ? 'cover' : 'avatar';
    final path = 'profile-media/$uid/$kind.jpg';
    final ref = FirebaseStorage.instance.ref(path);
    await ref.putFile(File(picked.path), SettableMetadata(contentType: 'image/jpeg'));
    await _functions.httpsCallable('updateProfileMedia').call({'kind':kind,'path':path});
    return ref.getDownloadURL();
  }

  Future<void> claimRoomMic(String roomId) async => _functions.httpsCallable('claimRoomMic').call({'roomId':roomId});
  Future<void> releaseRoomMic(String roomId) async => _functions.httpsCallable('releaseRoomMic').call({'roomId':roomId});
  Future<Map<String,dynamic>> getRoomRtcToken(String roomId) async {
    final result=await _functions.httpsCallable('getRoomRtcToken').call({'roomId':roomId});
    return Map<String,dynamic>.from(result.data as Map);
  }
  Future<void> configureRoom(String roomId,int micCount) async => _functions.httpsCallable('configureRoom').call({'roomId':roomId,'micCount':micCount});
  Future<void> setRoomAdmin(String roomId,String targetUid,bool makeAdmin) async => _functions.httpsCallable('setRoomAdmin').call({'roomId':roomId,'targetUid':targetUid,'makeAdmin':makeAdmin});
  Future<void> setRoomMemberControls(String roomId,String targetUid,{bool? muted,bool? micLocked}) async => _functions.httpsCallable('setRoomMemberControls').call({'roomId':roomId,'targetUid':targetUid,'muted':muted,'micLocked':micLocked});
  Future<void> purchaseShopItem(String itemId) async => _functions.httpsCallable('purchaseShopItem').call({'itemId':itemId});
  Future<void> setShopPrice(String itemId,int price) async => _functions.httpsCallable('setShopPrice').call({'itemId':itemId,'price':price});
  Future<void> activateShopItem(String itemId) async => _functions.httpsCallable('activateShopItem').call({'itemId':itemId});
  Stream<String> watchActiveRoomBackground(){final uid=_auth.currentUser?.uid;if(uid==null)return Stream.value('free_classic');return _db.collection('users').doc(uid).snapshots().map((d){final active=(d.data()?['activeShopItems'] as Map?)??const {};return (active['roomBackground']??'free_classic').toString();});}
  Future<Map<String,dynamic>> getMyActiveShopItems() async {final uid=_auth.currentUser?.uid;if(uid==null)return const {};final doc=await _db.collection('users').doc(uid).get();return Map<String,dynamic>.from((doc.data()?['activeShopItems'] as Map?)??const {});}
  Stream<Map<String,dynamic>> watchMyActiveShopItems(){final uid=_auth.currentUser?.uid;if(uid==null)return Stream.value(const {});return _db.collection('users').doc(uid).snapshots().map((d)=>Map<String,dynamic>.from((d.data()?['activeShopItems'] as Map?)??const {}));}
  Stream<bool> watchRoomMicControl(String roomId){final uid=_auth.currentUser?.uid;if(uid==null)return Stream.value(false);return _db.collection('rooms').doc(roomId).snapshots().map((d){final controls=(d.data()?['memberControls'] as Map?)??const {};final mine=(controls[uid] as Map?)??const {};return mine['micLocked']==true||mine['muted']==true;});}
  Stream<List<Map<String,dynamic>>> watchInventory() {
    final uid=_auth.currentUser?.uid; if(uid==null) return Stream.value(const []);
    return _db.collection('users').doc(uid).collection('inventory').snapshots().map((s)=>s.docs.map((d)=>{'id':d.id,...d.data()}).toList());
  }
  Stream<List<Map<String,dynamic>>> watchIncomingRingRequests() {
    final uid=_auth.currentUser?.uid; if(uid==null) return Stream.value(const []);
    return _db.collection('relationshipRequests').where('toUid',isEqualTo:uid).where('status',isEqualTo:'pending').snapshots().map((s)=>s.docs.map((d)=>{'id':d.id,...d.data()}).toList());
  }
  Stream<List<Map<String,dynamic>>> watchMyRelationships() {
    final uid=_auth.currentUser?.uid; if(uid==null) return Stream.value(const []);
    return _db.collection('relationships').where('userIds',arrayContains:uid).where('active',isEqualTo:true).snapshots().map((s)=>s.docs.map((d)=>{'id':d.id,...d.data()}).toList());
  }
  Future<List<Map<String,dynamic>>> getMyProfileMedia() async {
    final uid=_auth.currentUser?.uid; if(uid==null) return const [];
    final d=(await _db.collection('users').doc(uid).get()).data()??{};
    return [{'photoUrl':d['photoUrl'],'coverUrl':d['coverUrl']}];
  }

  int roomOwnerPercent(int level) {
    if (level >= 100) return 15;
    if (level >= 90) return 13;
    if (level >= 80) return 12;
    if (level >= 70) return 11;
    if (level >= 60) return 10;
    if (level >= 50) return 9;
    if (level >= 40) return 8;
    if (level >= 30) return 7;
    if (level >= 20) return 6;
    if (level >= 10) return 5;
    return 4;
  }


  bool renameUser(ZikaUser user, String newName) {
    if (!isAdmin || newName.trim().isEmpty || newName.trim().length > 50) return false;
    user.name = newName.trim();
    return true;
  }

  void setBanned(ZikaUser user, bool banned) {
    if (isAdmin && !user.isOwner) user.isBanned = banned;
  }

  ZikaUser? userById(String id) => users.where((u) => u.id == id).firstOrNull;
}

extension FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
