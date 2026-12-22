import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';

/// 日志级别。
enum LuaLogLevel { debug, info, warn, error }

class LuaLogEntry {
  LuaLogEntry(this.level, this.message) : time = DateTime.now();
  final LuaLogLevel level;
  final String message;
  final DateTime time;

  String get timeText {
    String two(int n) => n.toString().padLeft(2, '0');
    String three(int n) => n.toString().padLeft(3, '0');
    return '${two(time.hour)}:${two(time.minute)}:${two(time.second)}.${three(time.millisecond)}';
  }

  String get levelText {
    switch (level) {
      case LuaLogLevel.debug:
        return 'DEBUG';
      case LuaLogLevel.info:
        return 'INFO';
      case LuaLogLevel.warn:
        return 'WARN';
      case LuaLogLevel.error:
        return 'ERROR';
    }
  }
}

/// 全局 Lua 开发日志。纯 Dart, 与脚本状态无关: 即使 main.lua 损坏/缺失也可查看。
/// 汇聚: host.log/warn/error、Lua print()、脚本加载错误、回调运行期错误、host 调用异常。
class LuaLog {
  LuaLog._();
  static final LuaLog instance = LuaLog._();

  static const int _cap = 2000;
  final List<LuaLogEntry> _entries = [];

  /// 文件镜像 (供容器内 opencode `tail` 查看; 路径通常在 scriptsDir/agent/lua.log,
  /// 该目录挂载到容器 /app-lua-runtime)。
  File? _sink;

  /// 日志文件头 (每次启动/重载/清空时重置)。
  static const String _fileHeader =
      '# Lua 运行日志 (host.log/warn/error + print + 加载/运行错误)\n'
      '# 容器内查看: tail -n 200 -f /app-lua-runtime/agent/lua.log\n';

  /// 绑定日志文件并清空 (每次 App 启动/重载重新开始, 避免无限增长)。
  void attachFile(String path) {
    _sink = null;
    _flushTimer?.cancel();
    _flushTimer = null;
    _pendingLog.clear();
    try {
      final f = File(path);
      f.parent.createSync(recursive: true);
      _sink = f;
      // 与上一轮尚在落盘的异步追加串行，重置文件头后再写入本轮新日志。
      _lastWrite = _lastWrite.then((_) async {
        try {
          await f.writeAsString(_fileHeader, mode: FileMode.write);
        } catch (_) {}
      });
    } catch (_) {
      _sink = null;
    }
    // 启动/重载时同步清除内存中的旧日志，避免日志页残留上一轮会话。
    _entries.clear();
    _notifyRevision();
  }

  // 日志批量异步落盘: 避免每条日志一次同步文件写阻塞 UI isolate
  final StringBuffer _pendingLog = StringBuffer();
  Timer? _flushTimer;
  Future<void> _lastWrite = Future.value();
  bool _revisionScheduled = false;

  void _writeSink(LuaLogEntry e) {
    final s = _sink;
    if (s == null) return;
    _pendingLog.writeln('${e.timeText} [${e.levelText}] ${e.message}');
    _flushTimer ??= Timer(const Duration(milliseconds: 250), _flushLog);
  }

  void _flushLog() {
    _flushTimer?.cancel();
    _flushTimer = null;
    if (_pendingLog.isEmpty) return;
    final text = _pendingLog.toString();
    _pendingLog.clear();
    final s = _sink;
    if (s == null) return;
    // 串行化写入, 避免并发 Future 交错
    _lastWrite = _lastWrite.then((_) => _writeAsync(s, text));
  }

  Future<void> _writeAsync(File file, String text) async {
    try {
      await file.writeAsString(text, mode: FileMode.append);
    } catch (_) {}
  }

  void _notifyRevision() {
    if (_revisionScheduled) return;
    _revisionScheduled = true;
    Future.microtask(() {
      _revisionScheduled = false;
      revision.value++;
    });
  }

  /// 每次有新日志自增, 供 UI 建立响应式依赖。
  final ValueNotifier<int> revision = ValueNotifier<int>(0);

  List<LuaLogEntry> get entries => _entries;

  void add(LuaLogLevel level, Object? message) {
    final entry = LuaLogEntry(level, '${message ?? ''}');
    _entries.add(entry);
    if (_entries.length > _cap) {
      _entries.removeRange(0, _entries.length - _cap);
    }
    _writeSink(entry);
    _notifyRevision();
    // 同时回显到 logcat, 方便有线调试。
    if (kDebugMode) {
      debugPrint('[Lua/${entry.levelText}] ${entry.message}');
    }
  }

  void debug(Object? m) => add(LuaLogLevel.debug, m);
  void info(Object? m) => add(LuaLogLevel.info, m);
  void warn(Object? m) => add(LuaLogLevel.warn, m);
  void error(Object? m) => add(LuaLogLevel.error, m);

  void clear() {
    _entries.clear();
    _pendingLog.clear();
    _flushTimer?.cancel();
    _flushTimer = null;
    final s = _sink;
    if (s != null) {
      // 与待落盘日志串行，避免清空后又被旧缓冲追加；文件镜像同步重置。
      _lastWrite = _lastWrite.then((_) async {
        try {
          await s.writeAsString(_fileHeader, mode: FileMode.write);
        } catch (_) {}
      });
    }
    _notifyRevision();
  }

  /// 导出为纯文本 (供复制/分享)。
  String dump() {
    final sb = StringBuffer();
    for (final e in _entries) {
      sb.writeln('${e.timeText} [${e.levelText}] ${e.message}');
    }
    return sb.toString();
  }
}
