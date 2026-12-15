import 'package:flutter_test/flutter_test.dart';
import 'package:sendit/core/core.dart';

RawMessage msg(String t, [int order = 0]) =>
    RawMessage(sender: 'A', time: null, order: order, text: t);

void main() {
  const p = NumberParser(80);

  group('基本写法', () {
    test('空格分隔', () => expect(p.parse(msg('1 3 5')).claims, [1, 3, 5]));
    test('中英逗号/顿号/斜杠', () {
      expect(p.parse(msg('1,3,5')).claims, [1, 3, 5]);
      expect(p.parse(msg('1，3，5')).claims, [1, 3, 5]);
      expect(p.parse(msg('1、3、5')).claims, [1, 3, 5]);
      expect(p.parse(msg('7/13/20/21')).claims, [7, 13, 20, 21]);
    });
    test('前导零', () => expect(p.parse(msg('05 09')).claims, [5, 9]));
    test('全角数字', () => expect(p.parse(msg('１３ ２２')).claims, [13, 22]));
    test('扣/要/号', () {
      expect(p.parse(msg('扣7')).claims, [7]);
      expect(p.parse(msg('7号')).claims, [7]);
      expect(p.parse(msg('要7')).claims, [7]);
      expect(p.parse(msg('我要5和7')).claims, [5, 7]);
    });
    test('去重', () => expect(p.parse(msg('3 3 3')).claims, [3]));
  });

  group('区间', () {
    test('各种横线', () {
      expect(p.parse(msg('1-5')).claims, [1, 2, 3, 4, 5]);
      expect(p.parse(msg('1~5')).claims, [1, 2, 3, 4, 5]);
      expect(p.parse(msg('1到5')).claims, [1, 2, 3, 4, 5]);
      expect(p.parse(msg('1—5')).claims, [1, 2, 3, 4, 5]);
    });
    test('混合', () => expect(p.parse(msg('1-3, 7, 9号')).claims, [1, 2, 3, 7, 9]));
    test('倒序区间当两个号', () => expect(p.parse(msg('5-1')).claims, [5, 1]));
  });

  group('取消 / 换号', () {
    test('换号', () {
      final r = p.parse(msg('5换7'));
      expect(r.cancels, [5]);
      expect(r.claims, [7]);
    });
    test('不要了', () => expect(p.parse(msg('5不要了')).cancels, [5]));
    test('退', () => expect(p.parse(msg('退5')).cancels, [5]));
    test('取消', () => expect(p.parse(msg('取消 5')).cancels, [5]));
    test('取消后剩余仍算认领', () {
      final r = p.parse(msg('退5 要8'));
      expect(r.cancels, [5]);
      expect(r.claims, [8]);
    });
  });

  group('噪音', () {
    test('时间单位', () => expect(p.parse(msg('我 10 分钟后来')).status, ParseStatus.noise));
    test('小时', () => expect(p.parse(msg('2小时前发的')).status, ParseStatus.noise));
    test('越界', () {
      final r = p.parse(msg('哈哈 666'));
      expect(r.status, ParseStatus.noise);
      expect(r.outOfRange, [666]);
    });
    test('纯文字', () => expect(p.parse(msg('太好看了')).status, ParseStatus.noise));
    test('表情', () => expect(p.parse(msg('[强][强]')).status, ParseStatus.noise));
    test('空', () => expect(p.parse(msg('')).status, ParseStatus.noise));
    test('序数', () => expect(p.parse(msg('第3个好看')).status, ParseStatus.noise));
  });

  group('需人工确认', () {
    test('长句夹数字', () =>
        expect(p.parse(msg('这个 3 真好看，我要 5')).status, ParseStatus.ambiguous));
    test('很长的纯号码列表不算待确认', () {
      expect(p.parse(msg('19 25 27 29 31 32 45 47 48 50 51 52')).status, ParseStatus.ok);
      expect(p.parse(msg('1, 2, 3, 13, 14, 15, 17, 25, 28, 32, 33, 37, 39, 40, 45, 47, 48, 53, 55, 56, 58, 60, 61')).status, ParseStatus.ok);
      expect(p.parse(msg('1/2/5/7/28/35/38/39/41/42/44/62/69')).status, ParseStatus.ok);
    });
    test('礼貌用语不算闲聊', () {
      expect(p.parse(msg('扣7 谢谢老师')).status, ParseStatus.ok);
      expect(p.parse(msg('1 3 5 麻烦老师了')).status, ParseStatus.ok);
      expect(p.parse(msg('5 我先扣了')).status, ParseStatus.ok);
    });
  });

  group('帮扣', () {
    test('帮xxx扣 / 帮xxx：', () {
      var r = p.parse(msg('帮小鹿扣 1 2 4'));
      expect(r.onBehalfOf, '小鹿');
      expect(r.claims, [1, 2, 4]);
      expect(r.status, ParseStatus.ok);
      r = p.parse(msg('帮青柠：8 9 12'));
      expect(r.onBehalfOf, '青柠');
      expect(r.claims, [8, 9, 12]);
      r = p.parse(msg('帮 Wendy🍀 要 3'));
      expect(r.onBehalfOf, 'Wendy🍀');
      expect(r.claims, [3]);
    });
    test('帮我扣 = 自己', () {
      final r = p.parse(msg('帮我扣 5'));
      expect(r.onBehalfOf, isNull);
      expect(r.claimant, 'A');
      expect(r.claims, [5]);
    });
  });

  group('备选号', () {
    test('括号条件', () {
      final r = p.parse(msg('24（如果没有的话就28）'));
      expect(r.claims, [24]);
      expect(r.fallbackOf, {24: 28});
      expect(r.status, ParseStatus.ok);
    });
    test('口语条件与"或"', () {
      expect(p.parse(msg('24 没了就 28')).fallbackOf, {24: 28});
      expect(p.parse(msg('24(没有的话28)')).fallbackOf, {24: 28});
      expect(p.parse(msg('24 或 28')).fallbackOf, {24: 28});
      expect(p.parse(msg('24或者28')).claims, [24]);
    });
    test('备选和普通号混合', () {
      final r = p.parse(msg('3 24（没有就28） 30'));
      expect(r.claims, [24, 3, 30]);
      expect(r.fallbackOf, {24: 28});
    });
  });
}
