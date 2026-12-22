import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:convert/convert.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:global_repository/global_repository.dart';

import 'lua_engine.dart';
import 'lua_log.dart';
import 'sensor_bridge.dart';

/// .love 归档提取缓存: 记录已解压的归档路径, 避免每次重建都解压。
final Map<String, String> _extractedLoves = {};

/// 单个 love 画布(canvasId)与其游戏进程之间的双向消息通道。
///
/// 传输:本机回环 TCP。app 侧为服务端(每个 canvasId 监听 127.0.0.1:47600+id),
/// 游戏侧(love_host.lua)为客户端主动连接。消息为按行分隔的 JSON。
/// 首行必须是 {"__hello":"<token>"} 做鉴权,防止本机其它程序乱连。
class LoveBridge {
  LoveBridge._();
  static final LoveBridge instance = LoveBridge._();

  static const int _basePort = 47600;
  final Map<int, _Canvas> _canvases = {};
  final Random _rng = Random.secure();

  int portOf(int canvasId) => _basePort + canvasId;

  /// 为某画布准备通道:登记事件回调、确保服务端已监听、把 love_host.lua 放进游戏目录。
  /// 返回要注入给 love 的参数串 (`--astrbridge=PORT:TOKEN`)。同步返回(服务端异步绑定)。
  String prepare({
    required int canvasId,
    LuaFunctionRef? onEvent,
    String? gamePath,
    required String scriptsDir,
    bool freeze = false,
    String? rotate,
  }) {
    final c = _canvases.putIfAbsent(canvasId, () {
      final nc = _Canvas(canvasId, _randomToken());
      _bind(nc);
      return nc;
    });
    c.onEvent = onEvent;
    if (gamePath != null) _dropBridgeModule(gamePath, scriptsDir);
    // 第三段 freeze 标志。第四段 rotate: "cw"/"ccw" 用于传感器坐标重映射。
    final fz = freeze ? 1 : 0;
    final rot = rotate ?? '';
    return '--astrbridge=${portOf(canvasId)}:${c.token}:$fz:$rot';
  }

  /// 更新某画布的事件回调(love{} 重建时调用)。
  void setHandler(int canvasId, LuaFunctionRef? onEvent) {
    final c = _canvases[canvasId];
    if (c != null) c.onEvent = onEvent;
  }

  /// 脚本重载时清空所有画布的 Lua 事件回调。
  /// 旧回调属于已关闭的 lua_State, 必须丢弃; 页面重建后 love{} 会重新登记。
  /// 注意: 只清 [onEvent](Lua 回调), 不动 [dartHandler]/[onReady](音频引擎用)。
  void clearLuaHandlers() {
    for (final c in _canvases.values) {
      c.onEvent = null;
    }
  }

  /// 画布的游戏进程是否已完成握手、可以接收命令。
  bool isReady(int canvasId) {
    final c = _canvases[canvasId];
    return c != null && c.client != null && c.helloOk;
  }

  /// 注册「游戏进程绑定 TCP 桥成功」回调 (headless 音频引擎在就绪前会缓存命令)。
  void setReadyCallback(int canvasId, void Function()? cb) {
    final c = _canvases[canvasId];
    if (c != null) c.onReady = cb;
  }

  /// 注册 Dart 原生事件回调 (headless 场景用, 不等 Lua 回调)。
  void setDartHandler(int canvasId, void Function(Object? msg)? handler) {
    final c = _canvases[canvasId];
    if (c != null) c.dartHandler = handler;
  }

  /// app → 游戏:发送一条消息(Map)。游戏未连接时静默丢弃。
  /// 返回是否真正写入了连接, 供调用方判断是否需要重建引擎。
  bool send(int canvasId, Object? msg) {
    final c = _canvases[canvasId];
    if (c == null) {
      debugPrint('[LoveBridge] send dropped (no canvas $canvasId): $msg');
      return false;
    }
    if (c.client == null) {
      debugPrint('[LoveBridge] send dropped (no client $canvasId): $msg');
      return false;
    }
    try {
      c.client!.write('${jsonEncode(msg)}\n');
      return true;
    } catch (e) {
      LuaLog.instance.warn('love_send 失败(id=$canvasId): $e');
      return false;
    }
  }

  /// 若 gamePath 是 .love 归档, 解压到缓存目录并返回解压后的目录路径;
  /// 否则原样返回。缓存避免每次重建都解压。
  static String resolveGamePath(String gamePath, String scriptsDir) {
    if (!gamePath.toLowerCase().endsWith('.love')) return gamePath;
    if (_extractedLoves.containsKey(gamePath))
      return _extractedLoves[gamePath]!;

    final archive = File(gamePath);
    if (!archive.existsSync()) {
      LuaLog.instance.warn('love .love 归档不存在: $gamePath');
      return gamePath;
    }
    final cacheDir = Directory(
      '${Directory(scriptsDir).parent.path}/save/love_extracted',
    );
    final name = gamePath.split('/').last.replaceAll('.love', '');
    final extractDir = Directory('${cacheDir.path}/$name');
    if (extractDir.existsSync() &&
        File('${extractDir.path}/main.lua').existsSync()) {
      _extractedLoves[gamePath] = extractDir.path;
      return extractDir.path;
    }
    try {
      extractDir.createSync(recursive: true);
      // .love 文件是重命名的 zip, 调用 busybox unzip 解压。
      // busybox 路径随包名变化, 这里用运行时环境里的 bin 目录, 不再写死包名。
      final busybox = File('${RuntimeEnvir.binPath}/busybox');
      final result = Process.runSync(
        busybox.existsSync() ? busybox.path : 'busybox',
        ['unzip', '-o', archive.absolute.path, '-d', extractDir.absolute.path],
      );
      if (result.exitCode == 0 &&
          File('${extractDir.path}/main.lua').existsSync()) {
        _extractedLoves[gamePath] = extractDir.path;
        LuaLog.instance.info('已解压 .love: $gamePath → ${extractDir.path}');
        return extractDir.path;
      }
    } catch (e) {
      LuaLog.instance.error('解压 .love 失败: $e');
    }
    return gamePath;
  }

  String _randomToken() {
    final b = List<int>.generate(8, (_) => _rng.nextInt(256));
    return b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  }

  Future<void> _bind(_Canvas c) async {
    try {
      c.server = await ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        portOf(c.id),
        shared: true,
      );
      c.server!.listen(
        (socket) => _onClient(c, socket),
        onError: (e) =>
            LuaLog.instance.warn('love bridge server 错误(id=${c.id}): $e'),
      );
      debugPrint(
        '[LoveBridge] listening 127.0.0.1:${portOf(c.id)} (canvas ${c.id})',
      );
    } catch (e) {
      LuaLog.instance.error('love bridge 绑定端口失败(id=${c.id}): $e');
    }
  }

  void _onClient(_Canvas c, Socket socket) {
    // 新连接取代旧连接。
    c.client?.destroy();
    c.client = socket;
    c.helloOk = false;
    c.buffer = '';
    socket.setOption(SocketOption.tcpNoDelay, true);
    socket.listen(
      (data) => _onData(c, data),
      onError: (_) => _dropClient(c, socket),
      onDone: () => _dropClient(c, socket),
      cancelOnError: true,
    );
  }

  void _dropClient(_Canvas c, Socket socket) {
    if (identical(c.client, socket)) {
      c.client = null;
      c.helloOk = false;
      c.buffer = '';
    }
    try {
      socket.destroy();
    } catch (_) {}
  }

  void _onData(_Canvas c, List<int> data) {
    c.buffer += utf8.decode(data, allowMalformed: true);
    while (true) {
      final nl = c.buffer.indexOf('\n');
      if (nl < 0) break;
      final line = c.buffer.substring(0, nl);
      c.buffer = c.buffer.substring(nl + 1);
      if (line.isEmpty) continue;
      Object? msg;
      try {
        msg = jsonDecode(line);
      } catch (_) {
        continue;
      }
      if (!c.helloOk) {
        if (msg is Map && msg['__hello'] == c.token) {
          c.helloOk = true;
          // 握手完成 → 画布真正可收命令 (headless 音频服务据此排空启动期缓存)。
          c.onReady?.call();
        } else {
          LuaLog.instance.warn('love bridge 握手失败(id=${c.id}), 断开');
          _dropClient(c, c.client!);
          return;
        }
        continue;
      }
      _deliver(c, msg);
    }
  }

  void _deliver(_Canvas c, Object? msg) {
    if (msg is Map && msg['type'] == 'log') {
      final d = msg['data']?.toString() ?? '';
      if (d.startsWith('[love err]')) {
        LuaLog.instance.error('[love canvas${c.id}] $d');
      } else if (d.startsWith('[love warn]')) {
        LuaLog.instance.warn('[love canvas${c.id}] $d');
      } else {
        LuaLog.instance.info('[love canvas${c.id}] ${d.isNotEmpty ? d : msg}');
      }
    }
    if (msg is Map) {
      final type = msg['type'] as String?;
      if (type == 'sensor_start') {
        SensorBridge.instance.start(
          c.id,
          Map<String, dynamic>.from(msg['data'] ?? {}),
        );
        return;
      }
      if (type == 'sensor_stop') {
        SensorBridge.instance.stop(c.id);
        return;
      }
    }
    c.dartHandler?.call(msg);
    final cb = c.onEvent;
    if (cb == null) return;
    try {
      cb.call([msg]);
    } catch (e) {
      LuaLog.instance.error('love onEvent 回调异常(id=${c.id}): $e');
    }
  }

  /// 通信桥游戏侧源码 (love_host.lua)。由 ScriptManager 在初始化时从 asset 载入一次。
  /// 它对用户完全不可见: 写入 love 的 save 目录 (而非用户可见的脚本/游戏目录),
  /// love 的 require 会在 save 目录搜到它, 游戏 `require("love_host")` 即可用。
  String? bridgeSource;

  void _dropBridgeModule(String gamePath, String scriptsDir) {
    try {
      final src = bridgeSource;
      if (src == null || src.isEmpty) return;
      final identity = gamePath.split('/').where((s) => s.isNotEmpty).last;
      final configRoot = Directory(scriptsDir).parent.path;
      final saveDir = Directory('$configRoot/save/love/$identity');
      saveDir.createSync(recursive: true);
      final dest = File('${saveDir.path}/love_host.lua');
      // 仅在内容变化时写入: 页面重建时避免同步磁盘写
      if (!dest.existsSync() || dest.readAsStringSync() != src) {
        dest.writeAsStringSync(src);
      }
      _copySystemFont(saveDir);
    } catch (e) {
      LuaLog.instance.warn('注入 love_host.lua 失败: $e');
    }
  }

  // 已成功注入过字体的 save 目录; 避免页面每次重建都复制数 MB 的字体文件
  final Set<String> _fontInjectedDirs = <String>{};

  void _copySystemFont(Directory saveDir) {
    final dest = File('${saveDir.path}/cjk_font.ttf');
    if (_fontInjectedDirs.contains(saveDir.path) || dest.existsSync()) return;

    final fontPaths = [
      '/system/fonts/HYQiHei_60S.ttf',
      '/system/fonts/DroidSansFallback.ttf',
      '/system/fonts/NotoSansSC-Regular.otf',
      '/system/fonts/NotoSansHans-Regular.otf',
      '/system/fonts/NotoSansCJK-Regular.ttc',
    ];
    for (final path in fontPaths) {
      final src = File(path);
      if (src.existsSync()) {
        try {
          src.copySync(dest.path);
          _fontInjectedDirs.add(saveDir.path);
          LuaLog.instance.info(
            '已注入 CJK 字体: $path (${src.lengthSync()} bytes) → ${dest.path}',
          );
          return;
        } catch (e) {
          LuaLog.instance.warn('复制 CJK 字体失败 ($path): $e');
        }
      }
    }
  }
}

class _Canvas {
  _Canvas(this.id, this.token);
  final int id;
  final String token;
  ServerSocket? server;
  Socket? client;
  bool helloOk = false;
  String buffer = '';
  LuaFunctionRef? onEvent;
  void Function(Object? msg)? dartHandler;
  void Function()? onReady;
}

/// Headless love2d 音频服务, 不带渲染画布, 由 Dart 层直接管理生命周期。
///
/// 使用方式 (Lua):
/// ```lua
/// host.audio_play("/sdcard/Music/song.mp3", {channel="bgm", loop=true})
/// host.audio_pause()
/// host.audio_resume()
/// host.audio_stop("bgm")
/// host.audio_seek(30)
/// host.audio_set_volume(0.5, "bgm")
/// local s = host.audio_state()  -- {playing, position, duration, channel}
/// local id = host.audio_on_event(function(ch, ty, data) ... end)
/// host.audio_off_event(id)
/// ```
///
/// 架构: headless love 进程 (audio_svc) 通过 LoveBridge TCP 通道收发命令/事件。
///
/// 引擎固化: audio_svc 是底层音频能力 (非可替换的 API 封装), 与 love_host.lua 同类。
/// 其源码打包在 assets/audio_svc/ 下 (不在用户可见的 assets/scripts/ 里), 运行时由
/// [_materializeEngine] 释放到应用私有目录 (configRoot/engine/audio_svc), 用户脚本目录
/// 里看不到、删不掉、改不坏; 每次启动强制覆盖以随 App 版本更新并自愈损坏。
///
/// 文件访问: 共享存储文件 (/sdcard/) 复制到引擎目录下的 temp_audio/,
/// HTTP URL 异步下载到同一目录, love.audio.newSource 读相对路径 (PhysFS 沙盒内)。
class LoveAudioManager {
  LoveAudioManager._();
  static final LoveAudioManager instance = LoveAudioManager._();

  static const int audioCanvasId = 7;

  static const _channel = MethodChannel('love_texture_channel');

  // 多监听器: id → callback
  final Map<int, LuaFunctionRef> _listeners = {};
  int _nextListenerId = 1;

  bool _started = false;
  bool _starting = false; // 防并发重入
  String _scriptsDir = '';

  /// 引擎私有目录 (固化, 用户不可见/不可改): configRoot/engine/audio_svc。
  /// 末段保持 "audio_svc" 以对齐 conf.lua 的 t.identity 与 love_host.lua 注入路径。
  String get _engineDir =>
      '${Directory(_scriptsDir).parent.path}/engine/audio_svc';

  // 每个 channel 的最后已知状态
  final Map<String, Map<String, dynamic>> _channelStates = {};
  Map<String, dynamic> _lastState = {
    'playing': false,
    'position': 0,
    'duration': 0,
  };

  // 就绪前的命令队列
  final List<_PendingCmd> _pending = [];

  /// 引擎进程被外部结束（通知栏停止 / 系统回收）但宿主进程还活着时，
  /// 老连接会失效、命令永远发不出去。这里延迟检测并在必要时重建一次引擎。
  Timer? _recoverTimer;
  bool _recovering = false;

  void _onBridgeMessage(Object? msg) {
    if (msg is! Map) return;
    final type = msg['type']?.toString() ?? '';
    final channel = msg['channel']?.toString() ?? 'default';
    if (type == 'state') {
      final s = {
        'playing': msg['playing'] == true,
        'position': (msg['position'] is num)
            ? (msg['position'] as num).toDouble()
            : 0.0,
        'duration': (msg['duration'] is num)
            ? (msg['duration'] as num).toDouble()
            : 0.0,
      };
      _channelStates[channel] = s;
      if (channel == 'default') _lastState = s;
    }
    // 分发到所有 Lua 监听器 (先快照: 回调里可能同步 off_event/on_event 修改列表)
    final dead = <int>[];
    for (final e in _listeners.entries.toList()) {
      try {
        e.value.call([channel, type, msg]);
      } catch (_) {
        dead.add(e.key);
      }
    }
    for (final id in dead) {
      _listeners.remove(id)?.dispose();
    }
  }

  int addListener(LuaFunctionRef fn) {
    final id = _nextListenerId++;
    _listeners[id] = fn;
    return id;
  }

  void removeListener(int id) {
    _listeners.remove(id)?.dispose();
  }

  /// 脚本重载前清空所有 Lua 监听器。
  ///
  /// 音频事件来自独立的 headless 引擎进程, 不受 Lua 重载影响; 若不清空,
  /// 旧脚本注册的回调会留在列表里, 每次 state 事件 (~10Hz) 都拿着旧 lua_State
  /// 的 registry 索引去调新 state 里的函数 —— 轻则报错刷日志, 重则误触发新脚本的
  /// 界面回调/误 unref 活跃槽位, 导致界面卡死。新页面重建后会重新注册。
  void clearListeners() {
    for (final fn in _listeners.values) {
      fn.dispose();
    }
    _listeners.clear();
  }

  Future<void> ensureStarted(String scriptsDir) async {
    _scriptsDir = scriptsDir;
    if (_started) {
      // 宿主还活着、但音频引擎进程已被结束：安排一次自愈重建。
      if (!LoveBridge.instance.isReady(audioCanvasId)) _scheduleRecovery();
      return;
    }
    if (_starting) return;
    _starting = true;

    // 从 asset 释放引擎到私有目录 (固化, 用户碰不到; 每次覆盖以自愈/随版本更新)。
    await _materializeEngine();

    // Limit cache on startup (keep most recent 50 files)
    _cleanupTempCache(50);

    final gamePath = _engineDir;
    final bridge = LoveBridge.instance;
    final bridgeArg = bridge.prepare(
      canvasId: audioCanvasId,
      gamePath: gamePath,
      scriptsDir: scriptsDir,
    );

    bridge.setDartHandler(audioCanvasId, _onBridgeMessage);
    // 音频进程绑定 TCP 桥成功后才真正可收命令；就绪前 play/pause 等先缓存。
    bridge.setReadyCallback(audioCanvasId, _flushPending);

    try {
      await _channel.invokeMethod('startHeadless', {
        'canvasId': audioCanvasId,
        'path': gamePath,
        'bridge': bridgeArg,
      });
      _started = true;
      LuaLog.instance.info(
        '[LoveAudioManager] headless audio service started (id=$audioCanvasId)',
      );
      // 排空启动期缓存的命令（若桥尚未握手，_send 会继续缓存，待 onReady 再排空）。
      _flushPending();
    } catch (e) {
      LuaLog.instance.error('[LoveAudioManager] startHeadless failed: $e');
    }
    _starting = false;
  }

  /// 把引擎源码 (assets/audio_svc/*) 释放到私有目录 [_engineDir]。
  /// 总是覆盖写入: 随 App 版本更新、自愈用户/异常导致的损坏。
  /// 同时迁移清理旧版本遗留在用户脚本目录里的 games/audio_svc。
  Future<void> _materializeEngine() async {
    try {
      final dir = Directory(_engineDir);
      if (!dir.existsSync()) dir.createSync(recursive: true);
      for (final name in const ['main.lua', 'conf.lua']) {
        final src = await rootBundle.loadString('assets/audio_svc/$name');
        File('${dir.path}/$name').writeAsStringSync(src);
      }
    } catch (e) {
      LuaLog.instance.error('[LoveAudioManager] 释放音频引擎失败: $e');
    }
    // 迁移: 删除旧版遗留在用户可见脚本目录里的引擎副本 (现已固化到私有目录)。
    try {
      final stale = Directory('$_scriptsDir/games/audio_svc');
      if (stale.existsSync()) stale.deleteSync(recursive: true);
    } catch (_) {}
  }

  // --- public API (对应 prelude host.audio_*) ---

  void play(
    String path, {
    String channel = 'default',
    double volume = 1.0,
    bool loop = false,
  }) {
    LuaLog.instance.info(
      '[LoveAudioManager] play: path=$path channel=$channel',
    );
    if (!_started) {
      _pending.add(
        _PendingCmd(
          () => play(path, channel: channel, volume: volume, loop: loop),
        ),
      );
      return;
    }
    // 每次播放请求分配一个自增序号。HTTP 曲目需要先异步下载, 下载期间用户可能已经切歌;
    // 只有“最新一次播放请求”的下载结果才允许真正播放, 否则旧歌会把新歌顶掉。
    final seq = (_playSeq[channel] ?? 0) + 1;
    _playSeq[channel] = seq;
    if (path.startsWith('http://') || path.startsWith('https://')) {
      _startHttpPlay(path, channel, volume, loop, seq);
      return;
    }
    final resolved = _resolveStoragePath(path);
    if (resolved == null) {
      _dispatchToListeners(channel, 'error', {
        'msg': 'Cannot access file',
        'path': path,
      });
      return;
    }
    _send('play', {
      'path': resolved,
      'channel': channel,
      'volume': volume,
      'loop': loop,
    });
  }

  void pause(String channel) => _send('pause', {'channel': channel});
  void resume(String channel) => _send('resume', {'channel': channel});
  void stop(String channel) {
    // 使在途 HTTP 下载失效, 否则切歌/停止后旧下载完成仍会突然开始播放。
    _playSeq[channel] = (_playSeq[channel] ?? 0) + 1;
    _send('stop', {'channel': channel});
  }

  void seek(double pos, String channel) =>
      _send('seek', {'channel': channel, 'position': pos});
  void setVolume(double v, String channel) =>
      _send('set_volume', {'channel': channel, 'volume': v});
  void setLoop(bool loop, String channel) =>
      _send('set_loop', {'channel': channel, 'loop': loop});

  // --- 录音 ---

  void recordStart(
    String channel, {
    int rate = 44100,
    int bits = 16,
    int chans = 1,
  }) {
    debugPrint(
      '[LoveAudioManager] recordStart: channel=$channel rate=$rate bits=$bits chans=$chans started=$_started',
    );
    _send('record_start', {
      'channel': channel,
      'rate': rate,
      'bits': bits,
      'chans': chans,
    });
  }

  void recordStop(String channel) => _send('record_stop', {'channel': channel});
  void recordPause(String channel) =>
      _send('record_pause', {'channel': channel});
  void recordResume(String channel) =>
      _send('record_resume', {'channel': channel});
  void recordDiscard(String channel) =>
      _send('record_discard', {'channel': channel});
  void recordPlay(String channel, {double volume = 1.0, double amp = 16.0}) {
    _send('record_play', {'channel': channel, 'volume': volume, 'amp': amp});
  }

  Map<String, dynamic> getState(String channel) {
    final s = _channelStates[channel] ?? _lastState;
    return {
      'channel': channel,
      'playing': s['playing'] ?? false,
      'position': s['position'] ?? 0,
      'duration': s['duration'] ?? 0,
    };
  }

  // --- 文件路径处理 ---

  final Map<String, String> _pathCache = {};
  // 每个 channel 的播放请求序号: play 时 +1 并记住当前序号, stop 时也 +1 使在途下载失效。
  final Map<String, int> _playSeq = {};
  // 每个 URL 的在途下载 (去重, 避免同一 URL 并发下载写同一文件)。
  final Map<String, Future<String?>> _httpDownloads = {};

  String? _resolveStoragePath(String path) {
    if (!path.startsWith('/storage/') && !path.startsWith('/sdcard/'))
      return path;
    if (_pathCache.containsKey(path)) return _pathCache[path];
    try {
      final f = File(path);
      if (!f.existsSync()) return null;
      final gameDir = _engineDir;
      final cacheDir = Directory('$gameDir/temp_audio');
      if (!cacheDir.existsSync()) cacheDir.createSync(recursive: true);
      _cleanupTempCache(30);
      final name = path.split('/').last;
      final dest = File('${cacheDir.path}/$name');
      if (!dest.existsSync()) {
        dest.writeAsBytesSync(f.readAsBytesSync());
      }
      final rel = 'temp_audio/$name';
      _pathCache[path] = rel;
      return rel;
    } catch (e) {
      LuaLog.instance.error('[LoveAudioManager] copy file failed: $e');
      return null;
    }
  }

  // --- HTTP 下载 ---

  /// 用 SHA1(url) 前缀做缓存文件名。旧实现只用 URL 最后一段路径,
  /// 不同歌曲可能同名 (如都是 index.mp3), 第二首会命中第一首的缓存,
  /// 表现为"切歌还是第一首"。
  String _httpCacheName(String url) {
    final digest = hex.encode(sha1.convert(utf8.encode(url)).bytes);
    var ext = '';
    final p = Uri.tryParse(url)?.path ?? '';
    final dot = p.lastIndexOf('.');
    if (dot >= 0) {
      final e = p.substring(dot).toLowerCase();
      if (e.length <= 6 && RegExp(r'^\.[a-z0-9]+$').hasMatch(e)) ext = e;
    }
    return 'http_${digest.substring(0, 20)}$ext';
  }

  void _startHttpPlay(
    String url,
    String channel,
    double volume,
    bool loop,
    int seq,
  ) {
    final cached = _pathCache[url];
    if (cached != null && File('$_engineDir/$cached').existsSync()) {
      if (seq == _playSeq[channel]) {
        _send('play', {
          'path': cached,
          'channel': channel,
          'volume': volume,
          'loop': loop,
        });
      }
      return;
    }
    _pathCache.remove(url); // 缓存文件已被清理, 需重新下载

    // 同一 URL 的并发下载去重: 只真正下载一次, 其余等待者复用同一个 Future。
    final future = _httpDownloads[url] ?? _downloadHttp(url);
    if (_httpDownloads[url] == null) {
      _httpDownloads[url] = future;
      future.whenComplete(() {
        if (identical(_httpDownloads[url], future)) {
          _httpDownloads.remove(url);
        }
      });
    }
    future.then((rel) {
      if (rel == null) {
        if (seq == _playSeq[channel]) {
          _dispatchToListeners(channel, 'error', {
            'msg': 'Download failed',
            'path': url,
          });
        }
        return;
      }
      _pathCache[url] = rel;
      // 下载完成时再次校验: 期间用户可能已切歌/停止 (seq 已变), 丢弃旧结果。
      if (seq == _playSeq[channel]) {
        _send('play', {
          'path': rel,
          'channel': channel,
          'volume': volume,
          'loop': loop,
        });
      } else {
        LuaLog.instance.info(
          '[LoveAudioManager] discarded stale download for $url (seq=$seq, current=${_playSeq[channel]})',
        );
      }
    });
  }

  /// 下载音频到缓存文件, 成功返回 love 引擎内相对路径, 失败返回 null。
  Future<String?> _downloadHttp(String url) async {
    try {
      final gameDir = _engineDir;
      final cacheDir = Directory('$gameDir/temp_audio');
      if (!cacheDir.existsSync()) cacheDir.createSync(recursive: true);
      _cleanupTempCache(30); // limit HTTP cache before download
      final name = _httpCacheName(url);
      final dest = File('${cacheDir.path}/$name');
      final rel = 'temp_audio/$name';

      if (dest.existsSync() && dest.lengthSync() > 0) return rel;

      LuaLog.instance.info('[LoveAudioManager] downloading: $url');
      final client = HttpClient();
      try {
        final request = await client.getUrl(Uri.parse(url));
        final response = await request.close();
        if (response.statusCode != 200) {
          LuaLog.instance.error(
            '[LoveAudioManager] HTTP ${response.statusCode}: $url',
          );
          return null;
        }
        // 先写 .part 再原子改名, 避免半截文件被当成完整缓存命中。
        final tmp = File('${dest.path}.part');
        final sink = tmp.openWrite();
        try {
          await for (final chunk in response) {
            sink.add(chunk);
          }
          await sink.close();
        } catch (_) {
          try {
            if (tmp.existsSync()) tmp.deleteSync();
          } catch (_) {}
          rethrow;
        }
        if (dest.existsSync()) dest.deleteSync();
        tmp.renameSync(dest.path);
        LuaLog.instance.info('[LoveAudioManager] downloaded -> $rel');
        return rel;
      } finally {
        client.close();
      }
    } catch (e) {
      LuaLog.instance.error('[LoveAudioManager] HTTP download failed: $e');
      return null;
    }
  }

  // --- 内部 ---

  void _send(String type, Map<String, dynamic> data) {
    // 引擎进程尚未启动、或 TCP 桥尚未握手完成时不丢命令：先入队，
    // 就绪回调 / ensureStarted 完成后统一排空。之前只判断 _started，
    // 导致「刚启动音乐就点播放」时命令被静默丢弃（表现为音乐启动失败）。
    if (!_started || !LoveBridge.instance.isReady(audioCanvasId)) {
      _pending.add(_PendingCmd(() => _send(type, data)));
      _scheduleRecovery();
      return;
    }
    final ok = LoveBridge.instance.send(audioCanvasId, {
      'type': type,
      'data': data,
    });
    if (!ok) {
      // 连接已死但 isReady 还没反应过来：重新入队并触发一次自愈重建。
      _pending.add(_PendingCmd(() => _send(type, data)));
      _scheduleRecovery();
    }
  }

  /// 延迟检查音频桥：若仍不可用则销毁残留进程并重新拉起一次。
  /// 解决「通知栏停止运行后再进来，音乐命令发不出去」这类宿主仍存活、
  /// 而 :love7 引擎进程已经不在/失去连接的场景。
  void _scheduleRecovery() {
    if (_recoverTimer?.isActive ?? false) return;
    _recoverTimer = Timer(const Duration(seconds: 5), () {
      _recoverTimer = null;
      if (LoveBridge.instance.isReady(audioCanvasId)) return;
      if (_starting) {
        // 仍在启动中（首次启动可能较慢），再等一轮。
        _scheduleRecovery();
        return;
      }
      if (!_started) return;
      unawaited(_recover());
    });
  }

  Future<void> _recover() async {
    if (_recovering) return;
    _recovering = true;
    try {
      LuaLog.instance.warn('[LoveAudioManager] 音频桥不可用，重建引擎进程');
      _started = false;
      LoveBridge.instance.setReadyCallback(audioCanvasId, null);
      try {
        await _channel.invokeMethod('destroyHeadless', {
          'canvasId': audioCanvasId,
        });
      } catch (_) {}
      await ensureStarted(_scriptsDir);
    } finally {
      _recovering = false;
    }
  }

  /// 排空就绪前缓存的命令。执行过程中若仍不可发送会重新入队。
  void _flushPending() {
    if (_pending.isEmpty) return;
    final cmds = List<_PendingCmd>.of(_pending);
    _pending.clear();
    for (final cmd in cmds) {
      cmd.execute();
    }
  }

  void notifyError(String channel, String message) {
    _dispatchToListeners(channel, 'error', {'msg': message});
  }

  void _dispatchToListeners(
    String channel,
    String type,
    Map<String, dynamic> data,
  ) {
    data['channel'] = channel;
    final dead = <int>[];
    for (final e in _listeners.entries.toList()) {
      try {
        e.value.call([channel, type, data]);
      } catch (_) {
        dead.add(e.key);
      }
    }
    for (final id in dead) {
      _listeners.remove(id)?.dispose();
    }
  }

  void _cleanupTempCache(int maxFiles) {
    try {
      final cacheDir = Directory('$_engineDir/temp_audio');
      if (!cacheDir.existsSync()) return;
      final files = cacheDir.listSync().whereType<File>().toList();
      if (files.length <= maxFiles) return;
      files.sort(
        (a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()),
      );
      for (int i = maxFiles; i < files.length; i++) {
        try {
          files[i].deleteSync();
        } catch (_) {}
      }
    } catch (_) {}
  }

  // --- 生命周期 ---

  Future<void> shutdown() async {
    _recoverTimer?.cancel();
    _recoverTimer = null;
    if (!_started) return;
    _started = false;
    for (final fn in _listeners.values) {
      fn.dispose();
    }
    _listeners.clear();
    LoveBridge.instance.setDartHandler(audioCanvasId, null);
    LoveBridge.instance.setReadyCallback(audioCanvasId, null);
    _cleanupTempCache(10); // trim cache to 10 files on exit
    try {
      await _channel.invokeMethod('destroyHeadless', {
        'canvasId': audioCanvasId,
      });
    } catch (e) {
      LuaLog.instance.warn('[LoveAudioManager] shutdown error: $e');
    }
  }

  String get scriptsDir => _scriptsDir;
}

class _PendingCmd {
  final void Function() execute;
  _PendingCmd(this.execute);
}

/// 系统媒体会话桥 — 将音频播放注册到 Android 系统通知栏媒体控件。
///
/// 由 Lua 侧 `host.media_session_init/update/release` 调用，
/// 通过 MethodChannel 桥接到 Java 侧的 MediaSessionCompat。
///
/// 媒体按键回调 (play/pause/skip/seek) 由 Java → Dart 反向通知，
/// 转发到已注册的 Lua 回调。
class MediaSessionBridge {
  MediaSessionBridge._() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onMediaButton') {
        final action = call.arguments is Map
            ? (call.arguments as Map)['action']?.toString()
            : null;
        final position = call.arguments is Map
            ? (call.arguments as Map)['position']
            : null;
        _onButton?.call([action, position]);
      }
    });
  }
  static final MediaSessionBridge instance = MediaSessionBridge._();

  static const _channel = MethodChannel('media_session');
  LuaFunctionRef? _onButton;

  void init() => _channel.invokeMethod('init');

  void updateMetadata({
    String? title,
    String? artist,
    String? album,
    int duration = 0,
    String? artwork,
  }) {
    // 只发送本次真正提供的字段; 空/缺省一律省略, 让原生侧保留已有元数据。
    // 否则仅更新播放状态时会把标题/歌手/封面清空 (显示成 App 名)。
    final args = <String, dynamic>{};
    if (title != null && title.isNotEmpty) args['title'] = title;
    if (artist != null && artist.isNotEmpty) args['artist'] = artist;
    if (album != null && album.isNotEmpty) args['album'] = album;
    if (duration > 0) args['duration'] = duration;
    if (artwork != null && artwork.isNotEmpty) args['artwork'] = artwork;
    _channel.invokeMethod('updateMetadata', args);
  }

  void updatePlaybackState({required String state, int position = 0}) {
    _channel.invokeMethod('updatePlaybackState', {
      'state': state,
      'position': position,
    });
  }

  void release() => _channel.invokeMethod('release');

  void setButtonHandler(LuaFunctionRef? fn) {
    _onButton = fn;
  }
}
