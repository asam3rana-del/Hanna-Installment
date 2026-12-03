# Firebase reads kam: per-collection heartbeat (3 Dec 2026)

**Masla:** heartbeat (`branch_sync/{branch}`) badalte hi har doosra device 43 collections x 2 queries (= kam az kam 86 reads)
chalata tha, chahe sirf ek payment badli ho.

**Ab:** heartbeat doc mein `e` (epoch) + `col` (`{collection: stamp}`) bhi hai. Push karne wala device sirf wahi collections
ke stamps badalta hai jin mein likha. Doosre devices sirf badli hui collections query karte hain (aam taur par 2-4 reads).

**Safety (data kabhi nahi chhootta):**
- `e` / `col` na mile (purani build ne doc overwrite kiya, pehli dafa, resync) ya `e` badle => pehle jaisi poori pull.
- 3 ghante mein ek poori pull hamesha (`SyncRepository.fullPullEveryMs`, pehle 1 ghanta), Sync Now hamesha poori pull.
- Partial pull ka apna checkpoint (`sync_prefs.partial_since`); poori pull ka checkpoint / 1 ghante ka overlap wahi purana.
- Partial pull fail => stamps yaad nahi, agli sync wahi collections dobara.
- Rules naye fields na maanein (deploy nahi hui) => push purane `bumpHeartbeat` par wapas (sab devices poori pull).

**Deploy ka tarteeb:**
1. Pehle rules: `firebase deploy --only firestore:rules` (`firebase/firestore.rules`; device-roles / staff-claims use karte hon to unki bhi).
2. Phir app ki nayi build sab devices par. Purani + nayi build saath chalen to bhi theek (purani build epoch mita deti hai => poori pull).

Files: `sync_types.dart` (SyncCollectionHeartbeat), `sync_api.dart` + `sync_api_rest.dart` (read/bumpCollections),
`sync_pull_plan.dart` (changedCollectionsFor), `sync_repository.dart` (partial pull), rules + tests.
