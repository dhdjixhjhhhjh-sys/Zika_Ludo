import {onCall, HttpsError} from 'firebase-functions/v2/https';
import {onSchedule} from 'firebase-functions/v2/scheduler';
import * as functionsV1 from 'firebase-functions/v1';
import {setGlobalOptions} from 'firebase-functions/v2';
import {onDocumentCreated, onDocumentWritten} from 'firebase-functions/v2/firestore';
import {createHash, randomUUID} from 'node:crypto';
import {defineSecret} from 'firebase-functions/params';
import {RtcTokenBuilder, RtcRole} from 'agora-access-token';
import * as admin from 'firebase-admin';

admin.initializeApp();
setGlobalOptions({region: 'europe-west1', maxInstances: 10});
const db = admin.firestore();
const AGORA_APP_ID = defineSecret('AGORA_APP_ID');
const AGORA_APP_CERTIFICATE = defineSecret('AGORA_APP_CERTIFICATE');
const VIP_THRESHOLDS: Record<number, number> = {1:50000,2:125000,3:250000,4:500000,5:1000000,6:2500000,7:5000000};

// Keep a safe, read-only directory separate from private account documents.
export const syncPublicProfile = onDocumentWritten('users/{uid}', async (event) => {
 const after = event.data?.after;
 const uid = event.params.uid;
 if (!after?.exists || after.data()?.isBanned === true) {
  await db.doc(`publicProfiles/${uid}`).delete().catch(() => undefined);
  return;
 }
 const data = after.data()!;
 await db.doc(`publicProfiles/${uid}`).set({
  uid,
  displayName: String(data.displayName ?? 'مستخدم'),
  photoUrl: String(data.photoUrl ?? ''),
  coverUrl: String(data.coverUrl ?? ''),
  level: Number(data.level ?? 0),
  vipLevel: Number(data.vipLevel ?? 0),
  isOnline: data.isOnline === true,
  lastSeenAt: data.lastSeenAt ?? null,
  activeShopItems: data.activeShopItems && typeof data.activeShopItems === 'object'
    ? data.activeShopItems : {},
  profileFrame: String(data.profileFrame ?? 'none'),
  updatedAt: admin.firestore.FieldValue.serverTimestamp(),
 }, {merge: false});
});

// Create a server-owned profile and starter wallet after any Firebase Auth signup.
export const initializeUserProfile = functionsV1.region('europe-west1').auth.user().onCreate(async (user) => {
 const userRef = db.doc(`users/${user.uid}`);
 const walletRef = db.doc(`wallets/${user.uid}`);
 await db.runTransaction(async (tx) => {
  const existing = await tx.get(userRef);
  if (existing.exists) return;
  tx.create(userRef, {
   uid: user.uid,
   displayName: user.displayName ?? (user.phoneNumber ?? 'مستخدم جديد'),
   photoUrl: user.photoURL ?? null,
   createdAt: admin.firestore.FieldValue.serverTimestamp(),
   isBanned: false, isOwner: false, level: 0, vipLevel: 0,
   levelPoints: 0, supportSpentCoins: 0, freeRoomBackgrounds: ['free_classic','free_night'],
  });
  tx.create(db.doc(`users/${user.uid}/inventory/free_classic`),{itemId:'free_classic',category:'roomBackground',name:'الخلفية الكلاسيكية',price:0,active:true,free:true});
  tx.create(db.doc(`users/${user.uid}/inventory/free_night`),{itemId:'free_night',category:'roomBackground',name:'خلفية الليل',price:0,active:false,free:true});
  tx.create(walletRef, {coins: 1000, updatedAt: admin.firestore.FieldValue.serverTimestamp()});
 });
});
function uidOf(req: any): string { if (!req.auth) throw new HttpsError('unauthenticated','سجل الدخول أولاً'); return req.auth.uid; }
function requireAdmin(req: any): string { const uid=uidOf(req); if (req.auth?.token?.superAdmin !== true) throw new HttpsError('permission-denied','هذه العملية للمالك فقط'); return uid; }
function vipFor(spent: number): number { let level=0; for (const [k,v] of Object.entries(VIP_THRESHOLDS)) if (spent>=v) level=Math.max(level,Number(k)); return level; }
function timestampAtOrAfter(left?: admin.firestore.Timestamp, right?: admin.firestore.Timestamp): boolean {
 if (!left || !right) return false;
 return left.seconds > right.seconds || (left.seconds === right.seconds && left.nanoseconds >= right.nanoseconds);
}


export const createRoom = onCall(async req=>{
 const uid=uidOf(req);const {title,isPrivate,pin}=req.data??{};if(typeof title!=='string'||!title.trim()||title.trim().length>100||typeof isPrivate!=='boolean'||(isPrivate&&(typeof pin!=='string'||!/^\d{6}$/.test(pin))))throw new HttpsError('invalid-argument','اسم الغرفة أو كلمة المرور غير صحيحة');
 const user=await db.doc(`users/${uid}`).get();if(!user.exists||user.data()?.isBanned===true)throw new HttpsError('permission-denied','الحساب غير متاح');
 const ref=db.collection('rooms').doc();await ref.create({title:title.trim(),ownerId:uid,ownerName:String(user.data()?.displayName??'مستخدم'),isPrivate,memberIds:[uid],pinHash:isPrivate?createHash('sha256').update(pin).digest('hex'):null,supportCoins:0,description:'',micCount:5,adminIds:[],memberControls:{},createdAt:admin.firestore.FieldValue.serverTimestamp(),updatedAt:admin.firestore.FieldValue.serverTimestamp()});return {ok:true,roomId:ref.id};
});

// Verify a private-room PIN on the server, then add the signed-in user as a member.
export const joinPrivateRoom = onCall(async (req) => {
 const uid = uidOf(req);
 const {roomId, pin} = req.data ?? {};
 if (typeof roomId !== 'string' || typeof pin !== 'string' || !/^\d{6}$/.test(pin)) {
  throw new HttpsError('invalid-argument', 'رمز الدخول يجب أن يتكون من 6 أرقام');
 }
 const roomRef = db.doc(`rooms/${roomId}`);
 await db.runTransaction(async (tx) => {
  const snap = await tx.get(roomRef);
  if (!snap.exists) throw new HttpsError('not-found', 'الغرفة غير موجودة');
  const room = snap.data()!;
  if (room.isPrivate !== true) return;
  const submittedHash=createHash('sha256').update(pin).digest('hex');
  if (room.pinHash ? room.pinHash !== submittedHash : room.pin !== pin) throw new HttpsError('permission-denied', 'رمز الدخول غير صحيح');
  const userSnap = await tx.get(db.doc(`users/${uid}`));
  if (!userSnap.exists || userSnap.data()?.isBanned === true) throw new HttpsError('permission-denied', 'الحساب غير مسموح له بالدخول');
  tx.update(roomRef, {memberIds: admin.firestore.FieldValue.arrayUnion(uid)});
 });
 return {ok: true};
});

// Return selectable people who have participated in this room (without exposing wallet data).
export const getRoomGiftRecipients = onCall(async (req) => {
 const uid = uidOf(req);
 const {roomId} = req.data ?? {};
 if (typeof roomId !== 'string' || !roomId) throw new HttpsError('invalid-argument', 'الغرفة غير صحيحة');
 const roomSnap = await db.doc(`rooms/${roomId}`).get();
 if (!roomSnap.exists) throw new HttpsError('not-found', 'الغرفة غير موجودة');
 const room = roomSnap.data()!;
 if (room.isPrivate === true && !(room.memberIds ?? []).includes(uid)) throw new HttpsError('permission-denied', 'لست عضوًا في هذه الغرفة');
 const messageSnap = await db.collection(`rooms/${roomId}/messages`).orderBy('createdAt', 'desc').limit(100).get();
 const ids = new Set<string>([String(room.ownerId ?? '')]);
 for (const doc of messageSnap.docs) { const senderId = doc.data().senderId; if (typeof senderId === 'string' && senderId) ids.add(senderId); }
 ids.delete(uid); ids.delete('');
 const recipients = await Promise.all([...ids].slice(0, 50).map(async (targetUid) => {
  const userSnap = await db.doc(`users/${targetUid}`).get();
  if (!userSnap.exists || userSnap.data()?.isBanned === true) return null;
  return {uid: targetUid, displayName: String(userSnap.data()?.displayName ?? 'مستخدم')};
 }));
 return {recipients: recipients.filter(Boolean)};
});

// Gifts are processed atomically. Client apps cannot directly change wallet balances.
export const sendGift = onCall(async (req) => {
 const fromUid=uidOf(req); const {roomId,toUid,amount,giftId}=req.data ?? {};
 const giftCatalog: Record<string,{name:string,emoji:string,amount:number}> = {rose:{name:'وردة',emoji:'🌹',amount:10},heart:{name:'قلب',emoji:'💖',amount:20},coffee:{name:'قهوة',emoji:'☕',amount:30},choco:{name:'شوكولاتة',emoji:'🍫',amount:40},star:{name:'نجمة',emoji:'⭐',amount:50},crown:{name:'تاج',emoji:'👑',amount:100},cake:{name:'كيكة',emoji:'🎂',amount:150},teddy:{name:'دبدوب',emoji:'🧸',amount:200},bouquet:{name:'بوكيه',emoji:'💐',amount:300},ring:{name:'خاتم',emoji:'💍',amount:500},diamond:{name:'ألماسة',emoji:'💎',amount:750},rocket:{name:'صاروخ',emoji:'🚀',amount:1000},car:{name:'سيارة',emoji:'🏎️',amount:1500},lion:{name:'أسد',emoji:'🦁',amount:2000},unicorn:{name:'يونيكورن',emoji:'🦄',amount:3000},yacht:{name:'يخت',emoji:'🛥️',amount:5000},plane:{name:'طائرة',emoji:'✈️',amount:7500},castle:{name:'قلعة',emoji:'🏰',amount:10000},phoenix:{name:'طائر النار',emoji:'🦅',amount:15000},dragon:{name:'تنين',emoji:'🐉',amount:20000},universe:{name:'مجرة',emoji:'🌌',amount:30000},rocketship:{name:'مركبة فضاء',emoji:'🛸',amount:40000},royal:{name:'عرش ملكي',emoji:'💺',amount:50000},treasure:{name:'كنز',emoji:'💰',amount:75000},palace:{name:'قصر ذهبي',emoji:'🏯',amount:100000}};
 const gift = typeof giftId === 'string' ? giftCatalog[giftId] : undefined;
 if (typeof roomId!=='string'||typeof toUid!=='string'||!gift||amount!==gift.amount) throw new HttpsError('invalid-argument','الهدية المختارة غير صحيحة');
 if (fromUid===toUid) throw new HttpsError('failed-precondition','لا يمكن إرسال هدية لنفسك');
 const fromRef=db.doc(`users/${fromUid}`), toRef=db.doc(`users/${toUid}`), roomRef=db.doc(`rooms/${roomId}`);
 return db.runTransaction(async tx=>{
  const [fromSnap,toSnap,roomSnap]=await Promise.all([tx.get(fromRef),tx.get(toRef),tx.get(roomRef)]);
  if(!fromSnap.exists||!toSnap.exists||!roomSnap.exists) throw new HttpsError('not-found','الحساب أو الغرفة غير موجودة');
  const from=fromSnap.data()!, to=toSnap.data()!, room=roomSnap.data()!;
  if(from.isBanned===true||to.isBanned===true) throw new HttpsError('permission-denied','الحساب موقوف');
  if(!(room.memberIds??[]).includes(fromUid)||!(room.memberIds??[]).includes(toUid)) throw new HttpsError('permission-denied','يجب أن يكون المرسل والمستلم قد انضما إلى الغرفة');
  const walletRef=db.doc(`wallets/${fromUid}`), recipientWalletRef=db.doc(`wallets/${toUid}`);
  const [walletSnap,recipientWalletSnap]=await Promise.all([tx.get(walletRef),tx.get(recipientWalletRef)]);
  const isSuperAdmin = req.auth?.token?.superAdmin === true;
  const balance=Number(walletSnap.data()?.coins??0);
  if(!isSuperAdmin && balance<amount) throw new HttpsError('failed-precondition','رصيدك لا يكفي');
  const configSnap=await tx.get(db.doc('levelConfig/default'));
  // Track lifetime gifts sent from this user to this recipient for relationship eligibility.
  const pairSupportId = createHash('sha256').update(`${fromUid}\0${toUid}`).digest('hex');
  const pairSupportRef = db.doc(`relationshipSupport/${pairSupportId}`);
  const pairSupportSnap = await tx.get(pairSupportRef);
  const pairSupportTotal = Number(pairSupportSnap.data()?.totalCoins ?? 0) + amount;
  const spent=Number(from.supportSpentCoins??0)+amount;
  const oldRoomSupport=Number(room.supportCoins??0), newRoomSupport=oldRoomSupport+amount;
  const pointsPerCoin=Number(configSnap.data()?.ownerLevelPointsPerCoin??1);
  const oldPoints=Number(from.levelPoints??0), newPoints=oldPoints+Math.floor(amount*pointsPerCoin);
  const thresholds=(configSnap.data()?.thresholds??[0,1000,5000,15000,30000,60000,100000,200000]) as number[];
  let level=0; for(let i=0;i<thresholds.length;i++) if(newPoints>=Number(thresholds[i])) level=i;
  const vip=vipFor(spent);
  tx.set(pairSupportRef,{fromUid,toUid,totalCoins:pairSupportTotal,updatedAt:admin.firestore.FieldValue.serverTimestamp()},{merge:true});
  // The owner has unlimited spending on the server; never store a fake huge balance.
  if (!isSuperAdmin) {
   tx.set(walletRef,{coins:balance-amount,updatedAt:admin.firestore.FieldValue.serverTimestamp()},{merge:true});
  }
  tx.set(recipientWalletRef,{coins:Number(recipientWalletSnap.data()?.coins??0)+Math.floor(amount*.4),updatedAt:admin.firestore.FieldValue.serverTimestamp()},{merge:true});
  tx.update(fromRef,{supportSpentCoins:spent,levelPoints:newPoints,level,vipLevel:vip});
  tx.update(roomRef,{supportCoins:newRoomSupport,updatedAt:admin.firestore.FieldValue.serverTimestamp()});
  const ledgerRef=db.collection('giftLedger').doc();
  tx.create(ledgerRef,{fromUid,toUid,roomId,amount,giftId,giftName:gift.name,giftEmoji:gift.emoji,animated:amount>=20,recipientShare:Math.floor(amount*.4),createdAt:admin.firestore.FieldValue.serverTimestamp()});
  const giftMessageRef=db.collection(`rooms/${roomId}/messages`).doc();
  tx.create(giftMessageRef,{senderId:fromUid,senderName:String(from.displayName??'مستخدم'),text:`${gift.emoji} أرسل ${gift.name} إلى ${String(to.displayName??'مستخدم')} 🎁`,type:'gift',createdAt:admin.firestore.FieldValue.serverTimestamp(),giftId,animated:amount>=20});
  return {ok:true,level,vipLevel:vip,spentCoins:spent,unlimitedCoins:isSuperAdmin};
 });
});

export const setMyProfileFrame = onCall(async req => {
 const uid = uidOf(req); const {frameId} = req.data ?? {};
 if (typeof frameId !== 'string' || !['frame_violet','frame_gold'].includes(frameId)) throw new HttpsError('invalid-argument','الإطار غير صحيح');
 const userRef=db.doc(`users/${uid}`),inventoryRef=db.doc(`users/${uid}/inventory/${frameId}`);
 await db.runTransaction(async tx=>{
  const [userSnap,inventorySnap]=await Promise.all([tx.get(userRef),tx.get(inventoryRef)]);
  if(!userSnap.exists||userSnap.data()?.isBanned===true)throw new HttpsError('permission-denied','الحساب غير متاح');
  if(!inventorySnap.exists)throw new HttpsError('failed-precondition','يجب شراء الإطار أولاً');
  const activeShopItems = Object.assign({}, (userSnap.data()?.activeShopItems ?? {}));
  activeShopItems.profileFrame = frameId;
  tx.update(userRef,{profileFrame:frameId,activeShopItems,updatedAt:admin.firestore.FieldValue.serverTimestamp()});
  tx.update(inventoryRef,{active:true,activatedAt:admin.firestore.FieldValue.serverTimestamp()});
 });
 return {ok:true,frameId};
});

export const setUserVip = onCall(async req=>{
 const adminUid=requireAdmin(req); const {targetUid,vipLevel}=req.data??{};
 if(typeof targetUid!=='string'||!Number.isInteger(vipLevel)||vipLevel<0||vipLevel>7) throw new HttpsError('invalid-argument','المستوى غير صحيح');
 const ref=db.doc(`users/${targetUid}`);
 await db.runTransaction(async tx=>{const snap=await tx.get(ref);if(!snap.exists)throw new HttpsError('not-found','المستخدم غير موجود');if(snap.data()?.isOwner===true)throw new HttpsError('failed-precondition','لا تعدّل حساب المالك من هذه العملية');tx.update(ref,{vipLevel});tx.create(db.collection('adminLogs').doc(),{adminUid,action:'setVip',targetUid,vipLevel,createdAt:admin.firestore.FieldValue.serverTimestamp()});});
 return {ok:true};
});
export const renameUser = onCall(async req=>{
 const adminUid=requireAdmin(req); const {targetUid,newName}=req.data??{};
 if(typeof targetUid!=='string'||typeof newName!=='string'||!newName.trim()||newName.trim().length>50) throw new HttpsError('invalid-argument','الاسم يجب أن يكون من 1 إلى 50 حرفًا');
 const ref=db.doc(`users/${targetUid}`);
 await db.runTransaction(async tx=>{const snap=await tx.get(ref);if(!snap.exists)throw new HttpsError('not-found','المستخدم غير موجود');if(targetUid===adminUid||snap.data()?.isOwner===true)throw new HttpsError('failed-precondition','لا يمكن تغيير اسم حساب المالك');tx.update(ref,{displayName:newName.trim()});tx.create(db.collection('adminLogs').doc(),{adminUid,action:'renameUser',targetUid,newName:newName.trim(),createdAt:admin.firestore.FieldValue.serverTimestamp()});});
 return {ok:true};
});

export const setUserBan = onCall(async req=>{
 const adminUid=requireAdmin(req); const {targetUid,banned}=req.data??{};
 if(typeof targetUid!=='string'||typeof banned!=='boolean')throw new HttpsError('invalid-argument','بيانات الحظر غير صحيحة');
 const ref=db.doc(`users/${targetUid}`); await db.runTransaction(async tx=>{const snap=await tx.get(ref);if(!snap.exists)throw new HttpsError('not-found','المستخدم غير موجود');if(targetUid===adminUid||snap.data()?.isOwner===true)throw new HttpsError('failed-precondition','لا يمكن حظر المالك');tx.update(ref,{isBanned:banned});tx.create(db.collection('adminLogs').doc(),{adminUid,action:banned?'ban':'unban',targetUid,createdAt:admin.firestore.FieldValue.serverTimestamp()});});return {ok:true};
});
export const updateLevelConfig = onCall(async req=>{
 const adminUid=requireAdmin(req); const {thresholds,ownerLevelPointsPerCoin}=req.data??{};
 if(!Array.isArray(thresholds)||thresholds.length<2||thresholds.length>30||thresholds.some((n:any)=>!Number.isSafeInteger(n)||n<0)||thresholds.some((n:number,i:number)=>i>0&&n<=thresholds[i-1])||typeof ownerLevelPointsPerCoin!=='number'||ownerLevelPointsPerCoin<=0||ownerLevelPointsPerCoin>1000) throw new HttpsError('invalid-argument','إعدادات الليفل غير صحيحة');
 await db.doc('levelConfig/default').set({thresholds,ownerLevelPointsPerCoin,updatedAt:admin.firestore.FieldValue.serverTimestamp(),updatedBy:adminUid},{merge:true});return {ok:true};
});

// Hourly 100-coin reward; capped at 24 hours of offline accrual until owner selects a different cap.
export const hourlyRewards = onSchedule('every 60 minutes', async()=>{
 const cfg=(await db.doc('levelConfig/rewards').get()).data()??{};
 const rewardCoins=Number(cfg.coinsPerHour??100), capHours=Number(cfg.maxAccrualHours??24);
 const now=admin.firestore.Timestamp.now(); const users=await db.collection('users').where('isBanned','==',false).get();
 for(const userDoc of users.docs){
  await db.runTransaction(async tx=>{
   const ref=userDoc.ref, snap=await tx.get(ref); if(!snap.exists)return;
   const data=snap.data()!; if (data.isOwner === true) return; const last=data.lastRewardAt as admin.firestore.Timestamp|undefined;
   const elapsed=last?Math.floor((now.toMillis()-last.toMillis())/3600000):1;
   const hours=Math.max(0,Math.min(capHours,elapsed)); if(hours<1)return;
   const walletRef=db.doc(`wallets/${userDoc.id}`), wallet=await tx.get(walletRef);
   tx.set(walletRef,{coins:Number(wallet.data()?.coins??0)+hours*rewardCoins,updatedAt:now},{merge:true});
   tx.update(ref,{lastRewardAt:now});
   tx.create(db.collection('rewardLedger').doc(),{uid:userDoc.id,hours,coins:hours*rewardCoins,createdAt:now});
  });
 }
});


// Relationship rings: eligibility is based on lifetime gifts sent to this exact user.
const RING_TYPES = ['brotherhood', 'couple', 'best_friends', 'loyalty'] as const;
type RingType = typeof RING_TYPES[number];
const RING_NAMES: Record<RingType, string> = {
 brotherhood: 'خاتم الأخوة', couple: 'خاتم الكابلز',
 best_friends: 'خاتم البيست فريند', loyalty: 'خاتم الوفاء',
};

export const requestRelationshipRing = onCall(async req => {
 const uid = uidOf(req); const {toUid, ringType} = req.data ?? {};
 if (typeof toUid !== 'string' || !toUid || toUid === uid || !RING_TYPES.includes(ringType))
  throw new HttpsError('invalid-argument', 'بيانات طلب الخاتم غير صحيحة');
 const supportId = createHash('sha256').update(`${uid}\0${toUid}`).digest('hex');
 const ringItemId:Record<RingType,string>={brotherhood:'ring_brotherhood',couple:'ring_couple',best_friends:'ring_best_friends',loyalty:'ring_loyalty'};
 const supportRef=db.doc(`relationshipSupport/${supportId}`),targetRef=db.doc(`users/${toUid}`),senderRef=db.doc(`users/${uid}`);
 const inventoryRef=db.doc(`users/${uid}/inventory/${ringItemId[ringType as RingType]}`);
 const pendingQuery=db.collection('relationshipRequests').where('fromUid','==',uid).where('toUid','==',toUid).where('status','==','pending').limit(1);
 const requestRef=db.collection('relationshipRequests').doc();
 await db.runTransaction(async tx=>{
  const [supportSnap,targetSnap,senderSnap,inventorySnap,pendingSnap]=await Promise.all([
   tx.get(supportRef),tx.get(targetRef),tx.get(senderRef),tx.get(inventoryRef),tx.get(pendingQuery),
  ]);
  if(!inventorySnap.exists)throw new HttpsError('failed-precondition','اشترِ الخاتم المناسب من المتجر أولاً');
  if(inventorySnap.data()?.active===true)throw new HttpsError('failed-precondition','هذا الخاتم مستخدم بالفعل في طلب أو علاقة أخرى');
  if(!targetSnap.exists||!senderSnap.exists||targetSnap.data()?.isBanned===true||senderSnap.data()?.isBanned===true)
   throw new HttpsError('not-found','المستخدم غير متاح');
  if(Number(supportSnap.data()?.totalCoins??0)<50000)
   throw new HttpsError('failed-precondition','يجب أن يصل دعمك لهذا المستخدم إلى 50,000 عملة أولاً');
  if(senderSnap.data()?.relationshipId||targetSnap.data()?.relationshipId)
   throw new HttpsError('failed-precondition','أحد المستخدمين مرتبط بالفعل');
  if(!pendingSnap.empty)throw new HttpsError('already-exists','لديك طلب معلّق لهذا المستخدم');
  tx.create(requestRef,{fromUid:uid,toUid,ringType,ringItemId:ringItemId[ringType as RingType],ringName:RING_NAMES[ringType as RingType],status:'pending',createdAt:admin.firestore.FieldValue.serverTimestamp()});
  tx.update(inventoryRef,{active:true,linkedRequestId:requestRef.id});
 });
 return {ok:true,requestId:requestRef.id,ringName:RING_NAMES[ringType as RingType]};
});

export const respondRelationshipRing = onCall(async req => {
 const uid = uidOf(req); const {requestId, accept} = req.data ?? {};
 if (typeof requestId !== 'string' || typeof accept !== 'boolean') throw new HttpsError('invalid-argument','الرد غير صحيح');
 const requestRef = db.doc(`relationshipRequests/${requestId}`);
 return db.runTransaction(async tx => {
  const requestSnap = await tx.get(requestRef);
  if (!requestSnap.exists) throw new HttpsError('not-found','الطلب غير موجود');
  const request = requestSnap.data()!;
  if (request.toUid !== uid || request.status !== 'pending') throw new HttpsError('permission-denied','هذا الطلب غير متاح لك');
  const fromRef = db.doc(`users/${request.fromUid}`), toRef = db.doc(`users/${request.toUid}`);
  const ringInventoryRef=request.ringItemId?db.doc(`users/${request.fromUid}/inventory/${request.ringItemId}`):null;
  const [fromSnap,toSnap,ringInventorySnap] = await Promise.all([
   tx.get(fromRef),tx.get(toRef),ringInventoryRef?tx.get(ringInventoryRef):Promise.resolve(null),
  ]);
  if (!fromSnap.exists || !toSnap.exists) throw new HttpsError('not-found','أحد الحسابين غير موجود');
  if (!accept) {
   tx.update(requestRef,{status:'declined',respondedAt:admin.firestore.FieldValue.serverTimestamp()});
   if(ringInventoryRef&&ringInventorySnap?.exists)tx.update(ringInventoryRef,{active:false,linkedRequestId:admin.firestore.FieldValue.delete()});
   return {ok:true,status:'declined'};
  }
  if (fromSnap.data()?.relationshipId || toSnap.data()?.relationshipId) throw new HttpsError('failed-precondition','أحد المستخدمين ارتبط بشخص آخر بالفعل');
  const relationshipRef = db.collection('relationships').doc();
  const ringType = request.ringType as RingType;
  const relationship = {userIds:[request.fromUid,request.toUid],ringType,ringItemId:request.ringItemId,ringOwnerUid:request.fromUid,ringName:RING_NAMES[ringType],startedAt:admin.firestore.FieldValue.serverTimestamp(),active:true};
  tx.create(relationshipRef,relationship);
  tx.update(fromRef,{relationshipId:relationshipRef.id,relationshipType:ringType,relationshipPartnerUid:request.toUid});
  tx.update(toRef,{relationshipId:relationshipRef.id,relationshipType:ringType,relationshipPartnerUid:request.fromUid});
  tx.update(requestRef,{status:'accepted',relationshipId:relationshipRef.id,respondedAt:admin.firestore.FieldValue.serverTimestamp()});
  return {ok:true,status:'accepted',relationshipId:relationshipRef.id,ringName:RING_NAMES[ringType]};
 });
});

export const endRelationshipRing = onCall(async req => {
 const uid = uidOf(req); const {relationshipId} = req.data ?? {};
 if (typeof relationshipId !== 'string' || !relationshipId) throw new HttpsError('invalid-argument','العلاقة غير صحيحة');
 const relationshipRef = db.doc(`relationships/${relationshipId}`);
 await db.runTransaction(async tx => {
  const relSnap = await tx.get(relationshipRef);
  if (!relSnap.exists) throw new HttpsError('not-found','العلاقة غير موجودة');
  const rel = relSnap.data()!; const ids = (rel.userIds ?? []) as string[];
  if (!ids.includes(uid) || rel.active !== true) throw new HttpsError('permission-denied','لا يمكنك إنهاء هذه العلاقة');
  const userRefs = ids.map(id => db.doc(`users/${id}`));
  const userSnaps = await Promise.all(userRefs.map(ref => tx.get(ref)));
  const ringInventoryRef=rel.ringItemId&&rel.ringOwnerUid?db.doc(`users/${rel.ringOwnerUid}/inventory/${rel.ringItemId}`):null;
  const ringInventorySnap=ringInventoryRef?await tx.get(ringInventoryRef):null;
  userSnaps.forEach((userSnap,index) => {
   if (userSnap.exists && userSnap.data()?.relationshipId === relationshipId)
    tx.update(userRefs[index],{relationshipId:admin.firestore.FieldValue.delete(),relationshipType:admin.firestore.FieldValue.delete(),relationshipPartnerUid:admin.firestore.FieldValue.delete()});
  });
  if(ringInventoryRef&&ringInventorySnap?.exists)tx.update(ringInventoryRef,{active:false,linkedRequestId:admin.firestore.FieldValue.delete()});
  tx.update(relationshipRef,{active:false,endedAt:admin.firestore.FieldValue.serverTimestamp(),endedBy:uid});
 });
 return {ok:true};
});


export const joinRoom = onCall(async req=>{
 const uid=uidOf(req); const roomId=req.data?.roomId; if(typeof roomId!=='string') throw new HttpsError('invalid-argument','الغرفة غير صحيحة');
 const roomRef=db.doc(`rooms/${roomId}`), userRef=db.doc(`users/${uid}`), presenceRef=db.doc(`rooms/${roomId}/presence/${uid}`);
 await db.runTransaction(async tx=>{const [roomSnap,userSnap]=await Promise.all([tx.get(roomRef),tx.get(userRef)]);if(!roomSnap.exists||!userSnap.exists)throw new HttpsError('not-found','الغرفة غير موجودة');if(userSnap.data()?.isBanned===true)throw new HttpsError('permission-denied','الحساب موقوف');const room=roomSnap.data()!;if(room.isPrivate===true&&!(room.memberIds??[]).includes(uid))throw new HttpsError('permission-denied','أدخل رمز الغرفة الخاصة أولاً');tx.set(presenceRef,{uid,joinedAt:admin.firestore.FieldValue.serverTimestamp(),lastActiveAt:admin.firestore.FieldValue.serverTimestamp()},{merge:true});tx.update(roomRef,{memberIds:admin.firestore.FieldValue.arrayUnion(uid),updatedAt:admin.firestore.FieldValue.serverTimestamp()});});
 return {ok:true};
});
export const heartbeatRoom = onCall(async req=>{
 const uid=uidOf(req);const roomId=req.data?.roomId;
 if(typeof roomId!=='string'||!roomId)throw new HttpsError('invalid-argument','الغرفة غير صحيحة');
 const roomRef=db.doc(`rooms/${roomId}`),userRef=db.doc(`users/${uid}`);
 const presenceRef=db.doc(`rooms/${roomId}/presence/${uid}`),seatRef=db.doc(`rooms/${roomId}/micSeats/${uid}`);
 const now=admin.firestore.FieldValue.serverTimestamp();
 await db.runTransaction(async tx=>{
  const [roomSnap,userSnap,presenceSnap,seatSnap]=await Promise.all([tx.get(roomRef),tx.get(userRef),tx.get(presenceRef),tx.get(seatRef)]);
  if(!roomSnap.exists||!userSnap.exists)throw new HttpsError('not-found','الغرفة أو الحساب غير موجود');
  if(userSnap.data()?.isBanned===true)throw new HttpsError('permission-denied','الحساب موقوف');
  if(roomSnap.data()?.isPrivate===true&&!(roomSnap.data()?.memberIds??[]).includes(uid))throw new HttpsError('permission-denied','لست عضوًا في الغرفة الخاصة');
  if(!presenceSnap.exists)throw new HttpsError('failed-precondition','يجب الانضمام إلى الغرفة أولاً');
  tx.update(presenceRef,{lastActiveAt:now});
  if(seatSnap.exists)tx.update(seatRef,{lastActiveAt:now});
 });
 return {ok:true};
});

export const leaveRoom = onCall(async req=>{
 const uid=uidOf(req); const roomId=req.data?.roomId;if(typeof roomId!=='string')throw new HttpsError('invalid-argument','الغرفة غير صحيحة');
 await Promise.all([db.doc(`rooms/${roomId}/presence/${uid}`).delete(),db.doc(`rooms/${roomId}/micSeats/${uid}`).delete()]);return {ok:true};
});

async function buildProfileGiftSummary(uid:string){
 const snap=await db.collection('giftLedger').where('toUid','==',uid).orderBy('createdAt','desc').limit(1000).get();
 const gifts:Record<string,{giftId:string,name:string,emoji:string,count:number}>={}; const supporters:Record<string,{uid:string,coins:number}>={};
 for(const doc of snap.docs){const d=doc.data();const id=String(d.giftId??'unknown');gifts[id]??={giftId:id,name:String(d.giftName??'هدية'),emoji:String(d.giftEmoji??'🎁'),count:0};gifts[id].count++;const from=String(d.fromUid??'');if(from){supporters[from]??={uid:from,coins:0};supporters[from].coins+=Number(d.amount??0);}}
 const top=Object.values(supporters).sort((a,b)=>b.coins-a.coins).slice(0,3);const people=await Promise.all(top.map(async p=>{const user=await db.doc(`users/${p.uid}`).get();return {...p,name:String(user.data()?.displayName??'مستخدم'),photoUrl:String(user.data()?.photoUrl??'')};}));
 return {gifts:Object.values(gifts).sort((a,b)=>b.count-a.count),topSupporters:people,totalGifts:snap.size};
}
export const getMyProfileGiftSummary = onCall(async req=>{
 const uid=uidOf(req); return await buildProfileGiftSummary(uid);
});
export const getPublicProfile = onCall(async req=>{
 const viewerUid=uidOf(req); const viewer=await db.doc(`users/${viewerUid}`).get(); if(!viewer.exists||viewer.data()?.isBanned===true)throw new HttpsError('permission-denied','الحساب غير متاح'); const targetUid=req.data?.targetUid;
 if(typeof targetUid!=='string'||targetUid.length<5||targetUid.length>128)throw new HttpsError('invalid-argument','معرّف المستخدم غير صحيح');
 const target=await db.doc(`users/${targetUid}`).get();
 if(!target.exists||target.data()?.isBanned===true)throw new HttpsError('not-found','هذا الحساب غير متاح');
 const d=target.data()!; const summary=await buildProfileGiftSummary(targetUid);
 return {uid:targetUid,displayName:String(d.displayName??'مستخدم'),photoUrl:String(d.photoUrl??''),coverUrl:String(d.coverUrl??''),level:Number(d.level??0),vipLevel:Number(d.vipLevel??0),supportSpentCoins:Number(d.supportSpentCoins??0),activeShopItems:(d.activeShopItems&&typeof d.activeShopItems==='object')?d.activeShopItems:{},...summary,isSelf:viewerUid===targetUid};
});
/** Owner-managed room configuration and up to 15 room administrators. */
export const configureRoom = onCall(async (req) => {
 const uid = uidOf(req); const {roomId, micCount} = req.data ?? {};
 if (typeof roomId !== 'string' || ![5,10,15,20].includes(Number(micCount))) throw new HttpsError('invalid-argument','إعدادات الغرفة غير صحيحة');
 const ref = db.doc(`rooms/${roomId}`); const snap = await ref.get();
 if (!snap.exists) throw new HttpsError('not-found','الغرفة غير موجودة');
 if (snap.data()?.ownerId !== uid && req.auth?.token?.superAdmin !== true) throw new HttpsError('permission-denied','مالك الغرفة فقط يمكنه تغيير الإعدادات');
 const seats=await ref.collection('micSeats').limit(20).get(); if(seats.size>Number(micCount)) throw new HttpsError('failed-precondition','يوجد عدد مايكات مشغول أكبر من العدد الجديد');
 await ref.update({micCount:Number(micCount), updatedAt:admin.firestore.FieldValue.serverTimestamp()});
 return {ok:true,micCount:Number(micCount)};
});

export const setRoomAdmin = onCall(async (req) => {
 const uid = uidOf(req); const {roomId, targetUid, makeAdmin} = req.data ?? {};
 if (typeof roomId !== 'string' || typeof targetUid !== 'string' || typeof makeAdmin !== 'boolean') throw new HttpsError('invalid-argument','البيانات غير صحيحة');
 const roomRef=db.doc(`rooms/${roomId}`); const targetRef=db.doc(`users/${targetUid}`);
 await db.runTransaction(async tx=>{
  const [roomSnap,targetSnap]=await Promise.all([tx.get(roomRef),tx.get(targetRef)]);
  if(!roomSnap.exists||!targetSnap.exists) throw new HttpsError('not-found','الغرفة أو المستخدم غير موجود');
  const room=roomSnap.data()!; if(room.ownerId!==uid && req.auth?.token?.superAdmin!==true) throw new HttpsError('permission-denied','مالك الغرفة فقط يدير الأدمن');
  const admins: string[]=Array.isArray(room.adminIds)?[...(room.adminIds as string[])]:[];
  if(targetUid===room.ownerId) throw new HttpsError('failed-precondition','مالك الغرفة لا يضاف كأدمن');
  if(makeAdmin){
   if(!(room.memberIds??[]).includes(targetUid)) throw new HttpsError('failed-precondition','يجب أن يكون المستخدم عضوًا في الغرفة أولاً');
   if(!admins.includes(targetUid) && admins.length>=15) throw new HttpsError('resource-exhausted','الحد الأقصى 15 أدمن للغرفة');
   if(!admins.includes(targetUid)) admins.push(targetUid);
  } else {
   const index=admins.indexOf(targetUid); if(index>=0) admins.splice(index,1);
  }
  tx.update(roomRef,{adminIds:admins,updatedAt:admin.firestore.FieldValue.serverTimestamp()});
 });
 return {ok:true};
});

export const setRoomMemberControls = onCall(async (req) => {
 const uid=uidOf(req); const {roomId,targetUid,muted,micLocked}=req.data??{};
 if(typeof roomId!=='string'||typeof targetUid!=='string'||(typeof muted!=='boolean'&&typeof micLocked!=='boolean')) throw new HttpsError('invalid-argument','البيانات غير صحيحة');
 const ref=db.doc(`rooms/${roomId}`); const snap=await ref.get(); if(!snap.exists) throw new HttpsError('not-found','الغرفة غير موجودة');
 const room=snap.data()!; const isOwner=room.ownerId===uid; const isRoomAdmin=(room.adminIds??[]).includes(uid);
 if(!isOwner&&!isRoomAdmin&&req.auth?.token?.superAdmin!==true) throw new HttpsError('permission-denied','إدارة أعضاء الغرفة للأدمن والمالك فقط');
 if(targetUid===room.ownerId) throw new HttpsError('failed-precondition','لا يمكن التحكم في مالك الغرفة');
 if(!isOwner&&req.auth?.token?.superAdmin!==true&&(room.adminIds??[]).includes(targetUid)) throw new HttpsError('permission-denied','الأدمن لا يستطيع التحكم في أدمن آخر');
 if(!(room.memberIds??[]).includes(targetUid)) throw new HttpsError('not-found','المستخدم ليس عضوًا في الغرفة');
 const patch:Record<string,unknown>={}; if(typeof muted==='boolean') patch[`memberControls.${targetUid}.muted`]=muted; if(typeof micLocked==='boolean') patch[`memberControls.${targetUid}.micLocked`]=micLocked;
 await ref.update(patch); if(muted===true||micLocked===true) await db.doc(`rooms/${roomId}/micSeats/${targetUid}`).delete(); return {ok:true};
});

export const claimRoomMic = onCall(async req=>{
 const uid=uidOf(req);const roomId=req.data?.roomId;
 if(typeof roomId!=='string'||!roomId)throw new HttpsError('invalid-argument','الغرفة غير صحيحة');
 const roomRef=db.doc(`rooms/${roomId}`),seatRef=db.doc(`rooms/${roomId}/micSeats/${uid}`),presenceRef=db.doc(`rooms/${roomId}/presence/${uid}`),userRef=db.doc(`users/${uid}`);
 await db.runTransaction(async tx=>{
  const [roomSnap,seatSnap,presenceSnap,userSnap]=await Promise.all([tx.get(roomRef),tx.get(seatRef),tx.get(presenceRef),tx.get(userRef)]);
  if(!roomSnap.exists)throw new HttpsError('not-found','الغرفة غير موجودة');
  if(!userSnap.exists||userSnap.data()?.isBanned===true)throw new HttpsError('permission-denied','الحساب غير متاح');
  const room=roomSnap.data()!;
  if(room.isPrivate===true&&!(room.memberIds??[]).includes(uid))throw new HttpsError('permission-denied','لست عضوًا في الغرفة');
  if(!presenceSnap.exists)throw new HttpsError('failed-precondition','انضم إلى الغرفة قبل حجز المايك');
  const lastActive=presenceSnap.data()?.lastActiveAt as admin.firestore.Timestamp|undefined;
  if(!lastActive||Date.now()-lastActive.toMillis()>90_000)throw new HttpsError('failed-precondition','انتهت جلسة الغرفة، أعد الدخول');
  if(room.memberControls?.[uid]?.micLocked===true||room.memberControls?.[uid]?.muted===true)throw new HttpsError('permission-denied','تم قفل المايك لهذا الحساب');
  if(seatSnap.exists)return;
  const seats=await tx.get(roomRef.collection('micSeats').limit(20));
  const max=Number(room.micCount??5);
  if(seats.size>=max)throw new HttpsError('resource-exhausted','كل المايكات مشغولة حاليًا');
  tx.create(seatRef,{uid,claimedAt:admin.firestore.FieldValue.serverTimestamp(),lastActiveAt:admin.firestore.FieldValue.serverTimestamp()});
 });
 return {ok:true};
});
export const releaseRoomMic = onCall(async req=>{const uid=uidOf(req);const roomId=req.data?.roomId;if(typeof roomId!=='string')throw new HttpsError('invalid-argument','الغرفة غير صحيحة');await db.doc(`rooms/${roomId}/micSeats/${uid}`).delete();return {ok:true};});

/** Short-lived Agora RTC token. Credentials are Firebase Secret Manager values, never shipped in the app. */
export const getRoomRtcToken = onCall({secrets:[AGORA_APP_ID,AGORA_APP_CERTIFICATE]}, async (req) => {
 const uid=uidOf(req); const roomId=req.data?.roomId;
 if(typeof roomId!=='string'||!roomId) throw new HttpsError('invalid-argument','الغرفة غير صحيحة');
 const roomSnap=await db.doc(`rooms/${roomId}`).get(); if(!roomSnap.exists) throw new HttpsError('not-found','الغرفة غير موجودة');
 const room=roomSnap.data()!; if(room.isPrivate===true && !(room.memberIds??[]).includes(uid)) throw new HttpsError('permission-denied','يجب الانضمام للغرفة أولاً');
 const [seatSnap,presenceSnap,profile]=await Promise.all([
  db.doc(`rooms/${roomId}/micSeats/${uid}`).get(),
  db.doc(`rooms/${roomId}/presence/${uid}`).get(),
  db.doc(`users/${uid}`).get(),
 ]);
 if(!profile.exists||profile.data()?.isBanned===true) throw new HttpsError('permission-denied','الحساب غير متاح');
 if(!presenceSnap.exists) throw new HttpsError('failed-precondition','يجب الانضمام إلى الغرفة أولاً');
 const lastActive=presenceSnap.data()?.lastActiveAt as admin.firestore.Timestamp|undefined;
 if(!lastActive||Date.now()-lastActive.toMillis()>90_000) throw new HttpsError('failed-precondition','انتهت جلسة الغرفة، أعد الدخول');
 const canSpeak=seatSnap.exists && room.memberControls?.[uid]?.micLocked!==true && room.memberControls?.[uid]?.muted!==true;
 const appId=AGORA_APP_ID.value(); const cert=AGORA_APP_CERTIFICATE.value(); if(!appId||!cert) throw new HttpsError('failed-precondition','يجب إعداد AGORA_APP_ID و AGORA_APP_CERTIFICATE');
 const channelName=`zika_${roomId.replace(/[^a-zA-Z0-9_-]/g,'_').slice(0,50)}`; const numericUid=parseInt(createHash('sha256').update(uid).digest('hex').slice(0,7),16)+1;
 const expires=Math.floor(Date.now()/1000)+3600; const token=RtcTokenBuilder.buildTokenWithUid(appId,cert,channelName,numericUid,canSpeak?RtcRole.PUBLISHER:RtcRole.SUBSCRIBER,expires);
 return {token,appId,channelName,uid:numericUid,expiresAt:expires,canSpeak};
});

export const updateProfileMedia = onCall(async req=>{
 const uid=uidOf(req); const {kind,path}=req.data??{};
 if(!['avatar','cover'].includes(kind)||typeof path!=='string'||path!==`profile-media/${uid}/${kind}.jpg`) throw new HttpsError('invalid-argument','مسار الصورة غير صحيح');
 const file=admin.storage().bucket().file(path); const [exists]=await file.exists(); if(!exists) throw new HttpsError('not-found','لم يتم رفع الصورة');
 const [metadata]=await file.getMetadata(); if(!String(metadata.contentType??'').startsWith('image/')) throw new HttpsError('invalid-argument','الملف ليس صورة');
 const downloadToken=randomUUID(); await file.setMetadata({metadata:{firebaseStorageDownloadTokens:downloadToken}});
 const bucketName=admin.storage().bucket().name; const downloadUrl=`https://firebasestorage.googleapis.com/v0/b/${bucketName}/o/${encodeURIComponent(path)}?alt=media&token=${downloadToken}`;
 await db.doc(`users/${uid}`).set({[kind==='cover'?'coverUrl':'photoUrl']:downloadUrl,updatedAt:admin.firestore.FieldValue.serverTimestamp()},{merge:true});
 return {ok:true,path,downloadUrl};
});

/** Purchase catalog items through a transaction; the client cannot mint inventory or spend arbitrary amounts. */
const shopCatalog:Record<string,{category:string;price:number;name:string}>={
 frame_violet:{category:'profileFrame',price:100,name:'إطار بنفسجي'},frame_gold:{category:'profileFrame',price:500,name:'إطار ذهبي'},
 room_bg_royal:{category:'roomBackground',price:300,name:'خلفية ملكية'},room_bg_nebula:{category:'roomBackground',price:1200,name:'خلفية مجرة'},
 entrance_royal:{category:'entrance',price:500,name:'دخولية ملكية'},bubble_gold:{category:'chatBubble',price:200,name:'فقاعة ذهبية'},
 profile_card:{category:'profileCard',price:150,name:'بطاقة شخصية'},mic_wave:{category:'micWave',price:200,name:'موجة صوتية'},name_gold:{category:'nameFrame',price:100,name:'إطار اسم ذهبي'},
 free_classic:{category:'roomBackground',price:0,name:'الخلفية الكلاسيكية'},free_night:{category:'roomBackground',price:0,name:'خلفية الليل'},
 ring_brotherhood:{category:'ring',price:500,name:'خاتم الأخوة'},ring_couple:{category:'ring',price:1500,name:'خاتم الكابلز'},ring_best_friends:{category:'ring',price:1000,name:'خاتم البيست فريند'},ring_loyalty:{category:'ring',price:3000,name:'خاتم الوفاء'}
};
export const purchaseShopItem = onCall(async req=>{
 const uid=uidOf(req); const itemId=req.data?.itemId; const item=typeof itemId==='string'?shopCatalog[itemId]:undefined;
 if(!item) throw new HttpsError('invalid-argument','المنتج غير موجود');
 const userRef=db.doc(`users/${uid}`), walletRef=db.doc(`wallets/${uid}`), inventoryRef=db.doc(`users/${uid}/inventory/${itemId}`);
 await db.runTransaction(async tx=>{
  const [userSnap,walletSnap,ownedSnap,configSnap]=await Promise.all([tx.get(userRef),tx.get(walletRef),tx.get(inventoryRef),tx.get(db.doc('shopConfig/default'))]);
  if(!userSnap.exists||userSnap.data()?.isBanned===true) throw new HttpsError('permission-denied','الحساب غير متاح');
  if(ownedSnap.exists) throw new HttpsError('already-exists','هذا المنتج موجود في مقتنياتك');
  const price=Math.max(0,Math.floor(Number(configSnap.data()?.prices?.[itemId]??item.price))); const balance=Number(walletSnap.data()?.coins??0); if(req.auth?.token?.superAdmin!==true&&balance<price) throw new HttpsError('failed-precondition','رصيدك لا يكفي');
  if(req.auth?.token?.superAdmin!==true && price>0) tx.set(walletRef,{coins:balance-price,updatedAt:admin.firestore.FieldValue.serverTimestamp()},{merge:true});
  tx.create(inventoryRef,{itemId,category:item.category,name:item.name,price,purchasedAt:admin.firestore.FieldValue.serverTimestamp(),active:false});
 });
 return {ok:true,itemId,category:item.category};
});

export const activateShopItem = onCall(async req=>{
 const uid=uidOf(req); const itemId=req.data?.itemId;if(typeof itemId!=='string'||!shopCatalog[itemId])throw new HttpsError('invalid-argument','المنتج غير صحيح');
 const item=shopCatalog[itemId];const inventoryRef=db.doc(`users/${uid}/inventory/${itemId}`);const userRef=db.doc(`users/${uid}`);
 await db.runTransaction(async tx=>{
  const [userSnap,owned]=await Promise.all([tx.get(userRef),tx.get(inventoryRef)]);
  if(!userSnap.exists||userSnap.data()?.isBanned===true)throw new HttpsError('permission-denied','الحساب غير متاح');
  if(!owned.exists||owned.data()?.category!==item.category)throw new HttpsError('permission-denied','يجب شراء المنتج أولاً');
  const active=Object.assign({},(userSnap.data()?.activeShopItems??{}));
  active[item.category]=itemId;
  const update:any={activeShopItems:active,updatedAt:admin.firestore.FieldValue.serverTimestamp()};
  if(item.category==='profileFrame')update.profileFrame=itemId;
  tx.update(userRef,update);
  tx.update(inventoryRef,{active:true,activatedAt:admin.firestore.FieldValue.serverTimestamp()});
 });return {ok:true,itemId,category:item.category};
});

export const setShopPrice = onCall(async req=>{
 const adminUid=requireAdmin(req);const {itemId,price}=req.data??{};
 if(typeof itemId!=='string'||!shopCatalog[itemId]||!Number.isInteger(price)||price<0||price>1000000)throw new HttpsError('invalid-argument','المنتج أو السعر غير صحيح');
 await db.doc('shopConfig/default').set({prices:{[itemId]:price},updatedAt:admin.firestore.FieldValue.serverTimestamp(),updatedBy:adminUid},{merge:true});return {ok:true,itemId,price};
});

// Delete a sender's own message while retaining a tombstone for conversation continuity.
export const deletePrivateMessage = onCall(async (req) => {
 const uid = uidOf(req);
 const userSnap = await db.doc(`users/${uid}`).get();
 if (!userSnap.exists || userSnap.data()?.isBanned === true) throw new HttpsError('permission-denied', 'الحساب غير متاح');
 const {conversationId, messageId} = req.data ?? {};
 if (typeof conversationId !== 'string' || typeof messageId !== 'string') {
  throw new HttpsError('invalid-argument', 'بيانات الرسالة غير صحيحة');
 }
 const convoRef = db.doc(`conversations/${conversationId}`);
 const messageRef = convoRef.collection('messages').doc(messageId);
 const [convoSnap, messageSnap] = await Promise.all([convoRef.get(), messageRef.get()]);
 if (!convoSnap.exists || !(convoSnap.data()?.participantIds ?? []).includes(uid)) {
  throw new HttpsError('permission-denied', 'المحادثة غير متاحة لك');
 }
 if (!messageSnap.exists) return {ok: true};
 const message = messageSnap.data()!;
 if (message.senderUid !== uid) throw new HttpsError('permission-denied', 'يمكنك حذف رسائلك أنت فقط');
 const mediaPath = message.audioPath ?? message.mediaPath;
 const allowedMediaPrefixes = [`dm-audio/${conversationId}/${uid}/`, `dm-media/${conversationId}/${uid}/`];
 if (typeof mediaPath === 'string' && allowedMediaPrefixes.some((prefix) => mediaPath.startsWith(prefix))) {
  await admin.storage().bucket().file(mediaPath).delete({ignoreNotFound: true}).catch(() => undefined);
 }
 await messageRef.update({type: 'deleted', text: 'تم حذف هذه الرسالة', audioPath: admin.firestore.FieldValue.delete(), mediaPath: admin.firestore.FieldValue.delete(), deletedAt: admin.firestore.FieldValue.serverTimestamp()});
 const recent = await convoRef.collection('messages').orderBy('createdAt', 'desc').limit(100).get();
 const latest = recent.docs.find((doc) => doc.id !== messageId && doc.data().type !== 'deleted');
 const preview = !latest ? '' : latest.data().type === 'audio' ? '🎤 رسالة صوتية' : latest.data().type === 'image' ? '📷 صورة' : String(latest.data().text ?? '').slice(0, 120);
 await convoRef.update({lastMessage: preview, lastMessageType: latest?.data().type ?? 'text', lastSenderUid: latest?.data().senderUid ?? '', lastMessageAt: latest?.data().createdAt ?? null, updatedAt: admin.firestore.FieldValue.serverTimestamp()});
 return {ok: true};
});

// Device tokens are written only by the authenticated callable, never by client Firestore writes.
export const registerPrivateDeviceToken = onCall(async (req) => {
 const uid = uidOf(req);
 const userSnap = await db.doc(`users/${uid}`).get();
 if (!userSnap.exists || userSnap.data()?.isBanned === true) throw new HttpsError('permission-denied', 'الحساب غير متاح');
 const token = req.data?.token;
 if (typeof token !== 'string' || token.length < 40 || token.length > 4096) {
  throw new HttpsError('invalid-argument', 'رمز الإشعارات غير صحيح');
 }
 const tokenId = createHash('sha256').update(token).digest('hex');
 await db.doc(`users/${uid}/deviceTokens/${tokenId}`).set({token, updatedAt: admin.firestore.FieldValue.serverTimestamp()});
 return {ok: true};
});

export const setPrivatePresence = onCall(async (req) => {
 const uid = uidOf(req);
 const online = req.data?.online;
 if (typeof online !== 'boolean') throw new HttpsError('invalid-argument', 'حالة الاتصال غير صحيحة');
 const userRef = db.doc(`users/${uid}`);
 const userSnap = await userRef.get();
 if (!userSnap.exists || userSnap.data()?.isBanned === true) throw new HttpsError('permission-denied', 'الحساب غير متاح');
 await userRef.set({isOnline: online, lastSeenAt: admin.firestore.FieldValue.serverTimestamp()}, {merge: true});
 return {ok: true};
});

export const markPrivateConversationRead = onCall(async (req) => {
 const uid = uidOf(req);
 const userSnap = await db.doc(`users/${uid}`).get();
 if (!userSnap.exists || userSnap.data()?.isBanned === true) throw new HttpsError('permission-denied', 'الحساب غير متاح');
 const conversationId = req.data?.conversationId;
 if (typeof conversationId !== 'string') throw new HttpsError('invalid-argument', 'المحادثة غير صحيحة');
 const ref = db.doc(`conversations/${conversationId}`);
 const snap = await ref.get();
 if (!snap.exists || !(snap.data()?.participantIds ?? []).includes(uid)) throw new HttpsError('permission-denied', 'المحادثة غير متاحة لك');
 await ref.update({
  [`unreadCounts.${uid}`]: 0,
  [`lastReadAt.${uid}`]: admin.firestore.FieldValue.serverTimestamp(),
 });
 return {ok: true};
});

async function notifyUser(uid: string, title: string, body: string, data: Record<string, string>) {
 const tokensSnap = await db.collection(`users/${uid}/deviceTokens`).get();
 const tokenDocs = tokensSnap.docs.filter((doc) => typeof doc.data().token === 'string' && doc.data().token.length > 0);
 if (!tokenDocs.length) return;
 for (let offset = 0; offset < tokenDocs.length; offset += 500) {
  const chunkDocs = tokenDocs.slice(offset, offset + 500);
  const response = await admin.messaging().sendEachForMulticast({
   tokens: chunkDocs.map((doc) => String(doc.data().token)),
   notification: {title, body}, data,
   android: {priority: 'high'},
  });
  const batch = db.batch();
  response.responses.forEach((result, index) => {
   if (!result.success && (result.error?.code === 'messaging/registration-token-not-registered' || result.error?.code === 'messaging/invalid-registration-token')) {
    batch.delete(chunkDocs[index].ref);
   }
  });
  await batch.commit();
 }
}

export const notifyPrivateMessage = onDocumentCreated('conversations/{conversationId}/messages/{messageId}', async (event) => {
 const messageRef = event.data?.ref;
 const message = event.data?.data();
 if (!messageRef || !message) return;
 const convoRef = db.doc(`conversations/${event.params.conversationId}`);
 const notification = await db.runTransaction(async (tx) => {
  const [messageSnap, convoSnap] = await Promise.all([tx.get(messageRef), tx.get(convoRef)]);
  if (!messageSnap.exists || !convoSnap.exists) return null;
  const currentMessage = messageSnap.data()!;
  if (currentMessage.notificationProcessedAt || currentMessage.type === 'deleted') return null;
  const participants = (convoSnap.data()?.participantIds ?? []) as string[];
  const senderUid = String(currentMessage.senderUid ?? '');
  const recipient = participants.find((id) => id !== senderUid);
  if (!recipient || participants.length !== 2) return null;
  const type = String(currentMessage.type ?? 'text');
  const preview = type === 'audio' ? '🎤 رسالة صوتية' : type === 'image' ? '📷 صورة' : String(currentMessage.text ?? 'رسالة جديدة').slice(0, 120);
  const conversation = convoSnap.data()!;
  const lastReadAt = conversation.lastReadAt?.[recipient] as admin.firestore.Timestamp | undefined;
  const createdAt = currentMessage.createdAt as admin.firestore.Timestamp | undefined;
  const lastMessageAt = conversation.lastMessageAt as admin.firestore.Timestamp | undefined;
  const alreadyRead = timestampAtOrAfter(lastReadAt, createdAt);
  const isNewest = !lastMessageAt || !createdAt || timestampAtOrAfter(createdAt, lastMessageAt);
  tx.update(messageRef, {notificationProcessedAt: admin.firestore.FieldValue.serverTimestamp()});
  const conversationUpdate: Record<string, unknown> = {updatedAt: admin.firestore.FieldValue.serverTimestamp()};
  if (isNewest) {
   conversationUpdate.lastMessage = preview;
   conversationUpdate.lastMessageType = type;
   conversationUpdate.lastSenderUid = senderUid;
   conversationUpdate.lastMessageAt = createdAt ?? null;
  }
  if (!alreadyRead) conversationUpdate[`unreadCounts.${recipient}`] = admin.firestore.FieldValue.increment(1);
  tx.update(convoRef, conversationUpdate);
  return alreadyRead ? null : {recipient, preview};
 });
 if (notification) await notifyUser(notification.recipient, 'رسالة جديدة في Zika Ludo', notification.preview, {type: 'private_message', conversationId: event.params.conversationId});
});

export const cleanupPrivatePresence = onSchedule('every 2 minutes', async () => {
 const cutoff = admin.firestore.Timestamp.fromMillis(Date.now() - 2 * 60 * 1000);
 const stale = await db.collection('users').where('isOnline', '==', true).where('lastSeenAt', '<', cutoff).limit(400).get();
 if (stale.empty) return;
 const batch = db.batch();
 stale.docs.forEach((doc) => batch.update(doc.ref, {isOnline: false}));
 await batch.commit();
});


export const cleanupRoomPresence = onSchedule('every 2 minutes', async()=>{
 const cutoff=admin.firestore.Timestamp.fromMillis(Date.now()-90*1000);
 const stale=await db.collectionGroup('presence').where('lastActiveAt','<',cutoff).limit(400).get();
 if(stale.empty)return;
 const batch=db.batch();for(const doc of stale.docs){const roomId=doc.ref.parent.parent?.id;if(roomId){batch.delete(doc.ref);batch.delete(db.doc(`rooms/${roomId}/micSeats/${doc.id}`));}}
 await batch.commit();
});
