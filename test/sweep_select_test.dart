import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sendit/ui/sweep_select.dart';

// 测试用网格：宽 360，3 列，四周留白 12，间距 6 → 每格 108，格距 114。
const _geo = SweepGridGeometry(columns: 3, padding: 12, gap: 6);
const _w = 360.0;

/// 第 [i] 张图的中心（未滚动时）。
Offset _center(int i) => Offset(12 + (i % 3) * 114 + 54, 12 + (i ~/ 3) * 114 + 54);

int _hit(Offset p, {double scroll = 0, int count = 30}) =>
    _geo.indexAt(p, width: _w, scrollOffset: scroll, count: count);

class _Host extends StatefulWidget {
  const _Host({required this.count, this.initial = const []});
  final int count;
  final List<int> initial;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  late final List<int> selected = List.of(widget.initial);

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: _w,
            height: 500,
            child: SweepSelectGrid<int>(
              items: [for (var i = 0; i < widget.count; i++) i],
              selected: selected,
              keyOf: (i) => i,
              onChanged: (next) => setState(() {
                selected
                  ..clear()
                  ..addAll(next);
              }),
              tileBuilder: (_, i, order) => GestureDetector(
                onTap: () => setState(() {
                  if (!selected.remove(i)) selected.add(i);
                }),
                child: ColoredBox(
                  color: order >= 0 ? Colors.black : Colors.grey,
                  child: Text('$i'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

List<int> _selected(WidgetTester tester) => tester.state<_HostState>(find.byType(_Host)).selected;

double _scrollOffset(WidgetTester tester) =>
    tester.state<ScrollableState>(find.byType(Scrollable)).position.pixels;

/// 像手指一样分小步拖过去，中途每步都让界面跑一帧。
Future<void> _drag(WidgetTester tester, Offset from, Offset to, {int steps = 12}) async {
  final g = await tester.startGesture(from);
  await tester.pump(const Duration(milliseconds: 20));
  for (var k = 1; k <= steps; k++) {
    await g.moveTo(Offset.lerp(from, to, k / steps)!);
    await tester.pump(const Duration(milliseconds: 16));
  }
  await g.up();
  await tester.pumpAndSettle();
}

void main() {
  group('SweepGridGeometry.indexAt', () {
    test('格子中心落在对应的图上', () {
      for (final i in [0, 1, 2, 3, 5, 11]) {
        expect(_hit(_center(i)), i);
      }
    });

    test('留白、超出张数的位置不算任何一张', () {
      expect(_hit(const Offset(5, 60)), -1); // 左侧留白
      expect(_hit(const Offset(60, 5)), -1); // 顶部留白
      expect(_hit(const Offset(355, 60)), -1); // 右侧留白
      expect(_hit(_center(4), count: 4), -1); // 最后一行没排满
    });

    test('缝隙算在左边那张上，横扫不会断', () {
      expect(_hit(const Offset(12 + 108 + 3, 60)), 0);
    });

    test('滚动后按内容位置算', () {
      expect(_hit(_center(0), scroll: 114), 3);
      expect(_hit(_center(2), scroll: 228), 8);
    });
  });

  group('SweepSelect', () {
    final items = [for (var i = 0; i < 30; i++) i];
    late SweepSelect<int> sweep;

    List<int>? move(Offset to, List<int> selected) =>
        sweep.update(to, items: items, selected: selected, hit: _hit);

    setUp(() => sweep = SweepSelect<int>(keyOf: (i) => i));

    test('横着划过三张：三张都选中，按划过的先后追加在已选之后', () {
      final selected = [7];
      sweep.down(_center(0));
      sweep.start(_center(0) + const Offset(2, 0));
      expect(move(_center(0) + const Offset(4, 0), selected), isNull); // 还看不出方向
      expect(move(_center(0) + const Offset(20, 1), selected), [7, 0]);
      expect(move(_center(1), selected), [7, 0, 1]);
      expect(move(_center(2), selected), [7, 0, 1, 2]);
      expect(sweep.active, isTrue);
    });

    test('往回划：多选的退回去', () {
      sweep.down(_center(0));
      sweep.start(_center(0));
      expect(move(_center(2), const []), [0, 1, 2]);
      expect(move(_center(1), const []), [0, 1]);
      expect(move(_center(0), const []), [0]);
    });

    test('从右往左划：起点那张是第一张，顺着手指的方向编号', () {
      sweep.down(_center(5));
      sweep.start(_center(5));
      expect(move(_center(4), const []), [5, 4]);
      expect(move(_center(3), const []), [5, 4, 3]);
    });

    test('往左划过头又划回起点右边：顺序跟着当前方向重排', () {
      sweep.down(_center(4));
      sweep.start(_center(4));
      expect(move(_center(3), const [9]), [9, 4, 3]);
      expect(move(_center(4), const [9]), [9, 4]);
      expect(move(_center(5), const [9]), [9, 4, 5]);
    });

    test('往左划时划过已经选中的图：它留在原来的位置，不重复', () {
      sweep.down(_center(5));
      sweep.start(_center(5));
      expect(move(_center(3), const [4]), [4, 5, 3]);
    });

    test('起点那张已选：划过的一起取消，其余已选不动', () {
      final selected = [9, 4, 3, 5];
      sweep.down(_center(3));
      sweep.start(_center(3));
      expect(move(_center(5), selected), [9]);
    });

    test('同一张里移动不重复触发', () {
      sweep.down(_center(0));
      sweep.start(_center(0));
      expect(move(_center(1), const []), [0, 1]);
      expect(move(_center(1) + const Offset(5, 2), const []), isNull);
    });

    test('上下划：整段放弃，之后再横移也不选', () {
      sweep.down(_center(0));
      sweep.start(_center(0));
      expect(move(_center(0) + const Offset(2, 30), const []), isNull);
      expect(move(_center(2), const []), isNull);
      expect(sweep.active, isFalse);
    });

    test('起点取按下的那张，而不是识别出拖动时的位置', () {
      // 按在第 0 张的右边缘，识别出拖动时手指已经到了第 1 张。
      sweep.down(const Offset(12 + 105, 60));
      sweep.start(const Offset(12 + 125, 60));
      expect(move(_center(2), const []), [0, 1, 2]);
    });

    test('按在留白上起手：不选', () {
      sweep.down(const Offset(60, 4));
      sweep.start(const Offset(60, 4));
      expect(move(const Offset(200, 6), const []), isNull);
    });

    test('抬手后下一次横扫重新开始', () {
      sweep.down(_center(0));
      sweep.start(_center(0));
      expect(move(_center(1), const []), [0, 1]);
      sweep.end();
      expect(sweep.active, isFalse);
      sweep.down(_center(6));
      sweep.start(_center(6));
      expect(move(_center(7), const [0, 1]), [0, 1, 6, 7]);
    });
  });

  // 安卓（到头不回弹）和 iOS（回弹）的滚动手势竞争方式不同，两边都测。
  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    group('SweepSelectGrid 真实手势 · ${platform.name}', () {
      setUp(() => debugDefaultTargetPlatformOverride = platform);
      tearDown(() => debugDefaultTargetPlatformOverride = null);

      testWidgets('横扫一行：三张按顺序选中', (tester) async {
        await tester.pumpWidget(const _Host(count: 30));
        await _drag(tester, _center(3), _center(5));
        expect(_selected(tester), [3, 4, 5]);
        expect(_scrollOffset(tester), 0);
        debugDefaultTargetPlatformOverride = null;
      });

      testWidgets('上下划：只滚动，不选图', (tester) async {
        await tester.pumpWidget(const _Host(count: 30));
        await _drag(tester, _center(7), _center(1));
        expect(_selected(tester), isEmpty);
        expect(_scrollOffset(tester), greaterThan(100));
        debugDefaultTargetPlatformOverride = null;
      });

      testWidgets('点一下：单选 / 取消', (tester) async {
        await tester.pumpWidget(const _Host(count: 30));
        await tester.tapAt(_center(4));
        await tester.pumpAndSettle();
        await tester.tapAt(_center(1));
        await tester.pumpAndSettle();
        expect(_selected(tester), [4, 1]);
        await tester.tapAt(_center(4));
        await tester.pumpAndSettle();
        expect(_selected(tester), [1]);
        debugDefaultTargetPlatformOverride = null;
      });

      testWidgets('滚动之后横扫：选中的是屏幕上那一行', (tester) async {
        await tester.pumpWidget(const _Host(count: 30));
        tester.state<ScrollableState>(find.byType(Scrollable)).position.jumpTo(228);
        await tester.pump();
        await _drag(tester, _center(0), _center(2));
        expect(_selected(tester), [6, 7, 8]);
        debugDefaultTargetPlatformOverride = null;
      });

      testWidgets('不满一屏的相册：上下划不选图，横扫照常', (tester) async {
        await tester.pumpWidget(const _Host(count: 5));
        await _drag(tester, _center(3), _center(0));
        expect(_selected(tester), isEmpty);
        await _drag(tester, _center(1), _center(1) + const Offset(40, 110)); // 斜着但偏竖，也不算
        expect(_selected(tester), isEmpty);
        await _drag(tester, _center(0), _center(2));
        expect(_selected(tester), [0, 1, 2]);
        debugDefaultTargetPlatformOverride = null;
      });

      testWidgets('从已选的图起手横扫：一起取消', (tester) async {
        await tester.pumpWidget(const _Host(count: 30, initial: [9, 3, 4, 5]));
        await _drag(tester, _center(3), _center(5));
        expect(_selected(tester), [9]);
        debugDefaultTargetPlatformOverride = null;
      });
    });
  }
}
