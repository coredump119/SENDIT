import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'session_store.dart';

const _channel = MethodChannel('sendit/storage');

Future<SessionStore?> open() async {
  try {
    final base = await getApplicationSupportDirectory();
    final dir = Platform.isAndroid
        // Context.getNoBackupFilesDir()：和 files 同级，自动备份不收这个目录
        ? Directory(p.join(base.parent.path, 'no_backup', 'sendit'))
        : Directory(p.join(base.path, 'session'));
    await dir.create(recursive: true);
    if (Platform.isIOS) {
      try {
        await _channel.invokeMethod('excludeFromBackup', dir.path);
      } catch (_) {
        // 打不上标记不影响恢复
      }
    }
    return FileSessionStore(dir);
  } catch (_) {
    return null; // 拿不到目录：这次运行不存档，其他功能照常
  }
}

/// 断点恢复的存档：应用私有目录里的一个 JSON 文件。
///
/// 里面有聊天原文和群昵称，所以放在**不进系统云备份**的位置——
/// Android 用 `no_backup` 目录，iOS 给目录打上"不备份"标记——
/// 和"不上传"的说法保持一致。
///
/// 读写都是同步的：切到后台的那一刻必须在系统挂起之前把文件写完。
class FileSessionStore implements SessionStore {
  FileSessionStore(this.dir);

  final Directory dir;

  File get _current => File(p.join(dir.path, 'current.json'));
  File get _previous => File(p.join(dir.path, 'previous.json'));
  File get _writing => File(p.join(dir.path, 'current.tmp'));
  File get _restoring => File(p.join(dir.path, 'restoring'));
  File get _prefs => File(p.join(dir.path, 'prefs.json'));

  @override
  String? readPrefs() {
    try {
      return _prefs.existsSync() ? _prefs.readAsStringSync() : null;
    } catch (_) {
      return null;
    }
  }

  @override
  void writePrefs(String json) {
    try {
      dir.createSync(recursive: true);
      final tmp = File('${_prefs.path}.tmp')..writeAsStringSync(json, flush: true);
      tmp.renameSync(_prefs.path);
    } catch (_) {}
  }

  @override
  bool get unsettled {
    try {
      return _restoring.existsSync();
    } catch (_) {
      return false;
    }
  }

  @override
  void markRestoring() {
    try {
      dir.createSync(recursive: true);
      _restoring.writeAsStringSync('', flush: true);
    } catch (_) {}
  }

  @override
  void settle() {
    try {
      if (_restoring.existsSync()) _restoring.deleteSync();
    } catch (_) {}
  }

  /// 现有的存档，新的在前。最新那份写坏了（极少见：写到一半断电）时，
  /// 调用方可以退回上一份。
  @override
  List<String> read() {
    final out = <String>[];
    for (final f in [_current, _previous]) {
      try {
        if (f.existsSync()) out.add(f.readAsStringSync());
      } catch (_) {}
    }
    return out;
  }

  /// 先写临时文件再改名：任何时刻磁盘上都有一份完整的存档。
  @override
  void write(String json) {
    try {
      dir.createSync(recursive: true);
      _writing.writeAsStringSync(json, flush: true);
      if (_current.existsSync()) _current.renameSync(_previous.path);
      _writing.renameSync(_current.path);
    } catch (_) {
      // 存不了（磁盘满）：不打扰用户，下次变化再试
    }
  }

  @override
  void clear() {
    for (final f in [_current, _previous, _writing, _restoring]) {
      try {
        if (f.existsSync()) f.deleteSync();
      } catch (_) {}
    }
  }
}
