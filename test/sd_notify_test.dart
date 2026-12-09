import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String? _findCompiler() {
  for (final c in ['cc', 'gcc', 'clang']) {
    try {
      final r = Process.runSync(c, ['--version']);
      if (r.exitCode == 0) return c;
    } catch (_) {}
  }
  return null;
}

void main() {
  final compiler = _findCompiler();

  test('compiles and is a silent no-op without NOTIFY_SOCKET',
      skip: compiler == null ? 'no C compiler' : null, () async {
    final tmp = Directory.systemTemp.createTempSync('sg_sd_notify');
    final bin = '${tmp.path}/screenguard-sd-notify';
    final build = Process.runSync(compiler!, [
      '-O2', '-Wall', '-Wextra', '-std=c99',
      '-o', bin,
      '${Directory.current.path}/src/sd_notify.c',
    ]);
    expect(build.exitCode, 0,
        reason: 'cc failed:\n${build.stdout}\n${build.stderr}');

    final env = Map<String, String>.of(Platform.environment)
      ..remove('NOTIFY_SOCKET');
    final run = Process.runSync(bin, [], environment: env);
    expect(run.exitCode, 0);

    tmp.deleteSync(recursive: true);
  });
}
