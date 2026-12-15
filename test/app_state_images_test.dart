import 'package:flutter_test/flutter_test.dart';
import 'package:sendit/core/core.dart';
import 'package:sendit/platform/picked.dart';
import 'package:sendit/ui/app_state.dart';

PickedImage pic(String n) => PickedImage(id: '/photos/$n.jpg', name: '$n.jpg');

void main() {
  test('追加：已有编号不变，新图排在后面，重复的跳过', () {
    final s = AppState()..loadPicked([pic('a'), pic('b'), pic('c')]);
    expect(s.images!.byNumber, {1: '/photos/a.jpg', 2: '/photos/b.jpg', 3: '/photos/c.jpg'});

    final added = s.appendPicked([pic('b'), pic('d'), pic('e')]);
    expect(added, 2);
    expect(s.images!.byNumber, {
      1: '/photos/a.jpg', 2: '/photos/b.jpg', 3: '/photos/c.jpg', 4: '/photos/d.jpg', 5: '/photos/e.jpg',
    });
    expect(s.imagesReady, isTrue);
  });

  test('追加后已解析的归属保持不变', () {
    final s = AppState()..loadPicked([pic('a'), pic('b'), pic('c')]);
    s.setChatText('小鹿: 1 3\n青柠: 2');
    s.parseChat();
    expect(s.allocation!.owner[3], '小鹿');
    s.appendPicked([pic('d')]);
    expect(s.allocation!.owner[1], '小鹿');
    expect(s.allocation!.owner[2], '青柠');
    expect(s.allocation!.owner[3], '小鹿');
    expect(s.allocation!.unclaimed, [4]);
  });

  test('没有图时追加等于首次选择', () {
    final s = AppState();
    expect(s.appendPicked([pic('a'), pic('b')]), 2);
    expect(s.maxNumber, 2);
  });

  test('移到指定位置 / 移除', () {
    final s = AppState()..loadPicked([pic('a'), pic('b'), pic('c'), pic('d')]);
    s.moveImage('/photos/d.jpg', 0);
    expect(s.images!.byNumber[1], '/photos/d.jpg');
    expect(s.images!.byNumber[2], '/photos/a.jpg');
    s.removeImage('/photos/a.jpg');
    expect(s.images!.byNumber, {1: '/photos/d.jpg', 2: '/photos/b.jpg', 3: '/photos/c.jpg'});
  });

  group('赠图', () {
    test('设为上一张的赠图：不占编号，后面的编号前移', () {
      final s = AppState()..loadPicked([pic('a'), pic('b'), pic('c'), pic('d')]);
      s.setBonus('/photos/b.jpg', true);
      expect(s.images!.byNumber, {1: '/photos/a.jpg', 2: '/photos/c.jpg', 3: '/photos/d.jpg'});
      expect(s.bonuses, {1: ['/photos/b.jpg']});
      expect(s.bonusCount, 1);
      expect(s.maxNumber, 3);
    });

    test('连续标记：都挂在同一张主图上；取消后恢复编号', () {
      final s = AppState()..loadPicked([pic('a'), pic('b'), pic('c'), pic('d')]);
      s.setBonus('/photos/b.jpg', true);
      s.setBonus('/photos/c.jpg', true);
      expect(s.bonuses, {1: ['/photos/b.jpg', '/photos/c.jpg']});
      expect(s.images!.byNumber, {1: '/photos/a.jpg', 2: '/photos/d.jpg'});
      s.setBonus('/photos/b.jpg', false);
      expect(s.images!.byNumber, {1: '/photos/a.jpg', 2: '/photos/b.jpg', 3: '/photos/d.jpg'});
      expect(s.bonuses, {2: ['/photos/c.jpg']});
    });

    test('第一张不能是赠图', () {
      final s = AppState()..loadPicked([pic('a'), pic('b')]);
      s.setBonus('/photos/a.jpg', true);
      expect(s.bonusCount, 0);
      expect(s.maxNumber, 2);
    });

    test('移动主图会带着赠图；移除主图连赠图一起移除', () {
      final s = AppState()..loadPicked([pic('a'), pic('b'), pic('c'), pic('d')]);
      s.setBonus('/photos/b.jpg', true); // a(+b), c, d
      s.moveMainTo('/photos/a.jpg', 2); // c, d, a(+b)
      expect(s.images!.byNumber, {1: '/photos/c.jpg', 2: '/photos/d.jpg', 3: '/photos/a.jpg'});
      expect(s.bonuses, {3: ['/photos/b.jpg']});
      s.removeImage('/photos/a.jpg');
      expect(s.images!.byNumber, {1: '/photos/c.jpg', 2: '/photos/d.jpg'});
      expect(s.bonusCount, 0);
      expect(s.sourcePaths, ['/photos/c.jpg', '/photos/d.jpg']);
    });

    test('把赠图拖到另一张主图上：改挂过去', () {
      final s = AppState()..loadPicked([pic('a'), pic('b'), pic('c')]);
      s.setBonus('/photos/b.jpg', true); // a(+b), c
      s.moveImageOnto('/photos/b.jpg', '/photos/c.jpg');
      expect(s.bonuses, {2: ['/photos/b.jpg']});
    });

    test('赠图不参与归属；追加新图不影响赠图', () {
      final s = AppState()..loadPicked([pic('a'), pic('b'), pic('c')]);
      s.setBonus('/photos/b.jpg', true);
      s.setChatText('小鹿: 1\n青柠: 2 3');
      s.parseChat();
      expect(s.allocation!.owner, {1: '小鹿', 2: '青柠'});
      expect(s.bonusCountFor(s.allocation!.person('小鹿')!.got), 1);
      s.appendPicked([pic('e')]);
      expect(s.bonuses, {1: ['/photos/b.jpg']});
      expect(s.maxNumber, 3);
    });

    test('文件名模式：同号的算赠图', () {
      final s = AppState();
      s.loadPicked([
        const PickedImage(id: '/d/05.png', name: '05.png'),
        const PickedImage(id: '/d/05-2.png', name: '05-2.png'),
        const PickedImage(id: '/d/06.png', name: '06.png'),
      ]);
      s.setNumberRule(NumberRule.firstNumber);
      expect(s.imagesReady, isFalse); // 重复编号
      s.setDupAsBonus(true);
      expect(s.imagesReady, isTrue);
      expect(s.images!.byNumber, {5: '/d/05.png', 6: '/d/06.png'});
      expect(s.bonuses, {5: ['/d/05-2.png']});
    });
  });
}
