import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/config/ui_preferences.dart';
import '../../controllers/terminal_controller.dart';
import '../../widgets/glass_panel.dart';
import '../../widgets/water_glass_effects.dart';

/// 隐私政策页。
///
/// 内容来自 `assets/privacy_policy.md`，以 Markdown 渲染，便于完整展示
/// 权限说明、数据收集清单等长文本。
class PrivacyPolicyPage extends StatefulWidget {
  const PrivacyPolicyPage({super.key});

  @override
  State<PrivacyPolicyPage> createState() => _PrivacyPolicyPageState();
}

class _PrivacyPolicyPageState extends State<PrivacyPolicyPage> {
  late final Future<String> _policyFuture = rootBundle.loadString(
    'assets/privacy_policy.md',
  );

  Future<void> _openLink(String? href) async {
    if (href == null || href.isEmpty) return;
    final uri = Uri.tryParse(href);
    if (uri == null) return;
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  @override
  Widget build(BuildContext context) {
    // 首次启动的隐私同意页会先于主页打开，此时 HomeController 尚未注册，
    // 因此这里允许在没有它的情况下用默认天空背景展示政策内容。
    final home = Get.isRegistered<HomeController>()
        ? Get.find<HomeController>()
        : null;
    final theme = Theme.of(context);

    Widget buildContent(String backgroundPath) {
      return BubbleBackground(
        imagePath: backgroundPath,
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            surfaceTintColor: Colors.transparent,
            leading: WaterGlassInteractive(
              kind: WaterGlassPressKind.icon,
              glowClipRadius: 22,
              child: IconButton(
                tooltip: '返回',
                icon: const Icon(Icons.arrow_back),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
            title: const Text('隐私政策'),
            elevation: 0,
            scrolledUnderElevation: 0,
          ),
          body: FutureBuilder<String>(
            future: _policyFuture,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError || snapshot.data == null) {
                return const Center(
                  child: Text('隐私政策加载失败', style: TextStyle(color: Colors.grey)),
                );
              }
              return SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(18, 18, 18, 24),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surface.withValues(alpha: 0.86),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: MarkdownBody(
                    data: snapshot.data!,
                    selectable: true,
                    onTapLink: (_, href, _) => _openLink(href),
                    styleSheet: MarkdownStyleSheet.fromTheme(theme).copyWith(
                      p: theme.textTheme.bodyMedium?.copyWith(height: 1.65),
                      h1: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                      h2: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                      h3: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                      listBullet: theme.textTheme.bodyMedium?.copyWith(
                        height: 1.65,
                      ),
                      tableHead: theme.textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                      tableBody: theme.textTheme.bodySmall?.copyWith(
                        height: 1.5,
                      ),
                      blockSpacing: 12,
                      tableColumnWidth: const IntrinsicColumnWidth(),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      );
    }

    if (home == null) {
      final savedBackground = UiPreferences.homeBackgroundPath;
      return buildContent(
        savedBackground.isEmpty
            ? UiPreferences.defaultHomeBackground
            : savedBackground,
      );
    }
    return Obx(() {
      home.homeBackgroundPath.value;
      return buildContent(home.homeBackgroundPath.value);
    });
  }
}
