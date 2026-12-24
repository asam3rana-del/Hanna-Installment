/// Search ke liye mushtarka saaf-safai (customer / plan / wasooli / saman — sab jagah ek hi qaida).
///
/// Wajah (Dec 2026): customer ki qisten jama thin magar search mein nahi aata tha. Asbab:
///  * Urdu naam doosre keyboard se: `ي` / `ی`, `ك` / `ک`, `ه` / `ہ`, zer-zabar, zero-width harf — dekhne mein
///    ek jaise, computer ke liye alag.
///  * Phone `+92 300...` mehfooz, talash `0300...` (ya ulta) — hindse barabar nahi.
///  * Naam ke lafz ulti tarteeb mein ("Khan Ali" / "Ali Khan"), ya beech mein nuqta / do space.
library;

/// Urdu / Arabi hindse (`۰۳۰۰` / `٠٣٠٠`) => `0300`. Urdu keyboard se phone / CNIC likhne par pehle kuch nahi milta tha
/// (`\D` sirf 0-9 ko hindsa maanta hai).
String asciiDigits(String raw) {
  final b = StringBuffer();
  for (final r in raw.runes) {
    if (r >= 0x06F0 && r <= 0x06F9) {
      b.writeCharCode(0x30 + r - 0x06F0);
    } else if (r >= 0x0660 && r <= 0x0669) {
      b.writeCharCode(0x30 + r - 0x0660);
    } else {
      b.writeCharCode(r);
    }
  }
  return b.toString();
}

final _zeroWidth = RegExp('[\u200B-\u200F\u202A-\u202E\u2066-\u2069\uFEFF\u0640]');
final _harakat = RegExp('[\u064B-\u065F\u0670\u06D6-\u06ED]');
final _punct = RegExp(r'''[.,;:'"()\[\]{}/\\_+*#|!?،؛۔-]''');
final _spaces = RegExp(r'\s+');

/// Chhote harf, Arabi / Urdu harfon ki ek shakal, nuqte / zero-width / harakat khatam, ek space.
String searchText(String raw) {
  var s = asciiDigits(raw).toLowerCase();
  s = s.replaceAll(_zeroWidth, '').replaceAll(_harakat, '');
  s = s
      .replaceAll('\u064A', '\u06CC') // ي -> ی
      .replaceAll('\u0649', '\u06CC') // ى -> ی
      .replaceAll('\u06D0', '\u06CC') // ې -> ی
      .replaceAll('\u0643', '\u06A9') // ك -> ک
      .replaceAll('\u0647', '\u06C1') // ه -> ہ
      .replaceAll('\u06D5', '\u06C1') // ە -> ہ
      .replaceAll('\u0629', '\u06C1') // ة -> ہ
      .replaceAll('\u0623', '\u0627') // أ -> ا
      .replaceAll('\u0625', '\u0627') // إ -> ا
      .replaceAll('\u0622', '\u0627'); // آ -> ا
  s = s.replaceAll(_punct, ' ').replaceAll(_spaces, ' ').trim();
  return s;
}

/// Query ke sab lafz (kisi bhi tarteeb mein) haystack mein hon.
bool searchWordsMatch(String haystack, String query) {
  final q = searchText(query);
  if (q.isEmpty) return true;
  final h = searchText(haystack);
  return q.split(' ').every(h.contains);
}

/// Pakistani phone ke hindse ek shakal mein: `+92 300-1234567`, `0092...`, `92300...`, `0300...` => `03001234567`.
String phoneDigits(String raw) {
  var d = asciiDigits(raw).replaceAll(RegExp(r'\D'), '');
  if (d.startsWith('0092')) d = '0${d.substring(4)}';
  if (d.startsWith('92') && d.length == 12) d = '0${d.substring(2)}';
  return d;
}

/// Talash ke hindse kisi phone mein? 3+ hindse; `3001234567` (bina 0) bhi milta hai.
bool phoneMatches(String phone, String query) {
  final q = phoneDigits(query);
  if (q.length < 3) return false;
  final p = phoneDigits(phone);
  return p.isNotEmpty && p.contains(q);
}
