# Hanna Installment — Go-live aur nayi dukaan checklist

Ye file sirf Hanna Installment ki hai. `PRODUCTION_RELEASE_CHECKLIST.md` / `CLOUD_SYNC_SETUP.md` purane POS
(`my-grocery-pos-8a444`, `dusri-branch`) ke hain — installment ke liye yahi dekhein.

## A. Ek dafa (launch se pehle)

1. **Nayi license key jodi** (purani chat mein aa chuki thi):
   `python3 tools/license_tool.py genkey hanna-license-private-2.key` → screen wali PUBLIC key
   `lib/license/license_keys.dart` mein → commit → Build green. Purani `.key` / `.txt` har jagah se mitayein
   (phone Downloads, WhatsApp, Drive). Nayi key ka backup: USB + password wali cloud. Pehle di hui keys nayi
   private key se dobara bana kar customers ko bhejein (wahi device code, wahi expiry, nayi serial).
2. **Keystore backup:** `upload.jks` + `KEYSTORE_PASSWORD` + `KEY_PASSWORD` USB + cloud. Gum = Play / APK par
   kabhi update nahi.
3. **CI green:** Actions → Build (Analyze + Test, Android, Windows). Artifacts:
   - `android-apk` = direct customers (app ke andar update chalu)
   - `android-aab` = sirf Play Store (`STORE=play`: app ke andar update band, Play policy)
   - `windows-installer` = `Hanna-Installment-Setup.exe` (`windows_installer/hanna_installment.iss`; zip ki jagah yahi dein)
4. **Parallel run:** ek asli dukaan par 2-4 hafte purana register + app. Har hafte: aaj ki wasooli, kul baqi,
   late list, cash book register se milayein. Farq mile to wajah likhein, tab tak launch nahi.
5. **Play Store:** privacy page (`web_installment/privacy.html`) mein CNIC number, chehre / CNIC / zamin ki
   tasveerein, dastakhat, phone / pata — kis liye, Firestore (dukaan ka apna project) mein, mitane ka tareeqa.
   Data safety: Personal info (name, phone, address, government ID), Photos — "collected", "shared: no",
   "encrypted in transit: yes", deletion request: WhatsApp / email. Feature graphic 1024×500. Reviewer ko
   "Demo dukaan" button batayein.

## B. Har nayi dukaan (30-45 minute)

| # | Kaam | Kahan |
|---|------|-------|
| 1 | Customer ki app kholein → License screen → Device Code WhatsApp | Customer |
| 2 | Key banayein (`tools/license_generator.html`), record CSV mein | Aap |
| 3 | Firebase project banayein: `hanna-<dukaan>` (Spark free kaafi) | Console |
| 4 | Firestore Database (Production mode, region asia-south1) | Console |
| 5 | Authentication → Sign-in method → **Email/Password ON** (Anonymous bhi ON rakh sakte hain) | Console |
| 6 | Authentication → Users → **Add user** sirf **maalik ke phone** ke liye (maslan `owner@<dukaan>.app` + password). User UID copy | Console |
| 7 | Firestore → `branch_members` → document ID = woh UID, fields: `branchId` (string) = dukaan ka code (maslan `ali-mobiles`), `owner` (boolean) = true. Ye ek hi dafa Console se | Console |
| 8 | Project settings → Add app → Android (`com.hannasolutions.installment`) → google-services.json; Add app → Web (`Hanna PC`) → config | Console |
| 9 | Service account key → GitHub secret `FIREBASE_SERVICE_ACCOUNT` → Actions → Deploy Firebase → project id, what = **all**, rules_type = roles | GitHub |
| 10 | Maalik ka phone: Settings → Cloud Sync Setup → google-services.json paste + Branch Code + Cloud login (step 6 wala email / password) → Save → Sync Now | Device |
| 10b | Baqi phone / PC: Cloud Sync Setup (PC par Web app ki values) + wahi Branch Code + (ikhtiyari) apna Cloud login → Save → **"Maalik se ijazat maangein"**. Maalik ke phone par Home → **Staff Phones** → manzoor (cashier / manager / admin) | Device |
| 11 | Test: phone par ek qist wasooli → PC par Sync Now → nazar aaye. Backup → Offsite backup ON | Device |

Cloud login (Email/Password) se app dobara install / naya phone / "Clear data" par bhi Device ID wahi rehti hai —
dobara manzoori nahi. Bina Cloud login ke (anonymous) reinstall par nayi ID => maalik dobara manzoor kare.
PC (Windows) REST se sync karta hai; Cloud login wahan bhi chalta hai (`firestore_rest.dart`).
Firebase muft hadd 50K reads / din: 3+ device ya bari dukaan => Blaze plan + budget alert (Rs ~300 / mahina ki had).

## C. Har release

1. Kya badla: `docs/INSTALLMENT_ROADMAP.md` mein ek line.
2. `pubspec.yaml` version barhayein (chhota fix 1.1.1, naya feature 1.2.0). Build number CI khud deta hai.
3. Build green → APK + Setup.exe `hanna-updates` release mein, `update.json` update (docs/UPDATES.md).
   AAB Play Console mein (internal testing → production).
4. Ek purane phone par **upar install** karke dekhein: data, license, sync wahi.
