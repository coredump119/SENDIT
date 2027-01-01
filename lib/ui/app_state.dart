import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;

import '../core/core.dart';
import 'package:file_selector/file_selector.dart' show XFile;

import '../platform/ops.dart' as ops;
import '../platform/picked.dart';

part 'app_state_session.dart';

enum Stage { images, chat, result, export }

enum SortMode { name, mtime }

class AppState extends ChangeNotifier {
  Stage stage = Stage.images;

  /// 测试用：强制按桌面 / 手机 / 网页渲染
  static bool? desktopOverride;
  static bool? webOverride;
  static bool get isWeb => webOverride ?? ops.isWeb;
  static bool get isDesktop => desktopOverride ?? ops.isDesktop;
  static bool get isMobile => !isWeb && !isDesktop;
  static bool get isAndroid => ops.isAndroid;
  static bool get canPickFolder => isDesktop && ops.canPickFolder;

  // ---- 图片 ----
  String? imageDir;
  /// 当前顺序的图片 id（桌面 / 手机 = 路径，网页 = 内存键）
  List<String> sourcePaths = [];
  final Map<String, DateTime> _mtimes = {};
  final Map<String, String> _names = {};
  /// 手机：图片 id -> 它在系统相册里的身份（见 [PickedImage.ref]）
  final Map<String, String> _refs = {};
  ImageIndex? images;
  /// 导入进度（选图 / 读取时给用户看，避免以为手机卡住）
  bool importing = false;
  int importDone = 0;
  int importTotal = 0;
  String importNote = '';
  /// 无图模式：只填编号总数，不选图片
  int? manualMax;
  bool get textOnly => images == null && manualMax != null;
  NumberRule numberRule = NumberRule.firstNumber;
  SortMode sortMode = SortMode.name;

  // ---- 赠图：挂在主图上，不占编号，跟着主图分发 ----
  /// 按顺序编号时手动标记的赠图（归属于它前面最近的一张主图）
  final Set<String> bonusIds = {};
  /// 按文件名编号时：同编号的多张图，第一张是主图，其余算赠图
  bool dupAsBonus = false;
  /// 主图编号 -> 它的赠图（每次重新编号时算出）
  Map<int, List<String>> bonuses = {};
  int get bonusCount => bonuses.values.fold(0, (a, b) => a + b.length);
  int bonusCountFor(Iterable<int> numbers) => numbers.fold(0, (a, n) => a + (bonuses[n]?.length ?? 0));
  bool isBonus(String id) => bonuses.values.any((l) => l.contains(id));

  // ---- 聊天 ----
  String chatText = '';
  List<RawMessage> messages = [];
  List<ParsedMessage> parsed = [];

  // ---- 规则 ----
  int? defaultLimit;
  final Map<String, int> personLimits = {};
  Set<int> reserved = {};
  final Set<String> excluded = {};
  final Map<int, String?> manualOverrides = {};
  int anchorOrder = 0;
  String startTimeText = '';
  DateTime? startTime;
  String? authorName;
  final Set<int> approvedOrders = {};
  final Set<int> ignoredOrders = {};

  // ---- 输出 ----
  String? outputDir;
  bool renameToNumber = true;
  bool exporting = false;
  int exportDone = 0;
  int exportTotal = 0;
  ExportSummary? exportSummary;
  String? exportError;
  bool zipDone = false;
  final Set<String> saved = {};
  bool albumPerPerson = false;

  Allocation? allocation;

  // ---- 拼图设置（会话内沿用） ----
  int collagePerPage = 8;
  /// 每行大约几张竖图：3 宽松 / 4 标准 / 5 紧凑
  int collagePortraitsPerRow = 4;
  bool collageWatermark = true;

  CollageLayout get collageLayout {
    const width = 2000.0, margin = 44.0, gap = 28.0;
    final k = collagePortraitsPerRow;
    final rowH = (width - margin * 2 - gap * (k - 1)) / (k * 9 / 16);
    return CollageLayout(canvasWidth: width, margin: margin, gap: gap, targetRowHeight: rowH, maxPerPage: collagePerPage);
  }

  void setCollage({int? perPage, int? portraitsPerRow, bool? watermark}) {
    if (perPage != null) collagePerPage = perPage;
    if (portraitsPerRow != null) collagePortraitsPerRow = portraitsPerRow;
    if (watermark != null) collageWatermark = watermark;
    _remember('collage', _collagePrefs);
    notifyListeners();
  }

  // ---- 记住的设置：每批都差不多的那几项，改了就记最新的，新批次自动带上 ----
  /// 每人限量、开始时间、作者昵称、导出选项、拼图排版。作者自留的编号
  /// 每批不同，不记。
  Map<String, dynamic> _remembered = {};
  Map<String, dynamic> get rememberedJson => _remembered;

  /// 用户动了某一项：只更新这一项（别的项当前可能是被"开下一轮"清空的，
  /// 不能拿当前值去覆盖记着的）
  void _remember(String key, Object? value) {
    final m = Map.of(_remembered);
    value == null ? m.remove(key) : m[key] = value;
    _remembered = m;
  }

  Map<String, dynamic> get _collagePrefs => {'perPage': collagePerPage, 'perRow': collagePortraitsPerRow, 'watermark': collageWatermark};

  /// 还没记过任何东西（刚升级上来）时，拿手上这一批的设置当起点
  void _seedRemembered() {
    if (_remembered.isNotEmpty) return;
    final start = startTimeText.trim();
    _remembered = {
      if (defaultLimit != null) 'limit': defaultLimit,
      if (_hhmm.hasMatch(start)) 'start': start,
      if (authorName != null) 'author': authorName,
      'rename': renameToNumber,
      'albumPerPerson': albumPerPerson,
      'collage': _collagePrefs,
    };
  }

  /// 启动时读回上次记下的设置。手上已经有一批在做时只记着，不改当前这批。
  void applyRemembered(Map<String, dynamic> j) {
    _remembered = Map.of(j);
    if (!hasSession) _fillFromRemembered();
  }

  void _fillFromRemembered() {
    final j = _remembered;
    try {
      defaultLimit = j['limit'] as int?;
      startTimeText = (j['start'] as String?) ?? '';
      authorName = j['author'] as String?;
      if (j['rename'] is bool) renameToNumber = j['rename'] as bool;
      if (j['albumPerPerson'] is bool) albumPerPerson = j['albumPerPerson'] as bool;
      final c = j['collage'];
      if (c is Map) {
        collagePerPage = (c['perPage'] as int?) ?? collagePerPage;
        collagePortraitsPerRow = (c['perRow'] as int?) ?? collagePortraitsPerRow;
        if (c['watermark'] is bool) collageWatermark = c['watermark'] as bool;
      }
    } catch (_) {
      // 读不懂的那一项保持原样
    }
  }

  // ---- 断点恢复（见 app_state_session.dart）----
  /// 读不到文件的图片：编号位置保留，缩略图留空，导出时跳过
  final Set<String> missing = {};
  /// 每恢复一次 +1。页面拿它做 key：输入框要按恢复后的内容重建
  int epoch = 0;
  /// 这一批是从存档恢复的（值 = 存档时间）。只用来显示提示，关掉提示即清空
  DateTime? restoredFrom;
  /// 恢复后重算出的归属，和存档时不一样的编号
  List<int> restoreDiff = [];
  /// 放了很久的存档：先问用户要不要继续，期间不自动保存
  PendingSession? pending;
  /// 正在按相册身份把图片找回来
  bool reconnecting = false;
  int reconnectDone = 0;
  int reconnectTotal = 0;
  /// 上一次找回没走完（用户点了跳过，或太久没动静）：剩下的还可以接着找
  bool reconnectPartial = false;
  /// 换了一批图就 +1：还在路上的找回结果属于上一批，作废
  int _batchGen = 0;
  Completer<void>? _skip;
  /// 测试用：代替"按相册身份取原图"
  @visibleForTesting
  Future<String?> Function(String ref)? resolveRefOverride;
  /// 本次运行清掉的临时文件（字节）
  int freedBytes = 0;

  static final ImageProvider _blank = MemoryImage(
      base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGO4e34HAATxAmUWecCNAAAAAElFTkSuQmCC'));

  void _notify() => notifyListeners();

  // ---- 轮次 ----
  int round = 1;
  /// 前几轮锁定的号：n -> (人名, 轮次)
  final Map<int, (String, int)> locked = {};
  final List<_RoundSnapshot> _history = [];
  Map<int, String> get lockedOwners => {for (final e in locked.entries) e.key: e.value.$1};
  int get lockedCount => locked.length;
  bool get canCancelRound => _history.isNotEmpty;

  int get maxNumber => images?.maxNumber ?? manualMax ?? 0;

  Rules get rules => Rules(
        maxNumber: maxNumber,
        defaultLimit: defaultLimit,
        personLimits: Map.of(personLimits),
        reserved: Set.of(reserved),
        excluded: Set.of(excluded),
        manualOverrides: Map.of(manualOverrides),
        preassigned: lockedOwners,
        anchorOrder: anchorOrder,
        startTime: startTime,
        authorName: authorName,
        approvedOrders: Set.of(approvedOrders),
        ignoredOrders: Set.of(ignoredOrders),
      );

  bool get imagesReady => (images != null && images!.ok) || (images == null && (manualMax ?? 0) > 0);
  bool get chatReady => parsed.isNotEmpty;
  bool get resultReady => allocation != null;
  bool isEarly(RawMessage m) => rules.isEarly(m);
  bool get exportDone_ => exportSummary != null || zipDone || saved.isNotEmpty;

  List<String> get senders {
    final seen = <String>{};
    return [for (final m in messages) if (seen.add(m.sender)) m.sender];
  }

  /// 读不到的图（恢复上一批后文件不在了）用一块纯色占位（1×1 的图，
  /// 拉伸成一格）：它的编号位置必须留着，否则后面的号会整体前移。
  ImageProvider provider(String id) => missing.contains(id) ? _blank : ops.imageProvider(id);
  ImageProvider thumb(String id, int width) => missing.contains(id) ? _blank : ResizeImage(ops.imageProvider(id), width: width);

  void goTo(Stage s) {
    stage = s;
    notifyListeners();
  }

  // ---- 图片 ----
  /// 无图模式：设置编号总数（1..n）
  void setManualMax(int? n) {
    manualMax = (n == null || n <= 0) ? null : n.clamp(1, 9999);
    if (manualMax != null) {
      imageDir = null;
      sourcePaths = [];
      images = null;
    }
    _invalidate();
    _reparse();
    notifyListeners();
  }

  Future<void> loadFolder(String dir) async {
    manualMax = null;
    imageDir = dir;
    _setSources(await ops.listFolder(dir));
    _applySort();
    _reindex();
  }

  /// 多选 / 拖入的一批图：顺序即选择顺序，默认按顺序编号
  void loadPicked(List<PickedImage> picked) {
    if (picked.isEmpty) return;
    manualMax = null;
    imageDir = null;
    numberRule = NumberRule.sequential;
    final replaced = sourcePaths.isNotEmpty;
    _setSources(picked);
    _reindex();
    if (replaced) unawaited(sweepTemp()); // 换掉的那批图在临时目录里的副本不再需要
  }

  /// [append] 为 true 时加到现有图片后面，已有编号不变
  Future<void> pickImages({bool append = false}) async {
    _beginImport(isMobile ? '正在从相册读取，大图较多时需要几秒' : '正在读取…');
    try {
      final picked = await ops.pickImages(onProgress: _importProgress);
      _importNote('正在整理 ${picked.length} 张…');
      append ? appendPicked(picked) : loadPicked(picked);
    } finally {
      _endImport();
    }
  }

  /// 外部（应用内相册）已选好文件时调用
  Future<void> importPicked(List<PickedImage> picked, {bool append = false}) async {
    _beginImport('正在整理 ${picked.length} 张…');
    try {
      await Future<void>.delayed(const Duration(milliseconds: 16)); // 让进度先画出来
      append ? appendPicked(picked) : loadPicked(picked);
    } finally {
      _endImport();
    }
  }

  /// 追加到末尾：已有图片的顺序和编号不变，重复的（同一文件）跳过。返回实际新增张数
  int appendPicked(List<PickedImage> picked) {
    if (picked.isEmpty) return 0;
    if (images == null) {
      loadPicked(picked);
      return picked.length;
    }
    final have = sourcePaths.toSet();
    var added = 0;
    for (final f in picked) {
      if (!have.add(f.id)) continue;
      sourcePaths.add(f.id);
      _names[f.id] = f.name;
      if (f.mtime != null) _mtimes[f.id] = f.mtime!;
      if (f.ref != null) _refs[f.id] = f.ref!;
      added++;
    }
    if (added > 0) _reindex();
    return added;
  }

  /// 移除一张图。按顺序编号时，后面的编号会依次前移
  void removeImage(String id) {
    if (!sourcePaths.contains(id)) return;
    // 按顺序编号时，移除主图会连同它的赠图一起移除
    var ids = [id];
    if (numberRule == NumberRule.sequential) {
      final g = _groups().firstWhere((g) => g.first == id, orElse: () => [id]);
      ids = g;
    }
    for (final x in ids) {
      sourcePaths.remove(x);
      bonusIds.remove(x);
      _names.remove(x);
      _mtimes.remove(x);
      _refs.remove(x);
      missing.remove(x);
    }
    _reindex();
  }

  void _beginImport(String note) {
    importing = true;
    importDone = 0;
    importTotal = 0;
    importNote = note;
    notifyListeners();
  }

  DateTime _lastProgressNotify = DateTime.fromMillisecondsSinceEpoch(0);

  /// 节流：最多每 80ms 通知一次，避免大批量时反复重建页面
  void _importProgress(int done, int total) {
    importDone = done;
    importTotal = total;
    importNote = '正在读取 $done / $total';
    final now = DateTime.now();
    if (done == total || now.difference(_lastProgressNotify).inMilliseconds > 80) {
      _lastProgressNotify = now;
      notifyListeners();
    }
  }

  void _importNote(String n) {
    importNote = n;
    notifyListeners();
  }

  void _endImport() {
    importing = false;
    notifyListeners();
  }

  Future<void> pickFolder() async {
    final dir = await ops.pickFolder();
    if (dir != null) await loadFolder(dir);
  }

  Future<void> handleDrop(List<XFile> files) async {
    _beginImport('正在读取拖入的文件…');
    try {
      final r = await ops.fromDrop(files, onProgress: _importProgress);
      if (missing.isNotEmpty) {
        // 有图读不到时，拖进来的是"把它们接回来"，不是换图或追加
        relink(r.folder != null ? await ops.listFolder(r.folder!) : r.images);
      } else if (r.folder != null) {
        await loadFolder(r.folder!);
      } else if (images != null) {
        appendPicked(r.images); // 已经有图时，再拖进来的是追加
      } else {
        loadPicked(r.images);
      }
    } finally {
      _endImport();
    }
  }

  void _setSources(List<PickedImage> files) {
    _batchGen++;
    bonusIds.clear();
    dupAsBonus = false;
    sourcePaths = [for (final f in files) f.id];
    _mtimes.clear();
    _names.clear();
    _refs.clear();
    missing.clear();
    for (final f in files) {
      _names[f.id] = f.name;
      if (f.mtime != null) _mtimes[f.id] = f.mtime!;
      if (f.ref != null) _refs[f.id] = f.ref!;
    }
  }

  String nameOf(String id) => _names[id] ?? p.basename(id);

  void _applySort() {
    switch (sortMode) {
      case SortMode.name:
        sourcePaths.sort((a, b) => _naturalCompare(nameOf(a), nameOf(b)));
      case SortMode.mtime:
        sourcePaths.sort((a, b) {
          final c = (_mtimes[a] ?? DateTime(0)).compareTo(_mtimes[b] ?? DateTime(0));
          return c != 0 ? c : _naturalCompare(nameOf(a), nameOf(b));
        });
    }
  }

  /// 按顺序编号时：把 sourcePaths 切成 [主图, 赠图…] 的组
  List<List<String>> _groups() {
    final groups = <List<String>>[];
    for (final id in sourcePaths) {
      if (bonusIds.contains(id) && groups.isNotEmpty) {
        groups.last.add(id);
      } else {
        bonusIds.remove(id); // 排在最前的不可能是赠图
        groups.add([id]);
      }
    }
    return groups;
  }

  void _reindex() {
    bonuses = {};
    if (sourcePaths.isEmpty) {
      images = null;
    } else if (numberRule == NumberRule.sequential) {
      final groups = _groups();
      final ix = ImageIndexer(rule: numberRule).index([for (final g in groups) g.first], nameOf: nameOf);
      final numberOf = {for (final e in ix.byNumber.entries) e.value: e.key};
      for (final g in groups) {
        final n = numberOf[g.first];
        if (n != null && g.length > 1) bonuses[n] = g.sublist(1);
      }
      images = ix;
    } else {
      var ix = ImageIndexer(rule: numberRule).index(sourcePaths, nameOf: nameOf);
      if (dupAsBonus && ix.duplicates.isNotEmpty) {
        final skip = <String>{};
        ix.duplicates.forEach((n, paths) {
          // 主图 = 文件名最短的那张（05.png 优先于 05-2.png、05赠.png），其余按名字排
          final sorted = [...paths]..sort((a, b) {
              final c = nameOf(a).length.compareTo(nameOf(b).length);
              return c != 0 ? c : _naturalCompare(nameOf(a), nameOf(b));
            });
          bonuses[n] = sorted.sublist(1);
          skip.addAll(sorted.sublist(1));
        });
        ix = ImageIndexer(rule: numberRule).index([for (final id in sourcePaths) if (!skip.contains(id)) id], nameOf: nameOf);
      }
      images = ix;
    }
    _invalidate();
    _reparse();
    notifyListeners();
  }

  void setNumberRule(NumberRule r) {
    numberRule = r;
    _reindex();
  }

  void setSortMode(SortMode m) {
    sortMode = m;
    bonusIds.clear(); // 重新排序后"前一张"变了，手动标的赠图作废
    _applySort();
    _reindex();
  }

  /// 标记 / 取消赠图（按顺序编号时）：赠图归属于它前面最近的一张主图
  void setBonus(String id, bool bonus) {
    if (bonus) {
      if (sourcePaths.indexOf(id) <= 0) return;
      bonusIds.add(id);
    } else {
      bonusIds.remove(id);
    }
    _reindex();
  }

  void setDupAsBonus(bool v) {
    dupAsBonus = v;
    _reindex();
  }

  /// 把主图（连同它的赠图）移到第 [mainIndex] 个主图的位置（0 起）
  void moveMainTo(String id, int mainIndex) {
    final groups = _groups();
    final gi = groups.indexWhere((g) => g.first == id);
    if (gi < 0) return;
    final g = groups.removeAt(gi);
    groups.insert(mainIndex.clamp(0, groups.length), g);
    sourcePaths = [for (final x in groups) ...x];
    _reindex();
  }

  /// 把 [id] 拖到 [targetId] 上：主图带着赠图占到目标的位置；赠图则改挂到目标那一组
  void moveImageOnto(String id, String targetId) {
    final groups = _groups();
    final gi = groups.indexWhere((g) => g.contains(id));
    final ti = groups.indexWhere((g) => g.contains(targetId));
    if (gi < 0 || ti < 0 || gi == ti) return;
    if (groups[gi].first == id) {
      final g = groups.removeAt(gi);
      groups.insert(ti.clamp(0, groups.length), g);
    } else {
      groups[gi].remove(id);
      groups[ti].add(id);
    }
    sourcePaths = [for (final x in groups) ...x];
    _reindex();
  }

  /// 把 [id] 移到 [toIndex]（按顺序编号时用）
  void moveImage(String id, int toIndex) {
    if (sourcePaths.isEmpty || !sourcePaths.contains(id)) return;
    moveImageOnto(id, sourcePaths[toIndex.clamp(0, sourcePaths.length - 1)]);
  }

  // ---- 聊天 ----
  void setChatText(String t) => chatText = t;

  void parseChat() {
    messages = ChatImporter().import(chatText);
    anchorOrder = 0;
    approvedOrders.clear();
    ignoredOrders.clear();
    manualOverrides.clear();
    excluded.clear();
    personLimits.clear();
    _parseStartTime();
    _reparse();
    notifyListeners();
  }

  void _reparse() {
    if (messages.isEmpty || maxNumber == 0) {
      parsed = [];
      allocation = null;
      return;
    }
    parsed = messages.map(NumberParser(maxNumber).parse).toList();
    recompute();
  }

  void _invalidate() {
    allocation = null;
    exportSummary = null;
    exportError = null;
    zipDone = false;
    leftoverSaved = 0;
    saved.clear();
  }

  /// 本轮聊天与规则清空（图片、锁定的号不动）
  void _resetRoundInputs() {
    chatText = '';
    messages = [];
    parsed = [];
    anchorOrder = 0;
    startTimeText = '';
    startTime = null;
    personLimits.clear();
    excluded.clear();
    manualOverrides.clear();
    approvedOrders.clear();
    ignoredOrders.clear();
    _invalidate();
  }

  /// 开下一轮：锁定本轮已分出去的号，清空聊天，回到第 02 步
  void startNextRound() {
    final a = allocation;
    if (a == null) return;
    _history.add(_RoundSnapshot.capture(this));
    // 本轮显示为自留的号，下一轮继续自留（旧存档里它可能只记在手动改动里）
    reserved = {...reserved, ...a.reservedNumbers};
    a.owner.forEach((n, who) {
      if (who != null && who != Allocation.reservedOwner && !locked.containsKey(n)) locked[n] = (who, round);
    });
    round++;
    _resetRoundInputs();
    stage = Stage.chat;
    notifyListeners();
  }

  /// 取消本轮，回到上一轮开轮前的状态
  void cancelRound() {
    if (_history.isEmpty) return;
    _history.removeLast().restore(this);
    recompute();
  }

  /// 新批次：全部清空
  void newBatch() {
    manualMax = null;
    imageDir = null;
    sourcePaths = [];
    bonusIds.clear();
    dupAsBonus = false;
    bonuses = {};
    images = null;
    numberRule = NumberRule.firstNumber;
    reserved = {};
    authorName = null;
    defaultLimit = null;
    round = 1;
    locked.clear();
    _history.clear();
    outputDir = null;
    _names.clear();
    _mtimes.clear();
    _refs.clear();
    missing.clear();
    _batchGen++;
    reconnectPartial = false;
    restoredFrom = null;
    restoreDiff = [];
    _resetRoundInputs();
    _fillFromRemembered(); // 每人限量、开始时间这些沿用上次的
    stage = Stage.images;
    notifyListeners();
    unawaited(sweepTemp()); // 上一批留在临时目录里的原图副本
  }

  // ---- 断点恢复：把图片接回来 ----
  /// 逐张确认图片还读得到，读不到的记进 [missing]
  void checkImages() {
    missing
      ..clear()
      ..addAll([for (final id in sourcePaths) if (!ops.canRead(id)) id]);
  }

  /// 读不到图的编号，从小到大
  List<int> get missingNumbers {
    final idx = images;
    if (idx == null || missing.isEmpty) return const [];
    return [for (final e in idx.byNumber.entries) if (missing.contains(e.value)) e.key]..sort();
  }

  /// 这些编号里有几张图（含赠图）读不到
  int missingIn(Iterable<int> numbers) {
    final idx = images;
    if (idx == null || missing.isEmpty) return 0;
    var n = 0;
    for (final x in numbers) {
      if (missing.contains(idx.byNumber[x])) n++;
      for (final b in bonuses[x] ?? const <String>[]) {
        if (missing.contains(b)) n++;
      }
    }
    return n;
  }

  /// 读不到的图里，还能按相册身份再找一次的有几张
  int get missingRetryable => isMobile ? missing.where((id) => _refs[id] != null).length : 0;

  /// 恢复之后调用：确认图片都在；手机上不在的按相册身份重新取一份。
  ///
  /// 本机上的原图一张不到一秒；慢的只有原图在 iCloud 里、网络又不好的
  /// 时候。所以不按"每张最多等多久"算，而是看有没有动静：只要还有图在
  /// 回来就继续，连续 [stall] 没有任何一张回来就停——最坏也只多等这一段。
  /// 用户也可以随时 [skipReconnect]。没取回来的留在 [missing] 里，编号
  /// 不动，之后还能再调一次接着找。
  Future<void> reconnectImages({Duration stall = const Duration(seconds: 8), int workers = 3}) async {
    if (reconnecting) return;
    checkImages();
    reconnectPartial = false;
    final todo = isMobile
        ? [for (final id in sourcePaths) if (missing.contains(id) && _refs[id] != null) (id, _refs[id]!)]
        : const <(String, String)>[];
    if (todo.isEmpty) {
      notifyListeners();
      return;
    }
    final gen = _batchGen;
    final skip = _skip = Completer<void>();
    final resolve = resolveRefOverride ?? ops.resolveRef;
    reconnecting = true;
    reconnectDone = 0;
    reconnectTotal = todo.length;
    notifyListeners();

    final moved = <String, String>{};
    var live = true; // 跳过 / 结束之后才回来的结果不再理会
    var next = 0;
    Timer? quiet;
    void heard() {
      quiet?.cancel();
      quiet = Timer(stall, () {
        if (!skip.isCompleted) skip.complete();
      });
    }

    heard();
    Future<void> worker() async {
      while (live && next < todo.length) {
        final (id, ref) = todo[next++];
        try {
          final path = await resolve(ref);
          if (!live) return;
          if (path != null && ops.canRead(path)) moved[id] = path;
        } catch (_) {
          // 这张取不回来（相册里删了、没权限）：留在 missing 里
        }
        if (!live) return;
        heard();
        reconnectDone++;
        final now = DateTime.now();
        if (now.difference(_lastProgressNotify).inMilliseconds > 80) {
          _lastProgressNotify = now;
          notifyListeners();
        }
      }
    }

    try {
      await Future.any([
        Future.wait([for (var i = 0; i < workers; i++) worker()]),
        skip.future,
      ]);
    } finally {
      live = false;
      quiet?.cancel();
      _skip = null;
      reconnecting = false;
      if (gen == _batchGen) {
        reconnectPartial = skip.isCompleted; // 用户跳过，或太久没动静
        _rehome(moved);
      }
      notifyListeners();
    }
  }

  /// 不等了：已经取回来的留下，剩下的先空着
  void skipReconnect() {
    final c = _skip;
    if (c != null && !c.isCompleted) c.complete();
  }

  /// 手机：相册里确实没有了的图，重新选几张补上。选中的图按编号从小到大
  /// 依次填进空位（选的正好是原来那张时原位接回）。返回补上的张数。
  int fillMissing(List<PickedImage> picked) {
    if (missing.isEmpty || picked.isEmpty) return 0;
    final idx = images;
    final moved = <String, String>{};
    final have = sourcePaths.toSet();
    final fresh = <PickedImage>[];
    for (final f in picked) {
      if (!ops.canRead(f.id)) continue;
      if (missing.contains(f.id)) {
        moved[f.id] = f.id;
      } else if (have.add(f.id)) {
        fresh.add(f);
      }
    }
    final numbered = [for (final n in missingNumbers) idx!.byNumber[n]!];
    final holes = [
      for (final id in numbered) if (!moved.containsKey(id)) id,
      for (final id in sourcePaths) if (missing.contains(id) && !numbered.contains(id) && !moved.containsKey(id)) id,
    ];
    final filled = <PickedImage>[];
    for (var i = 0; i < holes.length && i < fresh.length; i++) {
      moved[holes[i]] = fresh[i].id;
      filled.add(fresh[i]);
    }
    _rehome(moved);
    for (final f in filled) {
      f.ref != null ? _refs[f.id] = f.ref! : _refs.remove(f.id);
      f.mtime != null ? _mtimes[f.id] = f.mtime! : _mtimes.remove(f.id);
    }
    if (missing.isEmpty) reconnectPartial = false;
    notifyListeners();
    return moved.length;
  }

  /// 桌面：用重新选的一批文件把读不到的图接回来。先认同一路径，再认同名
  /// （同名多张时取修改时间相同的）。返回接回的张数。
  int relink(List<PickedImage> picked) {
    if (missing.isEmpty || picked.isEmpty) return 0;
    final byId = {for (final f in picked) f.id: f};
    final byName = <String, List<PickedImage>>{};
    for (final f in picked) {
      byName.putIfAbsent(f.name, () => []).add(f);
    }
    final taken = <String>{...sourcePaths.where((id) => !missing.contains(id))};
    final moved = <String, String>{};
    for (final id in sourcePaths) {
      if (!missing.contains(id)) continue;
      PickedImage? hit = byId[id];
      if (hit == null) {
        final same = [for (final f in byName[nameOf(id)] ?? const <PickedImage>[]) if (!taken.contains(f.id)) f];
        if (same.length == 1) {
          hit = same.first;
        } else if (same.length > 1) {
          final t = _mtimes[id];
          hit = same.firstWhere((f) => t != null && f.mtime == t, orElse: () => same.first);
        }
      }
      if (hit == null || !ops.canRead(hit.id)) continue;
      taken.add(hit.id);
      moved[id] = hit.id;
    }
    _rehome(moved);
    notifyListeners();
    return moved.length;
  }

  Future<int> relinkFolder() async {
    final dir = await ops.pickFolder();
    if (dir == null) return 0;
    final n = relink(await ops.listFolder(dir));
    if (n > 0 && imageDir != null) imageDir = dir;
    return n;
  }

  Future<int> relinkFiles() async => relink(await ops.pickImages());

  /// 图片换了位置（[moved]：旧 id -> 新 id）：编号、归属、已保存的标记都不变
  void _rehome(Map<String, String> moved) {
    moved.removeWhere((old, _) => !sourcePaths.contains(old)); // 期间被移除的图不再管
    if (moved.isEmpty) return;
    missing.removeAll(moved.keys);
    final changed = {for (final e in moved.entries) if (e.key != e.value) e.key: e.value};
    if (changed.isEmpty) return;
    String at(String id) => changed[id] ?? id;
    void rekey<T>(Map<String, T> m) {
      for (final e in changed.entries) {
        final v = m.remove(e.key);
        if (v != null) m[e.value] = v;
      }
    }

    // 编号可能是从文件名里认出来的：新位置沿用原来的名字，编号才不会变
    for (final old in changed.keys) {
      _names[old] ??= p.basename(old);
    }
    sourcePaths = [for (final id in sourcePaths) at(id)];
    final b = {for (final id in bonusIds) at(id)};
    bonusIds
      ..clear()
      ..addAll(b);
    rekey(_names);
    rekey(_mtimes);
    rekey(_refs);
    // 文件名没变，重排出来的编号和原来一样；只有这些标记会被 _reindex 清掉
    final keepSaved = {...saved};
    final keepLeft = leftoverSaved;
    final keepSummary = exportSummary;
    final keepStage = stage;
    _reindex();
    saved.addAll(keepSaved);
    leftoverSaved = keepLeft;
    exportSummary = keepSummary;
    stage = keepStage;
  }

  /// 清掉手机临时目录里不属于当前这一批的图片副本（相册导出的原图、
  /// 存相册前改名用的副本）。桌面不做任何事。
  Future<void> sweepTemp() async {
    if (!isMobile || pending != null) return;
    try {
      final n = await ops.sweepTemp({...sourcePaths});
      if (n > 0) {
        freedBytes += n;
        notifyListeners();
      }
    } catch (_) {
      // 清不掉不影响使用
    }
  }

  /// 接受一份刚读到的存档：新的直接恢复，放久了的先挂起等用户决定。
  /// 返回是否已恢复。存档读不懂时返回 false，状态不变。
  bool offerSession(Map<String, dynamic> j, {DateTime? now, Duration fresh = const Duration(hours: 24), bool ask = false}) {
    final at = sessionSavedAt(j);
    final age = at == null ? null : (now ?? DateTime.now()).difference(at);
    // ask：上一次恢复这份存档之后没有正常用起来，这次不自动恢复，先问
    if (ask || (age != null && age > fresh)) {
      pending = PendingSession(j, at ?? now ?? DateTime.now(), shaky: ask);
      notifyListeners();
      return false;
    }
    try {
      restoreSession(j);
    } catch (_) {
      return false;
    }
    _afterRestore();
    restoredFrom = at ?? now ?? DateTime.now();
    return true;
  }

  void _afterRestore() {
    _seedRemembered();
    // macOS 沙盒：重开后只有重新选过的文件夹才写得进去。输出目录若不在
    // 图片文件夹里面，留着也写不了，清掉让用户重选。
    final out = outputDir;
    if (ops.sandboxed && out != null && !(imageDir != null && p.isWithin(imageDir!, out))) {
      outputDir = null;
    }
  }

  /// 用户选了"继续上一批"
  bool resumePending() {
    final pd = pending;
    if (pd == null) return false;
    pending = null;
    try {
      restoreSession(pd.json);
    } catch (_) {
      notifyListeners();
      return false;
    }
    _afterRestore();
    return true;
  }

  /// 用户选了"开新批次"：丢掉存档（状态本来就是空的）
  void discardPending() {
    if (pending == null) return;
    pending = null;
    notifyListeners();
    unawaited(sweepTemp());
  }

  void dismissRestoreNotice() {
    restoredFrom = null;
    notifyListeners();
  }

  void dismissRestoreDiff() {
    restoreDiff = [];
    notifyListeners();
  }

  void dismissFreed() {
    freedBytes = 0;
    notifyListeners();
  }

  String get nextRoundMessage => allocation == null ? '' : Report.nextRoundMessage(round + 1, allocation!.unclaimed);

  // ---- 规则 ----
  void setAnchor(int order) {
    anchorOrder = anchorOrder == order ? 0 : order;
    recompute();
  }

  void setDefaultLimit(int? v) {
    defaultLimit = v;
    _remember('limit', v);
    recompute();
  }

  void setPersonLimit(String name, int? v) {
    if (v == null) {
      personLimits.remove(name);
    } else {
      personLimits[name] = v;
    }
    recompute();
  }

  void setReservedText(String t) {
    reserved = NumberParser(maxNumber == 0 ? 9999 : maxNumber).parse(RawMessage(sender: '', time: null, order: 0, text: t)).claims.toSet();
    recompute();
  }

  static final _hhmm = RegExp(r'^\s*(\d{1,2})[:：](\d{2})\s*$');
  static final _full = RegExp(r'^\s*(\d{4})[/\-.](\d{1,2})[/\-.](\d{1,2})\s+(\d{1,2})[:：](\d{2})\s*$');

  /// "22:00" → 以第一条带时间的消息的日期为准；也接受 "2026/08/30 22:00"
  void setStartTimeText(String t) {
    startTimeText = t;
    // 只记"几点"：清空就是不要了；打到一半、或带日期的（只对这一批有意义）不动
    final hm = t.trim();
    if (hm.isEmpty || _hhmm.hasMatch(hm)) _remember('start', hm.isEmpty ? null : hm);
    _parseStartTime();
    recompute();
  }

  void _parseStartTime() {
    final t = startTimeText;
    final full = _full.firstMatch(t);
    if (full != null) {
      startTime = DateTime(int.parse(full[1]!), int.parse(full[2]!), int.parse(full[3]!), int.parse(full[4]!), int.parse(full[5]!));
      return;
    }
    final hm = _hhmm.firstMatch(t);
    if (hm != null) {
      DateTime? base;
      for (final m in messages) {
        if (m.time != null) {
          base = m.time;
          break;
        }
      }
      base ??= DateTime.now();
      startTime = DateTime(base.year, base.month, base.day, int.parse(hm[1]!), int.parse(hm[2]!));
      return;
    }
    startTime = null;
  }

  void setAuthor(String? name) {
    authorName = name;
    _remember('author', name);
    recompute();
  }

  void toggleExcluded(String name) {
    if (!excluded.remove(name)) excluded.add(name);
    recompute();
  }

  void approve(int order) {
    approvedOrders.add(order);
    ignoredOrders.remove(order);
    recompute();
  }

  void ignore(int order) {
    ignoredOrders.add(order);
    approvedOrders.remove(order);
    recompute();
  }

  /// 结果页点编号改归属。"设为自留"记进 [reserved]（和"作者自留"输入框是
  /// 同一份）：手动改动只管本轮，开下一轮、重新解析聊天都会清掉，自留不能
  /// 跟着没了。
  void override(int n, String? target, {bool clear = false}) {
    if (clear) {
      manualOverrides.remove(n);
    } else if (target == Allocation.reservedOwner) {
      reserved = {...reserved, n};
      manualOverrides.remove(n);
    } else {
      // 自留的号改给别人 / 放出来：不再算自留
      if (reserved.contains(n)) reserved = {...reserved}..remove(n);
      manualOverrides[n] = target;
    }
    recompute();
  }

  void recompute() {
    allocation = (parsed.isEmpty || maxNumber == 0) ? null : Allocator().allocate(parsed, rules);
    exportSummary = null;
    exportError = null;
    zipDone = false;
    leftoverSaved = 0;
    notifyListeners();
  }

  // ---- 输出 ----
  void ensureOutputDir() {
    outputDir ??= ops.defaultOutputDir(imageDir);
  }

  Future<void> pickOutputDir() async {
    final d = await ops.pickFolder();
    if (d != null) {
      outputDir = d;
      notifyListeners();
    }
  }

  void setRename(bool v) {
    renameToNumber = v;
    _remember('rename', v);
    notifyListeners();
  }

  void setAlbumPerPerson(bool v) {
    albumPerPerson = v;
    _remember('albumPerPerson', v);
    notifyListeners();
  }

  /// 桌面：复制到子文件夹
  Future<void> runExport() async {
    if (allocation == null || images == null || outputDir == null) return;
    exporting = true;
    exportSummary = null;
    exportError = null;
    exportDone = 0;
    exportTotal = 0;
    notifyListeners();
    try {
      exportSummary = await ops.exportFolders(
        allocation: allocation!,
        images: images!,
        outputDir: outputDir!,
        rename: renameToNumber,
        bonuses: bonuses,
        onProgress: (d, t) {
          exportDone = d;
          exportTotal = t;
          notifyListeners();
        },
      );
    } catch (e) {
      exportError = e.toString();
    } finally {
      exporting = false;
      notifyListeners();
    }
  }

  /// 网页：打 ZIP 下载
  Future<void> runZip() async {
    if (allocation == null || images == null) return;
    exporting = true;
    exportError = null;
    zipDone = false;
    notifyListeners();
    try {
      final stamp = DateTime.now();
      String two(int n) => n.toString().padLeft(2, '0');
      await ops.downloadZip(
        allocation: allocation!,
        images: images!,
        rename: renameToNumber,
        bonuses: bonuses,
        zipName: '分发_${stamp.year}${two(stamp.month)}${two(stamp.day)}_${two(stamp.hour)}${two(stamp.minute)}.zip',
      );
      zipDone = true;
    } catch (e) {
      exportError = e.toString();
    } finally {
      exporting = false;
      notifyListeners();
    }
  }

  /// 手机：保存某人的原图到相册
  /// 手机：剩图统一存进这个相册，App 被系统回收后也还在
  static const leftoverAlbum = 'SENDIT 剩图';
  /// 本次结果已存入剩图相册的张数（0 = 还没存）
  int leftoverSaved = 0;

  Future<int> saveLeftoversToPhotos() async {
    final a = allocation;
    if (a == null || images == null) return 0;
    final n = await ops.saveNumbersToPhotos(a.unclaimed, images!, album: leftoverAlbum, rename: renameToNumber, bonuses: bonuses);
    leftoverSaved = n;
    notifyListeners();
    return n;
  }

  Future<int> saveToPhotos(PersonResult person) async {
    final n = await ops.saveToPhotos(person, images!, album: albumPerPerson ? person.name : null, rename: renameToNumber, bonuses: bonuses);
    saved.add(person.name);
    notifyListeners();
    return n;
  }

  Future<void> revealOutput() async {
    if (exportSummary != null) await ops.revealFolder(exportSummary!.outputDir);
  }

  String get announcement => allocation == null ? '' : Report.announcement(allocation!, round: round);

  /// "张三：1, 3, 5"
  String personLine(PersonResult p) => '${p.name}：${Report.compress(p.got)}';
}

/// 自然排序：img2 < img10
int _naturalCompare(String a, String b) {
  final re = RegExp(r'(\d+)|(\D+)');
  final xa = re.allMatches(a).map((m) => m[0]!).toList();
  final xb = re.allMatches(b).map((m) => m[0]!).toList();
  for (var i = 0; i < xa.length && i < xb.length; i++) {
    final na = int.tryParse(xa[i]), nb = int.tryParse(xb[i]);
    final c = (na != null && nb != null) ? na.compareTo(nb) : xa[i].compareTo(xb[i]);
    if (c != 0) return c;
  }
  return xa.length.compareTo(xb.length);
}

/// 开轮前的快照，用于"取消本轮"
class _RoundSnapshot {
  final int round;
  final Map<int, (String, int)> locked;
  final String chatText;
  final List<RawMessage> messages;
  final int? defaultLimit;
  final Map<String, int> personLimits;
  final Set<String> excluded;
  final Map<int, String?> manualOverrides;
  final int anchorOrder;
  final String startTimeText;
  final Set<int> approvedOrders;
  final Set<int> ignoredOrders;

  _RoundSnapshot.raw({
    required this.round,
    required this.locked,
    required this.chatText,
    required this.messages,
    required this.defaultLimit,
    required this.personLimits,
    required this.excluded,
    required this.manualOverrides,
    required this.anchorOrder,
    required this.startTimeText,
    required this.approvedOrders,
    required this.ignoredOrders,
  });

  Map<String, dynamic> toJson() => _roundJson(
        round: round,
        locked: locked,
        chatText: chatText,
        messages: messages,
        defaultLimit: defaultLimit,
        personLimits: personLimits,
        excluded: excluded,
        manualOverrides: manualOverrides,
        anchorOrder: anchorOrder,
        startTimeText: startTimeText,
        approvedOrders: approvedOrders,
        ignoredOrders: ignoredOrders,
      );

  _RoundSnapshot.capture(AppState s)
      : round = s.round,
        locked = Map.of(s.locked),
        chatText = s.chatText,
        messages = List.of(s.messages),
        defaultLimit = s.defaultLimit,
        personLimits = Map.of(s.personLimits),
        excluded = Set.of(s.excluded),
        manualOverrides = Map.of(s.manualOverrides),
        anchorOrder = s.anchorOrder,
        startTimeText = s.startTimeText,
        approvedOrders = Set.of(s.approvedOrders),
        ignoredOrders = Set.of(s.ignoredOrders);

  void restore(AppState s) {
    s.round = round;
    s.locked
      ..clear()
      ..addAll(locked);
    s.chatText = chatText;
    s.messages = List.of(messages);
    s.defaultLimit = defaultLimit;
    s.personLimits
      ..clear()
      ..addAll(personLimits);
    s.excluded
      ..clear()
      ..addAll(excluded);
    s.manualOverrides
      ..clear()
      ..addAll(manualOverrides);
    s.anchorOrder = anchorOrder;
    s.startTimeText = startTimeText;
    s.approvedOrders
      ..clear()
      ..addAll(approvedOrders);
    s.ignoredOrders
      ..clear()
      ..addAll(ignoredOrders);
    s._parseStartTime();
    s.parsed = s.messages.isEmpty || s.maxNumber == 0 ? [] : s.messages.map(NumberParser(s.maxNumber).parse).toList();
  }
}
