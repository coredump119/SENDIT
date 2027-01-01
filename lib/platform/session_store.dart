// 断点恢复的存档位置：按编译目标选择实现（网页不存）。
import 'session_store_stub.dart' if (dart.library.io) 'session_store_io.dart' as impl;

/// 一份存档的读写。内容是什么由调用方决定，这里只管放在哪、怎么写才不会坏。
abstract class SessionStore {
  /// 现有的存档，新的在前
  List<String> read();
  void write(String json);
  void clear();

  /// 防"每次打开都坏"：恢复一份存档前打上记号，恢复后确实正常用起来了
  /// 再抹掉。启动时记号还在 = 上一次恢复完没撑住（闪退、界面坏了）。
  bool get unsettled;
  void markRestoring();
  void settle();

  /// 跨批次记住的设置（每人限量、开始时间……），和存档分开放：开新批次
  /// 清的是存档，这份留着。
  String? readPrefs();
  void writePrefs(String json);
}

/// 拿不到存放位置（或平台不支持）时返回 null：这次运行不存档，其他功能照常。
Future<SessionStore?> openSessionStore() => impl.open();
