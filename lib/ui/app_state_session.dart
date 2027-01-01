part of 'app_state.dart';

/// 断点恢复：把一批的全部**输入**存成一份 JSON，重开时读回来。
///
/// 手机上发图要在微信和 SENDIT 之间来回切，系统一杀后台，图片、聊天、
/// 手动改过的归属、第几轮就全没了。这里只存输入；归属本身每次都由
/// [Allocator] 全量重算，所以不存结果，只顺带存一份"几号归谁"
/// （`owners`），恢复后拿来对照——两次算出来不一样（比如中途更新了
/// App、规则变了）必须让用户知道，因为上一次的结果可能已经发到群里了。
///
/// 格式里没有任何图片内容，只有图片的位置（桌面是路径；手机另带相册
/// 身份，见 [PickedImage.ref]）。
const sessionVersion = 1;

/// 放了很久的存档：不直接恢复，先问一句。
class PendingSession {
  final Map<String, dynamic> json;
  final DateTime savedAt;
  /// 上一次恢复它之后 App 没有正常用起来（闪退、马上被关掉）
  final bool shaky;
  const PendingSession(this.json, this.savedAt, {this.shaky = false});

  int get imageCount => ((json['images'] as Map?)?['items'] as List?)?.length ?? 0;
  int get manualMax => ((json['images'] as Map?)?['manualMax'] as int?) ?? 0;
  int get round => ((json['now'] as Map?)?['round'] as int?) ?? 1;
  int get messageCount => ((json['now'] as Map?)?['messages'] as List?)?.length ?? 0;

  /// "132 张图 · 86 条聊天 · 第 2 轮"
  String get summary => [
        if (imageCount > 0) '$imageCount 张图' else if (manualMax > 0) '编号 1–$manualMax',
        if (messageCount > 0) '$messageCount 条聊天',
        if (round > 1) '第 $round 轮',
      ].join(' · ');
}

/// 存档时间（读不出来时为 null）
DateTime? sessionSavedAt(Map<String, dynamic> j) {
  final t = j['savedAt'];
  return t is int ? DateTime.fromMillisecondsSinceEpoch(t) : null;
}

Map<String, dynamic> _rawMessageJson(RawMessage m) => {
      's': m.sender,
      if (m.time != null) 't': m.time!.millisecondsSinceEpoch,
      'o': m.order,
      'x': m.text,
    };

RawMessage _rawMessageOf(Map<String, dynamic> j) => RawMessage(
      sender: j['s'] as String,
      time: j['t'] == null ? null : DateTime.fromMillisecondsSinceEpoch(j['t'] as int),
      order: j['o'] as int,
      text: j['x'] as String,
    );

Map<String, dynamic> _asMap(Object? v) => Map<String, dynamic>.from(v as Map);
List<int> _sortedInts(Iterable<int> v) => v.toList()..sort();
List<String> _sortedStrings(Iterable<String> v) => v.toList()..sort();

/// 一轮的聊天与规则：当前轮和"取消本轮"用的历史快照共用这一份格式。
Map<String, dynamic> _roundJson({
  required int round,
  required Map<int, (String, int)> locked,
  required String chatText,
  required List<RawMessage> messages,
  required int? defaultLimit,
  required Map<String, int> personLimits,
  required Set<String> excluded,
  required Map<int, String?> manualOverrides,
  required int anchorOrder,
  required String startTimeText,
  required Set<int> approvedOrders,
  required Set<int> ignoredOrders,
}) =>
    {
      'round': round,
      'locked': [
        for (final n in _sortedInts(locked.keys)) [n, locked[n]!.$1, locked[n]!.$2],
      ],
      'text': chatText,
      'messages': [for (final m in messages) _rawMessageJson(m)],
      'defaultLimit': ?defaultLimit,
      'personLimits': {for (final k in _sortedStrings(personLimits.keys)) k: personLimits[k]},
      'excluded': _sortedStrings(excluded),
      'overrides': [
        for (final n in _sortedInts(manualOverrides.keys)) [n, manualOverrides[n]],
      ],
      'anchor': anchorOrder,
      'start': startTimeText,
      'approved': _sortedInts(approvedOrders),
      'ignored': _sortedInts(ignoredOrders),
    };

_RoundSnapshot _roundOf(Map<String, dynamic> j) => _RoundSnapshot.raw(
      round: j['round'] as int,
      locked: {
        for (final e in j['locked'] as List) (e as List)[0] as int: (e[1] as String, e[2] as int),
      },
      chatText: j['text'] as String,
      messages: [for (final m in j['messages'] as List) _rawMessageOf(_asMap(m))],
      defaultLimit: j['defaultLimit'] as int?,
      personLimits: {
        for (final e in _asMap(j['personLimits']).entries) e.key: e.value as int,
      },
      excluded: {for (final x in j['excluded'] as List) x as String},
      manualOverrides: {
        for (final e in j['overrides'] as List) (e as List)[0] as int: e[1] as String?,
      },
      anchorOrder: j['anchor'] as int,
      startTimeText: j['start'] as String,
      approvedOrders: {for (final x in j['approved'] as List) x as int},
      ignoredOrders: {for (final x in j['ignored'] as List) x as int},
    );

extension AppStateSession on AppState {
  /// 有没有值得存的东西（空白状态不留存档）
  bool get hasSession => sourcePaths.isNotEmpty || manualMax != null || chatText.trim().isNotEmpty;

  /// 当前这一批的全部输入。[savedAt] 不传则不写时间（用来比较内容有没有变）。
  Map<String, dynamic> sessionJson({DateTime? savedAt}) {
    final a = allocation;
    return {
      'v': sessionVersion,
      'app': 'sendit',
      if (savedAt != null) 'savedAt': savedAt.millisecondsSinceEpoch,
      'stage': stage.name,
      'images': {
        if (imageDir != null) 'dir': imageDir,
        if (manualMax != null) 'manualMax': manualMax,
        'rule': numberRule.name,
        'sort': sortMode.name,
        'dupAsBonus': dupAsBonus,
        'items': [
          for (final id in sourcePaths)
            {
              'id': id,
              if (_names[id] != null) 'name': _names[id],
              if (_mtimes[id] != null) 'mt': _mtimes[id]!.millisecondsSinceEpoch,
              if (_refs[id] != null) 'ref': _refs[id],
              if (bonusIds.contains(id)) 'bonus': true,
            },
        ],
      },
      'now': _roundJson(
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
      ),
      'history': [for (final h in _history) h.toJson()],
      'reserved': _sortedInts(reserved),
      if (authorName != null) 'author': authorName,
      'output': {
        if (outputDir != null) 'dir': outputDir,
        'rename': renameToNumber,
        'albumPerPerson': albumPerPerson,
        'saved': _sortedStrings(saved),
        'leftoverSaved': leftoverSaved,
        if (exportSummary != null)
          'summary': {
            'dir': exportSummary!.outputDir,
            'folders': exportSummary!.folders,
            'copied': exportSummary!.filesCopied,
          },
      },
      'collage': {'perPage': collagePerPage, 'perRow': collagePortraitsPerRow, 'watermark': collageWatermark},
      // 上一次算出的归属（第 n 号在下标 n-1），只用来在恢复后对照
      if (a != null) 'owners': [for (var n = 1; n <= a.maxNumber; n++) a.owner[n]],
    };
  }

  /// 读回一份存档。格式不对、或来自更新的版本时抛异常，且**不改动**当前状态
  /// （所有字段先读到局部变量里，全部读完才开始赋值）。
  void restoreSession(Map<String, dynamic> j) {
    final v = j['v'];
    if (v is! int || v < 1 || v > sessionVersion) {
      throw FormatException('不认识的存档版本：$v');
    }
    if (j['app'] != 'sendit') throw const FormatException('不是 SENDIT 的存档');

    // ---- 先全部读出来 ----
    final img = _asMap(j['images']);
    final items = [for (final e in img['items'] as List) _asMap(e)];
    final ids = [for (final e in items) e['id'] as String];
    final names = <String, String>{};
    final mtimes = <String, DateTime>{};
    final refs = <String, String>{};
    final bonus = <String>{};
    for (final e in items) {
      final id = e['id'] as String;
      if (e['name'] != null) names[id] = e['name'] as String;
      if (e['mt'] != null) mtimes[id] = DateTime.fromMillisecondsSinceEpoch(e['mt'] as int);
      if (e['ref'] != null) refs[id] = e['ref'] as String;
      if (e['bonus'] == true) bonus.add(id);
    }
    final rule = NumberRule.values.byName(img['rule'] as String);
    final sort = SortMode.values.byName(img['sort'] as String);
    final now = _roundOf(_asMap(j['now']));
    final history = [for (final h in j['history'] as List) _roundOf(_asMap(h))];
    final reservedNumbers = {for (final x in j['reserved'] as List) x as int};
    final out = _asMap(j['output']);
    final summary = out['summary'] == null ? null : _asMap(out['summary']);
    final collage = _asMap(j['collage']);
    final wantStage = Stage.values.byName(j['stage'] as String);
    final owners = (j['owners'] as List?)?.map((e) => e as String?).toList();
    final savedPeople = {for (final x in out['saved'] as List) x as String};
    final exported = summary == null
        ? null
        : ExportSummary(
            outputDir: summary['dir'] as String,
            folders: [for (final f in summary['folders'] as List) f as String],
            filesCopied: summary['copied'] as int,
          );

    // ---- 再赋值 ----
    manualMax = img['manualMax'] as int?;
    imageDir = img['dir'] as String?;
    numberRule = rule;
    sortMode = sort;
    dupAsBonus = img['dupAsBonus'] == true;
    sourcePaths = ids;
    _names
      ..clear()
      ..addAll(names);
    _mtimes
      ..clear()
      ..addAll(mtimes);
    _refs
      ..clear()
      ..addAll(refs);
    bonusIds
      ..clear()
      ..addAll(bonus);
    missing.clear();
    _batchGen++;
    reconnectPartial = false;

    reserved = reservedNumbers;
    authorName = j['author'] as String?;
    _history
      ..clear()
      ..addAll(history);
    now.restore(this); // 聊天、规则、轮次、已锁定的号

    outputDir = out['dir'] as String?;
    renameToNumber = out['rename'] != false;
    albumPerPerson = out['albumPerPerson'] == true;
    collagePerPage = (collage['perPage'] as int?) ?? collagePerPage;
    collagePortraitsPerRow = (collage['perRow'] as int?) ?? collagePortraitsPerRow;
    collageWatermark = collage['watermark'] != false;

    // 编号和归属按读回的输入重算一遍（会顺带清空"已保存"等标记，下面再填回）
    _reindex();
    saved
      ..clear()
      ..addAll(savedPeople);
    leftoverSaved = (out['leftoverSaved'] as int?) ?? 0;
    exportSummary = exported;

    // 停在原来那一步；那一步现在到不了，就退到能到的最后一步
    stage = !imagesReady
        ? Stage.images
        : (allocation == null && (wantStage == Stage.result || wantStage == Stage.export))
            ? Stage.chat
            : wantStage;

    // 和上一次的结果对照
    final a = allocation;
    restoreDiff = [
      if (owners != null)
        for (var n = 1; n <= owners.length; n++)
          if (owners[n - 1] != a?.owner[n]) n,
    ];
    epoch++;
    _notify();
  }
}
