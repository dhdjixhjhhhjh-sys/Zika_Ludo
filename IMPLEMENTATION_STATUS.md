# Zika Ludo – implementation status

This archive contains source integrations for the requested work. It is **not yet a verified production release**.

## Added in this revision
- Agora RTC room voice integration: short-lived server-issued tokens, microphone seat reservation, server-enforced room capacity (5/10/15/20), local mute controls, room presence heartbeat and stale-presence cleanup.
- Owner-only room administration with a hard maximum of 15 room admins; admins can mute/lock and unlock member microphones. Owners can add/remove admins.
- Room creation moved to a callable; private room PINs are SHA-256 hashed server-side instead of being stored as plaintext.
- Shop catalog covering profile frames, room backgrounds, entrances, message bubbles, profile cards, mic waves, name frames and relationship rings. Purchases are server-priced and transactional; inventory and activation are stored per user. Owner can change item prices.
- Two free room backgrounds are granted to new accounts; active room background selection is per user and applied in the room UI.
- Profile cover/avatar image upload to Firebase Storage, with the profile URL updated through a callable.
- Profile gift summary showing unique gift types with duplicate counts and the top three supporters with their profile pictures.
- Relationship ring request/accept/decline/end UI, with store ownership and the existing 50,000-coin support eligibility rule.

## Additional security review completed in this revision
- Room heartbeat now refreshes only an existing authorized presence record and rejects banned users; it can no longer create a room session by itself.
- Microphone reservation and Agora token issuance now require a fresh room presence (90-second freshness window), and reject banned users.
- Room admins cannot moderate other room admins; the room owner and Super Admin retain higher authority.
- Gift transfers now require both sender and recipient to have joined the room, including public rooms.
- Lifetime pair-support document IDs use a SHA-256 key to avoid ambiguous UID concatenation.
- Profile-frame activation now requires owning the matching shop inventory item; shop activation checks the account and inventory category.
- Declined or ended relationship rings are returned to inactive inventory state.

## External setup still required
1. Select the correct Firebase project (`firebase use --add`). This repository intentionally has no project ID or private service-account key.
2. Configure Android Firebase app config (`google-services.json`) and enable the desired Firebase Auth providers, Firestore, Storage, Functions and FCM.
3. Set the Agora credentials as Firebase secrets: `firebase functions:secrets:set AGORA_APP_ID` and `firebase functions:secrets:set AGORA_APP_CERTIFICATE`.
4. Deploy with an authenticated Firebase CLI account: `firebase deploy --only functions,firestore:rules,storage`.
5. Ensure the project uses the Blaze plan where required by Cloud Functions/Secret Manager and configure billing/quotas for Agora.

## Validation status
- ZIP integrity and JSON configuration syntax can be checked locally.
- Flutter/Dart SDK is not installed in the authoring environment; `flutter pub get`, `flutter analyze`, and `flutter build apk --release` were not run.
- Firebase CLI is not installed and no Firebase project credentials/configuration were supplied; deployment and emulator rule tests were not run.
- `npm install` for Functions could not reach the npm registry in this environment (DNS `EAI_AGAIN`), so TypeScript compilation and function deployment remain unverified.
- Test the room voice flow with at least two real Android devices and verify microphone permissions, token issuance, seat limits and disconnect cleanup before production release.

Do not describe this archive as a 100% tested APK or a deployed Firebase project until those steps pass.

## Visual shop effects added in Stage 2
- Purchased/activated profile frames now render around the user's avatar; the gold and violet frame IDs have distinct treatments.
- The profile card item now wraps the profile header and profile details in a royal gradient card.
- The gold name frame now styles the account name in the profile and the sender name on room/private text messages.
- The gold chat bubble now renders with a gold/brown gradient, border and subtle glow in room messages and private text messages.
- The royal entrance item now displays a short animated entrance banner when its owner enters a room.
- The microphone wave item now adds a pulsing gold wave around the microphone control while the owner is connected to room voice.
- Room and private text messages store a snapshot of the sender's server-owned active shop items. Firestore rules require that snapshot to match the sender's current `activeShopItems` map, preventing a client from claiming cosmetics it has not activated.

### Stage 2 limitations
- The profile card/frame/name treatments are currently wired to the signed-in user's profile screen; a separate public profile-inspection screen still needs to be built to show them when viewing another user.
- Mic wave is a UI animation around the local mic control, not a server-generated audio waveform.
- Image/audio private messages do not yet store cosmetic snapshots; the gold bubble/name effects currently apply to private text messages.
- No Flutter SDK is available here, so these changes have only had static source/delimiter checks; run `flutter analyze` and test with two accounts before release.


## Stage 3 – public profiles and live cosmetic effects
- Added callable `getPublicProfile` that returns a safe public profile projection, active cosmetics, gift aggregation, and top three supporters without exposing wallet/admin fields.
- Added `OtherUserProfileScreen`; it opens by tapping another user's name in room messages or the other user's name in a private-chat app bar/message header. The inspected profile keeps the requested clean avatar treatment and shows cover, level/support, top three supporters (first centered), and deduplicated received gifts.
- Preserved existing active cosmetic categories when activating a new store item; the previous implementation replaced the entire active cosmetics map, which could silently disable unrelated cosmetics.
- Private text, image, and voice messages now snapshot the sender's active cosmetics; Firestore rules validate those snapshots for all three message types. Gold bubble/name cosmetics therefore apply consistently to text and media messages.
- Microphone wave now listens to Agora local audio-volume indications and scales the ring based on detected local voice level. It stops animating while muted or server-locked.
- Validation limits: Flutter/Dart SDK is not installed in this environment, and npm dependencies are not installed. Build, runtime, Firebase emulator, and live Agora tests remain outstanding.
