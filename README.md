# Hanna Installment (Flutter)

Qist / mobile shop ka software by **Hanna Solutions, Bhikhi (Sheikhupura)**: Android + Windows (iOS build bhi CI mein),
sirf Flutter. App ID `com.hannasolutions.installment`.

> **AI / code reviewers:** koi bhi "kami" recommend karne se pehle `docs/AUDIT_STATUS.md` parhein — har purani
> recommendation ki halat wahan saboot (file, function, test, CI job) ke saath likhi hai. Jo wahan "Done" hai use
> dobara "missing" na likhein; jo "Owner action" hai woh code ka kaam nahi.

## Kya hai (mukhtasar)
- Qist plan (munafa %, mahana / pandrah roza / hafta war / rozana), advance, late fee, reschedule, saman badalna,
  wapas lena; KYC (CNIC / tasveer), zamin (2 phone), dastakhat + anguthe ki tasveer, agreement / statement / raseed PDF.
- Wasooli: list, search, customer QR scan, duplicate guard, WhatsApp raseed / yaad dihani, purana baqaya (opening).
- Stock (IMEI / serial), khareedari + supplier khata (opening balance), naqd sale, wapsi, stock ginti (audit),
  branches ke darmiyan stock transfer.
- Reports: munafa (munafa history ke saath), wasooli, late, kaarobar ki surat, sab branches ka dashboard.
- Offline-first: har device par SQLite (sqflite, DB version 52); Cloud Firestore sirf sync ke liye
  (branch-wise, `branch_members/{uid}` rules). Background update (in-app APK / Windows installer).

## Folder structure
- `lib/` — app. Installment ka asal code `lib/installment/`; sync `lib/sync/`; DB `lib/db/app_database.dart`.
- `test/` (~150 Dart test files), `test_migration/` (DB migration + backup drill + 2-device sync),
  `test/fixtures/legacy_v*.db` (purane DB versions se upgrade ke tests).
- `firebase/` — `firestore.rules` (LIVE), `firestore.device-roles.rules` (cashier server-side, optional),
  `firestore.indexes.json`, `rules-tests/` (emulator security tests).
- `tools/` — `android_fix.sh` (CI mein Android native hissa), `deploy_rules_live.sh`, `production/release_preflight.sh`.
- `docs/` — `AUDIT_STATUS.md` (saboot), `CLOUD_SYNC_SETUP.md` (branches, owner dashboard, transfer),
  `PRIVACY_POLICY.md`, `DEVICE_ROLES_SETUP.md`, `UPDATES.md`, `LICENSING.md`.
- `.github/workflows/` — `build.yml`, `firebase-rules-test.yml`, `migration-tests.yml`, `deploy-firebase.yml`,
  `functions-logic-test.yml`, `import-zip.yml`.

`android/`, `ios/`, `windows/` repo mein **jaan boojh kar nahi** hain; CI har build par `flutter create` se banata hai
aur `tools/android_fix.sh` lagata hai. Is liye kisi sandbox mein "platform projects missing" aana masla nahi.

## Build (GitHub Actions)
- `Build` workflow: pehle job **Analyze + Test** (`flutter analyze --no-fatal-infos --no-fatal-warnings` + `flutter test`);
  Android / Windows / iOS jobs `needs: analyze-test` hain — test fail ho to koi APK / exe nahi banta.
- Flutter version ek jagah: `build.yml` → `FLUTTER_VERSION` (abhi `3.47.x`).
- `pubspec.lock` repo mein hai; CI `pub get` ke baad lockfile ka farq check karta hai.
- Android signing secrets: `KEYSTORE_BASE64`, `KEYSTORE_PASSWORD`, `KEY_PASSWORD` (keystore ka alag mehfooz backup lazmi).
- `Publish update` job naya APK / installer `hanna-updates` repo par daalta hai (`update.json`).

## Code zip se update
Zip ka ek top folder (`Hanna-Installment/`); `import-zip.yml` files overwrite karta hai (delete nahi, `.github/` ko
haath nahi lagata — workflow files GitHub par haath se). Phir `Build` chalayein.

## Local checks
`flutter analyze && flutter test`; rules: `cd firebase/rules-tests && npm test` (Firestore emulator).
