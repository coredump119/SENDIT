import 'dart:async';

import 'package:flutter/material.dart';

import 'app_state.dart';
import 'pages/export_page.dart';
import 'pages/gallery_picker_page.dart';
import 'pages/import_page.dart';
import 'pages/result_page.dart';
import 'pages/setup_page.dart';
import 'scope.dart';
import 'theme.dart';
import 'widgets.dart';

List<(Stage, String, String)> _stepsFor(AppState s) => [
      (Stage.images, '01', s.textOnly ? '编号' : '图片'),
      (Stage.chat, '02', '聊天'),
      (Stage.result, '03', '归属'),
      (Stage.export, '04', s.textOnly ? '结果' : (AppState.isMobile ? '分发' : '拆分')),
    ];

bool _done(AppState s, Stage st) => switch (st) {
      Stage.images => s.imagesReady,
      Stage.chat => s.chatReady,
      Stage.result => s.resultReady,
      Stage.export => s.exportDone_,
    };

class Shell extends StatelessWidget {
  const Shell({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final page = switch (s.stage) {
      Stage.images => const SetupPage(),
      Stage.chat => const ImportPage(),
      Stage.result => const ResultPage(),
      Stage.export => const ExportPage(),
    };
    return LayoutBuilder(builder: (context, c) {
      final compact = c.maxWidth < 700;
      // 点空白处收起键盘（按钮和输入框自己会先吃掉点击，不受影响）
      // epoch：恢复上一批后整页重建，输入框才会带上恢复的内容
      final body = GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
        child: _ResumePrompt(s: s, child: KeyedSubtree(key: ValueKey(s.epoch), child: page)),
      );
      if (compact) {
        return Scaffold(
          resizeToAvoidBottomInset: true,
          body: _veiled(
            s,
            SafeArea(
              child: Column(
                children: [
                  _TopBar(s: s),
                  const HeaderRule(),
                  _SessionBar(s: s, padding: const EdgeInsets.fromLTRB(18, 10, 18, 0)),
                  Expanded(child: Padding(padding: const EdgeInsets.fromLTRB(18, 18, 18, 8), child: body)),
                  const HeaderRule(),
                  _Footer(s: s, compact: true),
                ],
              ),
            ),
          ),
        );
      }
      return Scaffold(
        body: _veiled(
          s,
          Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Rail(s: s),
              Container(width: 1, color: Tone.hair),
              Expanded(
                child: Column(
                  children: [
                    _SessionBar(s: s, padding: const EdgeInsets.fromLTRB(40, 18, 40, 0)),
                    Expanded(child: Padding(padding: const EdgeInsets.fromLTRB(40, 34, 40, 18), child: body)),
                    const HeaderRule(),
                    _Footer(s: s, compact: false),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    });
  }
}

/// 从相册找回图片期间，整页盖一层：图没回来之前去保存会少图
Widget _veiled(AppState s, Widget content) => Stack(
      children: [
        content,
        if (s.reconnecting) Positioned.fill(child: _ReconnectVeil(s: s)),
      ],
    );

class _ReconnectVeil extends StatefulWidget {
  final AppState s;
  const _ReconnectVeil({required this.s});
  @override
  State<_ReconnectVeil> createState() => _ReconnectVeilState();
}

class _ReconnectVeilState extends State<_ReconnectVeil> {
  // 图都还在本机时一眨眼就找完了：先挡住点击，过一小会儿还没完才把框显示出来
  bool _show = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(milliseconds: 300), () {
      if (mounted) setState(() => _show = true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.s;
    final total = s.reconnectTotal;
    return AnimatedOpacity(
      opacity: _show ? 1 : 0,
      duration: const Duration(milliseconds: 160),
      child: ColoredBox(
        color: const Color(0x52492D22),
        child: Center(
          child: Container(
            constraints: const BoxConstraints(maxWidth: 340),
            margin: const EdgeInsets.all(24),
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: Tone.paper,
              borderRadius: BorderRadius.circular(Tone.rPanel),
              boxShadow: Tone.softShadow,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('正在读取图片', style: Tone.h2),
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: LinearProgressIndicator(
                    value: total == 0 ? null : s.reconnectDone / total,
                    minHeight: 6,
                    backgroundColor: Tone.inkFaint,
                    color: Tone.ink,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(child: Text('${s.reconnectDone} / $total', style: Tone.num.copyWith(fontSize: 13.5, color: Tone.inkSoft))),
                    SoftButton(label: '跳过', small: true, onPressed: s.skipReconnect),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  final AppState s;
  const _TopBar({required this.s});
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 12, 14, 10),
      child: Row(
        children: [
          Text('SENDIT', style: Tone.display.copyWith(fontSize: 22, letterSpacing: 1)),
          if (s.images != null || (s.manualMax ?? 0) > 0) ...[const SizedBox(width: 10), _NewBatch(s: s, compact: true)],
          const Spacer(),
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(color: Tone.cream, borderRadius: BorderRadius.circular(999)),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (st, idx, _) in _stepsFor(s))
                  GestureDetector(
                    onTap: () => s.goTo(st),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 140),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: s.stage == st ? Tone.ink : Colors.transparent,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(idx, style: Tone.num.copyWith(fontSize: 13, color: s.stage == st ? Tone.paper : (_done(s, st) ? Tone.ink : Tone.inkMute))),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Rail extends StatelessWidget {
  final AppState s;
  const _Rail({required this.s});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 210,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(30, 36, 22, 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('SENDIT', style: Tone.display.copyWith(fontSize: 32, letterSpacing: 1.5)),
            const SizedBox(height: 4),
            const Label('扣号分发'),
            const SizedBox(height: 44),
            for (final (st, idx, name) in _stepsFor(s))
              _RailItem(idx: idx, name: name, active: s.stage == st, done: _done(s, st), onTap: () => s.goTo(st)),
            const Spacer(),
            if (s.images != null || (s.manualMax ?? 0) > 0) ...[
              _NewBatch(s: s),
              const SizedBox(height: 18),
            ],
            const Label('Local only'),
            const SizedBox(height: 3),
            Text('不联网 · 不上传', style: Tone.bodySoft),
          ],
        ),
      ),
    );
  }
}

class _RailItem extends StatelessWidget {
  final String idx;
  final String name;
  final bool active;
  final bool done;
  final VoidCallback onTap;
  const _RailItem({required this.idx, required this.name, required this.active, required this.done, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          margin: const EdgeInsets.only(bottom: 6),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(color: active ? Tone.cream : Colors.transparent, borderRadius: BorderRadius.circular(999)),
          child: Row(
            children: [
              Text(idx, style: Tone.num.copyWith(fontSize: 13, color: active ? Tone.ink : Tone.inkMute)),
              const SizedBox(width: 12),
              Text(name, style: Tone.h2.copyWith(fontSize: 19, color: active ? Tone.ink : (done ? Tone.inkSoft : Tone.inkMute))),
              if (done && !active) ...[const Spacer(), const Icon(Icons.check_rounded, size: 14, color: Tone.inkMute)],
            ],
          ),
        ),
      ),
    );
  }
}

class _Footer extends StatelessWidget {
  final AppState s;
  final bool compact;
  const _Footer({required this.s, required this.compact});

  @override
  Widget build(BuildContext context) {
    final i = Stage.values.indexOf(s.stage);
    final canNext = switch (s.stage) {
      Stage.images => s.imagesReady,
      Stage.chat => s.resultReady,
      Stage.result => s.resultReady,
      Stage.export => false,
    };
    final hint = switch (s.stage) {
      Stage.images => s.textOnly ? '无图 · 编号 1–${s.maxNumber}' : (s.images == null ? '等待图片或填编号总数' : (s.imagesReady ? '${s.maxNumber} 个编号就绪' : (s.images!.byNumber.isEmpty ? '没有识别到编号，试试"按顺序"' : '编号有冲突'))),
      Stage.chat => s.messages.isEmpty ? '等待粘贴' : (s.resultReady ? '已解析 ${s.messages.length} 条' : '缺少编号范围'),
      Stage.result => s.allocation == null ? '' : '${s.allocation!.people.length} 人 · 未认领 ${s.allocation!.unclaimed.length}',
      Stage.export => s.exportSummary != null || s.zipDone ? '完成' : (s.saved.isEmpty ? '' : '已保存 ${s.saved.length} 人'),
    };
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: compact ? 18 : 40, vertical: compact ? 10 : 14),
      child: Row(
        children: [
          SoftButton(label: '上一步', small: compact, onPressed: i == 0 ? null : () => s.goTo(Stage.values[i - 1])),
          const SizedBox(width: 14),
          Expanded(child: Text(hint, style: Tone.bodySoft, overflow: TextOverflow.ellipsis)),
          SoftButton(label: '下一步', primary: true, small: compact, icon: Icons.arrow_forward_rounded, onPressed: canNext ? () => s.goTo(Stage.values[i + 1]) : null),
        ],
      ),
    );
  }
}

class _NewBatch extends StatelessWidget {
  final AppState s;
  final bool compact;
  const _NewBatch({required this.s, this.compact = false});
  @override
  Widget build(BuildContext context) {
    return SoftButton(
      label: '新批次',
      small: true,
      icon: compact ? null : Icons.add_rounded,
      onPressed: () async {
        final ok = await confirmDialog(context, title: '开始新批次', body: '会清空当前的图片、聊天记录、所有轮次和规则。已导出的文件不受影响。', confirm: '清空并新建');
        if (ok) s.newBatch();
      },
    );
  }
}

/// "今天 21:40" / "昨天 21:40" / "12/28 21:40"
String _when(DateTime t) {
  String two(int n) => n.toString().padLeft(2, '0');
  final now = DateTime.now();
  final days = DateTime(now.year, now.month, now.day).difference(DateTime(t.year, t.month, t.day)).inDays;
  final hm = '${two(t.hour)}:${two(t.minute)}';
  return switch (days) { 0 => '今天 $hm', 1 => '昨天 $hm', _ => '${t.month}/${t.day} $hm' };
}

String _size(int bytes) => bytes >= 1024 * 1024 * 1024
    ? '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(1)} GB'
    : '${(bytes / 1024 / 1024).round()} MB';

/// 断点恢复相关的提示：没有要说的就不占位置。
class _SessionBar extends StatelessWidget {
  final AppState s;
  final EdgeInsets padding;
  const _SessionBar({required this.s, required this.padding});

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[
      if (s.restoredFrom != null) _Notice(text: '已恢复上一批 · ${_when(s.restoredFrom!)}', onClose: s.dismissRestoreNotice),
      if (s.restoreDiff.isNotEmpty)
        _Notice(
          strong: true,
          text: '${s.restoreDiff.length} 个编号的归属和上次不同：'
              '${s.restoreDiff.take(12).join('、')}${s.restoreDiff.length > 12 ? '…' : ''}，请核对。',
          onClose: s.dismissRestoreDiff,
        ),
      if (s.missing.isNotEmpty && !s.reconnecting)
        AppState.isMobile
            ? _Notice(
                strong: true,
                text: s.reconnectPartial
                    ? '${s.missing.length} 张图还没读到${_numbers(s)}'
                    : '${s.missing.length} 张图在相册里找不到了${_numbers(s)}，保存时会跳过',
                action: s.missingRetryable > 0 ? (s.reconnectPartial ? '继续' : '重试') : null,
                onAction: () => unawaited(s.reconnectImages()),
                action2: '从相册补选',
                onAction2: () => unawaited(_fill(context, s)),
              )
            : _Notice(
                strong: true,
                text: '${s.missing.length} 张图片读不到，请重新选择原来的${s.imageDir != null ? '文件夹' : '图片'}',
                action: s.imageDir != null ? '选择文件夹' : '选择图片',
                onAction: () => unawaited(s.imageDir != null ? s.relinkFolder() : s.relinkFiles()),
              ),
      if (s.freedBytes >= 20 * 1024 * 1024) _Notice(text: '已清理临时文件 ${_size(s.freedBytes)}', onClose: s.dismissFreed),
    ];
    if (rows.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < rows.length; i++) ...[if (i > 0) const SizedBox(height: 6), rows[i]],
        ],
      ),
    );
  }
}

/// "（编号 4、7）"：读不到图的是哪几个号
String _numbers(AppState s) {
  final n = s.missingNumbers;
  if (n.isEmpty) return '';
  return '（编号 ${n.take(12).join('、')}${n.length > 12 ? '…' : ''}）';
}

/// 手机：重新选几张图，按编号从小到大补进空位
Future<void> _fill(BuildContext context, AppState s) async {
  final picked = await GalleryPickerPage.open(context);
  if (picked != null && picked.isNotEmpty) s.fillMissing(picked);
}

class _Notice extends StatelessWidget {
  final String text;
  final bool strong;
  final VoidCallback? onClose;
  final String? action;
  final VoidCallback? onAction;
  final String? action2;
  final VoidCallback? onAction2;
  const _Notice({required this.text, this.strong = false, this.onClose, this.action, this.onAction, this.action2, this.onAction2});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
      decoration: BoxDecoration(
        color: strong ? Tone.cream : Tone.paper,
        borderRadius: BorderRadius.circular(Tone.rSmall),
        border: Border.all(color: strong ? Tone.hair : Tone.hairSoft),
      ),
      child: action2 != null
          // 两个按钮：放到文字下面，窄屏上文字才不会被挤成一条
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(text, style: strong ? Tone.body.copyWith(fontSize: 12.5) : Tone.bodySoft),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    if (action != null) SoftButton(label: action!, small: true, primary: true, onPressed: onAction),
                    SoftButton(label: action2!, small: true, primary: action == null, onPressed: onAction2),
                  ],
                ),
              ],
            )
          : Row(
              children: [
                Expanded(child: Text(text, style: strong ? Tone.body.copyWith(fontSize: 12.5) : Tone.bodySoft)),
                if (action != null) ...[const SizedBox(width: 10), SoftButton(label: action!, small: true, primary: true, onPressed: onAction)],
                if (onClose != null) ...[const SizedBox(width: 10), SoftButton(label: '知道了', small: true, onPressed: onClose)],
              ],
            ),
    );
  }
}

/// 放了很久的存档：第一帧之后问一句"继续上一批吗"。
class _ResumePrompt extends StatefulWidget {
  final AppState s;
  final Widget child;
  const _ResumePrompt({required this.s, required this.child});
  @override
  State<_ResumePrompt> createState() => _ResumePromptState();
}

class _ResumePromptState extends State<_ResumePrompt> {
  bool _asking = false;

  @override
  void initState() {
    super.initState();
    _maybeAsk();
  }

  @override
  void didUpdateWidget(_ResumePrompt old) {
    super.didUpdateWidget(old);
    _maybeAsk();
  }

  void _maybeAsk() {
    if (_asking || widget.s.pending == null) return;
    _asking = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _ask());
  }

  Future<void> _ask() async {
    final s = widget.s;
    final pd = s.pending;
    if (!mounted || pd == null) {
      _asking = false;
      return;
    }
    final resume = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => Dialog(
        backgroundColor: Tone.paper,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Tone.rPanel)),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('继续上一批吗', style: Tone.h2),
              const SizedBox(height: 8),
              Text('${pd.summary.isEmpty ? '' : '${pd.summary} · '}${_when(pd.savedAt)}', style: Tone.body),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  SoftButton(label: '开新批次', small: true, onPressed: () => Navigator.of(ctx).pop(false)),
                  const SizedBox(width: 8),
                  SoftButton(label: '继续上一批', small: true, primary: true, onPressed: () => Navigator.of(ctx).pop(true)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    _asking = false;
    if (resume == true) {
      if (s.resumePending()) {
        await s.reconnectImages();
        await s.sweepTemp();
      }
    } else {
      s.discardPending();
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
