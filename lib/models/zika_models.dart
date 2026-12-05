
import 'package:cloud_firestore/cloud_firestore.dart';

class ZikaUser {
  ZikaUser({
    required this.id,
    required this.name,
    this.coins = 1000,
    this.level = 1,
    this.vipLevel = 0,
    this.isOwner = false,
    this.isBanned = false,
  });

  final String id;
  String name;
  int coins;
  int level;
  int vipLevel;
  int supportSpentCoins = 0;
  bool isOwner;
  bool isBanned;
}

class ZikaRoom {
  ZikaRoom({
    required this.id,
    required this.name,
    required this.ownerId,
    this.isPrivate = false,
    this.pin = '',
    this.support = 0,
    this.level = 1,
    this.adminIds = const [],
    this.micCount = 5,
  });

  final String id;
  String name;
  final String ownerId;
  bool isPrivate;
  String pin;
  int support;
  int level;
  final List<String> adminIds;
  int micCount;

  int get nextLevelAt => level * 10000;
  double get progress => (support % 10000) / 10000;

  factory ZikaRoom.fromFirestore(
      DocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data() ?? {};
    final support = (d['supportCoins'] as num?)?.toInt() ?? 0;

    return ZikaRoom(
      id: doc.id,
      name: (d['title'] ?? 'غرفة بدون اسم').toString(),
      ownerId: (d['ownerId'] ?? '').toString(),
      isPrivate: d['isPrivate'] == true,
      support: support,
      level: (support ~/ 10000) + 1,
      adminIds: (d['adminIds'] as List? ?? const [])
          .map((e) => e.toString())
          .toList(),
      micCount: (d['micCount'] as num?)?.toInt() ?? 5,
    );
  }
}

class ZikaMessage {
  ZikaMessage({
    required this.sender,
    required this.text,
    required this.time,
    this.senderId = '',
    this.kind = 'text',
    this.cosmetics = const {},
  });

  final String sender;
  final String senderId;
  final String text;
  final DateTime time;
  final String kind;
  final Map<String, dynamic> cosmetics;

  factory ZikaMessage.fromFirestore(
      DocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data() ?? {};
    final stamp = d['createdAt'];

    return ZikaMessage(
      sender: (d['senderName'] ?? 'مستخدم').toString(),
      senderId: (d['senderId'] ?? '').toString(),
      text: (d['text'] ?? '').toString(),
      time: stamp is Timestamp ? stamp.toDate() : DateTime.now(),
      kind: (d['type'] ?? 'text').toString(),
      cosmetics: Map<String, dynamic>.from(
          (d['cosmetics'] as Map?) ?? const {}),
    );
  }
}

class GiftRecord {
  GiftRecord({
    required this.from,
    required this.to,
    required this.roomId,
    required this.coins,
    required this.createdAt,
  });

  final String from;
  final String to;
  final String roomId;
  final int coins;
  final DateTime createdAt;
}
