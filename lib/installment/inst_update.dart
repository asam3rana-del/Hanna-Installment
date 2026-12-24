import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_info.dart';
import '../services/due_alert_service.dart';
import '../utils/loc.dart';

/// App ke andar "naya update aaya hai" (Play Store ke baghair).
///
/// Hanna Solutions ek public file rakhta hai ([AppInfo.updateUrl], tafseel docs/UPDATES.md):
/// ```json
/// {
///   "android": {"version": "1.0.0", "build": 31, "url": "https://.../app-release.apk", "notes": "Kya naya hai"},
///   "windows": {"version": "1.0.0", "build": 31, "url": "https://.../Hanna-Installment-windows.zip", "notes": ""},
///   "min_build": 0
/// }
/// ```
/// App ka apna build ([AppInfo.build], CI ka run number) is se chhota ho to Home par dialog; Download = browser mein
/// link (Android khud install poochta hai — purani app ke upar, data aur license wahi). `min_build` se chhota build ho
/// to dialog band nahi hota (zaroori update). Har 6 ghante mein ek dafa check; internet na ho to chup.
/// Hifazat: Android sirf usi signing key wali APK ko update maanta hai — koi aur link de bhi de to install nahi hogi.
class UpdateInfo {
  final String version;
  final int build;
  final String url;
  final String notes;

  /// Is build se purani app ko update lazmi.
  final int minBuild;

  /// (Ikhtiyari) file ka SHA-256 — PC installer download ke baad milaya jata hai.
  final String sha256;
  const UpdateInfo({required this.version, required this.build, required this.url, this.notes = '', this.minBuild = 0, this.sha256 = ''});

  /// PC: link Setup (.exe) ka hai to app khud download karke chala sakti hai.
  bool get isWindowsInstaller => url.toLowerCase().split('?').first.endsWith('.exe');
  bool get isApk => url.toLowerCase().split('?').first.endsWith('.apk');

  bool newerThan(int current) => build > current;
  bool requiredFor(int current) => current < minBuild && build > current;
}

/// PURE (test hota hai). [platform]: 'android' / 'windows' / 'ios'. Ghalat / adhuri file = null.
UpdateInfo? parseUpdateInfo(String body, String platform) {
  try {
    final j = jsonDecode(body);
    if (j is! Map) return null;
    final m = j[platform];
    if (m is! Map) return null;
    final build = m['build'];
    final url = m['url'];
    if (build is! num || url is! String || !url.startsWith('https://')) return null;
    final minBuild = m['min_build'] ?? j['min_build'];
    return UpdateInfo(
      version: '${m['version'] ?? ''}',
      build: build.toInt(),
      url: url,
      notes: '${m['notes'] ?? ''}',
      minBuild: minBuild is num ? minBuild.toInt() : 0,
      sha256: '${m['sha256'] ?? ''}'.trim().toLowerCase(),
    );
  } catch (_) {
    return null;
  }
}

class InstUpdate {
  InstUpdate._();

  static const _kLast = 'inst_update_last_check';
  static const _every = Duration(hours: 6);
  static bool _showing = false;

  /// Chalta hua update download: null = kuch nahi, warna 0..1 (0 = shuru, size pata nahi).
  /// Download screen / dialog se azad hai — user back kare, doosri app khole, phir bhi chalta rehta hai.
  static final ValueNotifier<double?> downloading = ValueNotifier<double?>(null);
  static bool get busy => downloading.value != null;
  static bool _cancel = false;

  /// Download poora hua magar app us waqt peeche thi (Android peeche se installer kholne nahi deta):
  /// app wapas saamne aate hi installer khulega.
  static String? _readyApk;
  static _UpdateLifecycle? _lifecycle;

  static const _appChannel = MethodChannel('ah_developer/app');
  static const _notifId = 7401;
  static const _notifChannel = 'app_update';

  /// Home par back: update chal raha ho to app band nahi, sirf peeche (download na toote).
  static Future<void> moveAppToBack() async {
    try {
      await _appChannel.invokeMethod<void>('moveToBack');
    } catch (_) {}
  }

  /// CI build number (local / purani build par 0).
  static int get currentBuild => int.tryParse(AppInfo.build) ?? 0;

  static String? get _platform {
    if (kIsWeb) return null;
    if (Platform.isAndroid) return 'android';
    if (Platform.isWindows) return 'windows';
    if (Platform.isIOS) return 'ios';
    return null;
  }

  static Future<UpdateInfo?> fetch() async => (await fetchDetailed()).info;

  /// Aakhri nakaam koshish ki wajah (user ko dikhane ke liye).
  static String lastError = '';

  /// update.json ke raaste: pehle raw.githubusercontent (asal), wo na khule (kuch ISPs / DNS par raw band hota
  /// hai, ya waqti masla) to GitHub API, phir jsDelivr CDN. Pehla jo sahi JSON de, wahi.
  static List<(Uri, Map<String, String>)> _sources() {
    final t = '${DateTime.now().millisecondsSinceEpoch ~/ 60000}';
    final raw = Uri.parse(AppInfo.updateUrl);
    final out = <(Uri, Map<String, String>)>[
      (raw.replace(queryParameters: {'t': t}), const {}),
    ];
    // https://raw.githubusercontent.com/<owner>/<repo>/<branch>/<path>
    final seg = raw.pathSegments;
    if (raw.host == 'raw.githubusercontent.com' && seg.length >= 4) {
      final owner = seg[0], repo = seg[1], branch = seg[2], path = seg.sublist(3).join('/');
      out.add((
        Uri.https('api.github.com', '/repos/$owner/$repo/contents/$path', {'ref': branch}),
        const {'Accept': 'application/vnd.github.raw', 'User-Agent': 'hanna-installment'},
      ));
      out.add((Uri.https('cdn.jsdelivr.net', '/gh/$owner/$repo@$branch/$path', {'t': t}), const {}));
    }
    return out;
  }

  static Future<({UpdateInfo? info, String error})> fetchDetailed() async {
    final plat = _platform;
    if (plat == null || AppInfo.updateUrl.isEmpty || AppInfo.isPlayStoreBuild) return (info: null, error: 'not supported');
    final errors = <String>[];
    for (final (uri, headers) in _sources()) {
      final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
      try {
        final req = await client.getUrl(uri);
        headers.forEach(req.headers.set);
        final res = await req.close().timeout(const Duration(seconds: 10));
        if (res.statusCode != 200) {
          await res.drain<void>();
          errors.add('${uri.host}: HTTP ${res.statusCode}');
          continue;
        }
        final body = await res.transform(utf8.decoder).join().timeout(const Duration(seconds: 10));
        if (body.length > 20000) {
          errors.add('${uri.host}: too big');
          continue;
        }
        final info = parseUpdateInfo(body, plat);
        if (info == null) {
          errors.add('${uri.host}: bad file');
          continue;
        }
        lastError = '';
        return (info: info, error: '');
      } on HandshakeException catch (_) {
        errors.add('${uri.host}: secure connection failed (PC date/time?)');
      } on SocketException catch (e) {
        errors.add('${uri.host}: ${e.osError?.message ?? e.message}');
      } on TimeoutException catch (_) {
        errors.add('${uri.host}: timeout');
      } catch (e) {
        errors.add('${uri.host}: $e');
      } finally {
        client.close(force: true);
      }
    }
    lastError = errors.join(' | ');
    return (info: null, error: lastError);
  }

  /// Home khulne par: 6 ghante mein ek dafa, chup chaap. Local build (0) par kuch nahi.
  static Future<void> checkOnStart(BuildContext context) async {
    final cur = currentBuild;
    if (cur <= 0 || _showing || AppInfo.isPlayStoreBuild) return;
    try {
      // Pichhla update adhoora pada hai => wahin se (6 ghante ka intezar nahi).
      if (await resumePending(context)) return;
      final prefs = await SharedPreferences.getInstance();
      final last = prefs.getInt(_kLast) ?? 0;
      final now = DateTime.now().millisecondsSinceEpoch;
      if (now - last < _every.inMilliseconds && now >= last) return;
      final info = await fetch();
      if (info == null) return; // internet nahi: agli dafa phir
      await prefs.setInt(_kLast, now);
      if (!info.newerThan(cur) || !context.mounted) return;
      await _dialog(context, info, required: info.requiredFor(cur));
    } catch (_) {
      // update check kabhi app na roke
    }
  }

  /// Shop tools > "Update check karein".
  static Future<void> checkNow(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(SnackBar(content: Text(Loc.t('Checking for update...', 'اپڈیٹ دیکھ رہے ہیں...'))));
    final r = await fetchDetailed();
    final info = r.info;
    if (!context.mounted) return;
    messenger.hideCurrentSnackBar();
    final cur = currentBuild;
    if (info == null) {
      // Wajah bhi dikhao (net / DNS / PC ki tareekh) — "internet?" se masla pakra nahi jata tha.
      messenger.showSnackBar(SnackBar(
        duration: const Duration(seconds: 10),
        content: Text('${Loc.t('Could not check for update.', 'اپڈیٹ چیک نہیں ہو سکا۔')}\n${r.error}'),
      ));
      return;
    }
    if (!info.newerThan(cur)) {
      messenger.showSnackBar(SnackBar(
          content: Text(Loc.t('You have the latest version (build $cur).', 'آپ کے پاس نیا ورژن ہے (build $cur)۔'))));
      return;
    }
    await _dialog(context, info, required: info.requiredFor(cur));
  }

  static Future<void> _dialog(BuildContext context, UpdateInfo info, {required bool required}) async {
    _showing = true;
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: !required,
        builder: (ctx) => PopScope(
          canPop: !required,
          child: AlertDialog(
            icon: const Icon(Icons.system_update, size: 36),
            title: Text(required
                ? Loc.t('Update required', 'اپڈیٹ ضروری ہے')
                : Loc.t('New update available', 'نیا اپڈیٹ آ گیا ہے')),
            content: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${AppInfo.appName} ${info.version} (build ${info.build})', style: const TextStyle(fontWeight: FontWeight.bold)),
                if (info.notes.trim().isNotEmpty) ...[const SizedBox(height: 8), Text(info.notes.trim())],
                const SizedBox(height: 10),
                Text(
                  Loc.t('Install it over the current app. Do NOT uninstall — your data and license stay.',
                      'موجودہ ایپ کے اوپر انسٹال کریں۔ ان انسٹال نہ کریں — ڈیٹا اور لائسنس وہی رہیں گے۔'),
                  style: const TextStyle(fontSize: 12.5),
                ),
              ]),
            ),
            actions: [
              if (!required) TextButton(onPressed: () => Navigator.pop(ctx), child: Text(Loc.t('Later', 'بعد میں'))),
              FilledButton.icon(
                icon: const Icon(Icons.system_update_alt),
                label: Text(Loc.t('Update now', 'ابھی اپڈیٹ کریں')),
                onPressed: () async {
                  if (busy) {
                    Navigator.pop(ctx);
                    _showProgress(context);
                    return;
                  }
                  if (!kIsWeb && Platform.isWindows && info.isWindowsInstaller) {
                    // PC: Setup khud download + chala do (purani app band, nayi lag kar khud khulti hai; data wahi).
                    Navigator.pop(ctx);
                    await _installWindows(context, info);
                    return;
                  }
                  if (!kIsWeb && Platform.isAndroid && info.isApk) {
                    // Mobile: APK app ke andar download (Downloads mein nahi), phir seedha Android ka "Update" parda.
                    Navigator.pop(ctx);
                    await _installAndroid(context, info);
                    return;
                  }
                  final ok = await launchUrl(Uri.parse(info.url), mode: LaunchMode.externalApplication);
                  if (!ok && ctx.mounted) {
                    ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(info.url)));
                  }
                  if (!required && ctx.mounted) Navigator.pop(ctx);
                },
              ),
            ],
          ),
        ),
      );
    } finally {
      _showing = false;
    }
  }

  /// Progress dialog (sirf dikhawa): "Background mein" / back = dialog band, download chalta rahe; "Cancel" = rok do.
  static void _showProgress(BuildContext context) {
    if (!context.mounted) return;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => ValueListenableBuilder<double?>(
        valueListenable: downloading,
        builder: (_, v, __) {
          if (v == null) {
            // Download khatam / ruk gaya: dialog khud band.
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (ctx.mounted && Navigator.of(ctx).canPop()) Navigator.of(ctx).pop();
            });
          }
          return AlertDialog(
            title: Text(Loc.t('Downloading update...', 'اپڈیٹ ڈاؤن لوڈ ہو رہا ہے...')),
            content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              LinearProgressIndicator(value: (v ?? 0) > 0 ? v : null),
              const SizedBox(height: 8),
              Text((v ?? 0) > 0 ? '${((v ?? 0) * 100).round()}%' : ''),
              const SizedBox(height: 8),
              Text(
                Loc.t('You can go back or use other apps — the update keeps downloading. It will ask to install when ready.',
                    'آپ واپس جا سکتے ہیں یا کوئی اور ایپ استعمال کر سکتے ہیں — اپڈیٹ ڈاؤن لوڈ ہوتا رہے گا۔ تیار ہونے پر انسٹال پوچھے گا۔'),
                style: const TextStyle(fontSize: 12.5),
              ),
            ]),
            actions: [
              TextButton(
                onPressed: () {
                  _cancel = true;
                  Navigator.pop(ctx);
                },
                child: Text(Loc.t('Cancel', 'منسوخ')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(Loc.t('Run in background', 'پیچھے چلنے دیں')),
              ),
            ],
          );
        },
      ),
    );
  }

  /// Android notification: download ka progress (ya "tayyar — install ke liye dabayein").
  static Future<void> _notify(String title, String body, {int? percent}) async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await DueAlertService.init();
      await DueAlertService.plugin.show(
        _notifId,
        title,
        body,
        NotificationDetails(
          android: AndroidNotificationDetails(
            _notifChannel,
            'App update',
            channelDescription: 'Hanna Installment update download',
            importance: percent == null ? Importance.high : Importance.low,
            priority: percent == null ? Priority.high : Priority.low,
            onlyAlertOnce: true,
            ongoing: percent != null,
            autoCancel: percent == null,
            showProgress: percent != null,
            maxProgress: 100,
            progress: percent ?? 0,
            indeterminate: percent != null && percent <= 0,
          ),
        ),
      );
    } catch (_) {}
  }

  static Future<void> _clearNotify() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await DueAlertService.plugin.cancel(_notifId);
    } catch (_) {}
  }

  // ---------------------------------------------------------------- resumable download
  //
  // Update ka download ab TOOTTA nahi: file app ke apne (mustaqil) folder `updates/` mein `<naam>.part` ban kar
  // likhti hai. Internet chala jaye / ruk jaye / server jawab na de => thori der ruk kar wahin se (HTTP Range)
  // dobara; app band ho jaye ya phone restart => agli dafa app khulte hi wahin se. Poori hone par SHA-256 milta hai.

  static const _kPending = 'inst_update_pending';

  /// Ek download mein zyada se zyada itni koshishen (har koshish ke beech 5s → 60s intezar); phir agli dafa app
  /// khulne par wahin se.
  static const maxAttempts = 40;

  /// Android: app ka cache folder (installer ko file dene wala FileProvider yahi folder jaanta hai; app restart par
  /// bhi rehta hai). PC: app ka support folder `updates/`.
  static Future<Directory> _updatesDir() async {
    if (!kIsWeb && Platform.isAndroid) return getTemporaryDirectory();
    final base = await getApplicationSupportDirectory();
    final d = Directory('${base.path}${Platform.pathSeparator}updates');
    if (!await d.exists()) await d.create(recursive: true);
    return d;
  }

  /// Sirf apni update files (cache folder mein aur cheezen bhi hoti hain).
  static bool _isUpdateFile(String path) {
    final n = path.split(Platform.pathSeparator).last;
    return n.startsWith('hanna-update-') || n.startsWith('Hanna-Installment-Setup-');
  }

  static Map<String, Object?> _infoJson(UpdateInfo i, String fileName) =>
      {'version': i.version, 'build': i.build, 'url': i.url, 'notes': i.notes, 'min_build': i.minBuild, 'sha256': i.sha256, 'file': fileName};

  static Future<void> _savePending(UpdateInfo info, String fileName) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_kPending, jsonEncode(_infoJson(info, fileName)));
    // Purane builds ki adhoori / poori files saaf.
    try {
      for (final f in (await _updatesDir()).listSync()) {
        if (f is File && _isUpdateFile(f.path) && !f.path.contains(fileName)) f.deleteSync();
      }
    } catch (_) {}
  }

  static Future<(UpdateInfo, String)?> _loadPending() async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_kPending);
      if (raw == null || raw.isEmpty) return null;
      final m = jsonDecode(raw) as Map;
      final info = UpdateInfo(
        version: '${m['version'] ?? ''}',
        build: (m['build'] as num).toInt(),
        url: '${m['url']}',
        notes: '${m['notes'] ?? ''}',
        minBuild: (m['min_build'] as num?)?.toInt() ?? 0,
        sha256: '${m['sha256'] ?? ''}',
      );
      final file = '${m['file'] ?? ''}';
      if (file.isEmpty || !info.url.startsWith('https://')) return null;
      return (info, file);
    } catch (_) {
      return null;
    }
  }

  static Future<void> _clearPending() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.remove(_kPending);
      final d = await _updatesDir();
      for (final f in d.listSync()) {
        if (f is File && _isUpdateFile(f.path)) f.deleteSync();
      }
    } catch (_) {}
  }

  /// Kaun si ghalti par dobara koshish (internet / server waqti). 404 / sha ghalat par nahi.
  static bool retryable(Object e) {
    if (e is _HttpStatus) return e.code == 408 || e.code == 429 || e.code >= 500;
    return e is SocketException || e is TimeoutException || e is HttpException || e is HandshakeException || e is OSError;
  }

  /// PURE (test): `Content-Range: bytes 100-999/1000` => 1000.
  static int? totalFromContentRange(String? v) {
    if (v == null) return null;
    final m = RegExp(r'/(\d+)\s*$').firstMatch(v);
    return m == null ? null : int.tryParse(m.group(1)!);
  }

  /// PURE (test): koshish [attempt] (1, 2, ...) ke baad intezar: 5, 10, 20, 40, 60, 60... second.
  static Duration retryDelay(int attempt) {
    final s = 5 * (1 << (attempt - 1).clamp(0, 4));
    return Duration(seconds: s > 60 ? 60 : s);
  }

  /// Ek koshish: [part] ke aage se (Range) likho. true = poori; false = cancel; ghalti = throw.
  static Future<bool> _fetchInto(File part, UpdateInfo info) async {
    final have = await part.exists() ? await part.length() : 0;
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20)
      ..idleTimeout = const Duration(seconds: 15);
    try {
      // Redirect khud (GitHub release => CDN): har qadam par Range dobara lagana zaroori.
      var uri = Uri.parse(info.url);
      HttpClientResponse res;
      var hops = 0;
      while (true) {
        final req = await client.getUrl(uri);
        req.followRedirects = false;
        if (have > 0) req.headers.set(HttpHeaders.rangeHeader, 'bytes=$have-');
        res = await req.close().timeout(const Duration(seconds: 30));
        if (res.isRedirect && hops < 6) {
          final loc = res.headers.value(HttpHeaders.locationHeader);
          await res.drain<void>();
          if (loc == null) throw const HttpException('redirect without location');
          uri = uri.resolve(loc);
          hops++;
          continue;
        }
        break;
      }
      int start;
      int total;
      if (res.statusCode == 206) {
        start = have;
        total = totalFromContentRange(res.headers.value(HttpHeaders.contentRangeHeader)) ??
            (res.contentLength > 0 ? have + res.contentLength : -1);
      } else if (res.statusCode == 200) {
        start = 0; // server ne Range nahi maana: shuru se
        total = res.contentLength;
      } else if (res.statusCode == 416 && have > 0) {
        await res.drain<void>();
        return true; // pehle hi poori
      } else {
        await res.drain<void>();
        throw _HttpStatus(res.statusCode);
      }
      final raf = await part.open(mode: start == 0 ? FileMode.write : FileMode.append);
      var got = start;
      var lastPct = -1;
      try {
        // 30 sec tak ek byte bhi na aaye => ruka hua samjho (dobara koshish).
        await for (final chunk in res.timeout(const Duration(seconds: 30))) {
          if (_cancel) return false;
          await raf.writeFrom(chunk);
          got += chunk.length;
          if (total > 0) {
            downloading.value = got / total;
            final pct = got * 100 ~/ total;
            if (pct >= lastPct + 5) {
              lastPct = pct;
              await _notify(Loc.t('Downloading update...', 'اپڈیٹ ڈاؤن لوڈ ہو رہا ہے...'), '$pct%', percent: pct);
            }
          }
        }
      } finally {
        await raf.close();
      }
      if (total > 0 && got < total) throw const HttpException('Download incomplete (internet dropped)');
      return true;
    } finally {
      client.close(force: true);
    }
  }

  static Future<bool> _verify(File f, UpdateInfo info) async {
    if (info.sha256.isEmpty) return await f.length() > 0;
    final d = await crypto.sha256.bind(f.openRead()).first;
    return d.toString() == info.sha256;
  }

  /// Update file `updates/` folder mein — screen se azad (back / doosri app / internet ka jana: wahin se dobara).
  /// Kamyab => file; Cancel => null; ghalti => throw (adhoori file + yaad rehti hai: agli dafa wahin se).
  static Future<File?> _download(BuildContext? context, UpdateInfo info, String fileName, {bool withProgress = true}) async {
    _cancel = false;
    downloading.value = 0;
    if (withProgress && context != null && context.mounted) _showProgress(context);
    await _notify(Loc.t('Downloading update...', 'اپڈیٹ ڈاؤن لوڈ ہو رہا ہے...'), '${AppInfo.appName} build ${info.build}', percent: 0);
    await _savePending(info, fileName);
    try {
      final dir = await _updatesDir();
      final done = File('${dir.path}${Platform.pathSeparator}$fileName');
      final part = File('${done.path}.part');
      if (await done.exists()) {
        if (await _verify(done, info)) return done;
        await done.delete();
      }
      var attempt = 0;
      while (true) {
        if (_cancel) {
          await _clearPending();
          await _clearNotify();
          return null;
        }
        try {
          final ok = await _fetchInto(part, info);
          if (!ok) {
            await _clearPending();
            await _clearNotify();
            return null;
          }
          break;
        } catch (e) {
          if (!retryable(e) || attempt >= maxAttempts) rethrow;
          attempt++;
          final wait = retryDelay(attempt);
          await _notify(Loc.t('Update paused — internet issue', 'اپڈیٹ رکا — انٹرنیٹ کا مسئلہ'),
              Loc.t('Will continue from where it stopped (try $attempt)...', 'جہاں رکا وہیں سے دوبارہ (کوشش $attempt)...'),
              percent: ((downloading.value ?? 0) * 100).round());
          // Intezar (cancel par foran bahar).
          for (var i = 0; i < wait.inSeconds && !_cancel; i++) {
            await Future<void>.delayed(const Duration(seconds: 1));
          }
        }
      }
      await part.rename(done.path);
      if (!await _verify(done, info)) {
        await _clearPending();
        throw const FormatException('Downloaded file does not match (sha256) — not installed.');
      }
      return done;
    } catch (_) {
      await _notify(Loc.t('Update paused', 'اپڈیٹ رکا ہوا'),
          Loc.t('Open the app — it continues from where it stopped.', 'ایپ کھولیں — جہاں رکا تھا وہیں سے چلے گا۔'));
      rethrow;
    } finally {
      downloading.value = null;
    }
  }

  /// App khulne par: pichhla update adhoora / tayyar pada hai? To wahin se (dialog ke baghair) aur tayyar ho to install.
  /// true = sambhal liya (naya check na karo).
  static Future<bool> resumePending(BuildContext context) async {
    if (busy) return true;
    final pend = await _loadPending();
    if (pend == null) return false;
    final (info, fileName) = pend;
    if (info.build <= currentBuild) {
      await _clearPending(); // update lag chuka
      return false;
    }
    if (!context.mounted) return true;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(Loc.t('Continuing the update download from where it stopped...', 'اپڈیٹ ڈاؤن لوڈ جہاں رکا تھا وہیں سے جاری...'))));
    if (!kIsWeb && Platform.isWindows) {
      await _installWindows(context, info, fileName: fileName, withProgress: false);
    } else if (!kIsWeb && Platform.isAndroid) {
      await _installAndroid(context, info, fileName: fileName, withProgress: false);
    }
    return true;
  }

  static Future<void> _failed(BuildContext context, UpdateInfo info, Object e) async {
    // Internet ki wajah se ruka: browser mat kholo — agli dafa app khulne par wahin se chalega.
    if (retryable(e)) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(Loc.t('Update paused (internet). It will continue from where it stopped when you open the app again.',
                'اپڈیٹ رکا (انٹرنیٹ)۔ ایپ دوبارہ کھولنے پر جہاں رکا وہیں سے چلے گا۔'))));
      }
      return;
    }
    if (!context.mounted) {
      await _notify(Loc.t('Update failed', 'اپڈیٹ ناکام'), Loc.t('Open the app and try again.', 'ایپ کھول کر دوبارہ کوشش کریں۔'));
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(Loc.t('Update failed: $e — download it from the link instead.', 'اپڈیٹ ناکام: $e — لنک سے ڈاؤن لوڈ کریں۔'))));
    await launchUrl(Uri.parse(info.url), mode: LaunchMode.externalApplication);
  }

  /// PC auto-update: Setup.exe temp mein (progress ke saath), SHA-256 mile to milao, phir chup chaap install
  /// (`/VERYSILENT`) — installer purani app band karta hai, nayi files lagata hai aur app dobara kholta hai.
  /// Data (AppData / Documents) aur license wahi rehte hain.
  static Future<void> _installWindows(BuildContext context, UpdateInfo info, {String? fileName, bool withProgress = true}) async {
    try {
      final file = await _download(context, info, fileName ?? 'Hanna-Installment-Setup-${info.build}.exe', withProgress: withProgress);
      if (file == null) return;
      // Peeche se (app dobara khulne par) poora hua: install se pehle poochho — PC par installer app band karta hai,
      // kisi ka adhoora kaam (form) na jaye.
      if (!withProgress) {
        if (!context.mounted) return;
        final ok = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (ctx) => AlertDialog(
            title: Text(Loc.t('Update ready', 'اپڈیٹ تیار')),
            content: Text(Loc.t('Build ${info.build} is downloaded. Install now? The app will close and reopen.',
                'بلڈ ${info.build} ڈاؤن لوڈ ہو گیا۔ ابھی انسٹال کریں؟ ایپ بند ہو کر دوبارہ کھلے گی۔')),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(Loc.t('Later', 'بعد میں'))),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(Loc.t('Install now', 'ابھی انسٹال'))),
            ],
          ),
        );
        if (ok != true) return; // file + pending rehte hain: agli dafa phir poochega
      }
      // Installer chalne se pehle "pending" saaf (nayi app khulne par dobara na chale; build bhi barabar ho jayega).
      final p = await SharedPreferences.getInstance();
      await p.remove(_kPending);
      await Process.start(
        file.path,
        ['/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/CLOSEAPPLICATIONS', '/RESTARTAPPLICATIONS'],
        mode: ProcessStartMode.detached,
      );
      exit(0); // installer purani app ki files badal sake
    } catch (e) {
      await _failed(context, info, e);
    }
  }

  /// Mobile auto-update: APK app ke apne cache folder mein (Downloads mein kuch nahi), phir Android ka "Update"
  /// parda. User beech mein back kare / doosri app khole to download chalta rehta hai; tayyar hone par app saamne
  /// ho to foran installer, warna notification "install ke liye dabayein" aur app khulte hi installer.
  /// Android bina tasdeeq ke install nahi karne deta — aakhir mein ek "Update" dabana zaroori hai.
  static Future<void> _installAndroid(BuildContext context, UpdateInfo info, {String? fileName, bool withProgress = true}) async {
    _lifecycle ??= _UpdateLifecycle()..attach();
    try {
      final file = await _download(context, info, fileName ?? 'hanna-update-${info.build}.apk', withProgress: withProgress);
      if (file == null) return;
      final front = WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
      if (front) {
        await _clearNotify();
        await _openInstaller(file.path);
      } else {
        _readyApk = file.path;
        await _notify(Loc.t('Update ready', 'اپڈیٹ تیار ہے'),
            Loc.t('Tap to install ${AppInfo.appName} build ${info.build}', '${AppInfo.appName} build ${info.build} انسٹال کرنے کے لیے دبائیں'));
      }
    } catch (e) {
      await _failed(context, info, e);
    }
  }

  static Future<void> _openInstaller(String path) async {
    final r = await OpenFilex.open(path, type: 'application/vnd.android.package-archive');
    if (r.type != ResultType.done) throw Exception(r.message.isEmpty ? r.type.name : r.message);
  }

  /// App wapas saamne: tayyar APK ho to installer.
  static Future<void> _onResumed() async {
    final path = _readyApk;
    if (path == null) return;
    _readyApk = null;
    await _clearNotify();
    try {
      if (File(path).existsSync()) await _openInstaller(path);
    } catch (_) {}
  }
}

class _UpdateLifecycle with WidgetsBindingObserver {
  void attach() => WidgetsBinding.instance.addObserver(this);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) InstUpdate._onResumed();
  }
}

class _HttpStatus implements Exception {
  final int code;
  const _HttpStatus(this.code);
  @override
  String toString() => 'HTTP $code';
}
