import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:record/record.dart';
import 'package:just_audio/just_audio.dart';
import '../services/zika_store.dart';
import 'other_user_profile_screen.dart';

class PrivateMessagesScreen extends StatefulWidget {
  const PrivateMessagesScreen({super.key, required this.store});
  final ZikaStore store;

  @override
  State<PrivateMessagesScreen> createState() => _PrivateMessagesScreenState();
}

class _PrivateMessagesScreenState extends State<PrivateMessagesScreen> {
  late final Stream<List<Map<String, dynamic>>> _contactsStream;
  late final Stream<List<Map<String, dynamic>>> _conversationsStream;
  ZikaStore get store => widget.store;

  @override
  void initState() {
    super.initState();
    _contactsStream = store.watchPrivateContacts();
    _conversationsStream = store.watchPrivateConversations();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: StreamBuilder<List<Map<String, dynamic>>>(
        stream: _contactsStream,
        builder: (context, peopleSnapshot) {
          if (peopleSnapshot.hasError) return Center(child: Text('تعذر تحميل المستخدمين: ${peopleSnapshot.error}'));
          if (!peopleSnapshot.hasData) return const Center(child: CircularProgressIndicator());
          final people = peopleSnapshot.data!;
          final byId = {for (final person in people) person['uid'] as String: person};
          return StreamBuilder<List<Map<String, dynamic>>>(
            stream: _conversationsStream,
            builder: (context, conversationSnapshot) {
              if (conversationSnapshot.hasError) return Center(child: Text('تعذر تحميل المحادثات: ${conversationSnapshot.error}'));
              if (!conversationSnapshot.hasData) return const Center(child: CircularProgressIndicator());
              final conversations = conversationSnapshot.data!;
              final existing = <String>{};
              for (final convo in conversations) {
                final ids = List<String>.from(convo['participantIds'] ?? const []);
                final other = ids.firstWhere((id) => id != store.currentUid, orElse: () => '');
                if (other.isNotEmpty) existing.add(other);
              }
              return ListView(padding: const EdgeInsets.only(bottom: 18), children: [
                const Padding(padding: EdgeInsets.fromLTRB(16, 16, 16, 8), child: Text('المحادثات', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold))),
                if (conversations.isEmpty) const Padding(padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8), child: Text('لسه مفيش محادثات. ابدأ محادثة جديدة من القائمة التالية.')),
                for (final convo in conversations) ...[
                  _conversationTile(context, convo, byId),
                ],
                const Divider(height: 24),
                const Padding(padding: EdgeInsets.fromLTRB(16, 8, 16, 8), child: Text('ابدأ محادثة جديدة', style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold))),
                if (people.isEmpty) const ListTile(title: Text('لا يوجد مستخدمون آخرون حتى الآن')),
                for (final person in people.where((p) => !existing.contains(p['uid'])))
                  _personTile(context, person),
              ]);
            },
          );
        },
      ),
  );

  Widget _personTile(BuildContext context, Map<String, dynamic> person) {
    final uid = person['uid'] as String;
    final name = person['displayName'] as String? ?? 'مستخدم';
    final photo = person['photoUrl'] as String? ?? '';
    final online = person['isOnline'] == true;
    return ListTile(
      leading: _avatar(name, photo, online),
      title: Text(name, style: const TextStyle(fontWeight: FontWeight.bold)),
      subtitle: Text(online ? 'متصل الآن' : _lastSeen(person['lastSeenAt'])),
      trailing: const Icon(Icons.chevron_left),
      onTap: () => _openChat(context, uid, name),
    );
  }

  Widget _conversationTile(BuildContext context, Map<String, dynamic> convo, Map<String, Map<String, dynamic>> people) {
    final ids = List<String>.from(convo['participantIds'] ?? const []);
    final otherUid = ids.firstWhere((id) => id != store.currentUid, orElse: () => '');
    final person = people[otherUid] ?? const <String, dynamic>{};
    final name = person['displayName'] as String? ?? 'مستخدم';
    final photo = person['photoUrl'] as String? ?? '';
    final unread = (convo['unreadCounts'] as Map?)?[store.currentUid] ?? 0;
    return ListTile(
      leading: _avatar(name, photo, person['isOnline'] == true),
      title: Text(name, style: const TextStyle(fontWeight: FontWeight.bold)),
      subtitle: Text((convo['lastMessage'] ?? 'ابدأ المحادثة').toString(), maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: (unread is num && unread > 0) ? CircleAvatar(radius: 13, child: Text('$unread', style: const TextStyle(fontSize: 11))) : const Icon(Icons.chevron_left),
      onTap: () => _openChat(context, otherUid, name, conversationId: convo['id'] as String),
    );
  }

  Widget _avatar(String name, String photo, bool online) => Stack(children: [
    CircleAvatar(radius: 23, backgroundImage: photo.isEmpty ? null : NetworkImage(photo), child: photo.isEmpty ? Text(name.isEmpty ? '?' : name.substring(0, 1)) : null),
    if (online) Positioned(bottom: 0, left: 0, child: Container(width: 11, height: 11, decoration: BoxDecoration(color: Colors.greenAccent, shape: BoxShape.circle, border: Border.all(color: const Color(0xFF100D1B), width: 2)))),
  ]);

  String _lastSeen(dynamic value) {
    if (value == null) return 'غير متصل';
    try {
      final date = (value as dynamic).toDate() as DateTime;
      return 'آخر ظهور ${date.day}/${date.month} ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
    } catch (_) { return 'غير متصل'; }
  }

  Future<void> _openChat(BuildContext context, String uid, String name, {String? conversationId}) async {
    if (uid.isEmpty) return;
    try {
      final id = conversationId ?? await store.openPrivateConversation(uid);
      if (!context.mounted) return;
      await Navigator.push(context, MaterialPageRoute(builder: (_) => PrivateChatPage(store: store, conversationId: id, otherName: name, otherUid: uid)));
    } catch (e) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر فتح المحادثة: $e')));
    }
  }
}

class PrivateChatPage extends StatefulWidget {
  const PrivateChatPage({super.key, required this.store, required this.conversationId, required this.otherName, required this.otherUid});
  final ZikaStore store;
  final String conversationId;
  final String otherName; final String otherUid;
  @override State<PrivateChatPage> createState() => _PrivateChatPageState();
}

class _PrivateChatPageState extends State<PrivateChatPage> with WidgetsBindingObserver {
  final _text = TextEditingController();
  final _recorder = AudioRecorder();
  final _player = AudioPlayer();
  final _picker = ImagePicker();
  bool _sending = false;
  bool _recording = false;
  DateTime? _recordStarted;
  Timer? _recordLimitTimer;
  StreamSubscription<PlayerState>? _playerStateSubscription;
  String? _playingId;
  String? _loadedAudioId;
  String? _lastMarkedIncomingMessageId;
  late final Stream<List<Map<String, dynamic>>> _messagesStream;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _messagesStream = widget.store.watchPrivateMessages(widget.conversationId);
    widget.store.markPrivateConversationRead(widget.conversationId).catchError((_) {});
    _playerStateSubscription = _player.playerStateStream.listen((state) {
      if (state.processingState == ProcessingState.completed && mounted) {
        setState(() { _playingId = null; _loadedAudioId = null; });
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _recordLimitTimer?.cancel();
    _playerStateSubscription?.cancel();
    _text.dispose();
    _recorder.dispose();
    _player.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      widget.store.markPrivateConversationRead(widget.conversationId).catchError((_) {});
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: InkWell(onTap:()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>OtherUserProfileScreen(store:widget.store,userId:widget.otherUid))),child:Text(widget.otherName))),
    body: Column(children: [
      Expanded(child: StreamBuilder<List<Map<String, dynamic>>>(
        stream: _messagesStream,
        builder: (context, snapshot) {
          if (snapshot.hasError) return Center(child: Text('تعذر تحميل الرسائل: ${snapshot.error}'));
          if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
          final messages = snapshot.data!;
          final incoming = messages.where((message) =>
            message['senderUid'] != widget.store.currentUid && message['type'] != 'deleted').toList();
          if (incoming.isNotEmpty) {
            final latestIncomingId = incoming.last['id']?.toString();
            if (latestIncomingId != null && latestIncomingId != _lastMarkedIncomingMessageId) {
              _lastMarkedIncomingMessageId = latestIncomingId;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
                  widget.store.markPrivateConversationRead(widget.conversationId).catchError((_) {});
                }
              });
            }
          }
          if (messages.isEmpty) return const Center(child: Text('ابدأ أول محادثة بينكما 💜'));
          return ListView.builder(reverse: false, padding: const EdgeInsets.all(12), itemCount: messages.length,
            itemBuilder: (context, index) {
              final item = messages[index];
              final mine = item['senderUid'] == widget.store.currentUid;
              final type = item['type']?.toString() ?? 'text';
              final deleted = type == 'deleted';
              Widget content;
              if (type == 'audio') {
                content = Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(onPressed: () => _play(item['id'] as String, item['audioPath'] as String), icon: Icon(_playingId == item['id'] ? Icons.pause_circle : Icons.play_circle, size: 32)),
                  Text('رسالة صوتية • ${_duration((item['durationMs'] as num?)?.toInt() ?? 0)}'),
                ]);
              } else if (type == 'image') {
                content = FutureBuilder<Uint8List?>(future: widget.store.getPrivateMediaBytes(item['mediaPath'] as String), builder: (context, image) {
                  if (image.hasError) return const Text('تعذر تحميل الصورة');
                  if (!image.hasData) return const SizedBox(width: 160, height: 120, child: Center(child: CircularProgressIndicator()));
                  return ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.memory(image.data!, width: 210, fit: BoxFit.cover));
                });
              } else {
                content = Text(deleted ? 'تم حذف هذه الرسالة' : (item['text'] ?? '').toString(), style: TextStyle(color: deleted ? Colors.white54 : null, fontStyle: deleted ? FontStyle.italic : FontStyle.normal));
              }
              final cosmetics=Map<String,dynamic>.from((item['cosmetics'] as Map?)??const {});
              final goldBubble=cosmetics['chatBubble']=='bubble_gold';
              final goldName=cosmetics['nameFrame']=='name_gold';
              return GestureDetector(onLongPress: mine && !deleted ? () => _deleteMessage(item['id'] as String) : null,
                child: Align(alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                  child: Container(margin: const EdgeInsets.symmetric(vertical: 4), padding: const EdgeInsets.all(10),
                    constraints: const BoxConstraints(maxWidth: 290),
                    decoration: BoxDecoration(gradient:LinearGradient(colors:goldBubble?const [Color(0xFF7C2D12),Color(0xFF4A2C16)]:mine?const [Color(0xFF5B2CA0),Color(0xFF39205B)]:const [Color(0xFF2A2140),Color(0xFF211A32)]),borderRadius: BorderRadius.circular(14),border:Border.all(color:goldBubble?const Color(0xFFFFD166):Colors.white12,width:goldBubble?1.3:.6),boxShadow:goldBubble?[BoxShadow(color:const Color(0xFFFFD166).withOpacity(.16),blurRadius:10)]:null),
                    child: Column(crossAxisAlignment:CrossAxisAlignment.start,mainAxisSize:MainAxisSize.min,children:[if(!deleted)Padding(padding:const EdgeInsets.only(bottom:4),child:Align(alignment:Alignment.centerLeft,child:InkWell(onTap:mine?null:()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>OtherUserProfileScreen(store:widget.store,userId:widget.otherUid))),child:Text(mine?'أنت':widget.otherName,style:TextStyle(fontWeight:FontWeight.bold,fontSize:12,color:goldName?const Color(0xFFFFD166):const Color(0xFFD8B4FE)))))),content]),
                  ),
                ),
              );
            },
          );
        },
      )),
      SafeArea(child: Padding(padding: const EdgeInsets.all(8), child: Row(children: [
        IconButton(tooltip: 'إرسال صورة', onPressed: _sending || _recording ? null : _sendImage, icon: const Icon(Icons.image, color: Color(0xFFFFD166))),
        IconButton(tooltip: _recording ? 'إيقاف وإرسال التسجيل' : 'تسجيل صوتي', onPressed: _sending ? null : (_recording ? _stopAndSendVoice : _startVoice), color: _recording ? Colors.redAccent : const Color(0xFFFFD166), icon: Icon(_recording ? Icons.stop_circle : Icons.mic)),
        Expanded(child: TextField(controller: _text, enabled: !_sending && !_recording, maxLength: 4000, decoration: const InputDecoration(hintText: 'اكتب رسالة خاصة...', border: OutlineInputBorder(), counterText: ''), onSubmitted: (_) => _sendText())),
        IconButton(onPressed: _sending || _recording ? null : _sendText, icon: _sending ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.send)),
      ]))),
      if (_recording) const Padding(padding: EdgeInsets.only(bottom: 8), child: Text('جاري تسجيل الرسالة الصوتية… اضغط إيقاف للإرسال')),
    ]),
  );

  Future<void> _sendText() async {
    if (_sending || _text.text.trim().isEmpty) return;
    final value = _text.text;
    setState(() => _sending = true);
    try { await widget.store.sendPrivateText(widget.conversationId, value); _text.clear(); }
    catch (e) { _error('تعذر إرسال الرسالة: $e'); }
    finally { if (mounted) setState(() => _sending = false); }
  }

  Future<void> _sendImage() async {
    try {
      final image = await _picker.pickImage(source: ImageSource.gallery, imageQuality: 82, maxWidth: 1800);
      if (image == null) return;
      setState(() => _sending = true);
      await widget.store.sendPrivateImage(widget.conversationId, image.path);
    } catch (e) { _error('تعذر إرسال الصورة: $e'); }
    finally { if (mounted) setState(() => _sending = false); }
  }

  Future<void> _deleteMessage(String messageId) async {
    final confirmed = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('حذف الرسالة؟'), content: const Text('سيتم إخفاء محتوى الرسالة وحذف مرفقها من التخزين.'),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حذف'))],
    ));
    if (confirmed != true) return;
    try { await widget.store.deletePrivateMessage(widget.conversationId, messageId); }
    catch (e) { _error('تعذر حذف الرسالة: $e'); }
  }

  Future<void> _startVoice() async {
    try {
      if (!await _recorder.hasPermission()) { _error('اسمح للتطبيق باستخدام الميكروفون أولاً'); return; }
      final path = await widget.store.recordVoiceNote();
      await _recorder.start(const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 64000, sampleRate: 44100), path: path);
      _recordStarted = DateTime.now();
      if (mounted) setState(() => _recording = true);
      _recordLimitTimer?.cancel();
      _recordLimitTimer = Timer(const Duration(minutes: 5), _stopAndSendVoice);
    } catch (e) { _error('تعذر بدء التسجيل: $e'); }
  }

  Future<void> _stopAndSendVoice() async {
    if (!_recording) return;
    _recordLimitTimer?.cancel();
    _recordLimitTimer = null;
    setState(() { _recording = false; _sending = true; });
    String? recordedPath;
    try {
      recordedPath = await _recorder.stop();
      if (recordedPath == null || _recordStarted == null) throw StateError('لم يتم حفظ التسجيل');
      final duration = DateTime.now().difference(_recordStarted!).inMilliseconds;
      if (duration < 500) throw StateError('التسجيل قصير جدًا');
      if (duration > 301000) throw StateError('الحد الأقصى للرسالة الصوتية 5 دقائق');
      await widget.store.sendPrivateVoice(widget.conversationId, recordedPath, durationMs: duration.clamp(500, 300000).toInt());
    } catch (e) {
      if (recordedPath != null) {
        try { await File(recordedPath).delete(); } catch (_) {}
      }
      _error('تعذر إرسال الرسالة الصوتية: $e');
    }
    finally { _recordStarted = null; if (mounted) setState(() => _sending = false); }
  }

  Future<void> _play(String id, String storagePath) async {
    try {
      if (_loadedAudioId == id) {
        if (_player.playing) {
          await _player.pause();
          if (mounted) setState(() => _playingId = null);
        } else {
          if (mounted) setState(() => _playingId = id);
          unawaited(_player.play());
        }
        return;
      }
      setState(() { _playingId = id; _loadedAudioId = id; });
      final localPath = await widget.store.downloadPrivateMedia(storagePath);
      await _player.setFilePath(localPath);
      if (mounted) setState(() => _playingId = id);
      unawaited(_player.play());
    } catch (e) {
      if (mounted) setState(() { _playingId = null; _loadedAudioId = null; });
      _error('تعذر تشغيل الرسالة الصوتية: $e');
    }
  }

  void _error(String message) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message))); }
  String _duration(int ms) { final seconds = (ms / 1000).ceil(); return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}'; }
}
