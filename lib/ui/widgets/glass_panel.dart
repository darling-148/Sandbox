import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../core/config/ui_preferences.dart';
import 'top_bar_style.dart';
import 'water_glass_effects.dart';

export 'water_glass_effects.dart'
    show glassTapFlashFreeTheme, glassTapOverlayColor, withoutGlassTapFlash;

/// 统一处理内置资源图与本地文件背景，避免各页面重复判断。
Widget appBackgroundImage(
  String path, {
  required Widget fallback,
  BoxFit fit = BoxFit.cover,
  int? cacheWidth,
  FilterQuality filterQuality = FilterQuality.low,
}) {
  if (path.isEmpty) return fallback;

  // 回退底色只垫在图片层下方：首次加载时图片透明会透出底色；
  // gaplessPlayback 让同位置切换背景时保留上一张图直到新图解码完成，
  // 不能再用 frameBuilder 在 frame==null 时盖掉旧图，否则切换会闪一下兜底色。
  Widget imageLayer(ImageProvider provider) {
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(child: fallback),
        Image(
          image: ResizeImage.resizeIfNeeded(cacheWidth, null, provider),
          fit: fit,
          filterQuality: filterQuality,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => fallback,
        ),
      ],
    );
  }

  if (path.startsWith('assets/')) {
    return imageLayer(AssetImage(path));
  }
  if (!File(path).existsSync()) return fallback;
  return imageLayer(FileImage(File(path)));
}

class BubbleBackground extends StatelessWidget {
  final String imagePath;
  final Widget child;

  const BubbleBackground({
    super.key,
    required this.imagePath,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final saturation =
        homeControllerOrNull()?.glassSaturation.value ??
        UiPreferences.glassSaturation;
    final media = MediaQuery.maybeOf(context);
    // 背景图按屏幕物理像素解码，避免大图全尺寸解码占用显存/内存导致掉帧。
    final cacheWidth = media == null
        ? null
        : (media.size.width * media.devicePixelRatio).round();

    Widget background = appBackgroundImage(
      imagePath,
      fit: BoxFit.cover,
      cacheWidth: cacheWidth,
      // 中等级采样，缩放后边缘更干净。
      filterQuality: FilterQuality.medium,
      fallback: const ColoredBox(color: _fallbackBackdropColor),
    );

    if ((saturation - 1.0).abs() > 0.01) {
      background = ColorFiltered(
        colorFilter: ColorFilter.matrix(_saturationMatrix(saturation)),
        child: background,
      );
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        // 背景独立成层，滚动内容重建时无需重绘背景。
        RepaintBoundary(child: background),
        child,
      ],
    );
  }
}

/// 玻璃面板的底色（与 [GlassPanel] 内部算法保持一致，供自绘卡片复用）。
Color glassPanelTint(BuildContext context, double opacity) {
  final theme = Theme.of(context);
  final normalizedOpacity = opacity.clamp(0.0, 0.95).toDouble();
  return theme.colorScheme.surface.withValues(
    alpha: theme.brightness == Brightness.dark
        ? (normalizedOpacity * 0.68).clamp(0.0, 0.95).toDouble()
        : normalizedOpacity,
  );
}

class GlassPanel extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry? padding;
  final BorderRadiusGeometry borderRadius;
  final double blur;
  final Color? color;
  final double opacity;

  /// 是否为顶部 / 底部导航栏等「页面框架」玻璃。
  ///
  /// 导航栏使用外观页「导航栏模糊」独立参数，与卡片的二层卡片模糊分开控制。
  final bool chrome;

  /// 是否允许使用实时折射管线（水玻璃）。
  ///
  /// 弹窗 / 代理展开等叠在页面上的临时面板关闭后可走普通透明玻璃
  /// （LightweightLiquidGlass），避免实时折射把背后的页面内容折射进
  /// 面板造成显示异常。
  final bool liveRefraction;

  /// 是否为主页 Lua 卡片（card / section / expansion）：
  /// 使用「主页卡片模糊度」参数，且不被滚动容器抑制背板模糊。
  final bool homeCard;

  /// 可选：覆盖当前全局玻璃风格，仅本面板使用指定材质预设
  /// （例如二级弹窗固定使用 4 = 通透玻璃）。
  final int? materialStyle;

  /// 水玻璃（全局样式 5）下的交互形态：按下缩放 / 果冻晃动 / 触摸水光。
  ///
  /// 为 null 时不附加动效；非水玻璃样式下始终忽略，保持原布局与命中区。
  final WaterGlassPressKind? waterPress;

  /// 可选：覆盖水玻璃触摸辉光的默认水蓝色。
  final Color? waterGlowColor;

  /// 叠层玻璃强度（0..1）：不传时根据是否嵌在另一块玻璃里自动判断。
  ///
  /// 玻璃内部的第二层玻璃（按钮、标签、子卡片等）会自动提高密度与
  /// 边缘高光，形成「玻璃叠玻璃」的卡片叠层效果；所有玻璃样式共用。
  final double? density;

  /// 额外的边缘高光（0..1）：选中气泡 / 叠层外圈等需要更明显的
  /// 玻璃质感时使用。
  final double? glow;

  const GlassPanel({
    super.key,
    required this.child,
    this.padding,
    this.borderRadius = const BorderRadius.all(Radius.circular(18)),
    this.blur = 18,
    this.color,
    this.opacity = 0.62,
    this.chrome = false,
    this.liveRefraction = true,
    this.homeCard = false,
    this.materialStyle,
    this.waterPress,
    this.waterGlowColor,
    this.density,
    this.glow,
  });

  @override
  Widget build(BuildContext context) {
    // 响应式读取玻璃参数：外观页「高级设置」拖动「玻璃厚度 / 玻璃边界 /
    // 折射率 / 色彩饱和度」滑块时，所有玻璃面板立即重绘，
    // 不再依赖页面其它状态变化才刷新一次。
    return Obx(() {
      final home = homeControllerOrNull();
      final style = home?.glassStyle.value ?? UiPreferences.glassStyle;
      final antiShake =
          home?.antiShakeEnabled.value ?? UiPreferences.antiShakeEnabled;
      final borderStrength =
          home?.glassBorderStrength.value ?? UiPreferences.glassBorderStrength;
      final depth = home?.glassDepth.value ?? UiPreferences.glassDepth;
      final saturation =
          home?.glassSaturation.value ?? UiPreferences.glassSaturation;
      final refraction =
          home?.glassRefraction.value ?? UiPreferences.glassRefraction;

      final scheme = Theme.of(context).colorScheme;
      final material = GlassMaterial.forStyle(
        materialStyle ?? style,
        scheme,
        purpleMix: home?.purpleGlassMix.value ?? UiPreferences.purpleGlassMix,
        whiteMix: home?.whiteGlassMix.value ?? UiPreferences.whiteGlassMix,
        beigeMix: home?.beigeGlassMix.value ?? UiPreferences.beigeGlassMix,
        customMix: home?.customGlassMix.value ?? UiPreferences.customGlassMix,
        // 自定义玻璃同步跟随导航栏气泡选中颜色。
        customTint: home?.navSelectionColorValue ?? const Color(0xFFFFFFFF),
      );
      final normalizedOpacity = (opacity * material.opacityScale)
          .clamp(0.0, 0.95)
          .toDouble();
      final blurSigma = (blur * material.blurScale).clamp(0.0, 40.0).toDouble();
      // 滚动容器内关闭背景模糊：每个列表项各做一次 BackdropFilter 是长列表掉帧的
      // 主要原因。保留轻量玻璃的描边/高光即可，滚动时明显更顺滑。
      final inScrollView = Scrollable.maybeOf(context) != null;
      // 顶层玻璃的背板模糊规则：
      // - 水玻璃使用实时折射管线，顶层不再重复叠背景模糊；
      // - 磨砂（毛玻璃）始终保留真实背景模糊磨砂感；
      // - 普通风格在滚动容器内不模糊（避免长列表逐项 BackdropFilter 掉帧）。
      // 导航栏（[chrome]）由调用方传入独立的「导航栏模糊」值，不使用这里的抑制逻辑。
      final suppressBlur = material.realGlass
          ? true
          : (material.frosted ? false : inScrollView);
      // 第二层卡片（卡片里的按钮 / 标签 / 子面板 / 弹窗内按钮等）单独使用
      // 「二层卡片模糊」参数：即使顶层玻璃为了省性能关闭了背板模糊，
      // 第二层仍可按外观页的滑杆调节自己的模糊程度。
      final parentDepth = _GlassDepthScope.depthOf(context);
      final isSecondLayer = parentDepth > 0;
      final secondLayerBlurStyle =
          style == 0 ||
          style == 1 ||
          style == 2 ||
          style == 3 ||
          style == 4 ||
          style == 5 ||
          style == 7;
      // 叠层玻璃（所有玻璃样式共用）：第二层玻璃（卡片里的按钮 / 标签 /
      // 子卡片 / 选中气泡等）自动获得更强的浓度与边缘高光，形成
      // 「玻璃叠玻璃」的卡片叠层效果；顶层默认不叠加。
      final effectiveDensity = (density ?? (isSecondLayer ? 1.0 : 0.0))
          .clamp(0.0, 1.0)
          .toDouble();
      final effectiveGlow = (glow ?? 0.0).clamp(0.0, 1.0).toDouble();
      // 导航栏（[chrome]）使用独立传入的导航栏模糊参数；
      // 主页卡片（[homeCard]）直接使用主页卡片模糊度，不受滚动抑制；
      // 其余面板：第二层卡片用二层卡片模糊，顶层按原逻辑处理。
      final panelBlurSigma = chrome
          ? blurSigma
          : ((homeCard || (isSecondLayer && secondLayerBlurStyle))
                ? blurSigma
                : (suppressBlur ? 0.0 : blurSigma));
      var tint = glassPanelTint(context, normalizedOpacity * 0.35);
      if (color != null) {
        tint = color!;
      } else if (material.tintColor != null) {
        tint = Color.lerp(tint, material.tintColor, material.tintMix)!;
      }

      // 深色玻璃：内容主题切换为深色配色，文字/图标自动变白，
      // 保证深色玻璃底上的可读性（面板之间互相独立，页面其余部分不变）。
      final glassChild = padding == null
          ? child
          : Padding(padding: padding!, child: child);
      // 水玻璃（全局样式 5）：删除面板内所有 Material 点击水波纹 / 高亮 /
      // overlayColor 白底。深色玻璃的自定义 Theme 会覆盖外层主题，因此必须
      // 在深色 Theme 的 data 上同样清理；其它样式保持原 Material 交互不变。
      final flashFree = style == 5;
      final darkBase = material.dark ? _darkGlassThemeOf(context) : null;
      final themedChild = material.dark
          ? Theme(
              data: flashFree
                  ? glassTapFlashFreeTheme(darkBase!)
                  : darkBase!,
              child: DefaultTextStyle.merge(
                style: const TextStyle(color: Colors.white),
                child: IconTheme.merge(
                  data: const IconThemeData(color: Colors.white),
                  child: glassChild,
                ),
              ),
            )
          : (flashFree ? withoutGlassTapFlash(context, glassChild) : glassChild);

      final radius = _uniformRadius(borderRadius);
      // 水玻璃专属动效：仅在全局玻璃类型为 5 且调用方标记了交互形态时挂载。
      // 其它样式不增加任何包装层，布局、命中区、Material 交互与性能行为不变。
      final waterKind = style == 5 ? waterPress : null;
      final panelContent = waterKind == null
          ? themedChild
          : WaterGlassGlow(
              kind: waterKind,
              borderRadius: borderRadius,
              glowColor: waterGlowColor,
              child: themedChild,
            );
      Widget withWater(Widget panel) {
        if (waterKind == null) return panel;
        return WaterGlassPress(
          kind: waterKind,
          // 防抖动开关同步关闭水玻璃卡片的按压倾斜 / 拉伸 / 回弹动效。
          enabled: !antiShake,
          cornerRadius: radius ?? 18,
          child: panel,
        );
      }

      if (radius == null) {
        // 非等比圆角（如底部抽屉只圆上两角）无法用单一 squircle 表达，
        // 保留旧的高斯模糊实现，视觉与交互都不受影响。
        return withWater(
          _GlassDepthScope(
            depth: parentDepth + 1,
            child: _buildLegacyPanel(
              context,
              material: material,
              normalizedOpacity: normalizedOpacity,
              blurSigma: panelBlurSigma,
              panelColor: tint,
              content: panelContent,
              borderStrength: borderStrength,
              depth: depth,
              refraction: refraction,
              density: effectiveDensity,
              glow: effectiveGlow,
            ),
          ),
        );
      }

      // 真实玻璃（水玻璃）：Impeller 下所有顶层玻璃面（主页卡片、顶部/底部导航栏、
      // 弹窗、画廊 / 图库色块等）统一走 liquid_glass_renderer 的实时背景采样
      // 管线，真正折射 / 扭曲背后的壁纸与页面内容，保持全局材质一致。
      // 嵌套层级：0 = 顶层玻璃（卡片 / 导航栏 / 弹窗），>=1 = 第二层玻璃
      // （卡片里的按钮、网格小块、标签、导航气泡等）。
      final glassDepth = _RealGlassScope.maybeOf(context)?.depth ?? 0;
      // 位于非实时玻璃父面板（如 liveRefraction:false 的二级弹窗）内部时，
      // 没有父 _RealGlassScope，不能误判为顶层实时玻璃；否则会在水玻璃下
      // 于弹窗内再叠一层独立折射采样，导致 chip / 按钮显示异常。
      final useRealGlass = liveRefraction &&
          material.realGlass &&
          !kIsWeb &&
          ImageFilter.isShaderFilterSupported &&
          (glassDepth > 0 || parentDepth == 0);
      if (useRealGlass) {
        final customColor = color;
        final Color baseTint = customColor ?? material.tintColor ?? tint;
        if (glassDepth > 0) {
          // 第二层界面（卡片内按钮 / 标签 / 导航气泡 / 列表子面板等）不重复
          // 走实时折射，也不叠加独立 BackdropFilter；统一改用「通透」材质预设
          // 的轻量玻璃：清透底色 + 细高光边，既保留第二层玻璃质感，又避免
          // 嵌套采样在滚动、弹窗测速重排时闪烁抖动。
          final passThrough = GlassMaterial.forStyle(
            4,
            scheme,
            purpleMix: home?.purpleGlassMix.value ?? UiPreferences.purpleGlassMix,
          );
          final Color transparentTint;
          if (color != null) {
            final alpha = (tint.a * (0.10 + 0.12 * normalizedOpacity))
                .clamp(0.03, 0.20)
                .toDouble();
            transparentTint = tint.withValues(alpha: alpha);
          } else {
            final tintAlpha = (0.015 + normalizedOpacity * 0.12 * material.tintMix)
                .clamp(0.012, 0.06)
                .toDouble();
            transparentTint = baseTint.withValues(alpha: tintAlpha);
          }
          final secondSettings = LiquidGlassSettings(
            glassColor: transparentTint,
            thickness: (depth * passThrough.borderScale)
                .clamp(0.0, 64.0)
                .toDouble(),
            blur: panelBlurSigma,
            lightAngle: 135.0,
            lightIntensity: (0.7 * passThrough.highlightScale)
                .clamp(0.2, 2.0)
                .toDouble(),
            ambientStrength: passThrough.ambientStrength.clamp(0.0, 2.0),
            refractiveIndex:
                ((0.7 + (refraction - 1.0) * 0.6) * passThrough.refractionScale)
                    .clamp(0.7, 2.0),
            saturation: saturation.clamp(0.0, 2.0).toDouble(),
            chromaticAberration: 0.0,
          );
          return withWater(
            _GlassDepthScope(
              depth: parentDepth + 1,
              child: _RealGlassScope(
                depth: glassDepth + 1,
                child: LightweightLiquidGlass(
                  shape: LiquidRoundedSuperellipse(borderRadius: radius),
                  settings: secondSettings,
                  densityFactor: effectiveDensity,
                  indicatorWeight: effectiveGlow,
                  borderStrength: borderStrength,
                  realism: passThrough.realism,
                  child: panelContent,
                ),
              ),
            ),
          );
        }
        // 顶层玻璃：清透水色 + 实时折射背景 + 高光棱边。
        final tintAlpha = customColor != null
            ? (customColor.a * (0.40 + 0.45 * normalizedOpacity))
                .clamp(0.04, 0.55)
                .toDouble()
            : (0.06 + normalizedOpacity * 0.80 * material.tintMix)
                .clamp(0.04, 0.36)
                .toDouble();
        final glassColor = baseTint.withValues(alpha: tintAlpha);
        final realSettings = LiquidGlassSettings(
          glassColor: glassColor,
          // 厚度决定边缘折射透镜的宽度与弯折程度。
          thickness:
              (depth * material.borderScale).clamp(4.0, 40.0).toDouble(),
          blur: panelBlurSigma,
          // 顶左 135° 主光源；LightweightLiquidGlass 自身使用角度制，
          // 这里真实管线用弧度制。
          lightAngle: 3 * math.pi / 4,
          lightIntensity:
              (0.7 * material.highlightScale).clamp(0.1, 2.0).toDouble(),
          ambientStrength: material.ambientStrength.clamp(0.0, 2.0).toDouble(),
          // 外观页「折射率」滑块映射到真实折射率（>1），边缘折光更强。
          refractiveIndex:
              ((1.0 + (refraction - 1.0) * 2.0) * material.refractionScale)
                  .clamp(1.05, 1.90)
                  .toDouble(),
          saturation: saturation.clamp(0.0, 2.0).toDouble(),
          // 边缘色散：真实玻璃棱边把背景拆成轻微冷暖边。
          chromaticAberration:
              material.dispersion.clamp(0.0, 0.20).toDouble(),
        );
        return withWater(
          _GlassDepthScope(
            depth: parentDepth + 1,
            child: LiquidGlass.withOwnLayer(
              shape: LiquidRoundedSuperellipse(borderRadius: radius),
              settings: realSettings,
              clipBehavior: Clip.antiAlias,
              // 统一描出玻璃边界：实时折射管线本身只负责背景折光，
              // 这里按同一套玻璃参数补上外圈高光棱边，保持顶层玻璃一致的轮廓。
              child: _RealGlassScope(
                depth: glassDepth + 1,
                child: CustomPaint(
                  foregroundPainter: _GlassRimPainter(
                    radius: radius,
                    depth: depth,
                    borderScale: material.borderScale,
                    borderStrength: borderStrength,
                    highlightScale: material.highlightScale,
                    refraction: refraction,
                    normalizedOpacity: normalizedOpacity,
                    nested: glassDepth > 0,
                    density: effectiveDensity,
                    glow: effectiveGlow,
                  ),
                  child: panelContent,
                ),
              ),
            ),
          ),
        );
      }

      // 统一使用 lightweight（流畅）液态玻璃：Skia/Web 兜底及非真实玻璃风格，
      // 静态页与滚动列表同一套渲染，避免滚动/回弹/叠层时的抖动与闪黑。
      final settings = LiquidGlassSettings(
        glassColor: tint,
        thickness: (depth * material.borderScale).clamp(0.0, 64.0),
        blur: panelBlurSigma,
        lightAngle: 135.0,
        lightIntensity: (0.7 * material.highlightScale).clamp(0.2, 2.0),
        ambientStrength: material.ambientStrength.clamp(0.0, 2.0),
        // 映射为细边缘高光，避免依赖实时背景采样。
        refractiveIndex:
            ((0.7 + (refraction - 1.0) * 0.6) * material.refractionScale)
                .clamp(0.7, 2.0),
        saturation: saturation.clamp(0.0, 2.0),
        chromaticAberration:
            material.dispersion.clamp(0.0, 0.2).toDouble(),
      );

      return withWater(
        _GlassDepthScope(
          depth: parentDepth + 1,
          child: LightweightLiquidGlass(
            shape: LiquidRoundedSuperellipse(borderRadius: radius),
            settings: settings,
            densityFactor: effectiveDensity,
            indicatorWeight: effectiveGlow,
            // 外形边界强度：0 时完全去掉描边高光，只保留玻璃底色。
            borderStrength: borderStrength,
            // 厚玻璃真实感（倒角折光 / 色散 / 内侧阴影 / 底部焦散）。
            realism: material.realism,
            child: panelContent,
          ),
        ),
      );
    });
  }

  /// 旧版玻璃渲染（仅用于无法用 squircle 表达的非等比圆角）。
  Widget _buildLegacyPanel(
    BuildContext context, {
    required GlassMaterial material,
    required double normalizedOpacity,
    required double blurSigma,
    required Color panelColor,
    required Widget content,
    required double borderStrength,
    required double depth,
    required double refraction,
    double density = 0.0,
    double glow = 0.0,
  }) {
    final borderWidth =
        (((depth / 32) * material.borderScale) * (1.0 + density * 0.12))
            .clamp(0.5, 3.5)
            .toDouble();
    final highlight =
        ((0.08 + (refraction - 1.0) * 0.55) *
                material.highlightScale *
                borderStrength *
                (1.0 + density * 0.20 + glow * 0.18))
            .clamp(0.0, 0.9)
            .toDouble();
    final hasBackdrop = blurSigma > 0.01;
    final nested =
        hasBackdrop &&
        context.dependOnInheritedWidgetOfExactType<_GlassPanelNest>() != null;
    final filter = ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma);
    final borderAlpha = borderStrength <= 0.001
        ? 0.0
        : (highlight +
                  normalizedOpacity * 0.30 * borderStrength +
                  density * 0.05 +
                  glow * 0.08)
            .clamp(0.12, 0.82)
            .toDouble();
    final content2 = Container(
      // padding 已由调用方包在传入内容外层（glassChild），这里不再重复。
      decoration: BoxDecoration(
        color: panelColor,
        borderRadius: borderRadius,
        border: borderAlpha <= 0.0
            ? null
            : Border.all(
                color: Colors.white.withValues(alpha: borderAlpha),
                width: borderWidth,
              ),
      ),
      child: content,
    );
    final clipped = ClipRRect(
      borderRadius: borderRadius,
      child: hasBackdrop
          ? (nested
                ? BackdropFilter(filter: filter, child: content2)
                : BackdropFilter.grouped(filter: filter, child: content2))
          : content2,
    );
    return hasBackdrop ? _GlassPanelNest(child: clipped) : clipped;
  }
}

/// 实时折射玻璃的外圈高光棱边。
///
/// 顶层玻璃与嵌套的第二层玻璃共用同一份公式与参数：
/// 顶左受光更亮、底右稍弱，沿 squircle 轮廓描出清晰边界，
/// 让实时折射玻璃也具备与 lightweight 厚玻璃一致的“玻璃边”。
class _GlassRimPainter extends CustomPainter {
  const _GlassRimPainter({
    required this.radius,
    required this.depth,
    required this.borderScale,
    required this.borderStrength,
    required this.highlightScale,
    required this.refraction,
    required this.normalizedOpacity,
    required this.nested,
    this.density = 0.0,
    this.glow = 0.0,
  });

  final double radius;
  final double depth;
  final double borderScale;
  final double borderStrength;
  final double highlightScale;
  final double refraction;
  final double normalizedOpacity;
  final bool nested;
  final double density;
  final double glow;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || borderStrength <= 0.001) return;
    final rect = Offset.zero & size;
    final shape = LiquidRoundedSuperellipse(borderRadius: radius);
    final path = shape.getOuterPath(rect);
    final borderWidth =
        (((depth / 32) * borderScale) * (1.0 + density * 0.15 + glow * 0.10))
            .clamp(0.5, 3.2)
            .toDouble();
    final highlight =
        ((0.08 + (refraction - 1.0) * 0.55) *
                highlightScale *
                borderStrength *
                (1.0 + density * 0.22 + glow * 0.20))
            .clamp(0.0, 0.9)
            .toDouble();
    final borderAlpha =
        (highlight +
                normalizedOpacity * 0.30 * borderStrength +
                density * 0.05 +
                glow * 0.10)
            .clamp(0.14, 0.88)
            .toDouble();
    // 高光沿顶左→底右衰减，和实时折射的 135° 主光源方向一致。
    final shader = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [
        Colors.white.withValues(alpha: borderAlpha),
        Colors.white.withValues(alpha: borderAlpha * 0.55),
        Colors.white.withValues(alpha: borderAlpha * 0.85),
      ],
      stops: const [0.0, 0.55, 1.0],
    ).createShader(rect);
    // 内侧倒角高光：柔和的宽描边在裁剪后形成玻璃内缘折光带。
    final bevelPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = borderWidth * 4.5
      ..color = Colors.white.withValues(alpha: borderAlpha * (nested ? 0.20 : 0.26))
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, borderWidth * 1.4)
      ..isAntiAlias = true;
    canvas.drawPath(path, bevelPaint);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      // 轮廓中心线描边，外半被 squircle 裁剪，视觉上保留内半宽。
      ..strokeWidth = borderWidth * 2
      ..shader = shader
      ..isAntiAlias = true;
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_GlassRimPainter oldDelegate) {
    return radius != oldDelegate.radius ||
        depth != oldDelegate.depth ||
        borderScale != oldDelegate.borderScale ||
        borderStrength != oldDelegate.borderStrength ||
        highlightScale != oldDelegate.highlightScale ||
        refraction != oldDelegate.refraction ||
        normalizedOpacity != oldDelegate.normalizedOpacity ||
        nested != oldDelegate.nested ||
        density != oldDelegate.density ||
        glow != oldDelegate.glow;
  }

  // 值相等时让 CustomPaint 跳过不必要的重绘（例如脚本 state 变化触发整页
  // 重建但玻璃参数未变时，背景玻璃保持静止，避免实时折射弹窗的背景抖动）。
  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is _GlassRimPainter &&
            radius == other.radius &&
            depth == other.depth &&
            borderScale == other.borderScale &&
            borderStrength == other.borderStrength &&
            highlightScale == other.highlightScale &&
            refraction == other.refraction &&
            normalizedOpacity == other.normalizedOpacity &&
            nested == other.nested &&
            density == other.density &&
            glow == other.glow;
  }

  @override
  int get hashCode => Object.hash(
    radius,
    depth,
    borderScale,
    borderStrength,
    highlightScale,
    refraction,
    normalizedOpacity,
    nested,
    density,
    glow,
  );
}

/// 标记当前玻璃面板的嵌套层级：0 = 顶层卡片 / 导航栏 / 弹窗，
/// >=1 = 卡片内部的第二层卡片（按钮、标签、子面板等）。
///
/// 与 [_RealGlassScope] 不同，该作用域对 lightweight / 旧版兜底同样生效，
/// 供「二层卡片模糊」参数区分顶层背景模糊与第二层卡片模糊。
class _GlassDepthScope extends InheritedWidget {
  const _GlassDepthScope({required this.depth, required super.child});

  final int depth;

  static int depthOf(BuildContext context) {
    return context
            .dependOnInheritedWidgetOfExactType<_GlassDepthScope>()
            ?.depth ??
        0;
  }

  @override
  bool updateShouldNotify(_GlassDepthScope oldWidget) =>
      depth != oldWidget.depth;
}

/// 标记当前位于实时玻璃内部，并记录嵌套深度。
///
/// 第二层玻璃（卡片里的按钮、网格小块、子面板）据此采用更透明的底色，
/// 但保留同一套折射、描边与倒角高光。
class _RealGlassScope extends InheritedWidget {
  const _RealGlassScope({required this.depth, required super.child});

  final int depth;

  static _RealGlassScope? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<_RealGlassScope>();
  }

  @override
  bool updateShouldNotify(_RealGlassScope oldWidget) => depth != oldWidget.depth;
}

/// 取出四角一致的圆角半径；非等比圆角返回 null。
double? _uniformRadius(BorderRadiusGeometry geometry) {
  final radius = geometry.resolve(TextDirection.ltr);
  final value = radius.topLeft.x;
  if (radius.topLeft == radius.topRight &&
      radius.topLeft == radius.bottomLeft &&
      radius.topLeft == radius.bottomRight) {
    return value;
  }
  return null;
}

/// 标记“当前位于某张玻璃卡片内部”。
///
/// 同层卡片共享一次背板模糊；卡片内部的嵌套玻璃则回退为独立采样，
/// 保证按钮/子卡片仍能看到外层卡片的材质。
class _GlassPanelNest extends InheritedWidget {
  const _GlassPanelNest({required super.child});

  @override
  bool updateShouldNotify(_GlassPanelNest oldWidget) => false;
}

/// 玻璃类型对应的玻璃材质预设。
///
/// 只调整浓度、模糊、描边与极淡的色偏，不引入额外着色器,
/// 因此在低端机/长列表滚动时仍保持和普通毛玻璃一致的开销。
class GlassMaterial {
  const GlassMaterial({
    this.opacityScale = 1.0,
    this.blurScale = 1.0,
    this.borderScale = 1.0,
    this.highlightScale = 1.0,
    this.tintColor,
    this.tintMix = 0.0,
    this.dark = false,
    this.frosted = false,
    this.ambientStrength = 0.9,
    this.refractionScale = 1.0,
    this.realism = 0.0,
    this.realGlass = false,
    this.dispersion = 0.0,
  });

  final double opacityScale;
  final double blurScale;
  final double borderScale;
  final double highlightScale;
  final Color? tintColor;
  final double tintMix;

  /// 深色玻璃：玻璃内的文字/图标自动切换为白色（见 [GlassPanel]）。
  final bool dark;

  /// 是否始终保留「真实背景模糊磨砂」。
  ///
  /// 默认为 false：滚动容器内不做背板模糊（省性能、避免掉帧）。
  /// 「磨砂」为 true：主页卡片、顶部/底部导航栏都保留磨砂模糊，
  /// 同时用稳定渲染（边缘 clamp + 坐标吸附）取消上下滑动时的抖动。
  final bool frosted;

  /// 环境光强度（着色器 `uAmbientStrength`）。
  ///
  /// 参考 `liquid_glass_widgets` 的 `RecommendedGlassSettings`：
  /// 0.3~0.5 是清透玻璃（背景透出、玻璃体不发白），0.9 是较浓的磨砂底。
  final double ambientStrength;

  /// 折射强度倍率：把外观页「折射率」映射为着色器的边缘折光强度。
  ///
  /// 1.0 保持原有观感；需要更明显的玻璃边缘折光时可调大。
  final double refractionScale;

  /// 厚玻璃真实感强度（着色器 `uRealism`）。
  ///
  /// 0.0 为经典平面玻璃（旧观感），1.0 打开倒角折光带、边缘色散、
  /// 内侧阴影与底部焦散，玻璃看起来有真实厚度。
  /// 同时也是真实玻璃管线不可用时的兜底观感。
  final double realism;

  /// 是否使用「真实玻璃」管线：Impeller 下实时采样并折射背景，
  /// 而非仅叠加平面高光/底色。
  final bool realGlass;

  /// 真实玻璃管线的边缘色散强度（`LiquidGlassSettings.chromaticAberration`）。
  final double dispersion;

  /// 按玻璃类型编号返回材质预设。
  ///
  /// 顶部/底部导航栏、卡片、弹窗等所有玻璃面共用同一份映射，
  /// 保证「玻璃类型」切换时所有玻璃的颜色/模糊/描边严格同步。
  static GlassMaterial forStyle(
    int style,
    ColorScheme scheme, {
    double purpleMix = 0.30,
    double whiteMix = 0.30,
    double beigeMix = 0.30,
    double customMix = 0.30,
    Color? customTint,
  }) {
    switch (style) {
      case 1: // 紫玻璃：主题紫玻璃体，色调浓度 30%~70% 可调（卡片原有观感）
        // 主题紫偏灰，混入一点亮紫，玻璃看起来更像「紫玻璃」而不是灰紫。
        final violet = Color.lerp(scheme.primary, const Color(0xFF8B5CF6), 0.5)!;
        return GlassMaterial(
          // alpha 即「色调浓度」：默认 30%（30% 紫 / 70% 通透）。
          tintColor: violet.withValues(alpha: purpleMix),
          tintMix: 1.0,
          // 默认不做磨砂（背景保持清晰）；外观页仍可手动调节二层卡片模糊。
          blurScale: 1.0,
          // 二层卡片模糊默认由一个独立的 0.3 值控制（见外观页）。
          // 这里保留真实玻璃的模糊倍率即可。
        );
      case 2: // 白玻璃：与紫玻璃相同的 30% 白 / 70% 通透色调可见度
        return GlassMaterial(
          opacityScale: 0.62,
          blurScale: 0.92,
          borderScale: 1.10,
          highlightScale: 1.0,
          // 颜色固定为白色，可见度 30%~70% 可调，作为色调浓度滑杆。
          tintColor: Colors.white.withValues(alpha: whiteMix),
          tintMix: 1.0,
        );
      case 3: // 米色：与紫玻璃相同的 30% 米色 / 70% 通透色调可见度
        return GlassMaterial(
          opacityScale: 0.60,
          blurScale: 0.80,
          borderScale: 1.05,
          highlightScale: 0.95,
          // 颜色固定为暖米色，可见度 30%~70% 可调，作为色调浓度滑杆。
          tintColor: const Color(0xFFE8D5B7).withValues(alpha: beigeMix),
          tintMix: 1.0,
        );
      case 4: // 通透：几乎全透，只保留轮廓
        return const GlassMaterial(
          opacityScale: 0.42,
          blurScale: 0.35,
          borderScale: 0.70,
          highlightScale: 0.80,
        );
      case 5: // 水玻璃：清透水蓝 + 厚玻璃着色器（倒角折光 / 色散 / 焦散）
        return const GlassMaterial(
          opacityScale: 0.80,
          blurScale: 1.10,
          borderScale: 1.10,
          highlightScale: 1.35,
          tintColor: Color(0xFF7FE3FF),
          tintMix: 0.38,
          // 清透水体：背景透出更多，不发白。
          ambientStrength: 0.55,
          refractionScale: 1.10,
          // 全部玻璃面（卡片 / 按键 / 导航栏 / 画廊 / 嵌套第二层）
          // 统一使用实时折射管线；第二层玻璃（含按钮）采用透明底色，
          // 同时保留描边、倒角高光与按钮原色。
          realism: 1.0,
          realGlass: true,
          dispersion: 0.045,
        );
      case 6: // 毛玻璃：中等模糊、轻微主题色偏
        return GlassMaterial(
          opacityScale: 0.95,
          blurScale: 1.15,
          borderScale: 1.25,
          highlightScale: 1.20,
          tintColor: scheme.primary,
          tintMix: 0.10,
          // 毛玻璃：真实背景模糊磨砂感；滚动内/导航栏也保留模糊，
          // 用稳定渲染取消上下滑动抖动。
          frosted: true,
        );
      case 7: // 水晶：低模糊、强高光、厚边（通透晶面）
        return GlassMaterial(
          opacityScale: 0.60,
          blurScale: 0.70,
          borderScale: 1.80,
          highlightScale: 1.60,
          // 晶面只叠一层薄薄的冷白高光，保持透明不致发白。
          tintColor: Colors.white.withValues(alpha: 0.20),
          tintMix: 0.70,
        );
      case 0: // 选中颜色同步（默认玻璃）：跟随导航栏气泡选中色，默认 40%，30% ~ 70% 可调
        return GlassMaterial(
          opacityScale: 0.60,
          tintColor: (customTint ?? scheme.primary).withValues(
            alpha: customMix,
          ),
          tintMix: 1.0,
        );
      default: // 越界兜底
        return const GlassMaterial();
    }
  }
}

/// 深色玻璃内容主题（按种子色缓存，避免每次 build 重建 ThemeData）。
/// 与 [GlassPanel] 内部配套：深色玻璃上的文字/图标/Material 组件用深色配色。
ThemeData? _darkGlassThemeCache;
Color? _darkGlassThemeSeed;

ThemeData _darkGlassThemeOf(BuildContext context) {
  final base = Theme.of(context);
  // 已在深色玻璃内部（嵌套玻璃）：复用外层已应用的深色主题，避免重建。
  if (base.brightness == Brightness.dark) return base;
  final seed = base.colorScheme.primary;
  if (_darkGlassThemeCache == null || _darkGlassThemeSeed != seed) {
    _darkGlassThemeSeed = seed;
    _darkGlassThemeCache = ThemeData(
      brightness: Brightness.dark,
      colorSchemeSeed: seed,
      dialogTheme: const DialogThemeData(
        actionsPadding: EdgeInsets.fromLTRB(16, 0, 16, 12),
      ),
    );
  }
  return _darkGlassThemeCache!;
}

/// 主操作玻璃按键的材质色。
///
/// 以主题主色为基调，浓度随“色调浓度”变化：既保证主按钮与普通卡片/弹窗
/// 有明显区分，又保留玻璃的通透感；拖动外观页滑杆时颜色会同步加深或变浅。
Color glassActionTint(BuildContext context, double opacity) {
  final scheme = Theme.of(context).colorScheme;
  final normalizedOpacity = opacity.clamp(0.0, 0.95).toDouble();
  final tintAlpha = (0.28 + normalizedOpacity * 0.42)
      .clamp(0.28, 0.72)
      .toDouble();
  return scheme.primary.withValues(alpha: tintAlpha);
}

/// 与"液态玻璃调节"同步的玻璃按键底座。
///
/// 按键本身仍使用 Material 原生组件（形状、尺寸、点击热区、水波纹均不变），
/// 仅在其下方垫一层按当前玻璃参数渲染的材质。调整外观页的玻璃参数时，
/// 这些按键会和卡片 / 导航栏一起同步变化。
///
/// [color] 为主操作按钮的主题材质色；不传时与卡片使用相同的玻璃底色。
class GlassButtonSurface extends StatelessWidget {
  final Widget child;
  final BorderRadiusGeometry borderRadius;
  final double opacity;
  final double blur;
  final Color? color;

  /// 是否属于顶部 / 底部导航栏内的气泡（见 [GlassPanel.chrome]）。
  final bool chrome;

  /// 可选：水玻璃（全局样式 5）下的交互形态；默认不附加动效。
  final WaterGlassPressKind? waterPress;

  /// 叠层玻璃按键：在按键下方再垫一层稍大的玻璃气泡，
  /// 让选中的玻璃按键看起来像是叠在另一层玻璃上（所有玻璃样式共用）。
  final bool stacked;

  /// 额外的边缘高光（0..1）。
  final double glow;

  const GlassButtonSurface({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(999)),
    this.opacity = 0.62,
    this.blur = 18,
    this.color,
    this.chrome = false,
    this.waterPress,
    this.stacked = false,
    this.glow = 0,
  });

  @override
  Widget build(BuildContext context) {
    final surface = GlassPanel(
      borderRadius: borderRadius,
      opacity: opacity,
      blur: blur,
      color: color,
      chrome: chrome,
      waterPress: waterPress,
      glow: glow,
      density: stacked ? 1.0 : null,
      child: child,
    );
    if (!stacked) return surface;

    final haloColor = color?.withValues(
      alpha: (color!.a * 0.42).clamp(0.0, 0.32).toDouble(),
    );
    return Stack(
      clipBehavior: Clip.none,
      alignment: Alignment.center,
      children: [
        // 外圈：略大于主按键的一层玻璃，形成叠层厚度与柔和高光。
        Positioned.fill(
          child: Transform.scale(
            scaleX: 1.045,
            scaleY: 1.10,
            child: GlassPanel(
              borderRadius: borderRadius,
              opacity: opacity * 0.55,
              // 外圈只在主气泡四周露出几像素的叠层边缘，不需要再叠一次
              // BackdropFilter 模糊；保留着色器玻璃底色与高光即可。
              blur: 0,
              color: haloColor,
              chrome: chrome,
              glow: 0.85,
              density: 1.0,
              child: const SizedBox.expand(),
            ),
          ),
        ),
        surface,
      ],
    );
  }
}

/// 全屏尺寸的背景：以屏幕大小绘制后再由外层裁剪，用于让弹窗里的壁纸
/// 与全屏主页壁纸同源、同锚点（居中裁切），避免被缩放成小卡片而"错位"。
class ScreenAlignedBubbleBackground extends StatelessWidget {
  final String imagePath;
  final Widget child;

  const ScreenAlignedBubbleBackground({
    super.key,
    required this.imagePath,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return ClipRect(
      child: OverflowBox(
        alignment: Alignment.center,
        minWidth: size.width,
        maxWidth: size.width,
        minHeight: size.height,
        maxHeight: size.height,
        child: BubbleBackground(imagePath: imagePath, child: child),
      ),
    );
  }
}

/// 与底部导航栏一致的玻璃弹窗卡片：背景直接复用全屏壁纸并自行模糊，
/// 不受弹窗遮罩压暗影响，因此弹窗里的壁纸与主页背景完全对齐。
class GlassDialogCard extends StatelessWidget {
  final Widget child;
  final String imagePath;
  final EdgeInsetsGeometry? padding;
  final double radius;
  final double opacity;
  final double blur;

  const GlassDialogCard({
    super.key,
    required this.child,
    required this.imagePath,
    this.padding,
    this.radius = 24,
    this.opacity = 0.62,
    this.blur = 18,
  });

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.maybeOf(context);
    final screenSize = media?.size;
    final saturation =
        homeControllerOrNull()?.glassSaturation.value ??
        UiPreferences.glassSaturation;

    // 弹窗卡片背后直接复用整屏壁纸（而不是让背板采样当前页面）：
    // 终端页在壁纸之上还压了一层黑色遮罩和终端文本，若走普通 GlassPanel 的
    // BackdropFilter 只会糊住终端，看起来像一块灰卡片，完全看不到背景图。
    Widget wallpaper = appBackgroundImage(
      imagePath,
      fit: BoxFit.cover,
      cacheWidth: screenSize == null
          ? null
          : (screenSize.width * media!.devicePixelRatio).round(),
      filterQuality: FilterQuality.medium,
      fallback: const ColoredBox(color: _fallbackBackdropColor),
    );
    if ((saturation - 1.0).abs() > 0.01) {
      wallpaper = ColorFiltered(
        colorFilter: ColorFilter.matrix(_saturationMatrix(saturation)),
        child: wallpaper,
      );
    }
    // 弹窗卡片在屏幕中居中，把整屏尺寸的壁纸以卡片中心对齐溢出绘制，
    // 就能和主页壁纸逐像素对齐，玻璃看起来像“穿透”终端看到背景图。
    if (screenSize != null) {
      wallpaper = OverflowBox(
        alignment: Alignment.center,
        minWidth: screenSize.width,
        maxWidth: screenSize.width,
        minHeight: screenSize.height,
        maxHeight: screenSize.height,
        child: wallpaper,
      );
    }
    final blurSigma = blur.clamp(0.0, 60.0).toDouble();
    if (blurSigma > 0.01) {
      wallpaper = ImageFiltered(
        imageFilter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
        child: wallpaper,
      );
    }

    // 水玻璃下弹窗沿用上一版方案：固定通透材质并关闭实时折射，
    // 避免实时折射把背后页面内容折射进弹窗产生显示异常 / 抖动；
    // 默认玻璃 / 白玻璃 / 米色 / 水晶等其它玻璃风格跟随当前选择的
    // 通透材质预设，导入 / 终端弹窗的透明底色与主页卡片保持一致。
    final globalStyle =
        homeControllerOrNull()?.glassStyle.value ?? UiPreferences.glassStyle;
    final waterGlassFallback = globalStyle == 5;

    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Stack(
        children: [
          Positioned.fill(child: wallpaper),
          GlassPanel(
            borderRadius: BorderRadius.circular(radius),
            padding: padding,
            opacity: opacity,
            // 壁纸已经单独模糊过，这里不再做 BackdropFilter，
            // 避免把整页终端内容一起模糊、显得发灰；材质预设默认跟随
            // 当前选择的玻璃效果，水玻璃走上一版的通透透明兜底。
            blur: 0,
            materialStyle: waterGlassFallback ? 4 : null,
            liveRefraction: !waterGlassFallback,
            // 水玻璃下弹窗卡片获得按压缩放 / 倾斜 / 水光扫过效果。
            waterPress: WaterGlassPressKind.card,
            child: child,
          ),
        ],
      ),
    );
  }
}

class GlassAppBar extends StatelessWidget {
  final String title;
  final List<Widget> actions;
  final Widget? leading;
  final Widget? titleSuffix;
  final double opacity;
  final double blur;

  const GlassAppBar({
    super.key,
    required this.title,
    this.actions = const [],
    this.leading,
    this.titleSuffix,
    this.opacity = 0.62,
    this.blur = 18,
  });

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      top: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
        child: GlassPanel(
          chrome: true,
          borderRadius: BorderRadius.circular(18),
          padding: const EdgeInsets.symmetric(horizontal: 6),
          opacity: opacity,
          blur: blur,
          // 水玻璃下顶栏与卡片保持同一套按压倾斜 / 拉伸 / 回弹动效，
          // 并同步受防抖动开关控制；其它玻璃风格不附加额外包装层。
          waterPress: WaterGlassPressKind.card,
          child: MediaQuery.withNoTextScaling(
            child: IconTheme(
              data: const IconThemeData(size: kTopBarIconSize),
              child: SizedBox(
                height: 48,
                // Builder 使标题样式取自玻璃内部主题：
                // 深色玻璃下文字/图标自动为白色。
                child: Builder(
                  builder: (inner) {
                    // 顶栏图标按键统一带水玻璃按压晃动 / 圆形水光；
                    // 非水玻璃样式下原样返回，不改变尺寸与布局。
                    Widget waterIcon(Widget child) => WaterGlassInteractive(
                      kind: WaterGlassPressKind.icon,
                      glowClipRadius: kTopBubbleSize / 2,
                      child: child,
                    );
                    return Row(
                      children: [
                        if (leading != null) waterIcon(leading!),
                        if (leading != null) const SizedBox(width: 4),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                            ),
                            child: Row(
                              children: [
                                Text(
                                  title,
                                  style: Theme.of(inner).textTheme.titleLarge
                                      ?.copyWith(fontWeight: FontWeight.w700),
                                  overflow: TextOverflow.ellipsis,
                                ),
                                if (titleSuffix != null)
                                  const SizedBox(width: 4),
                                if (titleSuffix != null)
                                  waterIcon(titleSuffix!),
                              ],
                            ),
                          ),
                        ),
                        for (final action in actions) waterIcon(action),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 背景图缺失或解码前的兜底底色：取默认天空图的主色调，
/// 避免加载瞬间闪白，也不再使用独立的渐变层。
const Color _fallbackBackdropColor = Color(0xFFCBE7FF);

/// 标准亮度权重饱和度矩阵。
List<double> _saturationMatrix(double s) {
  const lumR = 0.2126;
  const lumG = 0.7152;
  const lumB = 0.0722;
  final sr = (1 - s) * lumR;
  final sg = (1 - s) * lumG;
  final sb = (1 - s) * lumB;
  return <double>[
    sr + s,
    sg,
    sb,
    0,
    0,
    sr,
    sg + s,
    sb,
    0,
    0,
    sr,
    sg,
    sb + s,
    0,
    0,
    0,
    0,
    0,
    1,
    0,
  ];
}
