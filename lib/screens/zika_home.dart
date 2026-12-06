import 'dart:async';
import 'package:flutter/material.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:image_picker/image_picker.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'dart:io';
import 'package:agora_rtc_engine/agora_rtc_engine.dart';
import 'package:permission_handler/permission_handler.dart';
import '../models/zika_models.dart';
import '../services/zika_store.dart';
import 'private_messages_screen.dart';
import 'other_user_profile_screen.dart';

class ZikaHome extends StatefulWidget {
  const ZikaHome({super.key, required this.store, required this.onChanged});
  final ZikaStore store;
  final VoidCallback onChanged;
  @override
  State<ZikaHome> createState() => _ZikaHomeState();
}

class _ZikaHomeState extends State<ZikaHome> with WidgetsBindingObserver {
  int tab = 0;
  ZikaStore get s => widget.store;
  StreamSubscription<String>? _tokenSubscription;
  StreamSubscription<RemoteMessage>? _messageOpenedSubscription;
  Timer? _presenceHeartbeat;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadSignedInUser();
  }

  Future<void> _configurePrivateServices() async {
    final messaging = FirebaseMessaging.instance;
    _messageOpenedSubscription = FirebaseMessaging.onMessageOpenedApp.listen((message) {
      if (message.data['type'] == 'private_message' && mounted) setState(() => tab = 1);
    });
    try {
      final initialMessage = await messaging.getInitialMessage();
      if (initialMessage != null && initialMessage.data['type'] == 'private_message' && mounted) {
        setState(() => tab = 1);
      }
    } catch (e) {
      debugPrint('Notification launch handling: $e');
    }
    try {
      await s.setPrivatePresence(true);
      _startPresenceHeartbeat();
    } catch (e) {
      debugPrint('Presence setup: $e');
    }
    try {
      await messaging.requestPermission(alert: true, badge: true, sound: true);
      final token = await messaging.getToken();
      if (token != null) await s.registerPrivateDeviceToken(token);
      _tokenSubscription = messaging.onTokenRefresh.listen((value) {
        s.registerPrivateDeviceToken(value).catchError((e) => debugPrint('Token refresh: $e'));
      });
    } catch (e) {
      debugPrint('Push notification setup: $e');
    }
  }

  void _startPresenceHeartbeat() {
    _presenceHeartbeat?.cancel();
    _presenceHeartbeat = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) s.setPrivatePresence(true).catchError((e) => debugPrint('Presence heartbeat: $e'));
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    if (resumed) {
      s.setPrivatePresence(true).catchError((e) => debugPrint('Presence update: $e'));
      _startPresenceHeartbeat();
    } else {
      _presenceHeartbeat?.cancel();
      _presenceHeartbeat = null;
      s.setPrivatePresence(false).catchError((e) => debugPrint('Presence update: $e'));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tokenSubscription?.cancel();
    _messageOpenedSubscription?.cancel();
    _presenceHeartbeat?.cancel();
    s.setPrivatePresence(false).catchError((e) => debugPrint('Presence shutdown: $e'));
    super.dispose();
  }

  Future<void> _loadSignedInUser() async {
    try {
      await s.loadAuthenticatedUser();
      await _configurePrivateServices();
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر تحميل حسابك من Firebase: $e')),
        );
      }
    }
  }

  void refresh() { setState(() {}); widget.onChanged(); }
  @override
  Widget build(BuildContext context) {
    final pages = [_rooms(), _privateMessages(), _wallet(), _profile(), if (s.isAdmin) _admin()];
    final labels = ['الغرف', 'الخاص', 'المحفظة', 'حسابي', if (s.isAdmin) 'الإدارة'];
    return Scaffold(
      appBar: AppBar(title: const Text('Zika Ludo', style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: 2)), actions: [StreamBuilder<int>(stream: s.watchWallet(), builder: (context, snapshot) { final coins = snapshot.data ?? s.currentUser.coins; s.currentUser.coins = coins; return Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Center(child: Text('🪙 $coins', style: const TextStyle(fontWeight: FontWeight.bold)))); })]),
      body: pages[tab.clamp(0, pages.length - 1).toInt()],
      bottomNavigationBar: NavigationBar(selectedIndex: tab.clamp(0, labels.length - 1).toInt(), onDestinationSelected: (v) => setState(() => tab = v), destinations: [for (var i = 0; i < labels.length; i++) NavigationDestination(icon: Icon([Icons.meeting_room, Icons.forum, Icons.account_balance_wallet, Icons.person, Icons.admin_panel_settings][i]), label: labels[i])]),
      floatingActionButton: tab == 0 ? FloatingActionButton.extended(onPressed: _createRoom, icon: const Icon(Icons.add), label: const Text('إنشاء غرفة')) : null,
    );
  }

  Widget _privateMessages() => PrivateMessagesScreen(store: s);

  Widget _rooms() => StreamBuilder<List<ZikaRoom>>(
    stream: s.watchPublicRooms(),
    builder: (context, publicSnapshot) {
      if (publicSnapshot.hasError) return Center(child: Text('تعذر تحميل الغرف العامة: ${publicSnapshot.error}'));
      if (!publicSnapshot.hasData) return const Center(child: CircularProgressIndicator());
      return StreamBuilder<List<ZikaRoom>>(
        stream: s.watchMyPrivateRooms(),
        builder: (context, privateSnapshot) {
          if (privateSnapshot.hasError) return Center(child: Text('تعذر تحميل غرفك الخاصة: ${privateSnapshot.error}'));
          final privateRooms = privateSnapshot.data ?? <ZikaRoom>[];
          final publicRooms = publicSnapshot.data!;
          return ListView(padding: const EdgeInsets.all(16), children: [
            const Text('اكتشف الغرف', style: TextStyle(fontSize: 23, fontWeight: FontWeight.bold)),
            const SizedBox(height: 12),
            if (publicRooms.isEmpty) const Text('لا توجد غرف عامة حتى الآن'),
            for (final room in publicRooms) _roomCard(room),
            const SizedBox(height: 8),
            const Text('غرفك الخاصة', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            if (privateSnapshot.connectionState == ConnectionState.waiting) const LinearProgressIndicator(),
            if (privateRooms.isEmpty && privateSnapshot.connectionState != ConnectionState.waiting) const Text('لم تنشئ غرفًا خاصة بعد'),
            for (final room in privateRooms) _roomCard(room),
          ]);
        },
      );
    },
  );

  Widget _roomCard(ZikaRoom room) => Card(color: const Color(0xFF211A32), child: ListTile(leading: CircleAvatar(backgroundColor: const Color(0xFF6D28D9), child: Icon(room.isPrivate ? Icons.lock : Icons.forum)), title: Text(room.name, style: const TextStyle(fontWeight: FontWeight.bold)), subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('المستوى ${room.level} • دعم ${room.support} عملة'), const SizedBox(height: 6), LinearProgressIndicator(value: room.progress, minHeight: 5)]), trailing: const Icon(Icons.chevron_left), onTap: () => _openRoom(room)));

  Future<void> _createRoom() async {
    final name = TextEditingController(); final pin = TextEditingController(); bool private = false;
    await showDialog(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, setD) => AlertDialog(title: const Text('إنشاء غرفة'), content: Column(mainAxisSize: MainAxisSize.min, children: [TextField(controller: name, maxLength: 100, decoration: const InputDecoration(labelText: 'اسم الغرفة')), SwitchListTile(value: private, onChanged: (v) => setD(() => private = v), title: const Text('غرفة خاصة')), if (private) TextField(controller: pin, keyboardType: TextInputType.number, maxLength: 6, decoration: const InputDecoration(labelText: 'رمز الدخول (6 أرقام)'))]), actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')), FilledButton(onPressed: () async {
      try {
        final room = await s.createRoomOnFirebase(name.text, private: private, pin: pin.text);
        if (!ctx.mounted) return;
        Navigator.pop(ctx);
        await _openRoom(room);
      } catch (e) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('لم يتم إنشاء الغرفة: $e')));
      }
    }, child: const Text('إنشاء'))])));
  }

  Future<void> _openRoom(ZikaRoom room) async {
    if (room.isPrivate && room.ownerId != s.currentUid) {
      final pin = TextEditingController();
      final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(title: const Text('غرفة خاصة'), content: TextField(controller: pin, keyboardType: TextInputType.number, maxLength: 6, decoration: const InputDecoration(labelText: 'رمز الدخول')), actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')), FilledButton(onPressed: () async { final joined = await s.joinPrivateRoom(room.id, pin.text); if (ctx.mounted) Navigator.pop(ctx, joined); }, child: const Text('دخول'))]));
      if (ok != true) return;
    }
    try { await s.joinRoomOnFirebase(room.id); } catch(e) { if(mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تعذر دخول الغرفة: $e'))); return; }
    if (!mounted) return;
    await Navigator.push(context, MaterialPageRoute(builder: (_) => RoomPage(store: s, room: room, onChanged: refresh)));
    refresh();
  }

  Widget _wallet() => StreamBuilder<int>(
    stream: s.watchWallet(),
    builder: (context, walletSnapshot) {
      final balance = walletSnapshot.data ?? s.currentUser.coins;
      s.currentUser.coins = balance;
      return ListView(padding: const EdgeInsets.all(20), children: [
        const Icon(Icons.account_balance_wallet, size: 64, color: Color(0xFFA78BFA)),
        const SizedBox(height: 12),
        const Center(child: Text('رصيد المحفظة', style: TextStyle(fontSize: 20))),
        Center(child: Text('$balance 🪙', style: const TextStyle(fontSize: 32, fontWeight: FontWeight.bold))),
        const SizedBox(height: 20),
        const Text('متجر Zika Ludo', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        _shopSection(),
        const SizedBox(height: 20),
        const Text('سجل الهدايا المرسلة', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
        StreamBuilder<List<Map<String, dynamic>>>(
          stream: s.watchMyGiftLedger(),
          builder: (context, ledgerSnapshot) {
            if (ledgerSnapshot.hasError) return Text('تعذر تحميل السجل: ${ledgerSnapshot.error}');
            if (!ledgerSnapshot.hasData) return const LinearProgressIndicator();
            if (ledgerSnapshot.data!.isEmpty) return const Padding(padding: EdgeInsets.all(16), child: Text('لا توجد عمليات حتى الآن'));
            return Column(children: [for (final item in ledgerSnapshot.data!) ListTile(
              leading: const Icon(Icons.card_giftcard),
              title: Text('${item['giftEmoji'] ?? '🎁'} ${item['giftName'] ?? 'هدية'} • ${item['amount'] ?? 0} عملة'),
              subtitle: Text('للمستلم: ${item['toUid'] ?? ''} • حصل على ${item['recipientShare'] ?? 0} عملة'),
            )]);
          },
        ),
      ]);
    },
  );

  Widget _profile() => FutureBuilder<List<Map<String,dynamic>>>(
    future: s.getMyProfileMedia(),
    builder:(context,mediaSnapshot){
      final media=(mediaSnapshot.data!=null && mediaSnapshot.data!.isNotEmpty)?mediaSnapshot.data!.first:<String,dynamic>{};
      final coverPath=media['coverUrl']?.toString(); final avatarPath=media['photoUrl']?.toString();
      return ListView(padding: const EdgeInsets.all(20), children: [
        GestureDetector(onTap:()=>_pickProfileImage(cover:true),child:Container(height:160,decoration:BoxDecoration(borderRadius:BorderRadius.circular(22),color:const Color(0xFF39245A),image:coverPath==null?null:DecorationImage(image:NetworkImage(coverPath),fit:BoxFit.cover)),child:coverPath==null?const Center(child:Icon(Icons.add_a_photo,size:42)):null)),
        StreamBuilder<Map<String,dynamic>>(stream:s.watchMyActiveShopItems(),builder:(context,cosmeticSnapshot){
          final cosmetics=cosmeticSnapshot.data??const <String,dynamic>{};
          final frame=(cosmetics['profileFrame']??'none').toString();
          final frameColors=frame=='frame_gold'?const [Color(0xFFFFD166),Color(0xFFFFF1A8),Color(0xFFB7791F)]:const [Color(0xFFA78BFA),Color(0xFF6D28D9),Color(0xFF3B0764)];
          return Transform.translate(offset:const Offset(0,-34),child:Center(child:GestureDetector(onTap:()=>_pickProfileImage(cover:false),child:Container(padding:const EdgeInsets.all(4),decoration:BoxDecoration(shape:BoxShape.circle,gradient:LinearGradient(colors:frame=='none'?const [Color(0xFFFFD166),Color(0xFFFFD166)]:frameColors),boxShadow:[BoxShadow(color:frame=='none'?Colors.transparent:frameColors.first.withOpacity(.55),blurRadius:16,spreadRadius:2)]),child:CircleAvatar(radius:41,backgroundImage:avatarPath==null?null:NetworkImage(avatarPath),child:avatarPath==null?Text(s.currentUser.name.isEmpty?'?':s.currentUser.name[0],style:const TextStyle(fontSize:30)):null)))));
        }),
        Transform.translate(offset:const Offset(0,-20),child:StreamBuilder<Map<String,dynamic>>(stream:s.watchMyActiveShopItems(),builder:(context,cosmeticSnapshot){final cosmetics=cosmeticSnapshot.data??const <String,dynamic>{};final hasCard=cosmetics['profileCard']=='profile_card';final goldName=cosmetics['nameFrame']=='name_gold';return Container(width:double.infinity,padding:EdgeInsets.all(hasCard?16:0),decoration:hasCard?BoxDecoration(gradient:const LinearGradient(colors:[Color(0xFF4C1D95),Color(0xFF211A32),Color(0xFF7C2D12)]),borderRadius:BorderRadius.circular(20),border:Border.all(color:const Color(0xFFFFD166),width:1.5),boxShadow:[BoxShadow(color:const Color(0xFFFFD166).withOpacity(.2),blurRadius:18)]):null,child:Column(children:[
          Text(s.currentUser.name,style:TextStyle(fontSize:23,fontWeight:FontWeight.bold,color:goldName?const Color(0xFFFFD166):null,shadows:goldName?[const Shadow(color:Color(0xFFFFD166),blurRadius:12)]:null)),
          Text('Level ${s.currentUser.level} • VIP ${s.currentUser.vipLevel}',style:const TextStyle(color:Color(0xFFFFD166))),
          Text('الدعم المرسل: ${s.currentUser.supportSpentCoins} عملة'),
          const SizedBox(height:16),
          FutureBuilder<Map<String,dynamic>>(future:s.getMyProfileGiftSummary(),builder:(context,summary){if(!summary.hasData)return const LinearProgressIndicator();final data=summary.data!;final supporters=(data['topSupporters'] as List? ?? const []).whereType<Map>().toList();final gifts=(data['gifts'] as List? ?? const []).whereType<Map>().toList();return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[const Text('أفضل 3 داعمين',style:TextStyle(fontSize:18,fontWeight:FontWeight.bold)),for(final person in supporters)ListTile(leading:CircleAvatar(backgroundImage:(person['photoUrl']??'').toString().startsWith('http')?NetworkImage(person['photoUrl'] as String):null,child:(person['photoUrl']??'').toString().startsWith('http')?null:Text(((person['name']??'؟').toString().isEmpty?'؟':(person['name']??'؟').toString().substring(0,1)))),title:Text('${person['name']??'مستخدم'}'),trailing:Text('${person['coins']??0} 🪙')),const SizedBox(height:8),const Text('الهدايا المستلمة',style:TextStyle(fontSize:18,fontWeight:FontWeight.bold)),Wrap(spacing:10,runSpacing:10,children:[for(final gift in gifts)Chip(label:Text('${gift['emoji']??'🎁'} ${gift['name']??'هدية'} ×${gift['count']??1}'))])]);}),
          const SizedBox(height:16),
          FilledButton.icon(onPressed:()=>_pickProfileImage(cover:true),icon:const Icon(Icons.wallpaper),label:const Text('تغيير صورة الغلاف')),
          OutlinedButton.icon(onPressed:()=>_pickProfileImage(cover:false),icon:const Icon(Icons.account_circle),label:const Text('تغيير الصورة الشخصية')),
          const SizedBox(height:18),
          const Align(alignment:Alignment.centerRight,child:Text('العلاقات والخواتم',style:TextStyle(fontSize:20,fontWeight:FontWeight.bold))),
          _ringSection(),
        ]));})),
      ]);
    });

  Future<void> _pickProfileImage({required bool cover}) async {
    try { final file=await ImagePicker().pickImage(source:ImageSource.gallery,imageQuality:85,maxWidth:1600); if(file==null)return; await s.uploadProfileImage(file,cover:cover); if(mounted){setState((){});ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('تم تحديث الصورة')));} }
    catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تعذر رفع الصورة: $e')));}
  }

  Widget _ringSection()=>Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    const Text('اشترِ نوع الخاتم من المتجر أولاً، ثم أرسل طلب العلاقة بعد وصول دعمك للشخص إلى 50,000 عملة.'),FilledButton.tonalIcon(onPressed:_requestRing,icon:const Icon(Icons.favorite),label:const Text('طلب خاتم علاقة')),
    StreamBuilder<List<Map<String,dynamic>>>(stream:s.watchIncomingRingRequests(),builder:(context,snap){if(!snap.hasData)return const LinearProgressIndicator();return Column(children:[for(final req in snap.data!)Card(child:ListTile(title:Text('طلب ${req['ringType']??'خاتم'}'),subtitle:Text('من ${req['fromUid']}'),trailing:Wrap(children:[IconButton(onPressed:()async{await s.respondRelationshipRing(requestId:req['id'],accept:true);},icon:const Icon(Icons.check,color:Colors.green)),IconButton(onPressed:()async{await s.respondRelationshipRing(requestId:req['id'],accept:false);},icon:const Icon(Icons.close,color:Colors.red))])))]);}),
    StreamBuilder<List<Map<String,dynamic>>>(stream:s.watchMyRelationships(),builder:(context,snap){if(!snap.hasData)return const SizedBox.shrink();return Column(children:[for(final rel in snap.data!)Card(child:ListTile(leading:const Icon(Icons.diamond,color:Color(0xFFFFD166)),title:Text('علاقة ${rel['relationshipType']??''}'),subtitle:Text('مع ${((rel['userIds'] as List?)??[]).where((id)=>id!=s.currentUid).join()}'),trailing:TextButton(onPressed:()async{await s.endRelationshipRing(rel['id']);},child:const Text('إنهاء'))))]);}),
  ]);

  Future<void> _requestRing() async {
    final uid=TextEditingController(); String type='brotherhood';
    await showDialog(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,setD)=>AlertDialog(title:const Text('طلب خاتم'),content:Column(mainAxisSize:MainAxisSize.min,children:[TextField(controller:uid,decoration:const InputDecoration(labelText:'UID المستخدم')),DropdownButton<String>(value:type,isExpanded:true,items:const [DropdownMenuItem(value:'brotherhood',child:Text('الأخوة')),DropdownMenuItem(value:'couple',child:Text('كابلز')),DropdownMenuItem(value:'best_friends',child:Text('أفضل أصدقاء')),DropdownMenuItem(value:'loyalty',child:Text('الوفاء'))],onChanged:(v)=>setD(()=>type=v??type))]),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),FilledButton(onPressed:()async{try{await s.requestRelationshipRing(toUid:uid.text.trim(),ringType:type);if(ctx.mounted)Navigator.pop(ctx);}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تعذر إرسال الطلب: $e')));}},child:const Text('إرسال'))])));
  }

  Future<void> _editShopPrice() async {
    final id=TextEditingController();final price=TextEditingController();
    await showDialog(context:context,builder:(ctx)=>AlertDialog(title:const Text('تعديل سعر منتج'),content:Column(mainAxisSize:MainAxisSize.min,children:[TextField(controller:id,decoration:const InputDecoration(labelText:'معرّف المنتج مثل frame_gold')),TextField(controller:price,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'السعر بالعملات'))]),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),FilledButton(onPressed:()async{try{await s.setShopPrice(id.text.trim(),int.parse(price.text));if(ctx.mounted)Navigator.pop(ctx);}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تعذر تعديل السعر: $e')));}},child:const Text('حفظ'))]));
  }

  Widget _shopSection()=>StreamBuilder<List<Map<String,dynamic>>>(stream:s.watchInventory(),builder:(context,snap){final owned=(snap.data??[]).map((e)=>e['id'].toString()).toSet();const items=<({String id,String name,String category,int price,String emoji})>[
    (id:'frame_violet',name:'إطار بنفسجي',category:'إطارات',price:100,emoji:'🟣'),(id:'frame_gold',name:'إطار ذهبي',category:'إطارات',price:500,emoji:'👑'),
    (id:'free_classic',name:'الخلفية الكلاسيكية المجانية',category:'خلفيات الغرف',price:0,emoji:'🌅'),(id:'free_night',name:'خلفية الليل المجانية',category:'خلفيات الغرف',price:0,emoji:'🌙'),(id:'room_bg_royal',name:'خلفية ملكية',category:'خلفيات الغرف',price:300,emoji:'🏰'),(id:'room_bg_nebula',name:'خلفية مجرة',category:'خلفيات الغرف',price:1200,emoji:'🌌'),
    (id:'entrance_royal',name:'دخولية ملكية',category:'الدخوليات',price:500,emoji:'✨'),(id:'bubble_gold',name:'فقاعة ذهبية',category:'فقاعات النص',price:200,emoji:'💬'),
    (id:'profile_card',name:'بطاقة شخصية',category:'بطاقات البروفايل',price:150,emoji:'🪪'),(id:'mic_wave',name:'موجة صوتية',category:'موجات المايك',price:200,emoji:'🎙️'),
    (id:'name_gold',name:'إطار اسم ذهبي',category:'إطارات الأسماء',price:100,emoji:'🔠'),(id:'ring_brotherhood',name:'خاتم الأخوة',category:'الخواتم',price:500,emoji:'💍'),
    (id:'ring_couple',name:'خاتم الكابلز',category:'الخواتم',price:1500,emoji:'💞'),(id:'ring_best_friends',name:'خاتم البيست فريند',category:'الخواتم',price:1000,emoji:'🤝'),(id:'ring_loyalty',name:'خاتم الوفاء',category:'الخواتم',price:3000,emoji:'💛'),
  ];return Column(children:[if(s.isAdmin)Align(alignment:Alignment.centerRight,child:TextButton.icon(onPressed:_editShopPrice,icon:const Icon(Icons.price_change),label:const Text('تعديل أسعار المتجر'))),for(final item in items)Card(color:const Color(0xFF211A32),child:ListTile(leading:Text(item.emoji,style:const TextStyle(fontSize:26)),title:Text(item.name),subtitle:Text('${item.category} • ${item.price} عملة'),trailing:owned.contains(item.id)?TextButton(onPressed:()async{try{await s.activateShopItem(item.id);if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تم تفعيل ${item.name}')));}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تعذر التفعيل: $e')));}},child:const Text('تفعيل')):TextButton(onPressed:()async{try{await s.purchaseShopItem(item.id);if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تم شراء ${item.name}')));}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تعذر الشراء: $e')));}},child:const Text('شراء'))))]);});

  Widget _admin() => StreamBuilder<List<ZikaUser>>(
    stream: s.watchAdminUsers(),
    builder: (context, snapshot) {
      if (snapshot.hasError) return Center(child: Text('تعذر تحميل المستخدمين: ${snapshot.error}'));
      if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
      final users = snapshot.data!;
      return ListView(padding: const EdgeInsets.all(16), children: [
        const Text('لوحة Super Admin', style: TextStyle(fontSize: 23, fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        Text('إدارة ${users.length} مستخدمًا • الحظر وتعديل الأسماء'),
        const SizedBox(height: 12),
        if (users.isEmpty) const Text('لا يوجد مستخدمون حتى الآن'),
        for (final user in users) Card(color: const Color(0xFF211A32), child: ListTile(
          leading: CircleAvatar(child: Text(user.name.isEmpty ? '?' : user.name[0])),
          title: Text(user.name),
          subtitle: Text('UID: ${user.id}\nLevel ${user.level} • VIP ${user.vipLevel}'),
          isThreeLine: true,
          trailing: user.isOwner ? const Icon(Icons.verified_user, color: Color(0xFFFFD166)) : PopupMenuButton<String>(
            onSelected: (action) async {
              try {
                if (action == 'rename') await _rename(user);
                if (action == 'ban' || action == 'unban') {
                  await s.setUserBanOnFirebase(user.id, action == 'ban');
                  if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(action == 'ban' ? 'تم حظر المستخدم' : 'تم فك الحظر')));
                }
              } catch (e) {
                if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('فشلت العملية: $e')));
              }
            },
            itemBuilder: (context) => [
              const PopupMenuItem(value: 'rename', child: Text('تعديل الاسم')),
              PopupMenuItem(value: user.isBanned ? 'unban' : 'ban', child: Text(user.isBanned ? 'فك الحظر' : 'حظر المستخدم')),
            ],
          ),
        )),
      ]);
    },
  );

  Future<void> _rename(ZikaUser user) async {
    final controller = TextEditingController(text: user.name);
    final newName = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('تعديل اسم المستخدم'),
      content: TextField(controller: controller, maxLength: 50, decoration: const InputDecoration(labelText: 'الاسم الجديد')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
        FilledButton(onPressed: () => Navigator.pop(ctx, controller.text.trim()), child: const Text('حفظ')),
      ],
    ));
    controller.dispose();
    if (newName == null || newName.trim().isEmpty) return;
    await s.renameUserOnFirebase(user.id, newName);
  }

}


class _AnimatedGiftPreview extends StatefulWidget {
  const _AnimatedGiftPreview({required this.gift});
  final ({String id, String name, String emoji, int amount, bool animated}) gift;
  @override State<_AnimatedGiftPreview> createState() => _AnimatedGiftPreviewState();
}
class _AnimatedGiftPreviewState extends State<_AnimatedGiftPreview> with SingleTickerProviderStateMixin {
  late final AnimationController controller = AnimationController(vsync: this, duration: const Duration(milliseconds: 850))..repeat(reverse: true);
  @override void dispose() { controller.dispose(); super.dispose(); }
  @override Widget build(BuildContext context) => AnimatedBuilder(animation: controller, builder: (context, _) { final t = controller.value; return Container(width: double.infinity, padding: const EdgeInsets.all(12), decoration: BoxDecoration(gradient: const LinearGradient(colors:[Color(0xFF39205B),Color(0xFF20172E)]), borderRadius: BorderRadius.circular(16)), child: Column(children:[Transform.translate(offset: Offset(0, widget.gift.animated ? -5*t : 0), child: Transform.rotate(angle: widget.gift.animated ? (t-.5)*.18 : 0, child: Text(widget.gift.emoji, style: const TextStyle(fontSize: 48)))), Text(widget.gift.name, style: const TextStyle(fontWeight: FontWeight.bold)), Text('${widget.gift.amount} عملة', style: const TextStyle(color: Color(0xFFFFD166))) ])); });
}


class _GiftMessageAnimation extends StatefulWidget { const _GiftMessageAnimation({required this.text}); final String text; @override State<_GiftMessageAnimation> createState()=>_GiftMessageAnimationState(); }
class _GiftMessageAnimationState extends State<_GiftMessageAnimation> with SingleTickerProviderStateMixin { late final AnimationController c=AnimationController(vsync:this,duration:const Duration(milliseconds:700))..repeat(reverse:true); @override void dispose(){c.dispose();super.dispose();} @override Widget build(BuildContext context)=>AnimatedBuilder(animation:c,builder:(context,_)=>Transform.scale(scale:1+c.value*.12,child:Text(widget.text,style:const TextStyle(fontSize:18,fontWeight:FontWeight.bold,color:Color(0xFFFFD166))))); }

class _CosmeticChatBubble extends StatelessWidget {
  const _CosmeticChatBubble({required this.message,required this.mine,this.onProfileTap});
  final ZikaMessage message; final bool mine; final VoidCallback? onProfileTap;
  @override Widget build(BuildContext context){
    final cosmetics=message.cosmetics; final bubble=cosmetics['chatBubble']=='bubble_gold'; final goldName=cosmetics['nameFrame']=='name_gold';
    final colors=bubble?const [Color(0xFF7C2D12),Color(0xFF4A2C16),Color(0xFF2A2140)]:const [Color(0xFF35234D),Color(0xFF241A35)];
    return Container(constraints:const BoxConstraints(maxWidth:310),margin:const EdgeInsets.symmetric(vertical:4),padding:const EdgeInsets.all(11),decoration:BoxDecoration(gradient:LinearGradient(colors:colors),borderRadius:BorderRadius.only(topLeft:const Radius.circular(16),topRight:const Radius.circular(16),bottomLeft:Radius.circular(mine?16:4),bottomRight:Radius.circular(mine?4:16)),border:Border.all(color:bubble?const Color(0xFFFFD166):Colors.white12,width:bubble?1.4:0.7),boxShadow:bubble?[BoxShadow(color:const Color(0xFFFFD166).withOpacity(.18),blurRadius:12)]:null),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[GestureDetector(onTap:onProfileTap,child:Row(mainAxisSize:MainAxisSize.min,children:[if(goldName)const Icon(Icons.auto_awesome,size:13,color:Color(0xFFFFD166)),if(goldName)const SizedBox(width:4),Flexible(child:Text(message.sender,style:TextStyle(color:goldName?const Color(0xFFFFD166):const Color(0xFFC4B5FD),fontWeight:FontWeight.bold))) ])),const SizedBox(height:4),if(message.kind=='gift')_GiftMessageAnimation(text:message.text)else Text(message.text)]) );
  }
}

class _MicWaveControl extends StatefulWidget {
  const _MicWaveControl({required this.joined,required this.muted,required this.animated,required this.level,required this.onPressed});
  final bool joined,muted,animated; final double level; final VoidCallback onPressed;
  @override State<_MicWaveControl> createState()=>_MicWaveControlState();
}
class _MicWaveControlState extends State<_MicWaveControl> with SingleTickerProviderStateMixin {
  late final AnimationController _controller=AnimationController(vsync:this,duration:const Duration(milliseconds:900))..repeat();
  @override void dispose(){_controller.dispose();super.dispose();}
  @override Widget build(BuildContext context)=>IconButton(onPressed:widget.onPressed,tooltip:widget.joined?'الخروج من المايك':'دخول المايك',icon:AnimatedBuilder(animation:_controller,builder:(context,_) {final pulse=widget.animated?((_controller.value*.18)+(widget.level*.82)):0.0;return SizedBox(width:42,height:42,child:Stack(alignment:Alignment.center,children:[if(widget.animated)Container(width:28+14*pulse,height:28+14*pulse,decoration:BoxDecoration(shape:BoxShape.circle,border:Border.all(color:const Color(0xFFFFD166).withOpacity(1-pulse),width:2))),if(widget.animated)Container(width:26+8*(1-pulse),height:26+8*(1-pulse),decoration:BoxDecoration(shape:BoxShape.circle,color:const Color(0xFFFFD166).withOpacity(.12))),Icon(widget.muted?Icons.mic_off:(widget.joined?Icons.mic:Icons.mic_none),color:widget.animated?const Color(0xFFFFD166):null)]));}));
}

class RoomPage extends StatefulWidget {
  const RoomPage({super.key, required this.store, required this.room, required this.onChanged});
  final ZikaStore store; final ZikaRoom room; final VoidCallback onChanged;
  @override State<RoomPage> createState() => _RoomPageState();
}
class _RoomPageState extends State<RoomPage> {
  final message = TextEditingController();
  bool sending = false;
  bool _showRoyalEntrance = false;
  Timer? _entranceTimer;
  RtcEngine? _rtc; bool _joined=false; bool _muted=false; bool _serverMicLocked=false; double _localAudioLevel=0; StreamSubscription<bool>? _micControlSubscription; Timer? _roomHeartbeat;

  @override
  void initState(){super.initState();_loadRoomEntrance();_roomHeartbeat=Timer.periodic(const Duration(seconds:30),(_)=>widget.store.heartbeatRoom(widget.room.id).catchError((e)=>debugPrint('Room heartbeat: $e')));_micControlSubscription=widget.store.watchRoomMicControl(widget.room.id).listen((locked){_serverMicLocked=locked;if(locked){_rtc?.muteLocalAudioStream(true);if(mounted)setState((){_muted=true;_localAudioLevel=0;});} });}
  Future<void> _loadRoomEntrance() async {try {final active=await widget.store.getMyActiveShopItems();if(active['entrance']=='entrance_royal'&&mounted){setState(()=>_showRoyalEntrance=true);_entranceTimer=Timer(const Duration(seconds:4),(){if(mounted)setState(()=>_showRoyalEntrance=false);});}}catch(e){debugPrint('Entrance cosmetic: $e');}}

  @override
  void dispose() {
    message.dispose();
    _entranceTimer?.cancel();
    _roomHeartbeat?.cancel();
    _micControlSubscription?.cancel();
    final engine = _rtc;
    _rtc = null;
    if (engine != null) {
      unawaited(
        engine.leaveChannel().catchError((error) {
          debugPrint('Agora leave: $error');
        }).whenComplete(() => engine.release()),
      );
    }
    widget.store.releaseRoomMic(widget.room.id).catchError(
      (error) => debugPrint('Mic release: $error'),
    );
    widget.store.leaveRoomOnFirebase(widget.room.id).catchError(
      (error) => debugPrint('Room leave: $error'),
    );
    super.dispose();
  }

  Future<void> _toggleRoomAudio() async {
    if (_joined) {
      final engine = _rtc;
      _rtc = null;
      try {
        await engine?.leaveChannel();
      } finally {
        await engine?.release();
        await widget.store.releaseRoomMic(widget.room.id);
        if (mounted) {
          setState(() {
            _joined = false;
            _localAudioLevel = 0;
            _muted = false;
          });
        }
      }
      return;
    }

    RtcEngine? engine;
    var micClaimed = false;
    try {
      final permission = await Permission.microphone.request();
      if (!permission.isGranted) {
        throw StateError('يجب السماح باستخدام الميكروفون');
      }
      await widget.store.claimRoomMic(widget.room.id);
      micClaimed = true;
      final credentials = await widget.store.getRoomRtcToken(widget.room.id);
      engine = createAgoraRtcEngine();
      _rtc = engine;
      await engine.initialize(
        RtcEngineContext(appId: credentials['appId'] as String),
      );
      await engine.setChannelProfile(
        ChannelProfileType.channelProfileLiveBroadcasting,
      );
      await engine.setClientRole(
        role: ClientRoleType.clientRoleBroadcaster,
      );
      await engine.enableAudio();
      await engine.enableAudioVolumeIndication(
        interval: 200,
        smooth: 3,
        reportVad: true,
      );
      engine.registerEventHandler(
        RtcEngineEventHandler(
          onAudioVolumeIndication:
              (connection, speakers, speakerNumber, totalVolume) {
            final localUid = credentials['uid'] as int;
            final localSpeakers =
                speakers.where((speaker) => speaker.uid == localUid);
            final level = localSpeakers.isEmpty
                ? 0.0
                : ((localSpeakers.first.volume ?? 0) / 255.0)
                    .clamp(0.0, 1.0);
            if (mounted && _joined && !_muted) {
              setState(() => _localAudioLevel = level);
            }
          },
        ),
      );
      await engine.joinChannel(
        token: credentials['token'] as String,
        channelId: credentials['channelName'] as String,
        uid: credentials['uid'] as int,
        options: const ChannelMediaOptions(
          channelProfile: ChannelProfileType.channelProfileLiveBroadcasting,
          clientRoleType: ClientRoleType.clientRoleBroadcaster,
          publishMicrophoneTrack: true,
          autoSubscribeAudio: true,
          autoSubscribeVideo: false,
        ),
      );
      if (credentials['canSpeak'] != true) {
        await engine.muteLocalAudioStream(true);
        _muted = true;
      }
      if (mounted) setState(() => _joined = true);
    } catch (error) {
      if (identical(_rtc, engine)) _rtc = null;
      try {
        await engine?.leaveChannel();
      } catch (_) {}
      try {
        await engine?.release();
      } catch (_) {}
      if (micClaimed) {
        try {
          await widget.store.releaseRoomMic(widget.room.id);
        } catch (_) {}
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'تعذر تشغيل صوت الغرفة. تأكد من إعداد Agora: $error',
            ),
          ),
        );
      }
    }
  }
  Future<void> _moderateMember() async {
    final target=TextEditingController();
    await showDialog(context:context,builder:(ctx)=>AlertDialog(title:const Text('إدارة أعضاء الغرفة'),content:TextField(controller:target,decoration:const InputDecoration(labelText:'UID العضو')),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إغلاق')),TextButton(onPressed:()async{try{await widget.store.setRoomMemberControls(widget.room.id,target.text.trim(),muted:true,micLocked:true);if(ctx.mounted)Navigator.pop(ctx);}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تعذر كتم العضو: $e')));}},child:const Text('كتم وقفل المايك')),TextButton(onPressed:()async{try{await widget.store.setRoomMemberControls(widget.room.id,target.text.trim(),muted:false,micLocked:false);if(ctx.mounted)Navigator.pop(ctx);}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تعذر فتح المايك: $e')));}},child:const Text('فك الكتم وفتح المايك'))]));
  }

  Future<void> _roomSettings() async {
    int mics=widget.room.micCount; final target=TextEditingController();
    await showDialog(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,setD)=>AlertDialog(title:const Text('إدارة الغرفة'),content:Column(mainAxisSize:MainAxisSize.min,children:[DropdownButton<int>(value:mics,items:const [5,10,15,20].map((n)=>DropdownMenuItem(value:n,child:Text('$n مايك'))).toList(),onChanged:(v)=>setD(()=>mics=v??5)),Text('عدد الأدمن الحالي: ${widget.room.adminIds.length}/15'),TextField(controller:target,decoration:const InputDecoration(labelText:'UID لإدارة الأدمن')), ]),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إغلاق')),TextButton(onPressed:()async{try{await widget.store.configureRoom(widget.room.id,mics);widget.room.micCount=mics;if(ctx.mounted)Navigator.pop(ctx);}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تعذر تحديث الغرفة: $e')));}},child:const Text('حفظ المايكات')),TextButton(onPressed:()async{try{await widget.store.setRoomAdmin(widget.room.id,target.text.trim(),true);if(ctx.mounted)Navigator.pop(ctx);}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تعذر إضافة الأدمن: $e')));}},child:const Text('إضافة أدمن')),TextButton(onPressed:()async{try{await widget.store.setRoomAdmin(widget.room.id,target.text.trim(),false);if(ctx.mounted)Navigator.pop(ctx);}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تعذر عزل الأدمن: $e')));}},child:const Text('عزل أدمن')),TextButton(onPressed:()async{try{await widget.store.setRoomMemberControls(widget.room.id,target.text.trim(),muted:true,micLocked:true);if(ctx.mounted)Navigator.pop(ctx);}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تعذر قفل المايك: $e')));}},child:const Text('كتم وقفل مايك'))])));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.room.name), actions: [
      IconButton(onPressed: _gift, icon: const Icon(Icons.card_giftcard)),
      StreamBuilder<Map<String,dynamic>>(stream:widget.store.watchMyActiveShopItems(),builder:(context,cosmeticSnapshot){final wave=cosmeticSnapshot.data?['micWave']=='mic_wave';return _MicWaveControl(joined:_joined,muted:_muted,animated:wave&&_joined&&!_muted&&!_serverMicLocked,level:_localAudioLevel,onPressed:_toggleRoomAudio);}), if(_joined) IconButton(onPressed:_serverMicLocked?null:()async{_muted=!_muted;await _rtc?.muteLocalAudioStream(_muted);if(mounted)setState(()=>_localAudioLevel=_muted?0:_localAudioLevel);},icon:Icon(_muted?Icons.mic_off:Icons.volume_up)), if(widget.store.currentUid==widget.room.ownerId) IconButton(onPressed:_roomSettings,icon:const Icon(Icons.settings)) else if(widget.room.adminIds.contains(widget.store.currentUid)) IconButton(onPressed:_moderateMember,icon:const Icon(Icons.admin_panel_settings))
    ]),
    body: StreamBuilder<String>(stream:widget.store.watchActiveRoomBackground(),builder:(context,bg)=>Container(decoration:BoxDecoration(gradient:_roomBackgroundGradient(bg.data??'free_classic')),child:Column(children: [
      Container(padding: const EdgeInsets.all(12), child: Column(children: [
        Text('Room Level ${widget.room.level} • ${widget.room.support} عملة دعم'),
        StreamBuilder<int>(stream:widget.store.watchRoomOnlineCount(widget.room.id),builder:(context,snap)=>Text('👥 ${snap.data??0} عضو متصل الآن')) ,
        LinearProgressIndicator(value: widget.room.progress)
      ])),
      AnimatedSwitcher(duration:const Duration(milliseconds:450),child:_showRoyalEntrance?Container(key:const ValueKey('royal-entrance'),margin:const EdgeInsets.symmetric(horizontal:16,vertical:6),padding:const EdgeInsets.symmetric(horizontal:18,vertical:12),decoration:BoxDecoration(gradient:const LinearGradient(colors:[Color(0xFFFFD166),Color(0xFF9A3412),Color(0xFF4C1D95)]),borderRadius:BorderRadius.circular(18),boxShadow:[BoxShadow(color:const Color(0xFFFFD166).withOpacity(.35),blurRadius:18)]),child:const Row(mainAxisAlignment:MainAxisAlignment.center,children:[Icon(Icons.auto_awesome,color:Colors.white),SizedBox(width:8),Text('دخول ملكي إلى الغرفة',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w900,fontSize:17)),SizedBox(width:8),Icon(Icons.workspace_premium,color:Colors.white)])):const SizedBox.shrink(key:ValueKey('no-entrance'))),
      Expanded(child: StreamBuilder<List<ZikaMessage>>(
        stream: widget.store.watchMessages(widget.room.id),
        builder: (context, snapshot) {
          if (snapshot.hasError) return Center(child: Text('تعذر تحميل الرسائل: ${snapshot.error}'));
          if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
          final msgs = snapshot.data!;
          if (msgs.isEmpty) return const Center(child: Text('ابدأ المحادثة برسالة ترحيب 👋'));
          return ListView(padding: const EdgeInsets.all(12), children: [
            for (final m in msgs)
              Align(alignment: m.senderId == widget.store.currentUid ? Alignment.centerRight : Alignment.centerLeft,
                child: _CosmeticChatBubble(message:m, mine:m.senderId==widget.store.currentUid, onProfileTap:m.senderId.isEmpty||m.senderId==widget.store.currentUid?null:()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>OtherUserProfileScreen(store:widget.store,userId:m.senderId)))))
          ]);
        },
      )),
      SafeArea(child: Padding(padding: const EdgeInsets.all(8), child: Row(children: [
        IconButton(onPressed: () => ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('إرسال الصور وGIF يحتاج ربط Firebase Storage.'))), icon: const Icon(Icons.image)),
        Expanded(child: TextField(controller: message, enabled: !sending, decoration: const InputDecoration(hintText: 'اكتب رسالة...', border: OutlineInputBorder()), onSubmitted: (_) => _send())),
        IconButton(onPressed: sending ? null : _send, icon: sending ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.send))
      ])))
    ]))),
  );

  LinearGradient _roomBackgroundGradient(String id){if(id=='room_bg_nebula')return const LinearGradient(colors:[Color(0xFF090B2A),Color(0xFF4C1D95),Color(0xFF160D32)],begin:Alignment.topLeft,end:Alignment.bottomRight);if(id=='room_bg_royal')return const LinearGradient(colors:[Color(0xFF3B0764),Color(0xFF7C2D12),Color(0xFF1F1235)],begin:Alignment.topLeft,end:Alignment.bottomRight);if(id=='free_night')return const LinearGradient(colors:[Color(0xFF111827),Color(0xFF312E81),Color(0xFF111827)]);return const LinearGradient(colors:[Color(0xFF201638),Color(0xFF34204C),Color(0xFF171126)],begin:Alignment.topLeft,end:Alignment.bottomRight);}

  Future<void> _send() async {
    if (sending || message.text.trim().isEmpty) return;
    final text = message.text;
    setState(() => sending = true);
    try {
      await widget.store.sendMessageToFirebase(widget.room, text);
      message.clear();
      widget.onChanged();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر إرسال الرسالة: $e')));
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  Future<void> _gift() async {
    List<Map<String, String>> recipients;
    try {
      recipients = await widget.store.getRoomGiftRecipients(widget.room.id);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر تحميل أعضاء الغرفة: $e')));
      return;
    }
    if (!mounted) return;
    if (recipients.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('لا يوجد أعضاء آخرون لإرسال هدية لهم حتى الآن')));
      return;
    }
    const giftOptions = <({String id, String name, String emoji, int amount, bool animated})>[
      (id:'rose',name:'وردة',emoji:'🌹',amount:10,animated:false),(id:'heart',name:'قلب',emoji:'💖',amount:20,animated:true),(id:'coffee',name:'قهوة',emoji:'☕',amount:30,animated:false),(id:'choco',name:'شوكولاتة',emoji:'🍫',amount:40,animated:false),(id:'star',name:'نجمة',emoji:'⭐',amount:50,animated:true),(id:'crown',name:'تاج',emoji:'👑',amount:100,animated:true),(id:'cake',name:'كيكة',emoji:'🎂',amount:150,animated:false),(id:'teddy',name:'دبدوب',emoji:'🧸',amount:200,animated:true),(id:'bouquet',name:'بوكيه',emoji:'💐',amount:300,animated:true),(id:'ring',name:'خاتم',emoji:'💍',amount:500,animated:true),(id:'diamond',name:'ألماسة',emoji:'💎',amount:750,animated:true),(id:'rocket',name:'صاروخ',emoji:'🚀',amount:1000,animated:true),(id:'car',name:'سيارة',emoji:'🏎️',amount:1500,animated:true),(id:'lion',name:'أسد',emoji:'🦁',amount:2000,animated:true),(id:'unicorn',name:'يونيكورن',emoji:'🦄',amount:3000,animated:true),(id:'yacht',name:'يخت',emoji:'🛥️',amount:5000,animated:true),(id:'plane',name:'طائرة',emoji:'✈️',amount:7500,animated:true),(id:'castle',name:'قلعة',emoji:'🏰',amount:10000,animated:true),(id:'phoenix',name:'طائر النار',emoji:'🦅',amount:15000,animated:true),(id:'dragon',name:'تنين',emoji:'🐉',amount:20000,animated:true),(id:'universe',name:'مجرة',emoji:'🌌',amount:30000,animated:true),(id:'rocketship',name:'مركبة فضاء',emoji:'🛸',amount:40000,animated:true),(id:'royal',name:'عرش ملكي',emoji:'💺',amount:50000,animated:true),(id:'treasure',name:'كنز',emoji:'💰',amount:75000,animated:true),(id:'palace',name:'قصر ذهبي',emoji:'🏯',amount:100000,animated:true),
    ];
    String? selectedUid;
    var selectedAmount = 10;
    var selectedGiftId = 'rose';
    var busy = false;
    final result = await showModalBottomSheet<bool>(
      context: context, isScrollControlled: true, backgroundColor: const Color(0xFF211A32),
      builder: (sheetContext) => StatefulBuilder(builder: (sheetContext, setSheetState) => Padding(
        padding: EdgeInsets.fromLTRB(16, 18, 16, MediaQuery.of(sheetContext).viewInsets.bottom + 20),
        child: SafeArea(child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Center(child: Container(width: 42, height: 4, decoration: BoxDecoration(color: Colors.white30, borderRadius: BorderRadius.circular(8)))),
          const SizedBox(height: 18),
          const Center(child: Text('🎁  ابعت هدية', style: TextStyle(fontSize: 23, fontWeight: FontWeight.bold))),
          const SizedBox(height: 18),
          const Text('اختار الشخص', style: TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            value: selectedUid, isExpanded: true,
            decoration: const InputDecoration(border: OutlineInputBorder(), hintText: 'أعضاء تفاعلوا في الغرفة'),
            items: [for (final person in recipients) DropdownMenuItem(value: person['uid'], child: Text(person['displayName'] ?? 'مستخدم'))],
            onChanged: busy ? null : (value) => setSheetState(() => selectedUid = value),
          ),
          const SizedBox(height: 18),
          const Text('اختار الهدية من مجموعة الهدايا', style: TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          Center(child: _AnimatedGiftPreview(gift: giftOptions.firstWhere((g) => g.id == selectedGiftId))),
          const SizedBox(height: 8),
          GridView.builder(
            shrinkWrap: true, physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, childAspectRatio: 1.12, crossAxisSpacing: 8, mainAxisSpacing: 8),
            itemCount: giftOptions.length,
            itemBuilder: (context, index) {
              final gift = giftOptions[index]; final selected = selectedGiftId == gift.id;
              return InkWell(onTap: busy ? null : () => setSheetState(() { selectedAmount = gift.amount; selectedGiftId = gift.id; }), borderRadius: BorderRadius.circular(14),
                child: Container(decoration: BoxDecoration(color: selected ? const Color(0xFF5B2CA0) : const Color(0xFF302344), borderRadius: BorderRadius.circular(14), border: Border.all(color: selected ? const Color(0xFFFFD166) : Colors.white12, width: selected ? 2 : 1)),
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [Text(gift.emoji, style: const TextStyle(fontSize: 28)), const SizedBox(height: 4), Text(gift.name, style: const TextStyle(fontWeight: FontWeight.bold)), Text('${gift.amount} 🪙', style: const TextStyle(color: Color(0xFFFFD166), fontSize: 12))])));
            },
          ),
          const SizedBox(height: 12),
          Container(width: double.infinity, padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: const Color(0xFF302344), borderRadius: BorderRadius.circular(12)),
            child: Text('قيمة الهدية: $selectedAmount عملة  •  المستلم يحصل على ${(selectedAmount * 40) ~/ 100} عملة', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w600))),
          const SizedBox(height: 14),
          SizedBox(width: double.infinity, child: FilledButton.icon(
            onPressed: busy || selectedUid == null ? null : () async {
              setSheetState(() => busy = true);
              try {
                await widget.store.sendGiftOnFirebase(room: widget.room, recipientUid: selectedUid!, amount: selectedAmount, giftId: selectedGiftId);
                if (sheetContext.mounted) Navigator.pop(sheetContext, true);
              } catch (e) {
                setSheetState(() => busy = false);
                if (sheetContext.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('لم يتم إرسال الهدية: $e')));
              }
            },
            icon: busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.card_giftcard),
            label: Text(busy ? 'جاري الإرسال...' : 'إرسال الهدية'),
          )),
        ]))),
      )),
    );
    if (result == true && mounted) {
      widget.onChanged();
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم إرسال الهدية وتحديث المحفظة من Firebase')));
    }
  }
}
