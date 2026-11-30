# Cloud sync — har device ko branch access dena (production)

Firebase rules (`firebase/firestore.rules`) har device ko sirf us ki apni branch ka data dene dete hain. Iske liye har device ki
signed-in UID ka ek document `branch_members/{uid}` hona zaroori hai. Ye document app se nahi bante (rules clients ko likhne nahi
dete) — Firebase console se banane hain. Agar ye na ho to sync "permission-denied" deta hai.

## Har naye device ke liye (ek martaba)
1. Us device par app mein **Settings → Cloud Sync Setup** kholen, Firebase ki values aur **Branch Code** daal kar **Save** karein.
2. Dialog mein **Device ID** dikhegi (ye Firebase UID hai; pehli sync koshish ke baad aati hai). Isko copy karein.
3. Firebase console → **Firestore Database** → collection `branch_members` → **Add document**:
   - Document ID = copy ki hui Device ID (UID)
   - Field `branchId` (string) = wahi Branch Code jo device mein likha hai (jaise `main`)
4. Device par dobara sync chalayen. Dono (ya sab) devices ka **Branch Code bilkul ek jaisa** hona chahiye, warna data alag branch mein jayega.

## Rules deploy karna
- `firebase/firestore.rules` ko Firebase console (Firestore → Rules) mein publish karein, ya `firebase deploy --only firestore:rules`.
- Rules deploy karne se **pehle** sab devices ke `branch_members/{uid}` documents bana lein, warna sab devices ki sync ruk jayegi.

## Hamara setup (single branch, 3 devices)
- **Branch Code:** `dusri-branch` (sirf ek hi branch hai). Teeno devices par **bilkul yahi** likha ho: chhote harf, hyphen ke saath,
  koi space nahi. Zara sa farq hua to us device ka data alag branch mein jayega.
- **Teeno devices** ka `branch_members/{uid}` document Firebase console mein bana hua hai
  (ID = us device ki Device ID / Firebase UID, field `branchId` = `dusri-branch`).
- **Rules:** repo wali `firebase/firestore.rules` hi live honi chahiye. Ye `branch_members/{uid}` se branch check karti hai.
  `isMyBranch()` mein branch ka naam hardcode (jaise `branchId == "dusri-branch"`) **nahi** karna: app anonymous sign-in
  use karti hai, to hardcoded rules mein API key wala koi bhi bahar wala data parh/likh sakta hai.
- **Sync ka rasta (teeno cheezein ek saath zaroori):**
  1. Device ki Firebase anonymous UID (`signInAnonymously`)
  2. `branch_members/{uid}.branchId` == device ka Branch Code
  3. Rules (`isMyBranch`) ka `branch_members` se match
  Inmein se koi ek toote to sync `permission-denied` deta hai.
- **Kya sync hota hai:** sales, purchases, payments, customers/suppliers ke balances, products aur stock, expenses,
  cash transactions, returns, stock movements, workers, rents, utility bills, zakat, users aur settings
  (poori list rules ke `isSyncedCollection()` mein hai). Stock aur balance **delta** (increment) ke tor par jate hain,
  is liye do devices ek hi cheez badlen to koi entry khoti nahi.

## Dhyan rakhein (kab dobara document banana parta hai)
- App uninstall, "Clear data", ya naya phone: **naya anonymous UID** banta hai. Naye UID ka `branch_members` document
  dobara banayein, warna us device ki sync `permission-denied` degi.
- Naya (4th) device: upar wale "Har naye device ke liye" steps, Branch Code `dusri-branch`.
- Purane Firestore docs jin mein `branchId` field nahi, woh rules ke tahat update/delete nahi ho sakte.
- Rules badalne se pehle purane rules kahin copy kar ke rakhein, taake zaroorat par wapas paste ho sakein.

## Live rules ki halat (2026-11-03)
- Live project `my-grocery-pos-8a444` par repo wali `firebase/firestore.rules` publish hai (`branch_members/{uid}` se branch check). Dono devices par sync theek.
- `canRead()` zaroori hai: push se pehle app har document ko transaction mein parhti hai, aur naya document abhi maujood nahi hota (`resource == null`). Bina is guard ke naye document ka push `permission-denied` deta hai.
- `due_followups` ki alag rule hai (`validFollowup()`: method / outcome / amount ki validation), aur ye `isSyncedCollection()` ki list mein **nahi** hai (warna validation bypass ho jati).
- Firestore index: `due_followups` par `branchId` (Ascending) + `updatedAt` (Ascending) live project mein banana parta hai (repo ki `firestore.indexes.json` mein hai). Na ho to sync "requires an index" deta hai.

## Agar sync `permission-denied` de (jaldi check)
1. Settings → Cloud Sync Setup: Project ID `my-grocery-pos-8a444`, Branch Code `dusri-branch`, Device ID copy karein.
2. Console → `branch_members`: document ID = ye Device ID (Copy-paste), field `branchId` (string) bilkul `dusri-branch` (koi space nahi).
3. Settings → Sync History mein dekhein kaun sa document fail ho raha hai. Agar sirf ek purana document baar baar fail ho to Console mein us ka `branchId` dekhein: gayab ya alag ho to `dusri-branch` kar dein.
4. App band karke dobara kholen, Sync Now.

## Production test (sab devices par)
- [ ] Device A par sale/purchase banayein → Device B par aa jaye (aur ulta)
- [ ] Dono devices par stock ka number ek jaisa
- [ ] Naya device jis ka `branch_members` document nahi — sync mein permission-denied aaye (ye sahi hai)
- [ ] Access rules (Manage Users → Access) badlen → dusre device par sync ke baad nazar aayen

## Kai branches: maalik ka dashboard + stock transfer (v53)

**Pehle:** repo wali `firebase/firestore.rules` dobara publish karein (is mein `branch_summary` aur `stock_transfers`
naye hain). Purani rules par yeh dono features "permission denied" denge, baqi sync theek chalta rahega.

### Maalik ka dashboard (Mazeed → Sab Branches)
- Har branch sync ke baad apna chhota khulasa (`branch_summary/{branchCode}`) bhejti hai — har 10 min mein zyada se zyada ek dafa.
  Sirf ankde: lena hai, late, jari plan, aaj / mahine ki wasooli, munafa, stock, supplier ko dena, customers ki ginti.
- Jis device par maalik dashboard dekhe, Firebase console → `branch_members/{us device ki ID}` mein field
  **`owner`** (type **boolean**) = **true** lagayein. String "true" nahi chalega.
- Branch ke card par tap => **Branch record (sirf dekhna, search se)**: plan no. / phone / CNIC / naam likh kar Search.
  Pehle se kuch load nahi hota (Firebase reads bachane ko). Customer kholne par profile + zamin + plans; plan kholne par
  qiston ka khaka, har wasooli aur saman. Entry / wasooli / delete nahi (rules: owner sirf parh sakta hai).
  Naam se search ke liye index `customers: branchId + name` chahiye — GitHub "Deploy Firebase" (indexes) ek dafa.

### Stock transfer (Mazeed → Stock Transfer)
- Bhejne wali branch: "Stock bhejein" → lene wali branch ka **code** → pieces chunein → Send. Pieces foran is branch
  ke stock se nikal kar "Dusri branch" ho jate hain.
- Lene wali branch: "Aane wale" mein transfer → **Receive** → pieces apne stock mein (category na ho to khud ban jati hai).
- Jab tak receive na ho, bhejne wali branch **Cancel** kar sakti hai (pieces wapas stock mein).
- Sirf admin / manager. Internet zaroori (transfer seedha cloud par banta hai).
- Agar wahi IMEI lene wali branch mein pehle se kisi piece par ho to receive pehle hi ruk jata hai.
