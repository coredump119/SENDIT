// 断点恢复里"不顺利"的那些情况：相册里的图被删了、取原图很慢或卡住、
// 用户不想等、一份存档一恢复就出事。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sendit/platform/ops_io.dart' as ops;
import 'package:sendit/platform/picked.dart';
import 'package:sendit/main.dart';
import 'package:sendit/platform/session_store_io.dart';
import 'package:sendit/ui/app_state.dart';
import 'package:sendit/ui/session_keeper.dart';

void main() {
  late Directory tmp;
  setUp(() {
    AppState.desktopOverride = false; // 手机
    tmp = Directory.systemTemp.createTempSync('sendit_recover_');
  });
  tearDown(() {
    AppState.desktopOverride = null;
    tmp.deleteSync(recursive: true);
  });

  /// 相册导出到临时目录的原图：id 是文件路径，ref 是相册里的身份
  PickedImage shot(String n) {
    final d = Directory(p.join(tmp.path, '.image'))..createSync(recursive: true);
    final f = File(p.join(d.path, '$n.jpg'))..writeAsStringSync('img $n');
    return PickedImage(id: f.path, name: '', ref: 'asset-$n');
  }

  /// 五张图、三个人，存成存档；然后临时目录被系统清空
  ({Map<String, dynamic> json, List<PickedImage> pics, AppState before}) purged() {
    final pics = [for (final n in ['a', 'b', 'c', 'd', 'e']) shot(n)];
    final a = AppState()..loadPicked(pics);
    a.setChatText('小鹿: 1 2\n青柠: 2 3\n山茶: 5');
    a.parseChat();
    a.goTo(Stage.export);
    final json = Map<String, dynamic>.from(jsonDecode(jsonEncode(a.sessionJson())));
    for (final f in pics) {
      File(f.id).deleteSync();
    }
    return (json: json, pics: pics, before: a);
  }

  /// "相册"：按身份把原图重新写回临时目录
  Future<String?> Function(String) album(Set<String> deleted) => (ref) async {
        if (deleted.contains(ref)) return null;
        final n = ref.substring('asset-'.length);
        return (File(p.join(tmp.path, '.image', '$n.jpg'))..writeAsStringSync('img $n again')).path;
      };

  test('空文件不算读得到', () {
    final f = File(p.join(tmp.path, 'half.jpg'))..writeAsStringSync('');
    expect(ops.canRead(f.path), isFalse);
    f.writeAsStringSync('x');
    expect(ops.canRead(f.path), isTrue);
    expect(ops.canRead(p.join(tmp.path, 'nope.jpg')), isFalse);
  });

  test('临时目录被清空：按相册身份全部取回，编号归属不变', () async {
    final x = purged();
    final b = AppState()
      ..restoreSession(x.json)
      ..resolveRefOverride = album({});
    await b.reconnectImages();
    expect(b.missing, isEmpty);
    expect(b.reconnecting, isFalse);
    expect(b.reconnectPartial, isFalse);
    expect(b.allocation!.owner, x.before.allocation!.owner);
    expect(b.stage, Stage.export);
  });

  test('相册里删掉了两张：只有这两张空着，说得出是哪几个号', () async {
    final x = purged();
    final b = AppState()
      ..restoreSession(x.json)
      ..resolveRefOverride = album({'asset-b', 'asset-e'});
    await b.reconnectImages();
    expect(b.missing, {x.pics[1].id, x.pics[4].id});
    expect(b.missingNumbers, [2, 5]);
    expect(b.reconnectPartial, isFalse); // 不是没找完，是真的没有了
    expect(b.maxNumber, 5);
    expect(b.allocation!.owner, x.before.allocation!.owner);
    final deer = b.allocation!.people.firstWhere((q) => q.name == '小鹿');
    expect(b.missingIn(deer.got), 1); // 小鹿的 1、2 里缺 2
    expect(b.missingIn([3]), 0);
    expect(b.missingRetryable, 2);
  });

  test('相册里删了，但临时目录里的那份还在：不受影响', () async {
    final pics = [shot('a'), shot('b')];
    final a = AppState()..loadPicked(pics);
    final json = Map<String, dynamic>.from(jsonDecode(jsonEncode(a.sessionJson())));
    var asked = 0;
    final b = AppState()
      ..restoreSession(json)
      ..resolveRefOverride = (ref) async {
        asked++;
        return null;
      };
    await b.reconnectImages();
    expect(b.missing, isEmpty);
    expect(asked, 0); // 根本不用去问相册
  });

  test('补图：重新选的图按编号从小到大填进空位，别的号不动', () async {
    final x = purged();
    final b = AppState()
      ..restoreSession(x.json)
      ..resolveRefOverride = album({'asset-b', 'asset-e'});
    await b.reconnectImages();

    final n1 = shot('new1'), n2 = shot('new2'), n3 = shot('new3');
    expect(b.fillMissing([n1]), 1);
    expect(b.missingNumbers, [5]);
    expect(b.images!.byNumber[2], n1.id);
    expect(b.fillMissing([n2, n3]), 1); // 只剩一个空位，多选的不要
    expect(b.missing, isEmpty);
    expect(b.images!.byNumber[5], n2.id);
    expect(b.sourcePaths.contains(n3.id), isFalse);
    expect(b.maxNumber, 5);
    expect(b.allocation!.owner, x.before.allocation!.owner);

    // 补上的图带着自己的相册身份存下去，下次还找得回来
    final again = Map<String, dynamic>.from(jsonDecode(jsonEncode(b.sessionJson())));
    final items = (again['images'] as Map)['items'] as List;
    expect((items[1] as Map)['ref'], 'asset-new1');
    expect((items[4] as Map)['ref'], 'asset-new2');
  });

  test('补图时选的就是原来那张（权限恢复了）：原位接回', () async {
    final x = purged();
    final b = AppState()
      ..restoreSession(x.json)
      ..resolveRefOverride = album({'asset-c'});
    await b.reconnectImages();
    expect(b.missingNumbers, [3]);
    final back = shot('c'); // 同一个位置又有了
    expect(b.fillMissing([back]), 1);
    expect(b.missing, isEmpty);
    expect(b.images!.byNumber[3], back.id);
  });

  test('有一张一直取不回来：别的都回来之后不再干等，之后可以再找', () async {
    final x = purged();
    final stuck = Completer<String?>();
    final ok = album({});
    final b = AppState()
      ..restoreSession(x.json)
      ..resolveRefOverride = (ref) => ref == 'asset-c' ? stuck.future : ok(ref);
    await b.reconnectImages(stall: const Duration(milliseconds: 40));
    expect(b.missingNumbers, [3]);
    expect(b.reconnectPartial, isTrue);
    expect(b.reconnecting, isFalse);

    b.resolveRefOverride = ok; // 网络好了
    await b.reconnectImages();
    expect(b.missing, isEmpty);
    expect(b.reconnectPartial, isFalse);
    stuck.complete(null);
  });

  test('一张都回不来（没网）：只等一小段就停，不会按张数累加', () async {
    final x = purged();
    final never = Completer<String?>();
    final b = AppState()
      ..restoreSession(x.json)
      ..resolveRefOverride = (_) => never.future;
    final sw = Stopwatch()..start();
    await b.reconnectImages(stall: const Duration(milliseconds: 60));
    expect(sw.elapsedMilliseconds, lessThan(400)); // 5 张图也只等一个 60ms，不是 5 个
    expect(b.missing.length, 5);
    expect(b.reconnectPartial, isTrue);
    expect(b.reconnecting, isFalse);
    never.complete(null);
  });

  test('不想等了：立刻停下，已取回的留着，迟到的结果不再理会', () async {
    final x = purged();
    final gates = <String, Completer<void>>{};
    final ok = album({});
    final b = AppState()
      ..restoreSession(x.json)
      ..resolveRefOverride = (ref) async {
        await (gates[ref] = Completer<void>()).future;
        return ok(ref);
      };
    final run = b.reconnectImages(workers: 2);
    await Future<void>.delayed(Duration.zero);
    expect(b.reconnecting, isTrue);
    expect(b.reconnectTotal, 5);
    gates['asset-a']!.complete(); // 第一张回来了
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(b.reconnectDone, 1);

    b.skipReconnect();
    await run;
    expect(b.reconnecting, isFalse);
    expect(b.reconnectPartial, isTrue);
    expect(b.missingNumbers, [2, 3, 4, 5]);

    for (final g in gates.values) {
      if (!g.isCompleted) g.complete(); // 还在路上的这时才回来
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(b.missingNumbers, [2, 3, 4, 5]); // 状态没有被悄悄改动

    b.resolveRefOverride = ok;
    await b.reconnectImages(); // "继续找回"
    expect(b.missing, isEmpty);
  });

  test('找回途中开了新批次：旧结果作废，新批次是干净的', () async {
    final x = purged();
    final gate = Completer<void>();
    final ok = album({});
    final b = AppState()
      ..restoreSession(x.json)
      ..resolveRefOverride = (ref) async {
        await gate.future;
        return ok(ref);
      };
    final run = b.reconnectImages();
    await Future<void>.delayed(Duration.zero);
    b.newBatch();
    final fresh = [shot('x'), shot('y')];
    b.loadPicked(fresh);
    gate.complete();
    await run;
    expect(b.sourcePaths, [fresh[0].id, fresh[1].id]);
    expect(b.missing, isEmpty);
    expect(b.maxNumber, 2);
    expect(b.reconnecting, isFalse);
    final items = (b.sessionJson()['images'] as Map)['items'] as List;
    expect(items.length, 2);
  });

  testWidgets('找回期间整页盖住、有进度、可以跳过；跳过后能接着找或补图', (t) async {
    final x = purged();
    final gate = Completer<void>();
    final ok = album({'asset-d'});
    final s = AppState()
      ..restoreSession(x.json)
      ..resolveRefOverride = (ref) async {
        if (ref != 'asset-a') await gate.future;
        return ok(ref);
      };
    await t.pumpWidget(SenditApp(state: s));
    unawaited(s.reconnectImages(workers: 1));
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('正在读取图片'), findsOneWidget);
    expect(find.text('1 / 5'), findsOneWidget);

    // 盖住的时候，下面的按钮点不到
    await t.tap(find.text('新批次').first, warnIfMissed: false);
    await t.pump();
    expect(s.hasSession, isTrue);

    await t.tap(find.text('跳过'));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('正在读取图片'), findsNothing);
    expect(find.text('4 张图还没读到（编号 2、3、4、5）'), findsOneWidget);
    expect(find.text('继续'), findsOneWidget);
    expect(find.text('从相册补选'), findsOneWidget);

    gate.complete();
    await t.tap(find.text('继续'));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('1 张图在相册里找不到了（编号 4），保存时会跳过'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  group('一恢复就出事的存档', () {
    String saved() {
      AppState.desktopOverride = true;
      final s = AppState()..loadPicked([PickedImage(id: '/photos/a.jpg', name: 'a.jpg'), PickedImage(id: '/photos/b.jpg', name: 'b.jpg')]);
      s.setChatText('小鹿: 1');
      s.parseChat();
      return jsonEncode(s.sessionJson(savedAt: DateTime.now()));
    }

    testWidgets('恢复后撑过观察期：记号抹掉，下次照常自动恢复', (t) async {
      final store = FileSessionStore(tmp)..write(saved());
      final s = AppState();
      final keeper = SessionKeeper(s, store);
      addTearDown(keeper.dispose);
      expect(keeper.load(), isTrue);
      expect(store.unsettled, isTrue); // 恢复的那一刻就打上了
      keeper.attach();
      await t.pump(const Duration(seconds: 4));
      expect(store.unsettled, isFalse);

      final again = AppState();
      expect(SessionKeeper(again, store).load(), isTrue);
      expect(again.pending, isNull);
    });

    testWidgets('恢复后没撑住（闪退）：下次不自动恢复，先问；选继续还能恢复', (t) async {
      final store = FileSessionStore(tmp)..write(saved());
      expect(SessionKeeper(AppState(), store).load(), isTrue); // 这个进程随后就没了

      final s = AppState();
      final keeper = SessionKeeper(s, store)..attach();
      addTearDown(keeper.dispose);
      expect(keeper.load(), isFalse);
      expect(s.pending, isNotNull);
      expect(s.pending!.shaky, isTrue);
      expect(s.hasSession, isFalse); // 界面是空的、能用的

      expect(s.resumePending(), isTrue);
      expect(s.maxNumber, 2);
      await t.pump(const Duration(seconds: 4));
      expect(store.unsettled, isFalse);
    });

    testWidgets('先问的时候选了开新批次：存档和记号一起清掉', (t) async {
      final store = FileSessionStore(tmp)..write(saved());
      expect(SessionKeeper(AppState(), store).load(), isTrue);

      final s = AppState();
      final keeper = SessionKeeper(s, store)..attach();
      addTearDown(keeper.dispose);
      keeper.load();
      s.discardPending();
      await t.pump(const Duration(seconds: 1));
      expect(store.read(), isEmpty);
      expect(store.unsettled, isFalse);
    });

    testWidgets('恢复后界面报了错：记号留着', (t) async {
      final store = FileSessionStore(tmp)..write(saved());
      final s = AppState();
      final keeper = SessionKeeper(s, store);
      final before = FlutterError.onError;
      final seen = <FlutterErrorDetails>[];
      FlutterError.onError = seen.add; // 代替测试框架的处理：这里的报错是故意的
      keeper.watchErrors();
      expect(keeper.load(), isTrue);
      keeper.attach();

      FlutterError.reportError(FlutterErrorDetails(exception: 'decode failed', library: 'image resource service'));
      await t.pump(const Duration(seconds: 4));
      expect(store.unsettled, isFalse); // 只是一张图坏了：不算

      final s2 = AppState();
      final k2 = SessionKeeper(s2, store);
      k2.watchErrors();
      expect(k2.load(), isTrue);
      k2.attach();
      FlutterError.reportError(FlutterErrorDetails(exception: 'build failed', library: 'widgets library'));
      await t.pump(const Duration(seconds: 4));
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(store.unsettled, isTrue);
      expect(seen.length, 2); // 原来的处理照样收到

      k2.dispose();
      keeper.dispose();
      FlutterError.onError = before;
    });

    testWidgets('恢复后画面出来了、用户切去微信：算撑住', (t) async {
      final store = FileSessionStore(tmp)..write(saved());
      final s = AppState();
      final keeper = SessionKeeper(s, store);
      addTearDown(keeper.dispose);
      expect(keeper.load(), isTrue);
      keeper.attach();
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive); // 启动过程中的状态抖动：还没画出来，不算
      expect(store.unsettled, isTrue);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(milliseconds: 100));
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      expect(store.unsettled, isFalse);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
  });
}
