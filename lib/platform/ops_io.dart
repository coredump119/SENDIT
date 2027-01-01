import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/widgets.dart';
import 'package:gal/gal.dart';
import 'package:path/path.dart' as p;
import 'package:photo_manager/photo_manager.dart';

import '../core/core.dart';
import 'picked.dart';

bool get isWeb => false;
bool get isDesktop => Platform.isMacOS || Platform.isWindows || Platform.isLinux;
bool get isMobile => Platform.isIOS || Platform.isAndroid;
bool get isAndroid => Platform.isAndroid;
bool get canPickFolder => isDesktop;

/// macOS 沙盒：只读得到用户这一次运行里亲手选过的文件
bool get sandboxed => Platform.isMacOS;

/// 这张图现在读不读得到。用真的打开一次来判断：沙盒里"存在"不等于"能读"。
/// 空文件（导出到一半进程就没了）也算读不到。
bool canRead(String id) {
  try {
    final f = File(id).openSync();
    try {
      return f.lengthSync() > 0;
    } finally {
      f.closeSync();
    }
  } catch (_) {
    return false;
  }
}

/// 手机：按相册身份重新取一份原图，返回文件路径；取不到返回 null
Future<String?> resolveRef(String ref) async {
  if (!isMobile) return null;
  final a = await AssetEntity.fromId(ref);
  if (a == null) return null;
  final f = await a.originFile ?? await a.file;
  return f?.path;
}

/// 手机临时目录里、由选图和存相册留下的图片副本所在的位置：
/// (目录, 只认这个前缀的文件；null = 目录里全是)。
List<(String, String?)> tempRoots(String tmp, {required bool android}) => [
      // 存相册前改名用的副本（本应用自己写的）
      (p.join(tmp, 'sendit_save'), null),
      if (android)
        // photo_manager 在 Android 10 上把原图拷进缓存目录，文件名以 pm_ 开头
        (tmp, 'pm_')
      else ...[
        // photo_manager 在 iOS 上把相册原图导出到这几个目录
        (p.join(tmp, '.image'), null),
        (p.join(tmp, '.video'), null),
        (p.join(tmp, '.other'), null),
        (p.join(tmp, 'flutter-images'), null),
      ],
    ];

/// 删掉 [roots] 里不在 [keep] 中的文件，返回腾出的字节数。只删文件，不进子目录。
Future<int> sweepRoots(List<(String, String?)> roots, Set<String> keep) async {
  final kept = {for (final k in keep) p.normalize(k)};
  var freed = 0;
  for (final (dir, prefix) in roots) {
    final d = Directory(dir);
    if (!await d.exists()) continue;
    final entries = await d.list(followLinks: false).toList();
    for (final e in entries) {
      if (e is! File) continue;
      if (prefix != null && !p.basename(e.path).startsWith(prefix)) continue;
      if (kept.contains(p.normalize(e.path))) continue;
      try {
        final n = await e.length();
        await e.delete();
        freed += n;
      } catch (_) {
        // 正被占用的这次先不管
      }
    }
  }
  return freed;
}

/// 手机：清掉临时目录里不属于当前这一批（[keep]）的图片副本
Future<int> sweepTemp(Set<String> keep) async {
  if (!isMobile) return 0;
  return sweepRoots(tempRoots(Directory.systemTemp.path, android: Platform.isAndroid), keep);
}

Future<String?> pickFolder() => getDirectoryPath();

Future<PickedImage> _picked(String path) async {
  DateTime? m;
  try {
    m = (await File(path).stat()).modified;
  } catch (_) {}
  return PickedImage(id: path, name: p.basename(path), mtime: m);
}

Future<List<PickedImage>> listFolder(String dir) async {
  final out = <PickedImage>[];
  await for (final e in Directory(dir).list(followLinks: false)) {
    if (e is File && ImageIndexer.isImage(p.basename(e.path))) out.add(await _picked(e.path));
  }
  out.sort((a, b) => a.name.compareTo(b.name));
  return out;
}

Future<List<PickedImage>> pickImages({void Function(int done, int total)? onProgress}) async {
  if (isMobile) {
    throw UnsupportedError('手机端请使用应用内相册（GalleryPickerPage）');
  }
  final files = await openFiles(acceptedTypeGroups: [
    XTypeGroup(label: '图片', extensions: ImageIndexer.extensions.toList()),
  ]);
  final out = <PickedImage>[];
  for (var i = 0; i < files.length; i++) {
    out.add(await _picked(files[i].path));
    onProgress?.call(i + 1, files.length);
  }
  return out;
}

Future<DropResult> fromDrop(List<XFile> files, {void Function(int done, int total)? onProgress}) async {
  if (files.isEmpty) return const DropResult();
  if (files.length == 1 && FileSystemEntity.isDirectorySync(files.first.path)) {
    return DropResult(folder: files.first.path);
  }
  return DropResult(images: [
    for (final f in files)
      if (!FileSystemEntity.isDirectorySync(f.path) && ImageIndexer.isImage(p.basename(f.path))) await _picked(f.path),
  ]);
}

ImageProvider imageProvider(String id) => FileImage(File(id));

/// 桌面：把图片按人复制到子文件夹。只复制，不移动、不删除。
Future<ExportSummary> exportFolders({
  required Allocation allocation,
  required ImageIndex images,
  required String outputDir,
  bool rename = true,
  Map<int, List<String>> bonuses = const {},
  void Function(int, int)? onProgress,
}) async {
  final folders = <String>[];
  var copied = 0;
  final handedOut = [for (final x in allocation.people) ...x.got, ...allocation.unclaimed];
  final total = handedOut.length + handedOut.fold<int>(0, (s, n) => s + (bonuses[n]?.length ?? 0));

  Future<void> copyGroup(String folder, List<int> numbers) async {
    if (numbers.isEmpty) return;
    final dir = Directory(p.join(outputDir, folder));
    await dir.create(recursive: true);
    folders.add(folder);
    for (final n in numbers) {
      final src = images.byNumber[n];
      if (src == null || !canRead(src)) continue; // 读不到的（断点恢复后文件不在了）跳过
      final srcName = p.basename(src);
      final dstName = rename ? Report.fileNameForNumber(n, srcName, allocation.maxNumber) : srcName;
      await File(src).copy(p.join(dir.path, dstName));
      copied++;
      onProgress?.call(copied, total);
      // 赠图跟着主图走
      final extra = bonuses[n] ?? const <String>[];
      for (var k = 0; k < extra.length; k++) {
        if (!canRead(extra[k])) continue;
        final bName = p.basename(extra[k]);
        final bDst = rename ? Report.bonusFileName(n, k + 1, bName, allocation.maxNumber) : bName;
        await File(extra[k]).copy(p.join(dir.path, bDst));
        copied++;
        onProgress?.call(copied, total);
      }
    }
  }

  for (final person in allocation.people) {
    await copyGroup(Report.folderName(person), person.got);
  }
  await copyGroup('_未认领 (${allocation.unclaimed.length}张)', allocation.unclaimed);
  await File(p.join(outputDir, '_分配公告.txt')).writeAsString(Report.announcement(allocation));
  final review = Report.reviewText(allocation);
  if (review != null) await File(p.join(outputDir, '_需人工确认.txt')).writeAsString(review);
  return ExportSummary(outputDir: outputDir, folders: folders, filesCopied: copied);
}

Future<void> downloadZip({required Allocation allocation, required ImageIndex images, bool rename = true, String zipName = 'sendit.zip', Map<int, List<String>> bonuses = const {}}) =>
    throw UnsupportedError('桌面版请使用文件夹导出');

/// 手机：把某人的原图保存到系统相册。[album] 为 null 时只进"最近项目"。
Future<int> saveToPhotos(PersonResult person, ImageIndex images, {String? album, bool rename = true, Map<int, List<String>> bonuses = const {}}) =>
    saveNumbersToPhotos(person.got, images, album: album, rename: rename, bonuses: bonuses);

/// 手机：按编号顺序把一组原图存进相册（[album] 不存在会自动创建，已存在则追加）
Future<int> saveNumbersToPhotos(List<int> numbers, ImageIndex images, {String? album, bool rename = true, Map<int, List<String>> bonuses = const {}}) async {
  if (!await Gal.hasAccess(toAlbum: album != null)) {
    await Gal.requestAccess(toAlbum: album != null);
  }
  final tmp = Directory(p.join(Directory.systemTemp.path, 'sendit_save'));
  await tmp.create(recursive: true);

  /// 存一张。改名时要先拷一份副本：存完立刻删掉，否则每存一次就在
  /// 临时目录里多留一整份原图。
  Future<bool> put(String src, String dstName) async {
    if (!canRead(src)) return false; // 断点恢复后文件不在了：跳过
    if (!rename) {
      await Gal.putImage(src, album: album);
      return true;
    }
    final copy = p.join(tmp.path, dstName);
    await File(src).copy(copy);
    try {
      await Gal.putImage(copy, album: album);
    } finally {
      try {
        await File(copy).delete();
      } catch (_) {}
    }
    return true;
  }

  var n = 0;
  for (final num in numbers) {
    final src = images.byNumber[num];
    if (src == null) continue;
    if (await put(src, Report.fileNameForNumber(num, p.basename(src), images.maxNumber))) n++;
    // 赠图紧跟主图存入
    final extra = bonuses[num] ?? const <String>[];
    for (var k = 0; k < extra.length; k++) {
      if (await put(extra[k], Report.bonusFileName(num, k + 1, p.basename(extra[k]), images.maxNumber))) n++;
    }
  }
  return n;
}

Future<void> revealFolder(String path) async {
  if (Platform.isMacOS) {
    await Process.run('open', [path]);
  } else if (Platform.isWindows) {
    await Process.run('explorer', [path]);
  } else if (Platform.isLinux) {
    await Process.run('xdg-open', [path]);
  }
}

String? defaultOutputDir(String? imageDir) => imageDir == null ? null : p.join(imageDir, '_分发');

Future<Uint8List> readBytes(String id) => File(id).readAsBytes();

/// 保存生成的图片：桌面写入 [dir]，手机存相册。返回文件路径（手机为 null）。
Future<String?> saveImageBytes(Uint8List bytes, String name, {String? dir}) async {
  if (isMobile) {
    await Gal.putImageBytes(bytes, name: name.replaceAll(RegExp(r'\.(jpe?g|png)$'), ''));
    return null;
  }
  final d = Directory(dir ?? p.join(Directory.systemTemp.path, 'sendit'));
  await d.create(recursive: true);
  final f = File(p.join(d.path, name));
  await f.writeAsBytes(bytes);
  return f.path;
}
