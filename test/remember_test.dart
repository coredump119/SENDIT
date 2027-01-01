// 作者自留跨轮次保留；每批都差不多的设置自动记住、新批次带上。
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sendit/core/core.dart';
import 'package:sendit/main.dart';
import 'package:sendit/platform/picked.dart';
import 'package:sendit/platform/session_store_io.dart';
import 'package:sendit/ui/app_state.dart';
import 'package:sendit/ui/session_keeper.dart';

AppState six() => AppState()..loadPicked([for (var i = 1; i <= 6; i++) PickedImage(id: '/p/$i.jpg', name: '$i.jpg')]);

void main() {
  setUp(() => AppState.desktopOverride = true);
  tearDown(() => AppState.desktopOverride = null);

  group('作者自留', () {
    test('归属页"设为自留"的号，开下一轮后还是自留，不会变回可扣', () {
      final s = six();
      s.setReservedText('6');
      s.setChatText('小鹿: 1 2');
      s.parseChat();
      s.override(5, Allocation.reservedOwner);
      expect(s.allocation!.reservedNumbers, [5, 6]);
      expect(s.nextRoundMessage, contains('3, 4'));

      s.startNextRound();
      s.setChatText('青柠: 3 5 6');
      s.parseChat();
      expect(s.allocation!.reservedNumbers, [5, 6]);
      expect(s.allocation!.unclaimed, [4]);
      expect(s.allocation!.owner[3], '青柠');
      expect(s.reserved, {5, 6}); // 聊天页"作者自留"输入框里也是 5,6
    });

    test('重新粘贴、解析聊天之后，"设为自留"也还在', () {
      final s = six();
      s.setChatText('小鹿: 1 2');
      s.parseChat();
      s.override(2, Allocation.reservedOwner); // 把小鹿的 2 号留给自己
      expect(s.allocation!.owner[2], Allocation.reservedOwner);
      s.setChatText('小鹿: 1 2\n青柠: 2 3');
      s.parseChat();
      expect(s.allocation!.owner[2], Allocation.reservedOwner);
      expect(s.allocation!.owner[3], '青柠');
    });

    test('自留的号可以再放出来或改给别人，之后就不再算自留', () {
      final s = six();
      s.setChatText('小鹿: 1\n青柠: 2');
      s.parseChat();
      s.override(5, Allocation.reservedOwner);
      s.override(6, Allocation.reservedOwner);
      s.override(5, null); // 释放
      s.override(6, '青柠'); // 改给青柠
      expect(s.reserved, isEmpty);
      expect(s.allocation!.unclaimed, [3, 4, 5]);
      s.startNextRound();
      s.setChatText('山茶: 5 6');
      s.parseChat();
      expect(s.allocation!.owner[5], '山茶');
      expect(s.allocation!.owner[6], '青柠'); // 上一轮已经给出去了
    });

    test('取消本轮后，自留不丢', () {
      final s = six();
      s.setChatText('小鹿: 1');
      s.parseChat();
      s.override(4, Allocation.reservedOwner);
      s.startNextRound();
      s.cancelRound();
      expect(s.allocation!.reservedNumbers, [4]);
    });

    test('旧存档里只记在手动改动里的自留：开下一轮时转成正式的自留', () {
      final s = six();
      s.setChatText('小鹿: 1');
      s.parseChat();
      s.manualOverrides[3] = Allocation.reservedOwner; // 旧版本留下的样子
      s.recompute();
      s.startNextRound();
      s.setChatText('青柠: 3 4');
      s.parseChat();
      expect(s.allocation!.owner[3], Allocation.reservedOwner);
      expect(s.allocation!.owner[4], '青柠');
    });
  });

  group('记住的设置', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('sendit_prefs_'));
    tearDown(() => tmp.deleteSync(recursive: true));

    test('新批次沿用上次的每人限量、开始时间、作者昵称和导出选项；自留的号不沿用', () {
      final s = six();
      s.setDefaultLimit(2);
      s.setStartTimeText('22:00');
      s.setReservedText('6');
      s.setChatText('小鹿\n2026/08/30 22:01\n1 2 3\n\n作者本人\n2026/08/30 22:02\n4');
      s.parseChat();
      s.setAuthor('作者本人');
      s.setRename(false);
      s.setAlbumPerPerson(true);
      s.setCollage(perPage: 6);

      s.newBatch();
      expect(s.defaultLimit, 2);
      expect(s.startTimeText, '22:00');
      expect(s.authorName, '作者本人');
      expect(s.renameToNumber, isFalse);
      expect(s.albumPerPerson, isTrue);
      expect(s.collagePerPage, 6);
      expect(s.reserved, isEmpty);
      expect(s.hasSession, isFalse); // 只带着设置的空批次不算"有进度"

      // 带上的开始时间对新一批照样生效
      s.loadPicked([for (var i = 1; i <= 3; i++) PickedImage(id: '/q/$i.jpg', name: '$i.jpg')]);
      s.setChatText('青柠\n2026/09/06 21:59\n1\n\n山茶\n2026/09/06 22:00\n1');
      s.parseChat();
      expect(s.allocation!.owner[1], '山茶'); // 青柠抢跑，排到后面
    });

    test('改了就记最新的；清空也算数', () {
      final s = six();
      s.setDefaultLimit(2);
      s.setStartTimeText('22:00');
      s.setDefaultLimit(3);
      s.setStartTimeText('');
      s.newBatch();
      expect(s.defaultLimit, 3);
      expect(s.startTimeText, '');
      s.setDefaultLimit(null);
      s.newBatch();
      expect(s.defaultLimit, isNull);
    });

    test('开始时间打到一半、或带日期的，不覆盖记着的"几点"', () {
      final s = six();
      s.setStartTimeText('22:00');
      s.setStartTimeText('21:');
      s.setStartTimeText('2026/08/30 21:30');
      s.newBatch();
      expect(s.startTimeText, '22:00');
    });

    test('开下一轮清掉了本轮的开始时间，但记着的那个还在', () {
      final s = six();
      s.setStartTimeText('22:00');
      s.setChatText('小鹿: 1');
      s.parseChat();
      s.startNextRound();
      expect(s.startTimeText, ''); // 第二轮通常不是同一个点，照旧不自动带
      s.setDefaultLimit(1); // 第二轮里改了别的设置
      s.newBatch();
      expect(s.startTimeText, '22:00');
      expect(s.defaultLimit, 1);
    });

    testWidgets('关掉再开：记着；开新批次清存档，不清设置', (t) async {
      final store = FileSessionStore(tmp);
      final s = six();
      final keeper = SessionKeeper(s, store)..attach();
      s.setDefaultLimit(2);
      s.setStartTimeText('21:30');
      await t.pump(const Duration(seconds: 1));
      expect(jsonDecode(store.readPrefs()!), containsPair('limit', 2));
      s.newBatch();
      await t.pump(const Duration(seconds: 1));
      expect(store.read(), isEmpty);
      expect(store.readPrefs(), isNotNull);
      keeper.dispose();

      final again = AppState();
      expect(SessionKeeper(again, store).load(), isFalse);
      expect(again.defaultLimit, 2);
      expect(again.startTimeText, '21:30');
      expect(again.hasSession, isFalse);
    });

    testWidgets('有一批正在做时重开：用这一批自己的设置，记着的留给下一批', (t) async {
      final store = FileSessionStore(tmp);
      final s = six();
      final keeper = SessionKeeper(s, store)..attach();
      s.setDefaultLimit(2);
      s.setChatText('小鹿: 1 2 3');
      s.parseChat();
      await t.pump(const Duration(seconds: 1));
      keeper.dispose();
      // 另一处把记着的限量改成了 5（比如这一批之后又做过别的）
      store.writePrefs(jsonEncode({'limit': 5}));

      final again = AppState();
      expect(SessionKeeper(again, store).load(), isTrue);
      expect(again.defaultLimit, 2);
      again.newBatch();
      expect(again.defaultLimit, 5);
    });

    testWidgets('记住的作者昵称不在这次聊天里：聊天页照常显示', (t) async {
      final s = six();
      s.applyRemembered({'author': '作者本人', 'limit': 2, 'start': '22:00'});
      s.newBatch();
      s.loadPicked([for (var i = 1; i <= 3; i++) PickedImage(id: '/q/$i.jpg', name: '$i.jpg')]);
      s.goTo(Stage.chat);
      await t.pumpWidget(SenditApp(state: s));
      await t.pump();
      expect(t.takeException(), isNull);
      expect(find.text('作者本人'), findsOneWidget);
      // 输入框里真的填着记住的值（不是占位提示）
      expect(t.widgetList<EditableText>(find.byType(EditableText)).map((e) => e.controller.text), containsAll(['2', '22:00']));
    });
  });
}
