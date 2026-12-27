import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:global_repository/global_repository.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../controllers/terminal_controller.dart';
import '../../widgets/glass_panel.dart';
import '../../widgets/water_glass_effects.dart';
import '../../../core/config/app_meta.dart';
import '../../../core/constants/scripts.dart' as scripts;
import '../../../core/services/password_manager.dart';
import '../../../core/utils/app_exit.dart';
import 'appearance_page.dart';
import 'privacy_policy_page.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  bool _isBatteryOptimizationIgnored = false;

  @override
  void initState() {
    super.initState();
    _checkBatteryOptimizationStatus();
  }

  // 检查电池优化豁免状态
  Future<void> _checkBatteryOptimizationStatus() async {
    if (!Platform.isAndroid) return;

    try {
      final status = await Permission.ignoreBatteryOptimizations.status;
      setState(() {
        _isBatteryOptimizationIgnored = status.isGranted;
      });
    } catch (e) {
      Log.e('检查电池优化豁免状态失败: $e', tag: 'Sandbox');
    }
  }

  // 请求电池优化豁免
  Future<void> _requestBatteryOptimization() async {
    if (!Platform.isAndroid) return;

    try {
      final status = await Permission.ignoreBatteryOptimizations.status;
      if (!mounted) return;

      if (status.isGranted) {
        Get.snackbar(
          '已授权',
          '已获得电池优化豁免权限',
          snackPosition: SnackPosition.BOTTOM,
          duration: const Duration(seconds: 2),
        );
        return;
      }

      // 保留系统原生授权弹窗，不再额外套应用内说明卡片。
      final result = await Permission.ignoreBatteryOptimizations.request();

      // 等待对话框关闭后重新检查状态
      await Future.delayed(const Duration(milliseconds: 500));
      await _checkBatteryOptimizationStatus();

      if (result.isGranted) {
        Get.snackbar(
          '授权成功',
          '已获得电池优化豁免权限',
          snackPosition: SnackPosition.BOTTOM,
          duration: const Duration(seconds: 2),
        );
      } else {
        Get.snackbar(
          '授权失败',
          '未获得电池优化豁免权限',
          snackPosition: SnackPosition.BOTTOM,
          backgroundColor: Colors.orange,
          colorText: Colors.white,
          duration: const Duration(seconds: 2),
        );
      }
    } catch (e) {
      Log.e('请求电池优化豁免失败: $e', tag: 'Sandbox');
      Get.snackbar(
        '请求失败',
        '请求电池优化豁免时发生错误: $e',
        snackPosition: SnackPosition.BOTTOM,
        backgroundColor: Colors.red,
        colorText: Colors.white,
        duration: const Duration(seconds: 3),
      );
    }
  }

  // 执行备份操作
  Future<void> _openFileManager() async {
    try {
      // 使用 DocumentsProvider 的 content URI 打开文件管理器
      // authority: 当前应用包名.documents
      // rootId: ubuntu_root
      final packageName =
          RuntimeEnvir.packageName ??
          (AppMeta.packageName.isNotEmpty
              ? AppMeta.packageName
              : 'com.sandbox.app');
      final contentUri = Uri.parse(
        'content://$packageName.documents/root/ubuntu_root',
      );

      if (await canLaunchUrl(contentUri)) {
        await launchUrl(contentUri, mode: LaunchMode.externalApplication);

        Get.snackbar(
          '已打开',
          '已在文件管理器中打开 Sandbox Ubuntu 文件系统',
          snackPosition: SnackPosition.BOTTOM,
          duration: const Duration(seconds: 2),
        );
      } else {
        // 如果无法打开，提供备选方案
        Get.dialog(
          transitionDuration: const Duration(milliseconds: 100),
          AlertDialog(
            title: const Text('打开文件系统'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Ubuntu 文件系统已挂载至系统"文件"应用的侧栏，名称为:',
                  style: TextStyle(fontSize: 14),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Sandbox Ubuntu',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: Colors.blue,
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  '你可以手动打开系统"文件"应用，在侧栏中找到"Sandbox Ubuntu"来访问。',
                  style: TextStyle(fontSize: 12, color: Colors.grey),
                ),
                const SizedBox(height: 8),
                const Text(
                  '或使用 MT 文件管理器等应用，添加以下路径至侧栏:',
                  style: TextStyle(fontSize: 12, color: Colors.grey),
                ),
                const SizedBox(height: 8),
                SelectableText(
                  scripts.ubuntuPath,
                  style: const TextStyle(
                    fontSize: 11,
                    fontFamily: 'monospace',
                    color: Colors.blue,
                  ),
                ),
              ],
            ),
            actions: [
              WaterGlassInteractive(
                kind: WaterGlassPressKind.button,
                glowClipRadius: 22,
                child: TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.black,
                    overlayColor: glassTapOverlayColor(),
                  ),
                  onPressed: () async {
                    await Clipboard.setData(
                      ClipboardData(text: scripts.ubuntuPath),
                    );
                    Get.back();
                    Get.snackbar(
                      '已复制',
                      '路径已复制到剪贴板',
                      snackPosition: SnackPosition.BOTTOM,
                      duration: const Duration(seconds: 2),
                    );
                  },
                  child: const Text('复制路径'),
                ),
              ),
              WaterGlassInteractive(
                kind: WaterGlassPressKind.button,
                glowClipRadius: 22,
                child: TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.black,
                    overlayColor: glassTapOverlayColor(),
                  ),
                  onPressed: () => Get.back(),
                  child: const Text('关闭'),
                ),
              ),
            ],
          ),
        );
      }
    } catch (e) {
      Log.e('打开文件管理器失败: $e', tag: 'Sandbox');
      Get.snackbar(
        '打开失败',
        '无法打开文件管理器: $e',
        snackPosition: SnackPosition.BOTTOM,
        backgroundColor: Colors.red,
        colorText: Colors.white,
        duration: const Duration(seconds: 3),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final home = Get.find<HomeController>();
    return Obx(
      () => BackdropGroup(
        child: ListView(
          padding: const EdgeInsets.only(top: 4, bottom: 16),
          children: [
            _settingsCard(home, _appearanceTile()),
            _settingsCard(home, _batteryTile()),
            _settingsCard(home, _fileSystemTile()),
            _settingsCard(home, _clearCacheTile(context)),
            _settingsCard(home, _privacyTile()),
            _settingsCard(home, _exitTile(home)),
          ],
        ),
      ),
    );
  }

  /// 设置项统一卡片化：内容保持原样，仅增加玻璃卡片图层。
  Widget _settingsCard(HomeController home, Widget child) {
    home.antiShakeEnabled.value;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: GlassPanel(
        borderRadius: BorderRadius.circular(18),
        opacity: home.cardGlassOpacity.value,
        blur: home.glassHomeCardBlurSigma,
        homeCard: true,
        padding: EdgeInsets.zero,
        waterPress: WaterGlassPressKind.card,
        // 设置页跳转项同样去掉 Material 水波纹 / 高亮闪底。
        child: Builder(
          builder: (inner) => withoutGlassTapFlash(inner, child),
        ),
      ),
    );
  }

  /// 设置页底部：隐私政策。
  Widget _privacyTile() {
    return ListTile(
      leading: const Icon(Icons.privacy_tip_outlined),
      title: const Text('隐私政策'),
      subtitle: const Text('查看应用隐私政策'),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => Get.to(() => const PrivacyPolicyPage()),
    );
  }

  Widget _appearanceTile() {
    return ListTile(
      leading: const Icon(Icons.palette_outlined),
      title: const Text('外观设置'),
      subtitle: const Text('背景图片、毛玻璃与图标效果'),
      trailing: const Icon(Icons.chevron_right),
      // 外观页本身也是透明背景：使用非不透明路由 + 淡入，
      // 转场期间保留设置页壁纸，避免路由默认底色闪出一层白色。
      onTap: () => Navigator.of(context).push(
        PageRouteBuilder<void>(
          opaque: false,
          barrierColor: Colors.transparent,
          transitionDuration: const Duration(milliseconds: 220),
          reverseTransitionDuration: const Duration(milliseconds: 180),
          pageBuilder: (_, _, _) => const AppearanceSettingsPage(),
          transitionsBuilder: (_, animation, _, child) =>
              FadeTransition(opacity: animation, child: child),
        ),
      ),
    );
  }

  Widget _batteryTile() {
    return ListTile(
      leading: const Icon(Icons.battery_saver),
      title: const Text('电池优化豁免'),
      subtitle: Text(
        _isBatteryOptimizationIgnored
            ? '已授权：后台更稳定（省电模式，不持有唤醒锁）'
            : '未授权（点击授权）：系统可能清理后台进程',
      ),
      trailing: _isBatteryOptimizationIgnored
          ? const Icon(Icons.check_circle, color: Colors.green)
          : const Icon(Icons.warning, color: Colors.orange),
      onTap: () => _requestBatteryOptimization(),
    );
  }

  Widget _fileSystemTile() {
    return ListTile(
      leading: const Icon(Icons.folder),
      title: const Text('文件系统'),
      subtitle: const Text('内置 Ubuntu 文件系统已挂载至 \'文件\'\n可添加至 MT 文件管理器侧栏以快捷访问'),
      onTap: () => _openFileManager(),
    );
  }

  Widget _clearCacheTile(BuildContext context) {
    return ListTile(
      leading: const Icon(Icons.delete_outline),
      title: const Text('清空本应用 WebView 缓存'),
      subtitle: const Text('只清理本应用 WebView 缓存和本应用保存的密码'),
      onTap: () async {
        try {
          for (final t in Get.find<HomeController>().webViewTabManager.tabs) {
            await t.controller.clearCache();
          }
          await PasswordManager.clearAllPasswords();
          Get.snackbar(
            '成功',
            'WebView 缓存和密码已清理',
            snackPosition: SnackPosition.BOTTOM,
          );
        } catch (e) {
          Get.snackbar(
            '清理失败',
            e.toString(),
            snackPosition: SnackPosition.BOTTOM,
            backgroundColor: Colors.red,
            colorText: Colors.white,
          );
        }
      },
    );
  }

  Widget _exitTile(HomeController home) {
    return ListTile(
      leading: const Icon(Icons.exit_to_app, color: Colors.red),
      title: const Text('退出应用', style: TextStyle(color: Colors.red)),
      subtitle: const Text('退出 Sandbox'),
      onTap: () async {
        final confirm = await Get.dialog<bool>(
          transitionDuration: const Duration(milliseconds: 100),
          useSafeArea: false,
          barrierColor: Colors.black.withValues(alpha: 0.06),
          Dialog(
            backgroundColor: Colors.transparent,
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            insetPadding: const EdgeInsets.symmetric(horizontal: 36),
            child: GlassDialogCard(
              imagePath: home.homeBackgroundPath.value,
              opacity: home.cardGlassOpacity.value,
              blur: home.glassBlurSigma,
              child: MediaQuery.withNoTextScaling(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(22, 20, 14, 12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(
                        children: [
                          Icon(Icons.exit_to_app, size: 22, color: Colors.red),
                          SizedBox(width: 8),
                          Text(
                            '确认退出',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      const Padding(
                        padding: EdgeInsets.only(right: 8),
                        child: Text('确定要退出应用吗？'),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          WaterGlassInteractive(
                            kind: WaterGlassPressKind.button,
                            glowClipRadius: 22,
                            child: TextButton(
                              style: TextButton.styleFrom(
                                shape: const StadiumBorder(),
                                foregroundColor: Colors.black,
                                overlayColor: glassTapOverlayColor(),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 18,
                                  vertical: 10,
                                ),
                              ),
                              onPressed: () => Get.back(result: false),
                              child: const Text('取消'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          // 同终端 / 导入弹窗：确认键使用固定底色 Material 按钮，
                          // 不再叠加 GlassButtonSurface，避免点击时闪屏。
                          WaterGlassInteractive(
                            kind: WaterGlassPressKind.button,
                            glowClipRadius: 22,
                            child: FilledButton(
                              style: FilledButton.styleFrom(
                                backgroundColor: Theme.of(context)
                                    .colorScheme
                                    .error
                                    .withValues(alpha: 0.22),
                                foregroundColor: Colors.black,
                                overlayColor:
                                    glassTapOverlayColor() ??
                                    Theme.of(context).colorScheme.error
                                        .withValues(alpha: 0.10),
                                shadowColor: Colors.transparent,
                                surfaceTintColor: Colors.transparent,
                                elevation: 0,
                                shape: const StadiumBorder(),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 18,
                                  vertical: 10,
                                ),
                              ),
                              onPressed: () => Get.back(result: true),
                              child: const Text('退出'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        if (confirm == true) {
          Get.snackbar(
            '退出应用',
            '应用即将退出',
            snackPosition: SnackPosition.BOTTOM,
            duration: const Duration(seconds: 2),
          );
          Future.delayed(const Duration(seconds: 2), () => exitApp());
        }
      },
    );
  }
}
