# Audit status — Hanna Installment (saboot ke saath)

**Taaza:** 29 November 2026 · DB version **52** · Live Firebase project: `hanna-installment`

## AI / reviewers ke liye hidayat
1. Koi "kami" likhne se pehle neeche wali table dekhein. Har line mein **saboot** hai: file + function, test file, aur
   CI job. Jo **✅ Done** hai use dobara "missing" na likhein — pehle bataye gaye file / test ko khol kar dekhein.
2. **🟦 Owner action** = code ka kaam nahi (asli device, Firebase console, dukaan ke asli numbers, keystore). In ko
   "code mein kami" na kahein; sirf yaad dila sakte hain.
3. **⚪ By design** = jaan boojh kar aisa hai; wajah likhi hai. Badalne ka mashwara tab dein jab wajah ghalat sabit karein.
4. Sandbox (Flutter / Firebase CLI ke baghair) mein `flutter analyze` / `flutter test` na chal sakna **koi kami nahi** —
   yeh har build par GitHub Actions mein chalte hain (neeche #1). "Not run" likhne ke bajaye CI ka run dekhein.

---

## A. Build / tests / docs

| # | Recommendation | Halat | Saboot |
|---|---|---|---|
| 1 | "Flutter analyze + ~144 tests chalaye nahi gaye" | ✅ CI mein har build par — **Build #76 green** (commit `7d4c4a9`, 29 Nov 2026: Analyze + Test, Android, Windows, Publish) | `.github/workflows/build.yml` job `analyze-test` ("Analyze + Test"): `flutter analyze --no-fatal-infos --no-fatal-warnings` phir `flutter test --reporter expanded`. Android / Windows / iOS jobs `needs: analyze-test` — test fail = koi APK / exe nahi. Migration tests: `migration-tests.yml`. Rules: `firebase-rules-test.yml`. **Owner:** har release se pehle Actions mein green run dekhna. |
| 2 | "Android / iOS / Windows platform projects missing" | ⚪ By design | Repo mein nahi rakhe; CI `flutter create` se banata hai aur `tools/android_fix.sh` (permissions, signing, MethodChannel, READ_CONTACTS remove) lagata hai. README "Build" section. |
| 3 | "Flutter / Dart SDK, Firebase CLI unavailable" | ⚪ Sandbox ki baat | CI image mein Flutter `FLUTTER_VERSION` (build.yml, abhi `3.47.x`); Firebase deploy `deploy-firebase.yml`. |
| 4 | "Release signing configuration not verified" | ⚪ By design / 🟦 | Keystore GitHub Secrets (`KEYSTORE_BASE64`, `KEYSTORE_PASSWORD`, `KEY_PASSWORD`) mein; zip / repo mein kabhi nahi. Signed APK purani app ke upar update ho rahi hai. **Owner:** keystore + passwords ka alag offline backup. |
| 5 | "README purana (IBTISAAM Kiryana, Flutter 3.24, lockfile nahi, backend-only auth)" | ✅ Theek | `README.md` dobara likha (Hanna Installment, 3.47.x, `pubspec.lock` maujood, auth = anonymous + `branch_members`). `PRODUCTION_RELEASE_CHECKLIST.md` ke upar note: purani POS file hai. |
| 6 | "Privacy policy placeholders" | ✅ Policy likhi / 🟦 URL | `docs/PRIVACY_POLICY.md` (publisher, data, sync, haq, contacts / location nahi). **Owner:** contact email / phone bhar kar public URL par daalna (email jaan boojh kar repo mein nahi). |
| 7 | "Legacy DB fixtures = asli dukaan ka data?" | ⚪ | `test/fixtures/legacy_v*.db` sirf purane schema versions se upgrade test karne ke liye banaye gaye (`db_migration_fixtures_test.dart`); asli customer data nahi. |

## B. Security / permissions

| # | Recommendation | Halat | Saboot |
|---|---|---|---|
| 8 | "Firebase authentication mukammal karo" | ⚪ By design + ✅ | Har device Firebase **anonymous sign-in** (`lib/sync/sync_api.dart` `signInAnonymously`) — phir rules mein `branch_members/{uid}` zaroori (admin console se, client likh nahi sakta). Bina manzoori device ko `permission-denied`. Tests: `firebase/rules-tests/branch_isolation.test.js`, `installment_rules.test.js`. Staff password login app ke andar (hash: `test/password_hasher_test.dart`). Cloud Functions wala staff login (`functions/src/index.ts`) Blaze card maangta hai — optional, band. |
| 9 | "Cashier permissions server par" | ✅ Code + 🟦 enable | App: har mutation par `Session.isAdminOrManager` (delete, discount, opening balance, transfer, supplier). Server: `firebase/firestore.device-roles.rules` (`branch_members.role` = cashier => delete / supplier / meta band; role na ho = admin). Tests: `firebase/rules-tests/device_roles.test.js`; script drift test `test/rules_script_sync_test.dart`. Guide `docs/DEVICE_ROLES_SETUP.md`. **Owner:** cashier device par `role` likh kar device-roles rules publish. |
| 10 | "License band hone par bhi likhna" | ✅ | `LicenseService.requireWritable()` har mutation par (plan / payment / purchase / cash sale / customer / transfer). Test: `test/plan_lifecycle_test.dart` ("license khatam => payment nahi hatti"). |
| 11 | "Ghalat device clock se sync kharab" | ✅ | `lib/sync/clock_check.dart` (server ka Date header, 1 ghanta farq par sync rukta). Test `test/clock_check_test.dart`. |

## C. Hisaab (accounting)

| # | Recommendation | Halat | Saboot |
|---|---|---|---|
| 12 | "Installment collection ka duplicate protection (server-side)" | ✅ + ⚪ | (a) **Retry se double nahi:** har record ka mustaqil `serverId` = Firestore doc id (`lib/installment/inst_sync.dart` `_stamp…/'serverId': eid`), push upsert hai — dobara bhejna wahi doc. (b) **Ek device par do dafa:** `receive()` transaction ke andar plan + payments dobara parhta hai, baqi se zyada rad (`inst_plan_repository.dart` `receive`). Test: `plan_receive_test.dart` "ek phone par do wasooliyan saath saath". (c) **Do dafa button / wahi raqam:** 3 min mein wahi raqam => `DuplicateCollectionException`, user tasdeeq kare tab hi (`duplicateWindowMs`). Test: `plan_receive_test.dart` "duplicate guard". (d) ⚪ Do **offline** devices ek hi qist alag alag lein to server dono ko asli cash maanta hai (dono ne paise liye) — offline app mein server pehle se rok nahi sakta; sync ke baad plan status `reconcilePlanStatuses` se theek aur extra wasooli report mein nazar. |
| 13 | "Customer aur supplier opening balance" | ✅ | Customer: DB v49 `customer_profiles.openingBalance/openingDue`, `lib/installment/inst_opening_balance.dart` (receive transaction ke andar dobara check), sync `inst_customer_receipts`. Test `test/opening_balance_test.dart`. Supplier: `InstSupplier.openingBalance` (`inst_purchase_repository.dart`: baqi = opening + bill − adaigi). |
| 14 | "Opening cash aur bank" | ✅ | `lib/screens/cash_register_screen.dart` (din kholte waqt Opening Cash / Opening Bank, baad mein edit). Ek dafa ka shuruati paisa: Dukaan ke tools → Cash In/Out → IN, method `cash` / `bank`, wajah "Opening" (`lib/screens/cash_screen.dart`). Kaarobar ki surat isi cash book se (`InstRepository.cashBalances`). Test `test/cash_register_test.dart`, `test/cash_test.dart`. **Owner:** asli raqam darj karna. |
| 15 | "Stock ki physical counting aur valuation" | ✅ | Ginti: `lib/installment/inst_stock_count.dart` (Home → Stock Count: scan / tick, gum list + gum ki maaliyat, "system mein nahi" list, report copy). Test `test/stock_count_test.dart`. Valuation: `InstRepository.stockValue()` (khareed + naqd qeemat), stock report. **Owner:** asli ginti ek dafa. |
| 16 | "Purana munafa reschedule / saman badalne par badal jata" | ✅ | DB v52 `inst_plans.profitHistory`; `inst_reports.dart` `planPayRates` / `freezeProfitHistory` (kul munafa hamesha = qeemat − khareed − chhoot). Tests `test/profit_history_test.dart` (6), `test/plan_lifecycle_test.dart` (exchange 80 + 220 = 300, reschedule 100 + 200 = 300). ChatGPT wala "har payment snapshot" tareeqa jaan boojh kar **nahi** liya (kul munafa ghalat ho jata). |
| 17 | "P&L aur Balance Sheet reconciliation" | ✅ Code + 🟦 asli | P&L: `profitReport` (`inst_reports.dart`) + `InstPlanRepository.profit`. Balance sheet ka installment roop: `BusinessPosition` (`inst_ledger_reports.dart`: lena + stock + cash + bank − dena). Tests: `test/reports_reconciliation_test.dart`, `test/installment_reports_test.dart`, `test/installment_ledger_reports_test.dart`, `test/accounting_reconciliation_test.dart`. **Owner:** asli dukaan ke numbers se ek dafa milana. |

## D. Firebase / deploy / data

| # | Recommendation | Halat | Saboot |
|---|---|---|---|
| 18 | "Firebase rules + indexes deploy" | ✅ Tools + 🟦 | `.github/workflows/deploy-firebase.yml`, `tools/deploy_rules_live.sh` (dono rules files embed; drift test `rules_script_sync_test.dart`). Indexes `firebase/firestore.indexes.json` (har synced collection ke `branchId + updatedAt` / `pushedAt`, `inst_customer_receipts` samait; transfer / khulasa ki queries single-field hain, composite index nahi chahiye). **Owner:** har naye project par rules publish + indexes deploy; `FIREBASE_SERVICE_ACCOUNT` sahi project ki key. |
| 19 | "Read quota khatam" | ✅ | Heartbeat `branch_sync/{branch}` — kuch na badla ho to pull skip (`sync_repository.dart`), ghanta war full pull. 30 Nov 2026 fix: (a) apne push ke baad apne hi data ki poori pull nahi (heartbeat "dekha hua"); (b) paise / stock collections ka 1 ghante ka overlap sirf ghante wali poori pull par (`syncPullFullOverlap`, `sync_pull_plan.dart`); (c) quota khatam => pre-flight heartbeat read par sync ruk jati, push ki transaction shuru nahi (Android crash) + 1 ghanta auto-sync band (`SyncWorker`); (d) loop breaker: 10 min mein 12 se zyada auto syncs nahi. Tests `test/sync_repository_test.dart` ("quota khatam", "apna push => pull nahi"), `test/sync_worker_test.dart`. |
| 20 | "Do device sync / backup-restore" | ✅ Code + 🟦 device | `test_migration/two_device_sync_test.dart`, `test_migration/backup_restore_drill_test.dart`, `test/backup_test.dart`. **Owner:** asli do phone par ek dafa (`docs/DEVICE_TEST_SHEET.md`). |
| 21 | "Branches" | ✅ | `docs/CLOUD_SYNC_SETUP.md`; owner dashboard + stock transfer `lib/installment/inst_branches.dart`; owner ka doosri branch ka record (sirf parhna) `lib/installment/inst_branch_records.dart`; tests `test/branches_test.dart`, `firebase/rules-tests/branches_transfer.test.js` (owner parh sake, likh / mita na sake). |

## D2. Reports / update (2 Dec 2026)

| # | Cheez | Halat | Saboot |
|---|---|---|---|
| 22 | Rozana / mahana khulasa | ✅ | `lib/installment/inst_summary.dart` (sale, aamad naqd / bank, chhoot, kharche, khareedari, munafa; mahine mein din war; WhatsApp / copy). Home + Reports se. Test `test/summary_test.dart`. Sirf local DB — koi cloud read nahi. |
| 23 | Update download toot jaye / app band ho jaye | ✅ | `lib/installment/inst_update.dart`: `.part` file + HTTP Range (redirect par bhi), 30s stall = dobara, 40 koshishen (5s→60s), pending update `SharedPreferences` mein — app dobara khulte hi `resumePending` wahin se; tayyar file SHA-256 ke baad install. Test `test/installment_update_test.dart`. |

## D3. Gehra jaiza — 2 Dec 2026

**Is jaize mein theek kiya:**
- Rozana khulasa: naqd sale baad mein wapas ho to purane din ki report badal jati thi => ab sale apne din par, wapsi ki
  raqam wapsi ke din "kharch" mein (`inst_summary.dart` `refunds`; test `summary_test.dart`).
- PC update peeche se poora hone par seedha install ho kar app band kar deta (adhoora form ja sakta) => ab "Abhi install /
  Baad mein" (`inst_update.dart` `_installWindows`).
- Har sync par heartbeat 2 dafa parha jata => pre-flight wala dobara istemal (1 read / sync kam) (`sync_repository.dart` `hbKnown`).
- Chalti branch ka Branch Code badalna (30 Nov ka "permission denied" yahi tha) => saaf warning, "Purana code rakhein"
  pehla button (`lib/widgets/sync_section.dart`).

**Khule khatre (faisla / maalik):**
| Khatra | Asar | Mashwara |
|---|---|---|
| ~~KYC / dastakhat / anguthe ki tasveerein backup mein nahi~~ ✅ 2 Dec | "Backup Now" (aur restore ka safety backup) ab tasveerein bhi rakhta hai: snapshot DB ke andar table `_hanna_backup_files` (live DB mein nahi), restore par folder mein wapas (`lib/backup/backup_photos.dart`; test `test/backup_photos_test.dart`). Had 60 MB (backup poori file memory mein encrypt hoti hai) — naye pehle, baqi cloud sync mein. Khud-ba-khud wale backups jaan boojh kar bina tasveer (phone na bhare). | Hafte mein ek dafa "Backup Now" kar ke file Drive / WhatsApp / PC par bhejein |
| ~~Do offline devices ek hi qist alag alag lein~~ ✅ 2 Dec (pakar) | Dono entries sync ho jati hain (offline rokna mumkin nahi), lekin ab **"Dohri Wasooli Jaanch"** (Home → More aur Reports, sirf manager) pichle 60 din mein ek plan + ek raqam + 12 ghante + mukhtalif device ya staff wale jore dikhati hai; plan khol kar ghalat delete, ya "Dono sahi". Sab local DB se, 0 cloud read (`lib/installment/inst_duplicate_check.dart` `findSuspectDuplicates`; test `test/duplicate_check_test.dart`) | Hafte mein ek dafa jaanch kholein |
| Apne push ke baad heartbeat "dekha hua" maanna — beech mein doosre device ka badlao | Woh badlao zyada se zyada 1 ghanta der se (ghante wali poori pull) | Theek; "Sync Now" foran poori pull karta hai |
| Owner har branch ka record parh sakta hai (staff `users` samait) | Maalik ke liye theek; owner phone kho jaye to khatra | `owner` sirf maalik ke phone par; phone kho jaye to `branch_members` se document mita dein |
| Firebase muft hadd (50K reads / din) bari ya kai device wali dukaan par | Hadd khatam => us din sync band (ab crash nahi) | Blaze + budget alert; usage hafte mein ek dafa dekhein |
| ~~GitHub Actions: Node 20 / setup-java v4 warnings~~ ✅ 2 Dec | Sab workflows: checkout@v5, setup-java@v5, setup-node@v5, upload / download-artifact@v7 (Node 24) | `build.yml` GitHub par haath se paste |
| ~~Phone ke backups kabhi nahi mitte~~ ✅ 2 Dec | `BackupHelper.pruneLocalBackups`: naye 10 aam + 3 tasveer wale (`_photos`) rakhta, baqi mitata; bina tareekh wali file kabhi nahi. Test `test/backup_prune_test.dart` | — |

## D4. Aakhri kaam — 2 Dec 2026

| Kaam | Saboot |
|---|---|
| **Bug:** stock transfer wala item (`transferred`) doosre device par sync hote hi `in_stock` ban jata (status whitelist mein nahi tha) | `lib/installment/inst_sync.dart` apply whitelist mein `transferred`; test `test/installment_sync_test.dart` (round trip) |
| Owner "Sab Branchein" mein IMEI / serial se talash (sirf usi item ke docs parhe jate hain) | Item payload mein `imeiList` (bare harf, bina space); purane items ek dafa khud dobara bheje jate hain (`InstSync.backfillItemKeys`, `settings_sync.dart` afterSync); query `imeiList array-contains` (SDK + REST); index `inst_items (branchId, imeiList CONTAINS)` `firebase/firestore.indexes.json`; tests `test/branches_test.dart`, `test/installment_sync_test.dart` |
| Dohri wasooli ki jaanch | Upar D3 dekhein |
| PC "sync chalti hai, data nahi aata, quota khatam": purane / naye device ki pehli pull poori branch ek saath (aur pushedAt wali query se wahi docs 2 dafa); timeout / ghalti par checkpoint na bachta, har agli sync phir shuru se | Catch-up pull hisson mein (3-3 collections), har hissa apply ho kar yaad, agli sync wahin se (`SyncRepository._catchUp`, `ChunkedPull.pullPart` SDK + REST); pehli pull par pushedAt query band (2x reads khatam); worker bar bar fail par 2→30 min ruk, hisse baqi hon to foran agla (`sync_worker.dart`); tests `test/sync_repository_test.dart` (catch-up resume / budget) |
| Reads: per-collection heartbeat (doosre AI ka kaam, 3 Dec) — review kiya | Theek; 2 cheezein durust: (1) `tools/deploy_rules_live.sh` rules copy naye `e`/`col` ke sath dobara (warna `rules_script_sync_test` fail aur Termux deploy purani rules lagata); (2) apne push ke dauran doosre device ne koi aur collection badli ho to use "dekha hua" nahi maana jata (pehle 3 ghante tak miss) — `sync_repository.dart` othersChanged; test `sync_repository_test.dart`. Tafseel `docs/READS_PER_COLLECTION_HEARTBEAT.md` |
| ChatGPT audit (7 Dec) Finding 4: wapas hui naqd sale purane mahine ka munafa badal deti (Profit sale ki tareekh par, Summary wapsi ki) | ✅ Sahi. Ab sale apne mahine, refund aur piece-wapsi (khareed − refund) wapsi ke mahine — Profit, Summary, dashboard chart teeno ek jaise (`inst_reports.dart` `profitReport` `cashReturns`, `inst_plan_repository.dart` `profit` / `monthlyTrend`; tests `installment_reports_test.dart`) |
| Finding 5: duplicate IMEI jaanch transaction se bahar | ✅ Jaanch ab insert wali transaction ke andar dobara (`_insertItems`). Asal khatra ek phone par nahi, do offline phones ka hai — us ke liye IMEI search (All Branches) |
| Finding 6: supplier ka purana baqi edit | ⚪ Jaan-boojh kar khula (ghalti theek karne ke liye); ab har tabdeeli `audit` mein purana → naya + user |
| Finding 7: supplier delete ginti transaction se bahar | ✅ Ginti + delete ek transaction mein |
| ChatGPT audit (7 Dec, Phase 1) Finding 1: doosri / teesri tabdeeli par beech wale hisse ki munafa rate ghalat (30% ki jagah 27.27%) | ✅ Sahi tha. `freezeProfitHistory` ab saari wasooli se rate nikalta hai. Kul munafa pehle bhi barabar tha, ab mahinon mein bhi theek (`inst_reports.dart`; test `profit_history_test.dart` "doosri tabdeeli") |
| Finding 2: reschedule / exchange purane parhe plan par | ✅ Transaction ke andar `_assertPlanUnchanged`: beech mein wasooli / qeemat / status badla to rok kar "dobara kholein" |
| Finding 3: exchange mein naya piece do plans mein | ✅ Shart wala update `UPDATE inst_items ... WHERE status = in_stock` — 1 row na badli to rok |
| Deep assessment (7 Dec): catch-up kai syncs mein mukammal ho to aakhri heartbeat / stamps "dekhe hue" save ho jate — pehle hisson ke baad un ki tabdeeli 3 ghante tak miss | ✅ `_catchUp` ab `resumed` batata hai; aisi soorat mein heartbeat / stamps save nahi, agli sync khud poori (since se) pull |
| Commercial plan (8 Dec) — Mahina band | ✅ `inst_period_lock.dart` (`InstPeriodLock.check`) wasooli / delete, plan delete, naqd sale / cancel, khareed / edit / delete, purchase return cancel, supplier adaigi / delete par; setting `inst_lock_until` sab phones par sync; kholna sirf admin + wajah + audit. Screen: Reports → Mahina Band. Test `period_lock_test.dart`. Kharchay (POS ki shared expense screen) abhi is lock mein nahi |
| Dukaan ki halat (ek page) | ⚪ Pehle se maujood: Reports hub ke upar `BusinessPosition` (`inst_ledger_reports.dart`). Dohra screen jo 8 Dec ko bana tha hata diya (build error `ambiguous_import`) |
| Tablet home tiles | ✅ 640px+ par chhota tile (icon bayen), 2–3 column |
| Version + Masla bhejein | ✅ `version: 1.1.0`; About → "Masla bhejein (WhatsApp)": build, platform, branch, aakhri sync, pending, aakhri crash — customer data nahi (`support_report.dart`, test) |
| POS ka purana code | ⚪ Dobara gina: zyada tar files ek doosre ya tests se judi hain; mitane ka fayda kam, khatra zyada — chhor diya |
| Dashboard munafa −136 crore (8 Dec) | ✅ Wajah: plan / sale ki khareed ghalat (extra zero ya IMEI khareed mein) => rate (qeemat − khareed) ÷ qeemat hazaron guna manfi; ya baqi ~0 par bhaag. Ab `planPayRates` rate ki had [−1, 1] aur baqi < Rs 1 par 0 (test `profit_history_test.dart`). Asal ghalti pakarne ke liye Reports → Qeemat Jaanch: khareed > qeemat wale plan / sale, Admin khareed theek kare (plan + piece, munafa history saaf, audit, mahina lock check) — `inst_price_check.dart` |
| Purana data ek din mein daala (29–30 Nov) => November ki sale / wasooli / munafa phooli hui | ✅ Reports → Purana Data Theek: jis din 5+ plan bane wo din chuno, har plan ki asal sale tareekh (andaza pehli qist − 1 mahina, badal sakte hain), plan + advance (+ chahein to usi din ki qisten) us tareekh par, un ki cash book entries hat jati hain; baqi nahi badalta. Admin, mahina lock check, audit, sync (`inst_old_data_fix.dart`, test `old_data_fix_test.dart`) |
| 9 Dec batch ("10 by 10") | ✅ DB v53: 3 tareekh index (`installmentDateIndexesSql`, migration tests) · home ke numbers 60 sec cache (`collectionStats`) · kharchay bhi mahina lock mein (`ExpenseRepository` insert / delete, `InstPeriodLock.checkIn` transaction ke andar) · home par galla band karne ki yaad (kal ka khula / aaj 7 baje ke baad) · Reports → Mahana Closing (PDF / Excel, pichhle mahine se farq, dukaan ki halat; `inst_monthly_closing.dart`, test) · PC tile naam 2 line |
| Baqi (agla batch) | ⚪ App se staff ka phone jorna (rules + SDK + REST + 2 screens + rules tests) · `inst_plans_screen.dart` todna. Dono bina compile ke ek saath karna khatarnak — alag batch |
| Password bhoolna: PC par "Forgot password" hamesha "Phone verification failed" (sirf Android/iOS tha) | Ab PC par Windows Hello (Windows PIN); lock set na ho to saaf paigham; maalik ka **Recovery Code** (pehla admin banate waqt + Users screen se naya; sirf hash, is device par, sync nahi) (`lib/services/biometric.dart` `verifyDeviceOwner`, `lib/services/recovery_code.dart`, `login_screen.dart` `_forgotPassword`; test `test/recovery_code_test.dart`) |

## E. Sirf maalik ke kaam (code nahi)
- Har release: GitHub Actions **Build** green (Analyze + Test samait).
- Asli APK purani app ke upar phone par; do device sync; backup ek phone se doosre par restore.
- Keystore + passwords ka offline backup; `UPDATES_TOKEN` (expiry 25 Nov 2027) yaad.
- Asli opening cash / bank, customer / supplier opening balances, stock ki ginti ek dafa.
- 1–2 hafte purane register ke saath parallel hisaab, phir P&L / kaarobar ki surat milana.
- Privacy policy mein contact likh kar public URL.

## Staff phone approval in-app (Dec 2026)
- New device: Settings > Cloud Sync Setup > Save > "Ask owner for access" → `join_requests/{uid}`.
- Owner device (`branch_members/{uid}.owner == true`, set once in Console): Home > "Staff Phones" → approve
  (cashier / manager / admin), reject, or remove a staff device. Owner docs cannot be created/removed from the app;
  existing members are never updated (remove + re-approve).
- Rules: `firebase/firestore.rules` + `firestore.device-roles.rules` (`branch_members` create/delete for owner,
  `join_requests`), embedded in `tools/deploy_rules_live.sh`. Tests: `firebase/rules-tests/branches_transfer.test.js`.
- Code: `lib/sync/device_approval_screen.dart`, `DeviceApproval` in `sync_types.dart` (SDK + REST).

## inst_plans_screen.dart split (Dec 2026)
- 2304 lines → 4 files via Dart `part` (code unchanged, verified line-for-line):
  `inst_plans_screen.dart` (list + PlanTile, all imports), `inst_new_plan_screen.dart`,
  `inst_plan_detail_screen.dart`, `inst_plan_dialogs.dart`. Other files still import only inst_plans_screen.dart.
