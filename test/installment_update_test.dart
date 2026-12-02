import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:hanna_installment/installment/inst_update.dart';

void main() {
  const body = '''
{
  "android": {"version": "1.1.0", "build": 40, "url": "https://github.com/x/hanna-updates/releases/download/b40/app-release.apk", "notes": "Naqd sale"},
  "windows": {"version": "1.1.0", "build": 40, "url": "http://insecure.example/x.zip"},
  "min_build": 30
}''';

  test('parses the platform entry; https only', () {
    final a = parseUpdateInfo(body, 'android')!;
    expect(a.version, '1.1.0');
    expect(a.build, 40);
    expect(a.notes, 'Naqd sale');
    expect(a.minBuild, 30);
    expect(parseUpdateInfo(body, 'windows'), isNull); // http link nahi
    expect(parseUpdateInfo(body, 'ios'), isNull);
    expect(parseUpdateInfo('not json', 'android'), isNull);
    expect(parseUpdateInfo('[]', 'android'), isNull);
  });

  test('newer / required', () {
    final a = parseUpdateInfo(body, 'android')!;
    expect(a.newerThan(39), isTrue);
    expect(a.newerThan(40), isFalse);
    expect(a.requiredFor(25), isTrue);
    expect(a.requiredFor(35), isFalse);
    expect(a.requiredFor(40), isFalse);
  });

  test('resumable download: Content-Range total, intezar badhta hai (max 60s), kaun si ghalti dobara', () {
    expect(InstUpdate.totalFromContentRange('bytes 100-999/1000'), 1000);
    expect(InstUpdate.totalFromContentRange('bytes 0-0/*'), isNull);
    expect(InstUpdate.totalFromContentRange(null), isNull);
    expect(InstUpdate.retryDelay(1), const Duration(seconds: 5));
    expect(InstUpdate.retryDelay(2), const Duration(seconds: 10));
    expect(InstUpdate.retryDelay(4), const Duration(seconds: 40));
    expect(InstUpdate.retryDelay(9), const Duration(seconds: 60));
    expect(InstUpdate.retryable(const SocketException('net')), isTrue);
    expect(InstUpdate.retryable(TimeoutException('stall')), isTrue);
    expect(InstUpdate.retryable(const HttpException('Download incomplete')), isTrue);
    expect(InstUpdate.retryable(const FormatException('sha')), isFalse);
  });
}
