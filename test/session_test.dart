import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sendit/core/core.dart';
import 'package:sendit/platform/ops_io.dart' as ops;
import 'package:sendit/platform/picked.dart';
import 'package:sendit/platform/session_store_io.dart';
import 'package:sendit/ui/app_state.dart';
import 'package:sendit/ui/session_keeper.dart';

PickedImage pic(String n, {String? ref}) => PickedImage(id: '/photos/$n.jpg', name: '$n.jpg', mtime: DateTime(2026, 8, 30, 21), ref: ref);

/// 存成文本再读回来（和真的落盘走同一条路），交给一个全新的状态
AppState reopen(AppState s) => AppState()..restoreSession(Map<String, dynamic>.from(jsonDecode(jsonEncode(s.sessionJson(savedAt: DateTime(2026, 12, 31))))));

/// 一批走到第二轮、各种设置都动过的状态
AppState busy() {
  final s = AppState()..loadPicked([for (final n in ['a', 'b', 'b2', 'c', 'd', 'e', 'f']) pic(n, ref: 'asset-$n')]);
  s.setBonus('/photos/b2.jpg', true); // b2 是 b 的赠图：6 个编号
  s.setDefaultLimit(2);
  s.setReservedText('6');
  s.setChatText('小鹿\n2026/08/30 22:00\n1 2 3\n\n青柠\n2026/08/30 22:01\n2，4\n\n作者本人\n2026/08/30 22:02\n5');
  s.parseChat();
  s.setAuthor('作者本人');
  s.setPersonLimit('青柠', 3);
  s.override(5, '青柠');
  s.startNextRound();
  s.setChatText('山茶\n2026/08/31 20:00\n3\n\n月见草\n2026/08/31 20:01\n3 又想要 5');
  s.parseChat();
  s.setStartTimeText('20:00');
  s.saved.add('山茶');
  s.leftoverSaved = 1;
  s.setRename(false);
  s.setAlbumPerPerson(true);
  s.setCollage(perPage: 6, portraitsPerRow: 5, watermark: false);
  s.goTo(Stage.export);
  return s;
}

void main() {
  setUp(() => AppState.desktopOverride = true);
  tearDown(() => AppState.desktopOverride = null);

  group('存档再读回', () {
    test('图片、赠图、聊天、规则、轮次、进度都原样回来', () {
      final a = busy();
      final b = reopen(a);

      expect(b.sourcePaths, a.sourcePaths);
      expect(b.images!.byNumber, a.images!.byNumber);
      expect(b.bonuses, a.bonuses);
      expect(b.bonuses[2], ['/photos/b2.jpg']);
      expect(b.maxNumber, 6);
      expect(b.nameOf('/photos/c.jpg'), 'c.jpg');

      expect(b.round, 2);
      expect(b.lockedOwners, a.lockedOwners);
      expect(b.chatText, a.chatText);
      expect(b.messages.map((m) => '${m.order}|${m.sender}|${m.time}|${m.text}'), a.messages.map((m) => '${m.order}|${m.sender}|${m.time}|${m.text}'));
      expect(b.defaultLimit, 2);
      expect(b.reserved, {6});
      expect(b.authorName, '作者本人');
      expect(b.startTimeText, '20:00');
      expect(b.startTime, a.startTime);

      expect(b.allocation!.owner, a.allocation!.owner);
      expect(b.restoreDiff, isEmpty);

      expect(b.stage, Stage.export);
      expect(b.saved, {'山茶'});
      expect(b.leftoverSaved, 1);
      expect(b.renameToNumber, isFalse);
      expect(b.albumPerPerson, isTrue);
      expect([b.collagePerPage, b.collagePortraitsPerRow, b.collageWatermark], [6, 5, false]);
      expect(b.epoch, 1);
    });

    test('读回之后再存，内容一字不差', () {
      final a = busy();
      expect(jsonEncode(reopen(a).sessionJson()), jsonEncode(a.sessionJson()));
    });

    test('"取消本轮"在读回之后照样能退回上一轮', () {
      final a = busy();
      final b = reopen(a);
      a.cancelRound();
      b.cancelRound();
      expect(b.round, 1);
      expect(b.chatText, a.chatText);
      expect(b.personLimits, {'青柠': 3});
      expect(b.manualOverrides, {5: '青柠'});
      expect(b.allocation!.owner, a.allocation!.owner);
      expect(b.canCancelRound, isFalse);
    });

    test('手机上相册身份跟着图片走', () {
      final b = reopen(busy());
      final items = ((b.sessionJson()['images'] as Map)['items'] as List).cast<Map>();
      expect(items.first['ref'], 'asset-a');
      expect(items[2], containsPair('bonus', true));
    });

    test('无图模式', () {
      final a = AppState()..setManualMax(40);
      a.setChatText('小鹿: 3 7\n青柠: 7 40');
      a.parseChat();
      final b = reopen(a);
      expect(b.textOnly, isTrue);
      expect(b.maxNumber, 40);
      expect(b.allocation!.owner[7], '小鹿');
      expect(b.allocation!.owner[40], '青柠');
    });

    test('按文件名编号 + 同号当赠图', () {
      final a = AppState();
      a.loadPicked([for (final n in ['01', '02', '02-2', '03']) pic(n)]);
      a.setNumberRule(NumberRule.firstNumber);
      a.setDupAsBonus(true);
      final b = reopen(a);
      expect(b.numberRule, NumberRule.firstNumber);
      expect(b.images!.byNumber, a.images!.byNumber);
      expect(b.bonuses, {2: ['/photos/02-2.jpg']});
    });

    test('空白状态不算一批', () {
      expect(AppState().hasSession, isFalse);
      expect((AppState()..setManualMax(3)).hasSession, isTrue);
      expect((AppState()..setChatText('a: 1')).hasSession, isTrue);
    });
  });

  group('读不懂的存档', () {
    test('版本更新、不是本应用的、字段坏了：都拒绝，且当前状态一点不动', () {
      final good = busy().sessionJson();
      for (final bad in <Map<String, dynamic>>[
        {...good, 'v': sessionVersion + 1},
        {...good, 'app': 'other'},
        {...good, 'images': 'oops'},
        {...good, 'now': {...(good['now'] as Map), 'messages': 3}},
        {...good, 'stage': 'nowhere'},
        {},
      ]) {
        final s = AppState()..loadPicked([pic('x'), pic('y')]);
        final before = jsonEncode(s.sessionJson());
        expect(() => s.restoreSession(Map<String, dynamic>.from(jsonDecode(jsonEncode(bad)))), throwsA(anything));
        expect(jsonEncode(s.sessionJson()), before);
        expect(s.epoch, 0);
      }
    });

    test('规则变了、算出来和上次不一样：指出是哪几个号', () {
      final j = Map<String, dynamic>.from(jsonDecode(jsonEncode(busy().sessionJson())));
      final owners = (j['owners'] as List).toList();
      owners[3] = '别人'; // 上次 4 号记的是另一个人
      j['owners'] = owners;
      final s = AppState()..restoreSession(j);
      expect(s.restoreDiff, [4]);
      s.dismissRestoreDiff();
      expect(s.restoreDiff, isEmpty);
    });

    test('上次有结果、这次算不出来：停在聊天那一步，所有有主的号都算不同', () {
      final a = busy();
      final j = Map<String, dynamic>.from(jsonDecode(jsonEncode(a.sessionJson())));
      (j['now'] as Map)['messages'] = [];
      final s = AppState()..restoreSession(j);
      expect(s.allocation, isNull);
      expect(s.stage, Stage.chat);
      expect(s.restoreDiff, [for (var n = 1; n <= 6; n++) if (a.allocation!.owner[n] != null) n]);
    });
  });

  group('放了多久', () {
    final saved = DateTime(2026, 12, 30, 21, 40);
    Map<String, dynamic> file() => Map<String, dynamic>.from(jsonDecode(jsonEncode(busy().sessionJson(savedAt: saved))));

    test('一天之内：直接恢复，并记下是哪一刻的进度', () {
      final s = AppState();
      expect(s.offerSession(file(), now: saved.add(const Duration(hours: 23))), isTrue);
      expect(s.pending, isNull);
      expect(s.restoredFrom, saved);
      expect(s.round, 2);
    });

    test('超过一天：先挂起，状态不动；选继续才恢复', () {
      final s = AppState();
      expect(s.offerSession(file(), now: saved.add(const Duration(hours: 25))), isFalse);
      expect(s.pending!.savedAt, saved);
      expect(s.pending!.summary, '7 张图 · 2 条聊天 · 第 2 轮');
      expect(s.hasSession, isFalse);
      expect(s.resumePending(), isTrue);
      expect(s.pending, isNull);
      expect(s.round, 2);
    });

    test('超过一天选开新批次：什么都不恢复', () {
      final s = AppState()..offerSession(file(), now: saved.add(const Duration(days: 3)));
      s.discardPending();
      expect(s.pending, isNull);
      expect(s.hasSession, isFalse);
    });
  });

  group('图片不在了', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('sendit_session_'));
    tearDown(() => tmp.deleteSync(recursive: true));

    List<PickedImage> make(String folder, List<String> names) {
      final d = Directory(p.join(tmp.path, folder))..createSync(recursive: true);
      return [
        for (final n in names)
          PickedImage(id: (File(p.join(d.path, n))..writeAsStringSync('img $n')).path, name: n, mtime: DateTime(2026, 8, 30)),
      ];
    }

    test('少了一张：它的编号留着，后面的号不前移', () async {
      final files = make('in', ['a.png', 'b.png', 'c.png', 'd.png']);
      final a = AppState()..loadPicked(files);
      a.setChatText('小鹿: 2 3\n青柠: 4');
      a.parseChat();
      final j = Map<String, dynamic>.from(jsonDecode(jsonEncode(a.sessionJson())));

      File(files[1].id).deleteSync(); // 2 号的文件没了
      final b = AppState()..restoreSession(j);
      await b.reconnectImages();
      expect(b.missing, {files[1].id});
      expect(b.maxNumber, 4);
      expect(b.images!.byNumber[3], files[2].id);
      expect(b.allocation!.owner, a.allocation!.owner);

      // 导出：跳过读不到的那张，其余照常
      final out = p.join(tmp.path, 'out');
      final r = await ops.exportFolders(allocation: b.allocation!, images: b.images!, outputDir: out);
      expect(r.filesCopied, 3);
      final deer = Directory(out).listSync().whereType<Directory>().firstWhere((d) => p.basename(d.path).contains('小鹿'));
      expect(deer.listSync().length, 1);
    });

    test('文件夹搬了家：重新选一次，按文件名接回来，归属和已保存的标记不变', () async {
      final files = make('old', ['001.png', '002.png', '003.png']);
      final a = AppState()..loadPicked(files);
      a.setNumberRule(NumberRule.firstNumber);
      a.setChatText('小鹿: 1 3\n青柠: 2');
      a.parseChat();
      a.saved.add('小鹿');
      a.goTo(Stage.export);
      final j = Map<String, dynamic>.from(jsonDecode(jsonEncode(a.sessionJson())));

      Directory(p.join(tmp.path, 'old')).renameSync(p.join(tmp.path, 'new'));
      final b = AppState()..restoreSession(j);
      await b.reconnectImages();
      expect(b.missing.length, 3);

      final n = b.relink(await ops.listFolder(p.join(tmp.path, 'new')));
      expect(n, 3);
      expect(b.missing, isEmpty);
      expect(b.images!.byNumber[2], p.join(tmp.path, 'new', '002.png'));
      expect(b.allocation!.owner, a.allocation!.owner);
      expect(b.saved, {'小鹿'});
      expect(b.stage, Stage.export);
    });

    test('同一位置重新授权（macOS）：路径没变，只是又读得到了', () async {
      final files = make('in', ['a.png', 'b.png']);
      final b = AppState()..loadPicked(files);
      b.missing.addAll([files[0].id, files[1].id]); // 沙盒里重开后的样子
      expect(b.relink(files), 2);
      expect(b.missing, isEmpty);
      expect(b.sourcePaths, [files[0].id, files[1].id]);
    });

    test('选错了文件夹：一张也接不上，什么都不变', () async {
      final files = make('in', ['a.png', 'b.png']);
      final other = make('other', ['x.png']);
      final b = AppState()..loadPicked(files);
      File(files[0].id).deleteSync();
      b.checkImages();
      expect(b.relink(other), 0);
      expect(b.missing, {files[0].id});
      expect(b.sourcePaths.length, 2);
    });

    test('清临时文件：只删不属于当前这一批的', () async {
      final keep = make('.image', ['keep1.jpg', 'keep2.jpg']);
      make('.image', ['old1.jpg', 'old2.jpg', 'old3.jpg']);
      make('sendit_save', ['001.jpg']);
      File(p.join(tmp.path, 'pm_12_o_x.jpg')).writeAsStringSync('android copy');
      File(p.join(tmp.path, 'not_ours.txt')).writeAsStringSync('someone else');
      Directory(p.join(tmp.path, '.image', 'sub')).createSync();

      final ios = await ops.sweepRoots(ops.tempRoots(tmp.path, android: false), {for (final k in keep) k.id});
      expect(ios, 'img old1.jpg'.length * 3 + 'img 001.jpg'.length);
      expect(Directory(p.join(tmp.path, '.image')).listSync().whereType<File>().map((f) => p.basename(f.path)).toSet(), {'keep1.jpg', 'keep2.jpg'});
      expect(File(p.join(tmp.path, 'pm_12_o_x.jpg')).existsSync(), isTrue); // iOS 规则不碰临时目录根上的文件

      final android = await ops.sweepRoots(ops.tempRoots(tmp.path, android: true), {});
      expect(android, 'android copy'.length);
      expect(File(p.join(tmp.path, 'not_ours.txt')).existsSync(), isTrue);
      expect(Directory(p.join(tmp.path, '.image', 'sub')).existsSync(), isTrue);
    });
  });

  group('存档文件', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('sendit_store_'));
    tearDown(() => tmp.deleteSync(recursive: true));

    test('写、读、保留上一份、清空', () {
      final store = FileSessionStore(Directory(p.join(tmp.path, 'session')));
      expect(store.read(), isEmpty);
      store.write('one');
      expect(store.read(), ['one']);
      store.write('two');
      expect(store.read(), ['two', 'one']);
      store.write('three');
      expect(store.read(), ['three', 'two']);
      expect(tmp.listSync(recursive: true).whereType<File>().length, 2); // 没有留下临时文件
      store.clear();
      expect(store.read(), isEmpty);
    });

    testWidgets('状态变了过一会儿才存；切到后台立刻存；内容没变不重写', (t) async {
      final store = FileSessionStore(tmp);
      final s = AppState();
      final keeper = SessionKeeper(s, store)..attach();
      addTearDown(keeper.dispose);

      s.loadPicked([pic('a'), pic('b')]);
      s.setChatText('小鹿: 1');
      s.parseChat();
      expect(store.read(), isEmpty); // 还在等
      await t.pump(const Duration(milliseconds: 800));
      expect(store.read().length, 1);
      final first = store.read().first;
      expect((jsonDecode(first) as Map)['savedAt'], isNotNull);

      s.goTo(Stage.result);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused); // 切去微信
      expect((jsonDecode(store.read().first) as Map)['stage'], 'result');

      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      expect(store.read().length, 2); // 第二次没有新写一份

      // 另一个进程重开：读到的就是切后台那一刻
      final again = AppState();
      expect(SessionKeeper(again, store).load(now: DateTime.now()), isTrue);
      expect(again.stage, Stage.result);
      expect(again.allocation!.owner[1], '小鹿');
      expect(again.restoredFrom, isNotNull);
    });

    testWidgets('开新批次后存档被清掉', (t) async {
      final store = FileSessionStore(tmp);
      final s = AppState()..loadPicked([pic('a')]);
      final keeper = SessionKeeper(s, store)..attach();
      addTearDown(keeper.dispose);
      keeper.flush();
      expect(store.read(), isNotEmpty);
      s.newBatch();
      await t.pump(const Duration(seconds: 1));
      expect(store.read(), isEmpty);
    });

    testWidgets('还没决定要不要继续上一批时，不会把它覆盖掉', (t) async {
      final store = FileSessionStore(tmp);
      store.write(jsonEncode(busy().sessionJson(savedAt: DateTime(2026, 1, 1))));
      final s = AppState();
      final keeper = SessionKeeper(s, store)..attach();
      addTearDown(keeper.dispose);
      expect(keeper.load(), isFalse);
      expect(s.pending, isNotNull);

      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(store.read().length, 1); // 原样还在

      s.resumePending();
      await t.pump(const Duration(seconds: 4)); // 过了存档间隔，也过了恢复后的观察期
      expect(s.round, 2);
      expect(store.unsettled, isFalse);
      expect((jsonDecode(store.read().first) as Map)['savedAt'], greaterThan(DateTime(2026, 6).millisecondsSinceEpoch));
    });

    testWidgets('最新那份写坏了：退回上一份', (t) async {
      final store = FileSessionStore(tmp);
      store.write(jsonEncode(busy().sessionJson(savedAt: DateTime.now())));
      store.write('{"v": 1, "app": "sendit", "images": ');
      final s = AppState();
      expect(SessionKeeper(s, store).load(), isTrue);
      expect(s.round, 2);
    });
  });
}
