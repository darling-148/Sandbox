import 'dart:collection';
import 'dart:math';
import 'dart:ui' as ui;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_shaders/flutter_shaders.dart';
import 'package:liquid_glass_renderer/liquid_glass_renderer.dart';
import 'package:liquid_glass_renderer/src/internal/render_liquid_glass_geometry.dart';
import 'package:liquid_glass_renderer/src/internal/snap_rect_to_pixels.dart';
import 'package:liquid_glass_renderer/src/logging.dart';
import 'package:meta/meta.dart';

/// A render object that can assemble [RenderLiquidGlassGeometry] shapes and
/// render them to the screen with the liquid glass effect.
@internal
abstract class LiquidGlassRenderObject extends RenderProxyBox {
  LiquidGlassRenderObject({
    required GeometryRenderLink link,
    required this.renderShader,
    required LiquidGlassSettings settings,
    required double devicePixelRatio,
    required BackdropKey? backdropKey,
  })  : _settings = settings,
        _devicePixelRatio = devicePixelRatio,
        _backdropKey = backdropKey,
        _link = link {
    _updateShaderSettings();
  }

  static final logger = Logger(LgrLogNames.render);

  final FragmentShader renderShader;

  /// 创建时所处的运行时代数；挂起/恢复后旧着色器不再可用。
  final int _runtimeGeneration = LiquidGlassRuntime.generation;
  late final void Function() _runtimeSuspendCallback =
      () => releaseGpuResources();
  bool _runtimeHookRegistered = false;

  /// The size that the geometry texture should have.
  Size get desiredMatteSize;

  Matrix4 get matteTransform;

  late GeometryRenderLink _link;
  GeometryRenderLink get link => _link;
  set link(GeometryRenderLink value) {
    if (_link == value) return;
    markNeedsPaint();
    _link = value;
  }

  LiquidGlassSettings? _settings;
  LiquidGlassSettings get settings => _settings!;
  set settings(LiquidGlassSettings value) {
    if (_settings == value) return;
    _settings = value;
    _updateShaderSettings();
    markNeedsPaint();
  }

  BackdropKey? _backdropKey;
  BackdropKey? get backdropKey => _backdropKey;
  set backdropKey(BackdropKey? value) {
    if (_backdropKey == value) return;
    _backdropKey = value;
  }

  double _devicePixelRatio;
  double get devicePixelRatio => _devicePixelRatio;
  set devicePixelRatio(double value) {
    if (_devicePixelRatio == value) return;
    _devicePixelRatio = value;
    markNeedsPaint();
  }

  @override
  bool get alwaysNeedsCompositing => _geometryImage != null;

  /// Pre-rendered geometry texture in screen space
  ui.Image? _geometryImage;

  /// Linear part of the matte transform the current geometry image was built
  /// with. Translation-only changes (e.g. scrolling) can reuse the image and
  /// only update [_geometryMatteBounds].
  Matrix4? _geometryLinearTransform;

  /// The bounding box of the geometry matte in the coordinate space of the
  /// shader
  Rect _geometryMatteBounds = Rect.zero;

  void _registerRuntimeHook() {
    if (_runtimeHookRegistered) return;
    _runtimeHookRegistered = true;
    LiquidGlassRuntime.addSuspendListener(_runtimeSuspendCallback);
  }

  void _unregisterRuntimeHook() {
    if (!_runtimeHookRegistered) return;
    _runtimeHookRegistered = false;
    LiquidGlassRuntime.removeSuspendListener(_runtimeSuspendCallback);
  }

  /// 释放当前渲染对象持有的 GPU 资源（几何图片 / 滤镜图层等）。
  @protected
  void releaseGpuResources() {
    _clearGeometryImage();
  }

  @override
  @mustCallSuper
  void attach(PipelineOwner owner) {
    _registerRuntimeHook();
    super.attach(owner);
  }

  @override
  @mustCallSuper
  void detach() {
    _unregisterRuntimeHook();
    super.detach();
  }

  @override
  void layout(Constraints constraints, {bool parentUsesSize = false}) {
    needsGeometryUpdate = true;
    super.layout(constraints, parentUsesSize: parentUsesSize);
  }

  void _updateShaderSettings() {
    renderShader.setFloatUniforms(initialIndex: 6, (value) {
      value
        ..setColor(settings.effectiveGlassColor)
        ..setFloats([
          settings.refractiveIndex,
          settings.effectiveChromaticAberration,
          settings.effectiveThickness,
          settings.effectiveLightIntensity,
          settings.effectiveAmbientStrength,
          settings.effectiveSaturation,
        ])
        ..setOffset(
          Offset(
            cos(settings.lightAngle),
            sin(settings.lightAngle),
          ),
        );
    });
  }

  ui.Rect _paintBounds = ui.Rect.zero;

  @override
  ui.Rect get paintBounds => _paintBounds;

  // MARK: Painting

  @override
  @nonVirtual
  void paint(PaintingContext context, Offset offset) {
    // 后台挂起或着色器/贴图已释放时：不再执行折射/滤镜，只按普通子树绘制，
    // 避免任何着色器、BackdropFilter 继续占用 GPU。
    if (!LiquidGlassRuntime.isActive ||
        _runtimeGeneration != LiquidGlassRuntime.generation) {
      _clearGeometryImage();
      super.paint(context, offset);
      return;
    }

    logger.finest('$hashCode Painting liquid glass with '
        '${link._shapeGeometries.length} shapes.');

    final shapesWithGeometry =
        <(RenderLiquidGlassGeometry, GeometryCache, Matrix4)>[];

    Rect? boundingBox;

    for (final geometryRo in link.shapes) {
      final geometry = geometryRo.maybeRebuildGeometry();

      if (geometry == null) continue;

      final transform = geometryRo.getTransformTo(this);
      shapesWithGeometry.add((geometryRo, geometry, transform));

      final geoBounds = MatrixUtils.transformRect(
        transform,
        geometry.bounds,
      );
      boundingBox = boundingBox == null
          ? geoBounds
          : boundingBox.expandToInclude(geoBounds);
    }

    if (boundingBox == null) {
      _clearGeometryImage();

      super.paint(context, offset);
      return;
    }

    _paintBounds = boundingBox;

    if (settings.effectiveThickness <= 0) {
      _clearGeometryImage();
      paintShapeContents(
        context,
        offset,
        shapesWithGeometry,
        insideGlass: true,
      );
      paintShapeContents(
        context,
        offset,
        shapesWithGeometry,
        insideGlass: false,
      );
      super.paint(context, offset);
      return;
    }

    if (needsGeometryUpdate || _geometryImage == null || link._dirty) {
      final geometryChanged = link._dirty;
      link.updateAllGeometries();
      link._dirty = false;
      needsGeometryUpdate = false;

      final boundsInMatteSpace = MatrixUtils.transformRect(
        matteTransform,
        boundingBox,
      ).snapToPixels(devicePixelRatio);
      final imageWidth =
          (boundsInMatteSpace.width * devicePixelRatio).ceil();
      final imageHeight =
          (boundsInMatteSpace.height * devicePixelRatio).ceil();
      final existing = _geometryImage;
      final sameLinearTransform = _sameLinearPart(
        _geometryLinearTransform,
        matteTransform,
      );
      if (!geometryChanged &&
          existing != null &&
          existing.width == imageWidth &&
          existing.height == imageHeight &&
          sameLinearTransform) {
        // Only the translation changed (e.g. list scrolling): the rasterized
        // geometry is translation-invariant, so reuse it and just move the
        // matte bounds. This avoids rebuilding a full-size image every frame.
        _geometryMatteBounds = boundsInMatteSpace;
      } else {
        _clearGeometryImage();
        final (image, matteBounds) = _buildGeometryImage(
          shapesWithGeometry,
          boundingBox,
        );
        _geometryImage = image;
        _geometryMatteBounds = matteBounds;
        _geometryLinearTransform = matteTransform.clone();
      }
    }

    if (debugPaintLiquidGlassGeometry) {
      _debugPaintGeometry(context, offset);
      paintShapeContents(
        context,
        offset,
        shapesWithGeometry,
        insideGlass: true,
      );
      paintShapeContents(
        context,
        offset,
        shapesWithGeometry,
        insideGlass: false,
      );
    } else {
      if (_geometryImage case final geometryImage?) {
        renderShader
          ..setFloatUniforms(initialIndex: 2, (value) {
            value
              ..setOffset(_geometryMatteBounds.topLeft * devicePixelRatio)
              ..setSize(_geometryMatteBounds.size * devicePixelRatio);
          })
          ..setImageSampler(1, geometryImage);
        paintLiquidGlass(
          context,
          offset,
          shapesWithGeometry,
          _paintBounds,
        );
      }
    }

    super.paint(context, offset);
  }

  void _clearGeometryImage() {
    _geometryImage?.dispose();
    _geometryImage = null;
    _geometryLinearTransform = null;
  }

  bool _sameLinearPart(Matrix4? previous, Matrix4 current) {
    if (previous == null) return false;
    final a = previous.storage;
    final b = current.storage;
    return (a[0] - b[0]).abs() < 1e-6 &&
        (a[1] - b[1]).abs() < 1e-6 &&
        (a[2] - b[2]).abs() < 1e-6 &&
        (a[4] - b[4]).abs() < 1e-6 &&
        (a[5] - b[5]).abs() < 1e-6 &&
        (a[6] - b[6]).abs() < 1e-6 &&
        (a[8] - b[8]).abs() < 1e-6 &&
        (a[9] - b[9]).abs() < 1e-6 &&
        (a[10] - b[10]).abs() < 1e-6;
  }

  /// Subclasses implement the actual glass rendering
  /// (e.g., with backdrop filters)
  void paintLiquidGlass(
    PaintingContext context,
    Offset offset,
    List<(RenderLiquidGlassGeometry, GeometryCache, Matrix4)> shapes,
    Rect boundingBox,
  );

  @protected
  void paintShapeContents(
    PaintingContext context,
    Offset offset,
    List<(RenderLiquidGlassGeometry, GeometryCache, Matrix4)> shapes, {
    required bool insideGlass,
  }) {
    for (final (geometryRenderObject, _, _) in shapes) {
      geometryRenderObject.paintShapeContents(
        this,
        context,
        offset,
        insideGlass: insideGlass,
      );
    }
  }

  void _debugPaintGeometry(PaintingContext context, Offset offset) {
    if (_geometryImage case final geometryImage?) {
      final backToThis = Matrix4.inverted(matteTransform).storage;
      final bounds = MatrixUtils.transformRect(
        matteTransform,
        paintBounds,
      ).snapToPixels(devicePixelRatio);
      context.canvas
        ..save()
        ..transform(backToThis)
        ..translate(
          bounds.left,
          bounds.top,
        )
        ..scale(1 / devicePixelRatio)
        ..drawImage(
          geometryImage,
          offset * devicePixelRatio,
          Paint()..blendMode = BlendMode.src,
        )
        ..restore();
    }
  }

  @override
  @mustCallSuper
  void dispose() {
    _unregisterRuntimeHook();
    releaseGpuResources();
    super.dispose();
  }

  // MARK: Geometry

  @protected
  bool needsGeometryUpdate = true;

  (ui.Image, Rect) _buildGeometryImage(
    List<(RenderLiquidGlassGeometry, GeometryCache, Matrix4)> geometries,
    Rect bounds,
  ) {
    final boundsInMatteSpace = MatrixUtils.transformRect(
      matteTransform,
      bounds,
    ).snapToPixels(devicePixelRatio);

    final size = boundsInMatteSpace.size * devicePixelRatio;

    final buffer = StringBuffer('$hashCode Built geometry image with '
        '${geometries.length} shapes at size ${size.width}x${size.height}:\n');

    final recorder = ui.PictureRecorder();

    final canvas = Canvas(recorder);

    for (final (_, geometry, transform) in geometries) {
      canvas
        ..save()
        ..scale(devicePixelRatio)
        ..translate(
          -boundsInMatteSpace.left,
          -boundsInMatteSpace.top,
        )
        ..transform(matteTransform.storage)
        ..transform(transform.storage)
        ..scale(1 / devicePixelRatio)
        ..translate(
          geometry.matteBounds.topLeft.dx,
          geometry.matteBounds.topLeft.dy,
        );

      switch (geometry) {
        case UnrenderedGeometryCache(matte: final picture):
          buffer.writeln(
            '\t- Unrendered @ ${geometry.bounds}',
          );
          canvas.drawPicture(picture);
        case RenderedGeometryCache(matte: final image):
          buffer.writeln(
            '\t- Rendered @ ${geometry.bounds}',
          );
          canvas.drawImage(image, Offset.zero, Paint());
      }

      canvas.restore();
    }

    final picture = recorder.endRecording();
    final image = picture.toImageSync(
      size.width.ceil(),
      size.height.ceil(),
    );

    logger.fine(buffer.toString());
    picture.dispose();
    return (image, boundsInMatteSpace);
  }
}

@internal
class GeometryRenderLink {
  final List<RenderLiquidGlassGeometry> _shapeGeometries = [];

  UnmodifiableListView<RenderLiquidGlassGeometry> get shapes =>
      UnmodifiableListView(_shapeGeometries);

  bool _dirty = false;

  void updateAllGeometries() {
    for (final renderObject in _shapeGeometries) {
      renderObject.maybeRebuildGeometry();
    }
  }

  void registerGeometry(
    RenderLiquidGlassGeometry renderObject,
  ) {
    _dirty = true;
    _shapeGeometries.add(renderObject);
  }

  void markRebuilt(RenderLiquidGlassGeometry renderObject) {
    _dirty = true;
  }

  void unregisterGeometry(RenderLiquidGlassGeometry renderObject) {
    _shapeGeometries.remove(renderObject);
  }

  void dispose() {
    _shapeGeometries.clear();
  }
}

@internal
class InheritedGeometryRenderLink extends InheritedWidget {
  const InheritedGeometryRenderLink({
    required this.link,
    required super.child,
    super.key,
  });

  final GeometryRenderLink link;

  static GeometryRenderLink? of(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<InheritedGeometryRenderLink>()
        ?.link;
  }

  @override
  bool updateShouldNotify(covariant InheritedGeometryRenderLink oldWidget) {
    return oldWidget.link != link;
  }
}
