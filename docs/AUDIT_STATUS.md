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

## E. Sirf maalik ke kaam (code nahi)
- Har release: GitHub Actions **Build** green (Analyze + Test samait).
- Asli APK purani app ke upar phone par; do device sync; backup ek phone se doosre par restore.
- Keystore + passwords ka offline backup; `UPDATES_TOKEN` (expiry 25 Nov 2027) yaad.
- Asli opening cash / bank, customer / supplier opening balances, stock ki ginti ek dafa.
- 1–2 hafte purane register ke saath parallel hisaab, phir P&L / kaarobar ki surat milana.
- Privacy policy mein contact likh kar public URL.
