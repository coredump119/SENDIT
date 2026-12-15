import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sendit/core/core.dart';
import 'package:sendit/platform/ops.dart' as ops;
import 'package:sendit/platform/picked.dart';

/// 最小合法 PNG（1x1），够 File.copy 用
final Uint8List _png = Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x08, 0x02, 0x00, 0x00, 0x00, 0x90, 0x77, 0x53,
  0xDE, 0x00, 0x00, 0x00, 0x0C, 0x49, 0x44, 0x41, 0x54, 0x08, 0xD7, 0x63, 0xF8, 0xCF, 0xC0, 0x00,
  0x00, 0x03, 0x01, 0x01, 0x00, 0x18, 0xDD, 0x8D, 0xB0, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E,
  0x44, 0xAE, 0x42, 0x60, 0x82,
]);

void main() {
  test('按人复制到子文件夹', () async {
    final tmp = await Directory.systemTemp.createTemp('sendit_');
    final src = Directory(p.join(tmp.path, 'src'))..createSync();
    for (var i = 1; i <= 6; i++) {
      File(p.join(src.path, '${i.toString().padLeft(3, '0')}.png')).writeAsBytesSync(_png);
    }
    final ix = const ImageIndexer().index((await ops.listFolder(src.path)).map((e) => e.id).toList());
    expect(ix.maxNumber, 6);

    const parser = NumberParser(6);
    final ms = [
      parser.parse(const RawMessage(sender: '张三', time: null, order: 0, text: '1 2 3')),
      parser.parse(const RawMessage(sender: 'a/b', time: null, order: 1, text: '4')),
    ];
    final a = Allocator().allocate(ms, const Rules(maxNumber: 6));

    final out = p.join(tmp.path, 'out');
    final ExportSummary sum = await ops.exportFolders(allocation: a, images: ix, outputDir: out);

    expect(sum.filesCopied, 6);
    expect(sum.folders, ['张三 (3张) 1-3', 'a_b (1张) 4', '_未认领 (2张)']);
    expect(File(p.join(out, '张三 (3张) 1-3', '01.png')).existsSync(), isTrue);
    expect(File(p.join(out, 'a_b (1张) 4', '04.png')).existsSync(), isTrue);
    expect(File(p.join(out, '_未认领 (2张)', '06.png')).existsSync(), isTrue);
    expect(File(p.join(out, '_分配公告.txt')).readAsStringSync(), contains('张三：1-3'));
    // 源文件未动
    expect(src.listSync().length, 6);
    await tmp.delete(recursive: true);
  });

  test('赠图跟着主图进同一个文件夹；未认领的主图带着赠图留在未认领', () async {
    final tmp = await Directory.systemTemp.createTemp('sendit_bonus_');
    final src = Directory(p.join(tmp.path, 'src'))..createSync();
    for (final n in ['001', '002', '003', 'gift_a', 'gift_b']) {
      File(p.join(src.path, '$n.png')).writeAsBytesSync(_png);
    }
    final ix = const ImageIndexer().index([for (final n in ['001', '002', '003']) p.join(src.path, '$n.png')]);
    final bonuses = {
      1: [p.join(src.path, 'gift_a.png'), p.join(src.path, 'gift_b.png')],
      3: [p.join(src.path, 'gift_a.png')],
    };
    const parser = NumberParser(3);
    final a = Allocator().allocate(
      [parser.parse(const RawMessage(sender: '小鹿', time: null, order: 0, text: '1 2'))],
      const Rules(maxNumber: 3),
    );
    final out = p.join(tmp.path, 'out');
    final sum = await ops.exportFolders(allocation: a, images: ix, outputDir: out, bonuses: bonuses);
    expect(sum.filesCopied, 6);
    final mine = Directory(p.join(out, '小鹿 (2张) 1,2')).listSync().map((e) => p.basename(e.path)).toList()..sort();
    expect(mine, ['01-赠1.png', '01-赠2.png', '01.png', '02.png']);
    final left = Directory(p.join(out, '_未认领 (1张)')).listSync().map((e) => p.basename(e.path)).toList()..sort();
    expect(left, ['03-赠1.png', '03.png']);
    await tmp.delete(recursive: true);
  });
}
