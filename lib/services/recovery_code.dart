import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../db/user_repository.dart';
import '../utils/loc.dart';
import '../utils/password_hasher.dart';

/// Maalik ka "Recovery Code": password bhool jaye aur device ka PIN / Windows Hello bhi na chale (ya set na ho)
/// to isi se naya password. Sirf hash is device ki app_settings mein (sync nahi hota — syncedAppSettingKeys mein nahi).
/// Code sirf banate waqt ek dafa dikhta hai; maalik kaghaz par likh kar rakhe.
class RecoveryCode {
  RecoveryCode._();
  static const settingKey = 'recovery_code_hash';
  // Milte julte harf (0/O, 1/I/L) nahi — kaghaz se parhne mein ghalti na ho.
  static const alphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';

  /// 12 harf, 4-4-4 (≈59 bit). [rnd] sirf test ke liye.
  static String generate([Random? rnd]) {
    final r = rnd ?? Random.secure();
    final s = List.generate(12, (_) => alphabet[r.nextInt(alphabet.length)]).join();
    return '${s.substring(0, 4)}-${s.substring(4, 8)}-${s.substring(8)}';
  }

  /// Chhote harf / space / dash sab chalein.
  static String normalize(String s) => s.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

  static Future<bool> has(UserRepository repo) async => ((await repo.getSetting(settingKey)) ?? '').isNotEmpty;

  /// Naya code bana kar hash rakhta hai (purana khatam). Code wapas — dikhane ke liye.
  static Future<String> createAndStore(UserRepository repo) async {
    final code = generate();
    await repo.setSetting(settingKey, await PasswordHasher.hash(normalize(code)));
    return code;
  }

  static Future<bool> verify(UserRepository repo, String input) async {
    final stored = (await repo.getSetting(settingKey)) ?? '';
    final n = normalize(input);
    if (stored.isEmpty || n.length != 12) return false;
    return PasswordHasher.verify(n, stored);
  }
}

/// Code ek dafa dikhao (copy button ke sath). Band karne se pehle "likh liya" tasdeeq.
Future<void> showRecoveryCodeDialog(BuildContext context, String code) => showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: Text(Loc.t('Your Recovery Code', 'آپ کا ریکوری کوڈ')),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(Loc.t('If you forget the password, this code lets you set a new one. Write it on paper and keep it safe. It will NOT be shown again.',
              'پاس ورڈ بھول جائیں تو اس کوڈ سے نیا پاس ورڈ بنے گا۔ اسے کاغذ پر لکھ کر سنبھال کر رکھیں۔ یہ دوبارہ نہیں دکھایا جائے گا۔')),
          const SizedBox(height: 14),
          Center(
            child: SelectableText(code, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.bold, letterSpacing: 2, fontFamily: 'monospace')),
          ),
        ]),
        actions: [
          TextButton.icon(
            onPressed: () => Clipboard.setData(ClipboardData(text: code)),
            icon: const Icon(Icons.copy, size: 18),
            label: Text(Loc.t('Copy', 'کاپی')),
          ),
          FilledButton(onPressed: () => Navigator.pop(ctx), child: Text(Loc.t('I wrote it down', 'میں نے لکھ لیا'))),
        ],
      ),
    );
