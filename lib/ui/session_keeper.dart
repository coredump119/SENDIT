import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../platform/session_store.dart';
import 'app_state.dart';

/// 断点恢复的"什么时候存"：
/// - 状态每次变化后稍等一下存一次（连续改动只存最后一次）；
/// - **切到后台的那一刻立刻存**——去微信发图就是这一刻，之后系统随时
///   可能把 App 回收；
/// - 启动时读回上一份。
///
///
/// 还有一件事：**防"每次打开都坏"**。自动恢复最怕的是某份存档一恢复就
/// 让 App 闪退或界面坏掉——下次打开又自动恢复它，用户只能卸载重装。
/// 所以每次恢复前在盘上打个记号，恢复后撑过 [settleAfter] 且界面没报错
/// 才抹掉；启动时记号还在，就不自动恢复，改成先问，用户可以选"开新批次"。
///
/// "存什么"在 app_state_session.dart，"存在哪"在 platform/session_store。
class SessionKeeper with WidgetsBindingObserver {
  SessionKeeper(
    this.state,
    this.store, {
    this.debounce = const Duration(milliseconds: 700),
    this.settleAfter = const Duration(seconds: 3),
  }) : _epoch = state.epoch;

  final AppState state;
  final SessionStore store;
  final Duration debounce;
  final Duration settleAfter;

  Timer? _timer;
  String? _lastBody;
  String? _lastPrefs;

  int _epoch;
  bool _attached = false;
  bool _watching = false; // 刚恢复了一批，还没确认它撑住
  bool _troubled = false; // 恢复之后界面报过错：这次运行不抹记号
  bool _framed = false; // 恢复之后至少画出过一帧
  Timer? _settleTimer;
  FlutterExceptionHandler? _prevOnError;
  bool _hooked = false;

  /// 启动时调用：读回存档（一天内的直接恢复，更久的挂起等用户决定），
  /// 然后开始自动保存。任何一步失败都不影响启动。
  static Future<SessionKeeper?> start(AppState state) async {
    try {
      final store = await openSessionStore();
      if (store == null) return null;
      final keeper = SessionKeeper(state, store);
      keeper.watchErrors();
      keeper.load();
      keeper.attach();
      return keeper;
    } catch (_) {
      return null;
    }
  }

  /// 读回存档。返回是否恢复了一批（挂起等用户决定的不算）。
  bool load({DateTime? now}) {
    // 先把记住的设置读回来：没有存档（或开新批次）时，空白的一批直接带上它们
    try {
      final raw = store.readPrefs();
      final j = raw == null ? null : jsonDecode(raw);
      if (j is Map) state.applyRemembered(Map<String, dynamic>.from(j));
    } catch (_) {}
    _lastPrefs = jsonEncode(state.rememberedJson);
    final shaky = store.unsettled; // 上一次恢复完没撑住：这次先问
    for (final raw in store.read()) {
      try {
        final j = jsonDecode(raw);
        if (j is! Map) continue;
        final map = Map<String, dynamic>.from(j);
        if (state.offerSession(map, now: now, ask: shaky)) {
          _epoch = state.epoch;
          _guard();
          _lastBody = _body();
          return true;
        }
        if (state.pending != null) return false;
      } catch (_) {
        // 这一份读不懂，试下一份
      }
    }
    return false;
  }

  void attach() {
    _attached = true;
    state.addListener(_changed);
    WidgetsBinding.instance.addObserver(this);
    if (_watching) {
      _settleTimer = Timer(settleAfter, _settle);
      _awaitFrame();
    }
  }

  void dispose() {
    _timer?.cancel();
    _settleTimer?.cancel();
    _attached = false;
    state.removeListener(_changed);
    WidgetsBinding.instance.removeObserver(this);
    if (_hooked) {
      FlutterError.onError = _prevOnError;
      _hooked = false;
    }
  }

  /// 留意界面报错（搭建 / 排版 / 绘制出错时页面会变成一块灰）。图片解码
  /// 失败不算：那只是某张图坏了，页面还能用。
  void watchErrors() {
    if (_hooked) return;
    _hooked = true;
    _prevOnError = FlutterError.onError;
    FlutterError.onError = (details) {
      if (_watching && details.library != 'image resource service') _troubled = true;
      _prevOnError?.call(details);
    };
  }

  /// 刚恢复了一批：打上记号，过一会儿没出事再抹掉
  void _guard() {
    store.markRestoring();
    _watching = true;
    _troubled = false;
    _framed = false;
    _settleTimer?.cancel();
    _settleTimer = _attached ? Timer(settleAfter, _settle) : null;
    if (_attached) _awaitFrame();
  }

  void _awaitFrame() => WidgetsBinding.instance.addPostFrameCallback((_) => _framed = true);

  void _settle() {
    _settleTimer?.cancel();
    _settleTimer = null;
    if (!_watching || _troubled) return;
    _watching = false;
    store.settle();
  }

  void _changed() {
    if (state.epoch != _epoch) {
      // 用户在"继续上一批吗"里选了继续
      _epoch = state.epoch;
      _guard();
    }
    // 导入 / 导出 / 找回图片时每秒通知很多次，且中间状态不值得存；
    // 它们结束时还会再通知一次。
    if (state.importing || state.exporting || state.reconnecting) return;
    _timer?.cancel();
    _timer = Timer(debounce, flush);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      flush();
      // 恢复后画面出来了、没报错，用户自己切走（去微信发图）：算撑住了，
      // 不然之后在后台被系统回收，下次会被当成"上次没恢复好"
      if (_framed) _settle();
    }
  }

  /// 测试用：当作已经撑过了观察期
  @visibleForTesting
  void settleNow() => _settle();

  String _body() => jsonEncode(state.sessionJson());

  /// 立刻把当前状态落盘（内容没变则不写）。
  void flush() {
    _timer?.cancel();
    _timer = null;
    final prefs = jsonEncode(state.rememberedJson);
    if (prefs != _lastPrefs) {
      _lastPrefs = prefs;
      store.writePrefs(prefs);
    }
    // 还没决定要不要继续上一批：盘上那份就是"上一批"，不能覆盖
    if (state.pending != null) return;
    if (!state.hasSession) {
      if (_lastBody != '') {
        store.clear();
        _lastBody = '';
      }
      return;
    }
    final body = _body();
    if (body == _lastBody) return;
    _lastBody = body;
    store.write(jsonEncode(state.sessionJson(savedAt: DateTime.now())));
  }
}
