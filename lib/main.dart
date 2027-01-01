import 'dart:async';

import 'package:flutter/material.dart';

import 'ui/app_state.dart';
import 'ui/scope.dart';
import 'ui/session_keeper.dart';
import 'ui/shell.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final state = AppState();
  // 先把上一批读回来再画第一帧：输入框是按当时的状态建的
  await SessionKeeper.start(state);
  runApp(SenditApp(state: state));
  // 图片是否还在、手机上重新取回、清临时文件：都可能要几秒，放到界面出来之后
  unawaited(() async {
    if (state.pending == null) {
      await state.reconnectImages();
      await state.sweepTemp();
    }
  }());
}

class SenditApp extends StatefulWidget {
  final AppState? state;
  const SenditApp({super.key, this.state});
  @override
  State<SenditApp> createState() => _SenditAppState();
}

class _SenditAppState extends State<SenditApp> {
  late final _state = widget.state ?? AppState();

  @override
  Widget build(BuildContext context) {
    return AppScope(
      state: _state,
      child: MaterialApp(
        title: 'SENDIT',
        debugShowCheckedModeBanner: false,
        theme: Tone.theme(),
        home: const Shell(),
      ),
    );
  }
}
