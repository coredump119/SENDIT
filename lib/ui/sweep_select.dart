import 'package:flutter/material.dart';

/// 相册网格的「横扫连选」：手指按在一张图上横着划，划过的图一起选中
/// （起点那张原本已选，则划过的一起取消）。上下划仍然是滚动，点一下仍然是单选。
///
/// 这里只放不依赖界面的部分，方便单测：[SweepGridGeometry] 把手指位置换成
/// 第几张图，[SweepSelect] 记一次横扫的状态并算出新的选择。

/// 固定列数网格的几何：四周留白 [padding]，格子间距 [gap]，格子是正方形。
class SweepGridGeometry {
  const SweepGridGeometry({required this.columns, required this.padding, required this.gap});

  final int columns;
  final double padding;
  final double gap;

  /// [local] 是手指在网格可视区域里的位置，[scrollOffset] 是已滚动的距离。
  /// 返回落在第几张图上；落在留白、间距之外的行列或超出 [count] 时返回 -1。
  /// 间距算在它左边 / 上边那张图上，横扫经过缝隙时不会断开。
  int indexAt(Offset local, {required double width, required double scrollOffset, required int count}) {
    final tile = (width - padding * 2 - gap * (columns - 1)) / columns;
    if (tile <= 0) return -1;
    final x = local.dx - padding;
    final y = local.dy - padding + scrollOffset;
    if (x < 0 || y < 0) return -1;
    final col = (x / (tile + gap)).floor();
    final row = (y / (tile + gap)).floor();
    if (col >= columns) return -1;
    final i = row * columns + col;
    return i < count ? i : -1;
  }
}

/// 一次横扫的状态机。选择始终是「按选中顺序排列」的列表——SENDIT 里
/// 选中顺序就是编号顺序，所以横扫新增的图按**手指划过的先后**追加在已选
/// 之后：起点那张最先，不管是往右划还是往左划。
class SweepSelect<T> {
  SweepSelect({required this.keyOf});

  /// 判断两个元素是不是同一张图。
  final Object Function(T item) keyOf;

  /// 手指移动不足这个距离时不判断方向。
  static const directionSlop = 8.0;

  Offset? _down;
  Offset? _pending;
  bool _rejected = false;
  List<T>? _base;
  int _anchor = -1;
  int _last = -1;
  bool _adding = true;

  /// 横扫是否已经真正开始（已定下起点）。
  bool get active => _base != null;

  /// 方向：true 横向，false 纵向，null 还太短看不出来。
  static bool? isSideways(Offset delta) {
    if (delta.distance < directionSlop) return null;
    return delta.dx.abs() >= delta.dy.abs();
  }

  /// 手指按下。
  void down(Offset local) {
    _down = local;
    _pending = null;
    _rejected = false;
    _base = null;
    _anchor = -1;
    _last = -1;
  }

  /// 手势被识别为拖动。此时还没定方向，要等 [update] 判断。
  void start(Offset local) {
    _pending = local;
  }

  /// 手指移动到 [local]。选择有变化时返回新的选择，否则返回 null。
  ///
  /// 不满一屏的网格没有纵向滚动来竞争，横向手势一按下就会赢，
  /// 所以这里自己再判一次方向：明显是上下划就整段放弃，不选任何图。
  List<T>? update(
    Offset local, {
    required List<T> items,
    required List<T> selected,
    required int Function(Offset local) hit,
  }) {
    if (_rejected) return null;
    final pending = _pending;
    if (pending != null) {
      final origin = _down ?? pending;
      final sideways = isSideways(local - origin);
      if (sideways == null) return null;
      _pending = null;
      if (!sideways) {
        _rejected = true;
        return null;
      }
      // 起点取手指最初按下的那张；按在留白上时退回到识别出拖动的位置。
      var anchor = hit(origin);
      if (anchor < 0) anchor = hit(pending);
      if (anchor < 0 || anchor >= items.length) {
        _rejected = true;
        return null;
      }
      _base = List.of(selected);
      _anchor = anchor;
      _last = -1;
      final anchorKey = keyOf(items[anchor]);
      _adding = !selected.any((e) => keyOf(e) == anchorKey);
    }
    final base = _base;
    if (base == null) return null;
    final i = hit(local);
    if (i < 0 || i >= items.length || i == _last) return null;
    _last = i;
    // 从起点那张开始，顺着手指划的方向一张张排：往右划是 1 2 3，
    // 往左划则起点那张是 1，越往左号越大。
    final step = i >= _anchor ? 1 : -1;
    // 每次都从横扫前的选择重新算：手指往回划，多选的会退回去。
    final next = List<T>.of(base);
    for (var k = _anchor; k != i + step; k += step) {
      final key = keyOf(items[k]);
      final at = next.indexWhere((e) => keyOf(e) == key);
      if (_adding && at < 0) next.add(items[k]);
      if (!_adding && at >= 0) next.removeAt(at);
    }
    return next;
  }

  /// 手指抬起或手势取消。
  void end() {
    _down = null;
    _pending = null;
    _rejected = false;
    _base = null;
    _anchor = -1;
    _last = -1;
  }
}

/// 带横扫连选的图片网格。点选仍由 [tileBuilder] 里的格子自己处理。
class SweepSelectGrid<T> extends StatefulWidget {
  const SweepSelectGrid({
    super.key,
    required this.items,
    required this.selected,
    required this.keyOf,
    required this.onChanged,
    required this.tileBuilder,
    this.geometry = const SweepGridGeometry(columns: 3, padding: 12, gap: 6),
  });

  final List<T> items;

  /// 当前选择，按选中顺序。
  final List<T> selected;
  final Object Function(T item) keyOf;

  /// 横扫改变了选择。
  final ValueChanged<List<T>> onChanged;

  /// [order] 是这张图在选择里的位置（从 0 起），未选为 -1。
  final Widget Function(BuildContext context, T item, int order) tileBuilder;
  final SweepGridGeometry geometry;

  @override
  State<SweepSelectGrid<T>> createState() => _SweepSelectGridState<T>();
}

class _SweepSelectGridState<T> extends State<SweepSelectGrid<T>> {
  final _scroll = ScrollController();
  late final _sweep = SweepSelect<T>(keyOf: widget.keyOf);

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _update(Offset local, double width) {
    final g = widget.geometry;
    final next = _sweep.update(
      local,
      items: widget.items,
      selected: widget.selected,
      hit: (p) => g.indexAt(
        p,
        width: width,
        scrollOffset: _scroll.hasClients ? _scroll.offset : 0,
        count: widget.items.length,
      ),
    );
    if (next != null) widget.onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    final g = widget.geometry;
    return LayoutBuilder(
      builder: (context, box) => GestureDetector(
        behavior: HitTestBehavior.translucent,
        // 横向拖动 = 连选；纵向拖动仍归网格滚动，两者是不同的识别器。
        onHorizontalDragDown: (d) => _sweep.down(d.localPosition),
        onHorizontalDragStart: (d) {
          _sweep.start(d.localPosition);
          _update(d.localPosition, box.maxWidth);
        },
        onHorizontalDragUpdate: (d) => _update(d.localPosition, box.maxWidth),
        onHorizontalDragEnd: (_) => _sweep.end(),
        onHorizontalDragCancel: _sweep.end,
        child: GridView.builder(
          controller: _scroll,
          padding: EdgeInsets.all(g.padding),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: g.columns,
            mainAxisSpacing: g.gap,
            crossAxisSpacing: g.gap,
          ),
          itemCount: widget.items.length,
          itemBuilder: (context, i) {
            final item = widget.items[i];
            final key = widget.keyOf(item);
            final order = widget.selected.indexWhere((e) => widget.keyOf(e) == key);
            return widget.tileBuilder(context, item, order);
          },
        ),
      ),
    );
  }
}
