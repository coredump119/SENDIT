import 'session_store.dart';

/// 网页版不做断点恢复：图片只在内存里，刷新后没有东西可接。
Future<SessionStore?> open() async => null;
