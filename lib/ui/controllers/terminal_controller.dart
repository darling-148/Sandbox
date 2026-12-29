import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:get/get.dart';
import 'package:global_repository/global_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/config/app_config.dart';
import '../../core/config/ui_preferences.dart';
import '../../core/constants/scripts.dart';
import '../../core/utils/file_utils.dart';
import '../widgets/sync_black_font_style.dart';
import 'terminal_tab_manager.dart';
import 'webview_tab_manager.dart';

class HomeController extends GetxController {
  // 终端标签页管理器
  late final TerminalTabManager terminalTabManager;
  // 通用 WebUI 标签页管理器 (无特定业务语义)
  final WebViewTabManager webViewTabManager = WebViewTabManager();
  // 再次点击当前导航图标: 终端页切换底部工具条; WebUI 页切换二级浏览器工具栏
  final RxBool terminalToolbarVisible = false.obs;
  final RxBool webviewToolbarVisible = false.obs;

  final RxString homeBackgroundPath = ''.obs;
  final RxList<String> homeBackgroundPaths = <String>[].obs;
  final RxDouble cardGlassOpacity = 0.42.obs;
  final RxDouble glassBlurAmount = 0.55.obs;

  /// 主页卡片模糊度（独立于「二层弹窗卡片模糊」，仅作用于主页 Lua 卡片），默认 0。
  final RxDouble homeCardBlurAmount = 0.0.obs;

  /// 防抖动开关（默认关闭）：开启后非水玻璃/毛玻璃风格上下拉升不抖动，
  /// 同时关闭水玻璃卡片与按键的按压晃动 / 回弹动效。
  final RxBool antiShakeEnabled = false.obs;

  /// 顶部 / 底部导航栏模糊度，与二层弹窗卡片模糊独立，默认 0。
  final RxDouble navBarBlurAmount = 0.0.obs;
  final RxInt navSelectionColor = 0xFFFFFFFF.obs;
  final RxDouble navSelectionOpacity = 0.5.obs;
  final RxDouble statusOverlayOpacity = 0.38.obs;
  final RxDouble terminalOverlayOpacity = 0.65.obs;
  // 液态玻璃高级参数（参考泡泡版外观设置）
  final RxDouble glassDepth = 32.0.obs;
  final RxDouble glassBorderStrength = 1.0.obs;
  final RxDouble glassSaturation = 1.5.obs;
  final RxDouble glassRefraction = 1.18.obs;

  /// 紫玻璃浓度（玻璃体紫色可见程度，30% ~ 70%）。
  final RxDouble purpleGlassMix = 0.30.obs;

  /// 白玻璃浓度（玻璃体白色可见程度，30% ~ 70%）。
  final RxDouble whiteGlassMix = 0.30.obs;

  /// 米色玻璃浓度（玻璃体米色可见程度，30% ~ 70%）。
  final RxDouble beigeGlassMix = 0.30.obs;

  /// 自定义玻璃色调浓度（跟随导航栏气泡选中色，默认 40%）。
  final RxDouble customGlassMix = 0.40.obs;

  /// 玻璃类型（玻璃材质）：见 [UiPreferences.glassStyle]，默认水玻璃。
  final RxInt glassStyle = 5.obs;
  final RxnInt pendingMainTabIndex = RxnInt();

  void clearPendingMainTabIndex(int index) {
    if (pendingMainTabIndex.value == index) {
      pendingMainTabIndex.value = null;
    }
  }

  // 检查两个条件是否都满足，如果满足则切到新版主界面的 WebUI 页。
  Future<void> initEnvir() async {
    List<String> androidFiles = [
      'libbash.so',
      'libbusybox.so',
      'liblibtalloc.so.2.so',
      'libloader.so',
      'libproot.so',
      'libsudo.so',
    ];
    String libPath = await getLibPath();
    Log.i('libPath -> $libPath');

    for (int i = 0; i < androidFiles.length; i++) {
      // when android target sdk > 28
      // cannot execute file in /data/data/com.xxx/files/usr/bin
      // so we need create a link to /data/data/com.xxx/files/usr/bin
      final sourcePath = '$libPath/${androidFiles[i]}';
      String fileName = androidFiles[i].replaceAll(RegExp('^lib|\\.so\$'), '');
      String filePath = '${RuntimeEnvir.binPath}/$fileName';
      // custom path, termux-api will invoke
      File file = File(filePath);
      FileSystemEntityType type = await FileSystemEntity.type(filePath);
      Log.i('$fileName type -> $type');
      if (type != FileSystemEntityType.notFound &&
          type != FileSystemEntityType.link) {
        // old version adb is plain file
        Log.i('find plain file -> $fileName, delete it');
        await file.delete();
      }
      Link link = Link(filePath);
      if (link.existsSync()) {
        link.deleteSync();
      }
      try {
        Log.i('create link -> $fileName ${link.path}');
        link.createSync(sourcePath);
      } catch (e) {
        Log.e('installAdbToEnvir error -> $e');
      }
    }
  }

  // 同步当前进度
  // Sync the current progress
  void createBusyboxLink() {
    try {
      List<String> links = [
        ...[
          'awk',
          'ash',
          'basename',
          'bzip2',
          'curl',
          'cp',
          'chmod',
          'cut',
          'cat',
          'du',
          'dd',
          'find',
          'grep',
          'gzip',
        ],
        ...[
          'hexdump',
          'head',
          'id',
          'lscpu',
          'mkdir',
          'realpath',
          'rm',
          'sed',
          'stat',
          'sh',
          'tr',
          'tar',
          'uname',
          'xargs',
          'xz',
          'xxd',
        ],
      ];

      for (String linkName in links) {
        Link link = Link('${RuntimeEnvir.binPath}/$linkName');
        if (!link.existsSync()) {
          link.createSync('${RuntimeEnvir.binPath}/busybox');
        }
      }
      Link link = Link('${RuntimeEnvir.binPath}/file');
      link.createSync('/system/bin/file');
    } catch (e) {
      Log.e('Create link failed -> $e');
    }
  }

  String _toUnixLineEndings(String content) {
    return content.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  }

  @override
  void onInit() {
    super.onInit();

    // 初始化终端标签页管理器
    terminalTabManager = TerminalTabManager();
    terminalTabManager.onTabClosed = (tabId) {
      // 用户手动关闭终端标签页 → 反查 spawn key 并更新运行态
      final key = _spawnTabIds.entries
          .where((e) => e.value == tabId)
          .map((e) => e.key)
          .firstOrNull;
      if (key != null) {
        _spawnTabIds.remove(key);
        _spawnGenerations[key] = (_spawnGenerations[key] ?? 0) + 1;
        _setSpawnRunning(key, false);
        _spawnExitCallbacks.remove(key)?.call();
      }
    };

    _loadUiPreferences();

    // 监听应用生命周期状态变化
    WidgetsBinding.instance.addObserver(
      LifecycleObserver(onResume: () {}, onPause: () {}),
    );
  }

  /// 默认背景图：未选择 / 删除自定义背景后使用的内置背景（鲸鱼水景）。
  static const String defaultHomeBackground =
      UiPreferences.defaultHomeBackground;

  // 加载自定义 WebView 列表
  void _loadUiPreferences() {
    // 旧版覆盖升级：先把旧默认（饱和度 1.0 / 城市少女壁纸）迁移到新默认。
    UiPreferences.migrateDefaultsOnUpgrade();
    homeBackgroundPath.value = UiPreferences.homeBackgroundPath;
    // 已删除的内置背景：清理旧持久化值，避免当前背景与图库选中态不一致。
    const removedBuiltIns = {
      'assets/backgrounds/background_sky.jpg',
      'assets/backgrounds/orange_cat_girl.jpg',
      'assets/backgrounds/background_girl.jpg',
      'assets/backgrounds/background_1796365507149.jpg',
      'assets/backgrounds/background_qwen.png',
      'assets/backgrounds/background_deepseek.png',
      'assets/backgrounds/background_gpt.png',
      'assets/backgrounds/background_opencode.png',
      'assets/backgrounds/background_glm.png',
    };
    if (removedBuiltIns.contains(homeBackgroundPath.value)) {
      UiPreferences.clearHomeBackgroundPath();
      homeBackgroundPath.value = '';
    }
    // 默认外观使用内置背景：全新安装或旧数据为空时补上默认背景。
    if (homeBackgroundPath.value.isEmpty) {
      UiPreferences.saveHomeBackgroundPath(defaultHomeBackground);
      homeBackgroundPath.value = defaultHomeBackground;
    }
    final savedPaths = [...UiPreferences.homeBackgroundPaths];
    final currentPath = homeBackgroundPath.value;
    if (currentPath.isNotEmpty &&
        !currentPath.startsWith('assets/') &&
        !savedPaths.contains(currentPath)) {
      savedPaths.insert(0, currentPath);
    }
    // 内置背景只作为当前值，不进入自定义历史列表。
    savedPaths.removeWhere((e) => e.startsWith('assets/'));
    homeBackgroundPaths.assignAll(savedPaths);
    cardGlassOpacity.value = UiPreferences.cardGlassOpacity;
    glassBlurAmount.value = UiPreferences.glassBlurAmount;
    homeCardBlurAmount.value = UiPreferences.homeCardBlurAmount;
    antiShakeEnabled.value = UiPreferences.antiShakeEnabled;
    navBarBlurAmount.value = UiPreferences.navBarBlurAmount;
    // 导航栏气泡默认为白色；旧版本默认紫色自动迁移一次，其它自定义颜色保留。
    var navColor = UiPreferences.navSelectionColor;
    if (navColor == 0xFF8B5CF6) {
      navColor = 0xFFFFFFFF;
      UiPreferences.saveNavSelectionColor(navColor);
    }
    navSelectionColor.value = navColor;
    navSelectionOpacity.value = UiPreferences.navSelectionOpacity;
    statusOverlayOpacity.value = UiPreferences.statusOverlayOpacity;
    terminalOverlayOpacity.value = UiPreferences.terminalOverlayOpacity;
    glassDepth.value = UiPreferences.glassDepth;
    glassBorderStrength.value = UiPreferences.glassBorderStrength;
    glassSaturation.value = UiPreferences.glassSaturation;
    glassRefraction.value = UiPreferences.glassRefraction;
    purpleGlassMix.value = UiPreferences.purpleGlassMix;
    whiteGlassMix.value = UiPreferences.whiteGlassMix;
    beigeGlassMix.value = UiPreferences.beigeGlassMix;
    customGlassMix.value = UiPreferences.customGlassMix;
    glassStyle.value = UiPreferences.glassStyle;
    _refreshSyncBlackBlueFont();
  }

  void setHomeBackgroundPath(String path) {
    UiPreferences.saveHomeBackgroundPath(path);
    homeBackgroundPath.value = path;
    // 内置背景不存在"删除/历史"概念，直接生效即可。
    if (path.startsWith('assets/')) return;
    // 已在图库中：只切换选中项，保持原顺序，避免横向列表重排跳动。
    if (homeBackgroundPaths.contains(path)) return;
    // 新图片追加到末尾，同样不打乱当前浏览位置。
    final next = <String>[
      ...homeBackgroundPaths.where((e) => !e.startsWith('assets/')),
      path,
    ].take(12).toList(growable: false);
    UiPreferences.saveHomeBackgroundPaths(next);
    homeBackgroundPaths.assignAll(next);
  }

  void removeHomeBackgroundPath(String path) {
    final next = homeBackgroundPaths.where((e) => e != path).toList();
    UiPreferences.saveHomeBackgroundPaths(next);
    homeBackgroundPaths.assignAll(next);
    // 删除当前正在使用的自定义图片后回到默认天空背景，
    // 而不是留空导致页面只剩兜底色。
    if (homeBackgroundPath.value == path) {
      setHomeBackgroundPath(defaultHomeBackground);
    }
  }

  void clearHomeBackgroundPath() {
    UiPreferences.clearHomeBackgroundPath();
    homeBackgroundPath.value = '';
  }

  void setCardGlassOpacity(double value) {
    final v = value.clamp(0.0, 0.95).toDouble();
    UiPreferences.saveCardGlassOpacity(v);
    cardGlassOpacity.value = v;
  }

  void setGlassBlurAmount(double value) {
    final v = value.clamp(0.0, 1.0).toDouble();
    UiPreferences.saveGlassBlurAmount(v);
    glassBlurAmount.value = v;
  }

  void setHomeCardBlurAmount(double value) {
    final v = value.clamp(0.0, 1.0).toDouble();
    UiPreferences.saveHomeCardBlurAmount(v);
    homeCardBlurAmount.value = v;
  }

  void setAntiShakeEnabled(bool value) {
    UiPreferences.saveAntiShakeEnabled(value);
    antiShakeEnabled.value = value;
  }

  void setNavBarBlurAmount(double value) {
    final v = value.clamp(0.0, 1.0).toDouble();
    UiPreferences.saveNavBarBlurAmount(v);
    navBarBlurAmount.value = v;
  }

  void setNavSelectionColor(int value) {
    UiPreferences.saveNavSelectionColor(value);
    navSelectionColor.value = UiPreferences.navSelectionColor;
    _refreshSyncBlackBlueFont();
  }

  void setNavSelectionOpacity(double value) {
    UiPreferences.saveNavSelectionOpacity(value);
    navSelectionOpacity.value = UiPreferences.navSelectionOpacity;
  }

  void setStatusOverlayOpacity(double value) {
    UiPreferences.saveStatusOverlayOpacity(value);
    statusOverlayOpacity.value = UiPreferences.statusOverlayOpacity;
  }

  void setTerminalOverlayOpacity(double value) {
    final v = value.clamp(0.0, 0.95).toDouble();
    UiPreferences.saveTerminalOverlayOpacity(v);
    terminalOverlayOpacity.value = v;
  }

  void setGlassDepth(double value) {
    final v = value.clamp(0.0, 64.0).toDouble();
    UiPreferences.saveGlassDepth(v);
    glassDepth.value = v;
  }

  void setGlassBorderStrength(double value) {
    final v = value.clamp(0.0, 1.0).toDouble();
    UiPreferences.saveGlassBorderStrength(v);
    // 不依赖 UiPreferences 回读（底层 Hive put 不 await），直接设置响应式值，实时跟手。
    glassBorderStrength.value = v;
  }

  void setGlassSaturation(double value) {
    final v = value.clamp(0.0, 2.0).toDouble();
    UiPreferences.saveGlassSaturation(v);
    glassSaturation.value = v;
  }

  void setGlassRefraction(double value) {
    final v = value.clamp(1.0, 2.0).toDouble();
    UiPreferences.saveGlassRefraction(v);
    glassRefraction.value = v;
  }

  void setPurpleGlassMix(double value) {
    final v = value.clamp(0.30, 0.70).toDouble();
    UiPreferences.savePurpleGlassMix(v);
    purpleGlassMix.value = v;
  }

  void setWhiteGlassMix(double value) {
    final v = value.clamp(0.30, 0.70).toDouble();
    UiPreferences.saveWhiteGlassMix(v);
    whiteGlassMix.value = v;
  }

  void setBeigeGlassMix(double value) {
    final v = value.clamp(0.30, 0.70).toDouble();
    UiPreferences.saveBeigeGlassMix(v);
    beigeGlassMix.value = v;
  }

  void setCustomGlassMix(double value) {
    final v = value.clamp(0.30, 0.70).toDouble();
    UiPreferences.saveCustomGlassMix(v);
    customGlassMix.value = v;
  }

  void setGlassStyle(int value) {
    UiPreferences.saveGlassStyle(value);
    glassStyle.value = value.clamp(0, 7);
    _refreshSyncBlackBlueFont();
  }

  /// 仅「选中颜色同步」且导航栏选中黑色时启用蓝色字体。
  bool get syncBlackBlueFont =>
      glassStyle.value == 0 && isNavSelectionBlack(navSelectionColor.value);

  void _refreshSyncBlackBlueFont() {
    final enabled = syncBlackBlueFont;
    if (syncBlackBlueFontEnabled.value != enabled) {
      syncBlackBlueFontEnabled.value = enabled;
    }
  }

  /// 固定为「流畅」档：不再暴露质量选项，模糊强度保持轻量。
  double get glassBlurSigma => glassBlurAmount.value * 30 * 0.76;

  /// 主页 Lua 卡片模糊强度（由外观页「主页卡片模糊度」单独调节）；
  /// 毛玻璃保持沿用原本的背景模糊参数。
  double get glassHomeCardBlurSigma => glassStyle.value == 6
      ? glassBlurSigma
      : homeCardBlurAmount.value * 30 * 0.76;

  /// 顶部 / 底部导航栏模糊强度；毛玻璃保持沿用原本的背景模糊参数。
  double get glassNavBlurSigma => glassStyle.value == 6
      ? glassBlurSigma
      : navBarBlurAmount.value * 30 * 0.76;

  /// 「选中颜色同步」「米色」与「水玻璃」让终端 / WebUI 弹出工具栏与
  /// 底部导航栏同步（水玻璃下工具栏模糊度跟随顶部导航栏调节）；
  /// 其他玻璃风格保持原有卡片玻璃表现不变。
  bool get syncToolbarWithNavBar =>
      glassStyle.value == 0 || glassStyle.value == 3 || glassStyle.value == 5;

  /// 导航栏（顶部标签栏 / 底部导航）的选中高亮颜色。
  Color get navSelectionColorValue => Color(
    navSelectionColor.value,
  ).withValues(alpha: navSelectionOpacity.value.clamp(0.0, 1.0));

  /// 玻璃厚度映射为面板描边宽度（1 px 基准 = 32）。
  double get glassPanelBorderWidth =>
      (glassDepth.value / 32).clamp(0.5, 2.5).toDouble();

  /// 折射率映射为高光强度。
  double get glassPanelHighlight =>
      (0.12 + (glassRefraction.value - 1.0) * 0.55).clamp(0.08, 0.7).toDouble();

  String _shellSingleQuote(String value) {
    return "'${value.replaceAll("'", "'\"'\"'")}'";
  }

  Future<void> runShellCommand(String command) => _runUbuntuShell(command);

  /// 供 Lua 脚本调用: 某 key 对应的实例是否正在运行 (有活动 Pty)。
  Future<void> ensureContainerScripts() async {
    Directory(RuntimeEnvir.tmpPath).createSync(recursive: true);
    Directory(RuntimeEnvir.homePath).createSync(recursive: true);
    Directory(RuntimeEnvir.binPath).createSync(recursive: true);
    await initEnvir();
    createBusyboxLink();
    final ubuntuAssetFile = File(
      '${RuntimeEnvir.homePath}/${Config.ubuntuFileName}',
    );
    if (!await ubuntuAssetFile.exists()) {
      final tmpFile = File('${ubuntuAssetFile.path}.part');
      try {
        final data = await rootBundle.load('assets/${Config.ubuntuFileName}');
        await tmpFile.writeAsBytes(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          flush: true,
        );
        await tmpFile.rename(ubuntuAssetFile.path);
      } catch (_) {
        if (await tmpFile.exists()) {
          await tmpFile.delete();
        }
        rethrow;
      }
    }
    for (final entity in Directory(RuntimeEnvir.homePath).listSync()) {
      if (entity is! File) continue;
      final name = entity.path.split(Platform.pathSeparator).last;
      if (name == Config.ubuntuFileName) continue;
      if (name == '${Config.ubuntuFileName}.part' ||
          ((name.startsWith('ubuntu-resolute-') ||
                  name.startsWith('ubuntu-noble-')) &&
              (name.endsWith('.tar.xz') || name.endsWith('.tar.gz')))) {
        try {
          entity.deleteSync();
        } catch (_) {}
      }
    }
    final appVersion = await getAppVersion();
    File(
      '${RuntimeEnvir.homePath}/common.sh',
    ).writeAsStringSync(_toUnixLineEndings(getCommonScript(appVersion)));
  }

  /// 原语: 解压/初始化 Ubuntu rootfs (进容器前的准备), 流式输出到终端 tab。
  Future<void> installRootfs({
    String title = '初始化容器',
    void Function()? onExit,
  }) async {
    await ensureContainerScripts();
    await terminalTabManager.addCommandTerminalTab(
      title: title,
      command:
          'source ${RuntimeEnvir.homePath}/common.sh\n'
          'install_ubuntu\n'
          'echo __ROOTFS_DONE__\n',
      onDoneMarker: '__ROOTFS_DONE__',
      onCommandDone: onExit,
    );
  }

  /// 通用 spawn 运行态跟踪 (按调用方给的 key)。
  final RxInt spawnRevision = 0.obs;
  final Map<String, bool> spawnRunning = {};
  final Map<String, String> _spawnTabIds = {};
  final Map<String, void Function()> _spawnExitCallbacks = {};
  final Map<String, int> _spawnGenerations = {};

  bool isSpawnRunning(String key) => spawnRunning[key] == true;

  void _setSpawnRunning(String? key, bool value) {
    if (key == null) return;
    spawnRunning[key] = value;
    spawnRevision.value++;
  }

  /// 原语: 在容器内运行一条(可长驻)命令, 流式输出到新终端 tab。
  /// key 非空时跟踪运行态 (标签活着=运行中; 命令退出或标签被关=停止)。
  /// 运行态在准备环境**之前**就置为 true, 避免复制/解压期间 UI 仍显示未启动
  /// 而进度与终端输出不一致 (同时防止重复点击触发重复安装)。
  Future<void> spawnContainer(
    String command, {
    String title = '容器任务',
    String? key,
    void Function()? onExit,
  }) async {
    final gen = key == null ? 0 : ((_spawnGenerations[key] ?? 0) + 1);
    if (key != null) {
      _spawnGenerations[key] = gen;
      if (onExit != null) _spawnExitCallbacks[key] = onExit;
      _setSpawnRunning(key, true);
    }
    bool isCurrent() => key == null || _spawnGenerations[key] == gen;
    var finished = false;
    void finish() {
      if (finished) return;
      finished = true;
      if (key != null) {
        if (!isCurrent()) return;
        _spawnTabIds.remove(key);
        _spawnExitCallbacks.remove(key);
        _setSpawnRunning(key, false);
      }
      onExit?.call();
    }

    try {
      await ensureContainerScripts();
      // 准备环境期间可能已被 stopSpawn / 关闭标签取消: 不再创建终端标签。
      if (!isCurrent() || finished) return;
      const marker = '__SPAWN_DONE__';
      // 进入 ubuntu 后先 clear 清掉 install_ubuntu / proot 登录的 bootstrap 噪声,
      // 再跑真正的命令 (clear 作为 login_ubuntu 命令的第一句, 在 ubuntu 内执行)。
      final cleaned = 'clear\n$command';
      final tabId = await terminalTabManager.addCommandTerminalTab(
        title: title,
        command:
            'source ${RuntimeEnvir.homePath}/common.sh\n'
            'install_ubuntu\n'
            'login_ubuntu ${_shellSingleQuote(cleaned)}\n'
            'printf \'\\n$marker\\n\'\n',
        onDoneMarker: marker,
        onCommandDone: finish,
      );
      if (tabId.isEmpty) {
        finish();
        return;
      }
      if (key != null && isCurrent() && !finished) {
        _spawnTabIds[key] = tabId;
      }
    } catch (e) {
      if (key != null && isCurrent() && !finished) {
        finished = true;
        _spawnTabIds.remove(key);
        _spawnExitCallbacks.remove(key);
        _setSpawnRunning(key, false);
        onExit?.call();
      } else if (key == null && !finished) {
        finished = true;
        onExit?.call();
      }
      rethrow;
    }
  }

  /// 停止 key 对应的 spawn (关闭其终端 tab 并 kill 进程)。
  void stopSpawn(String key) {
    // 使旧的 onDone 回调失效, 避免关闭标签后旧回调再次写运行态/触发回调。
    _spawnGenerations[key] = (_spawnGenerations[key] ?? 0) + 1;
    final id = _spawnTabIds.remove(key);
    final cb = _spawnExitCallbacks.remove(key);
    _setSpawnRunning(key, false);
    if (id != null) terminalTabManager.closeTabById(id);
    cb?.call();
  }

  /// 新建一个交互式终端标签页 (进入容器 bash)。
  /// 末尾的 clear 会被喂给已进入的 ubuntu 交互 bash (而非外层容器),
  /// 从而清掉安装/登录过程的噪声, 得到干净的 root 提示符。
  Future<void> newTerminalTab() async {
    await ensureContainerScripts();
    final n = terminalTabManager.tabs.length + 1;
    final cmd =
        'source ${RuntimeEnvir.homePath}/common.sh\n'
        'install_ubuntu\n'
        "login_ubuntu 'bash'\n"
        'clear\n';
    await terminalTabManager.addCommandTerminalTab(
      title: '终端 $n',
      command: cmd,
    );
  }

  /// 供 Lua 脚本调用: 在容器内执行命令并捕获输出与退出码。
  /// 返回 { 'code': int, 'output': String }。用唯一标记框住真实输出, 过滤 PTY 回显与提示符。
  Future<Map<String, dynamic>> runShellCapture(
    String command, {
    Duration timeout = const Duration(seconds: 60),
  }) async {
    const startMark = '__EXEC_START_7f3a2b__';
    const endMark = '__EXEC_END_7f3a2b__';
    final pty = createPTY();
    final done = Completer<void>();
    final buffer = StringBuffer();
    // 只保留尾部一小段用于匹配结束标记, 避免每块数据都把整个输出转成字符串 (O(n²))
    final tail = StringBuffer();
    final sub = pty.output.listen(
      (data) {
        final text = utf8.decode(data, allowMalformed: true);
        buffer.write(text);
        tail.write(text);
        final tailText = tail.toString();
        if (tailText.length > 1024) {
          tail.clear();
          tail.write(tailText.substring(tailText.length - 512));
        }
        if (tail.toString().contains('$endMark:')) {
          if (!done.isCompleted) done.complete();
        }
      },
      onDone: () {
        if (!done.isCompleted) done.complete();
      },
      onError: (_) {
        if (!done.isCompleted) done.complete();
      },
    );
    final wrapped = 'echo $startMark; $command; echo "$endMark:\$?"';
    pty.writeString(
      'source ${RuntimeEnvir.homePath}/common.sh\n'
      'login_ubuntu ${_shellSingleQuote(wrapped)}\n'
      'exit\n',
    );
    await done.future.timeout(timeout, onTimeout: () {});
    await sub.cancel();
    pty.kill();

    final raw = buffer.toString();
    var code = -1;
    var out = raw;
    final startIdx = raw.lastIndexOf(startMark);
    if (startIdx >= 0) {
      final afterStart = raw.substring(startIdx + startMark.length);
      final endIdx = afterStart.indexOf(endMark);
      out = endIdx >= 0 ? afterStart.substring(0, endIdx) : afterStart;
    }
    final endMatch = RegExp('$endMark:(\\d+)').firstMatch(raw);
    if (endMatch != null) code = int.tryParse(endMatch.group(1) ?? '') ?? -1;
    out = out.replaceAll(RegExp(r'\x1B\[[0-9;?]*[ -/]*[@-~]'), '').trim();
    return {'code': code, 'output': out};
  }

  Future<void> _runUbuntuShell(String command) async {
    final pty = createPTY();
    final done = Completer<void>();
    final sub = pty.output.listen(
      (_) {},
      onDone: () {
        if (!done.isCompleted) done.complete();
      },
      onError: (_) {
        if (!done.isCompleted) done.complete();
      },
    );
    pty.writeString(
      'source ${RuntimeEnvir.homePath}/common.sh\n'
      'login_ubuntu ${_shellSingleQuote(command)}\n'
      'exit\n',
    );
    await done.future.timeout(const Duration(seconds: 20), onTimeout: () {});
    await sub.cancel();
    pty.kill();
  }

  @override
  void onClose() {
    WidgetsBinding.instance.removeObserver(
      LifecycleObserver(onResume: () {}, onPause: () {}),
    );
    super.onClose();
  }
}

// 应用生命周期观察者类
class LifecycleObserver extends WidgetsBindingObserver {
  final VoidCallback onResume;
  final VoidCallback onPause;

  LifecycleObserver({required this.onResume, required this.onPause});

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    switch (state) {
      case AppLifecycleState.resumed:
        onResume();
        break;
      case AppLifecycleState.paused:
        onPause();
        break;
      default:
        break;
    }
  }
}
