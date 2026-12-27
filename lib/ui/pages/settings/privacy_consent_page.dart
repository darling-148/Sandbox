import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../core/config/ui_preferences.dart';
import '../../../core/services/app_permissions.dart';
import '../../../core/utils/app_exit.dart';
import '../../routes/app_routes.dart';
import '../../widgets/glass_panel.dart';
import '../../widgets/water_glass_effects.dart';
import 'privacy_policy_page.dart';

/// 首次启动隐私政策同意页。
///
/// 未同意前不进入主界面；点「不同意并退出」直接关闭应用。
class PrivacyConsentPage extends StatelessWidget {
  const PrivacyConsentPage({super.key});

  Future<void> _agree() async {
    UiPreferences.savePrivacyConsentAccepted();
    Get.offAllNamed(AppRoutes.main);
    // 同意隐私政策后申请一次通知权限：此时界面已渲染，系统授权框不会被丢弃。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(requestNotificationPermissionOnce());
    });
  }

  void _disagree() {
    // 结束 Activity 任务后再退出进程，避免下次启动恢复已失效的 Flutter 引擎。
    exitApp();
  }

  Widget _point(
    BuildContext context,
    IconData icon,
    String title,
    String desc,
  ) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: cs.primary.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(11),
            ),
            child: Icon(icon, size: 20, color: cs.primary),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  desc,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.5,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    // 与背景图库当前选中的壁纸保持一致；未设置时回退内置默认壁纸。
    final savedBackground = UiPreferences.homeBackgroundPath;
    final background = savedBackground.isEmpty
        ? UiPreferences.defaultHomeBackground
        : savedBackground;
    return PopScope(
      canPop: false,
      child: BubbleBackground(
        imagePath: background,
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
                  child: Column(
                    children: [
                      Expanded(
                        child: SingleChildScrollView(
                          child: Container(
                            padding: const EdgeInsets.fromLTRB(22, 26, 22, 22),
                            decoration: BoxDecoration(
                              color: cs.surface.withValues(alpha: 0.9),
                              borderRadius: BorderRadius.circular(26),
                              border: Border.all(
                                color: cs.outlineVariant.withValues(alpha: 0.5),
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.12),
                                  blurRadius: 28,
                                  offset: const Offset(0, 12),
                                ),
                              ],
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Center(
                                  child: Container(
                                    width: 64,
                                    height: 64,
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        begin: Alignment.topLeft,
                                        end: Alignment.bottomRight,
                                        colors: [cs.primary, cs.tertiary],
                                      ),
                                      borderRadius: BorderRadius.circular(20),
                                    ),
                                    child: const Icon(
                                      Icons.privacy_tip_rounded,
                                      size: 34,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 18),
                                Center(
                                  child: Text(
                                    '欢迎使用 Sandbox',
                                    style: theme.textTheme.headlineSmall
                                        ?.copyWith(fontWeight: FontWeight.bold),
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Center(
                                  child: Text(
                                    '在开始之前，请阅读并同意我们的隐私政策',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: cs.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 20),
                                Text(
                                  '我们重视你的隐私',
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                _point(
                                  context,
                                  Icons.storage_rounded,
                                  '数据仅保存在本机',
                                  'Lua 脚本、容器环境与配置都保存在你的设备上，我们不上传、不收集。',
                                ),
                                _point(
                                  context,
                                  Icons.block_rounded,
                                  '无广告、无统计 SDK',
                                  '不收集设备标识、日志、崩溃或诊断数据，不要求注册账号。',
                                ),
                                _point(
                                  context,
                                  Icons.shield_outlined,
                                  '权限按需申请',
                                  '仅在对应功能使用时申请存储、通知、麦克风等权限，可随时在系统设置中撤回。',
                                ),
                                const SizedBox(height: 18),
                                Container(
                                  padding: const EdgeInsets.all(14),
                                  decoration: BoxDecoration(
                                    color: cs.primary.withValues(alpha: 0.06),
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '第三方组件说明',
                                        style: TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          color: cs.onSurface,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        '本应用内置独立的 Ubuntu 容器环境，并可选安装 opencode 等第三方组件，这些组件的行为遵循各自的隐私政策。',
                                        style: TextStyle(
                                          fontSize: 12,
                                          height: 1.5,
                                          color: cs.onSurfaceVariant,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 14),
                                Center(
                                  child: WaterGlassInteractive(
                                    kind: WaterGlassPressKind.button,
                                    glowClipRadius: 22,
                                    child: TextButton.icon(
                                      onPressed: () =>
                                          Get.to(() => const PrivacyPolicyPage()),
                                      icon: const Icon(
                                        Icons.open_in_new_rounded,
                                        size: 18,
                                      ),
                                      label: const Text('查看完整隐私政策'),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            flex: 5,
                            child: WaterGlassInteractive(
                              kind: WaterGlassPressKind.button,
                              glowClipRadius: 24,
                              child: OutlinedButton(
                                onPressed: _disagree,
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size.fromHeight(48),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                  ),
                                  foregroundColor: cs.error,
                                  overlayColor: glassTapOverlayColor(),
                                  backgroundColor: cs.surface.withValues(
                                    alpha: 0.86,
                                  ),
                                  textStyle: const TextStyle(fontSize: 14.5),
                                  side: BorderSide(
                                    color: cs.error.withValues(alpha: 0.45),
                                  ),
                                ),
                                child: const Text(
                                  '不同意并退出',
                                  maxLines: 1,
                                  softWrap: false,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            flex: 6,
                            child: WaterGlassInteractive(
                              kind: WaterGlassPressKind.button,
                              glowClipRadius: 24,
                              child: FilledButton(
                                onPressed: _agree,
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size.fromHeight(48),
                                  overlayColor: glassTapOverlayColor(),
                                  textStyle: const TextStyle(fontSize: 14.5),
                                ),
                                child: const Text(
                                  '同意并继续',
                                  maxLines: 1,
                                  softWrap: false,
                                ),
                              ),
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
        ),
      ),
    );
  }
}
