import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

/// WebUI 渲染: 使用系统 WebView (webview_flutter)。
///
/// 现代设备的系统 WebView 即最新 Chromium, 渲染完整、稳定、无体积负担。
/// (浏览器引擎与 OS 合成器深度集成, 这是 Flutter 里唯一可靠的 WebView 方案;
/// 内置第三方引擎会与 Flutter 合成器抢 GPU 而崩溃。)
abstract class AppWebController {
  Widget buildView();
  Future<void> loadUrl(String url);
  Future<void> reload();
  Future<void> goBack();
  Future<void> goForward();
  Future<void> clearCache();
  Future<void> setKeyboardOverlap(double overlap);

  /// 标签/页面/应用是否处于前台可见状态。
  /// 不可见时暂停网页媒体与动画、禁用 JS 执行, 避免隐藏标签后台空耗 CPU/电量;
  /// 恢复时重新启用并补装页面脚本。
  Future<void> setActive(bool active);
  void dispose();
}

class AppWeb {
  AppWeb._();

  static AppWebController create(String url) => SystemWebController(url);

  static bool isLocalUrl(String url) {
    try {
      final host = Uri.parse(url).host.toLowerCase();
      if (host == 'localhost' || host == '127.0.0.1' || host == '0.0.0.0') {
        return true;
      }
      if (host.startsWith('192.168.') || host.startsWith('10.')) return true;
      if (host.startsWith('172.')) {
        final parts = host.split('.');
        final o = parts.length >= 2 ? int.tryParse(parts[1]) : null;
        return o != null && o >= 16 && o <= 31;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> launchInBrowser(String url) async {
    try {
      final uri = Uri.parse(url);
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
    } catch (e) {
      debugPrint('打开外部链接失败: $e');
    }
  }

  static const String disableZoomJs = '''
    (function() {
      if (window.__wvZoomPatched) return;
      window.__wvZoomPatched = true;
      var meta = document.querySelector('meta[name="viewport"]');
      var c = 'width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no, interactive-widget=overlays-content';
      if (meta) { meta.content = c; }
      else {
        meta = document.createElement('meta');
        meta.name = 'viewport'; meta.content = c;
        document.head.appendChild(meta);
      }
      var lastTouchEnd = 0;
      document.addEventListener('touchend', function(e) {
        var now = Date.now();
        if (now - lastTouchEnd <= 300) { e.preventDefault(); }
        lastTouchEnd = now;
      }, false);
      document.addEventListener('gesturestart', function(e) { e.preventDefault(); }, false);
    })();
  ''';

  static const String keyboardAvoidJs = '''
    (function() {
      if (window.__wvKeyboardPatched) return;
      window.__wvKeyboardPatched = true;
      var overlap = 0;
      var shift = 0;
      var MARGIN = 12;
      var BOTTOM_MARGIN = 8;
      function isEditable(el) {
        if (!el) return false;
        var tag = (el.tagName || '').toLowerCase();
        if (tag === 'textarea' || tag === 'select') return true;
        if (tag === 'input') {
          var type = (el.type || 'text').toLowerCase();
          return ['button', 'submit', 'reset', 'checkbox', 'radio', 'file', 'image', 'range', 'color', 'hidden'].indexOf(type) < 0;
        }
        return !!el.isContentEditable;
      }
      function applyShift(next) {
        next = Math.max(0, Math.round(next || 0));
        if (next === shift) return;
        shift = next;
        var root = document.documentElement;
        if (!root) return;
        if (shift > 0) {
          root.style.transform = 'translateY(' + (-shift) + 'px)';
          root.style.transformOrigin = 'top left';
          root.style.willChange = 'transform';
        } else {
          root.style.transform = '';
          root.style.transformOrigin = '';
          root.style.willChange = '';
        }
      }
      function recompute() {
        if (overlap <= 0) { applyShift(0); return; }
        var vh = window.innerHeight || document.documentElement.clientHeight || 0;
        var el = document.activeElement;
        var target = 0;
        if (vh > 0 && isEditable(el)) {
          var rect = el.getBoundingClientRect();
          var rawTop = rect.top + shift;
          var rawBottom = rect.bottom + shift;
          var keyboardTop = vh - overlap;
          if (rawBottom > keyboardTop) {
            var maxByTop = Math.max(0, rawTop - MARGIN);
            if (rawTop >= vh * 0.5) {
              target = overlap;
            } else {
              target = rawBottom - keyboardTop + BOTTOM_MARGIN;
              if (target > overlap) target = overlap;
            }
            if (target > maxByTop) target = maxByTop;
          }
        }
        applyShift(target);
      }
      window.__wvSetKeyboardOverlap = function(px) {
        overlap = Math.max(0, Number(px) || 0);
        recompute();
      };
      window.__wvRefreshKeyboardOverlap = recompute;
      document.addEventListener('focusin', function(e) {
        if (isEditable(e.target)) setTimeout(recompute, 30);
      }, true);
      document.addEventListener('focusout', function() {
        setTimeout(recompute, 30);
      }, true);
      window.addEventListener('resize', function() {
        if (overlap > 0) setTimeout(recompute, 30);
      });
      window.addEventListener('orientationchange', function() {
        if (overlap > 0) setTimeout(recompute, 100);
      });
      if (isEditable(document.activeElement)) setTimeout(recompute, 30);
    })();
  ''';

  /// 隐藏标签/退后台时暂停网页: 通知页面进入不可见状态、暂停音视频、冻结 CSS 动画与过渡。
  static const String powerPauseJs = '''
    (function() {
      try {
        var wasPaused = window.__wvPowerPaused === true;
        window.__wvPowerPaused = true;
        if (!window.__wvVisibilityPatched) {
          window.__wvVisibilityPatched = true;
          try {
            Object.defineProperty(document, 'hidden', {
              configurable: true,
              get: function() { return window.__wvPowerPaused === true; }
            });
            Object.defineProperty(document, 'visibilityState', {
              configurable: true,
              get: function() { return window.__wvPowerPaused === true ? 'hidden' : 'visible'; }
            });
          } catch (e) {}
        }
        var media = document.querySelectorAll('video,audio');
        for (var i = 0; i < media.length; i++) {
          try { media[i].pause(); } catch (e) {}
        }
        if (!document.getElementById('__wvPowerPauseStyle')) {
          var st = document.createElement('style');
          st.id = '__wvPowerPauseStyle';
          st.textContent = '*,*::before,*::after{animation-play-state:paused !important;transition:none !important;}';
          (document.head || document.documentElement).appendChild(st);
        }
        if (!wasPaused) {
          try { document.dispatchEvent(new Event('visibilitychange')); } catch (e) {}
          try { window.dispatchEvent(new Event('blur')); } catch (e) {}
        }
      } catch (e) {}
    })();
  ''';

  /// 回到前台时恢复网页可见状态与动画/过渡。
  static const String powerResumeJs = '''
    (function() {
      try {
        var wasPaused = window.__wvPowerPaused === true;
        window.__wvPowerPaused = false;
        var st = document.getElementById('__wvPowerPauseStyle');
        if (st && st.parentNode) st.parentNode.removeChild(st);
        if (wasPaused) {
          try { document.dispatchEvent(new Event('visibilitychange')); } catch (e) {}
          try { window.dispatchEvent(new Event('focus')); } catch (e) {}
        }
      } catch (e) {}
    })();
  ''';

  static String keyboardOverlapJs(double overlap) {
    final px = overlap.isFinite && overlap > 0 ? overlap.toStringAsFixed(1) : '0';
    return '(function(){try{if(window.__wvSetKeyboardOverlap)window.__wvSetKeyboardOverlap($px);}catch(e){}})();';
  }
}

/// 系统 WebView 后端。
class SystemWebController implements AppWebController {
  late final WebViewController _c;
  final bool _interceptExternal;
  double _keyboardOverlap = 0;
  bool _active = true;
  Future<void> _activeQueue = Future<void>.value();

  /// 本机服务 (例如 opencode web) 的 HTTP Basic 认证凭据, 按 host / host:port 记录。
  /// URL 里带 `user:pass@` 时会自动拆出来, 加载地址中不再保留明文。
  final Map<String, WebViewCredential> _credentials = {};

  SystemWebController(String url)
    : _interceptExternal = AppWeb.isLocalUrl(url) {
    _c = WebViewController();
    _c.setJavaScriptMode(JavaScriptMode.unrestricted);
    _c.setBackgroundColor(Colors.white);
    _c.setNavigationDelegate(
      NavigationDelegate(
        onNavigationRequest: (request) {
          if (_interceptExternal && !AppWeb.isLocalUrl(request.url)) {
            AppWeb.launchInBrowser(request.url);
            return NavigationDecision.prevent;
          }
          return NavigationDecision.navigate;
        },
        onHttpAuthRequest: (request) {
          final credential =
              _credentials[request.host] ??
              _credentials[request.host.split(':').first];
          if (credential != null) {
            request.onProceed(credential);
          } else {
            request.onCancel();
          }
        },
        onPageFinished: (_) {
          _installPageScripts();
        },
        onWebResourceError: (error) {
          debugPrint('WebUI 加载错误: ${error.description}');
        },
      ),
    );

    if (_c.platform is AndroidWebViewController) {
      AndroidWebViewController.enableDebugging(kDebugMode);
      final android = _c.platform as AndroidWebViewController;
      android.setMediaPlaybackRequiresUserGesture(false);
      android.setMixedContentMode(MixedContentMode.compatibilityMode);
      android.setAllowFileAccess(true);
      android.setAllowContentAccess(true);
      android.setOnShowFileSelector(_handleFileSelection);
    }

    _c.loadRequest(_prepareUri(url));
  }

  /// 从 URL 提取 `user:pass@` 作为 Basic 认证凭据, 返回去掉明文凭据的地址。
  Uri _prepareUri(String url) {
    final uri = Uri.parse(url);
    if (uri.userInfo.isEmpty) return uri;
    final parts = uri.userInfo.split(':');
    final credential = WebViewCredential(
      user: Uri.decodeComponent(parts.first),
      password: parts.length > 1
          ? Uri.decodeComponent(parts.sublist(1).join(':'))
          : '',
    );
    _credentials[uri.host] = credential;
    _credentials['${uri.host}:${uri.port}'] = credential;
    return uri.replace(userInfo: '');
  }

  Future<void> _installPageScripts() async {
    if (!_active) return;
    try {
      await _c.runJavaScript(AppWeb.disableZoomJs);
    } catch (_) {}
    try {
      await _c.runJavaScript(AppWeb.keyboardAvoidJs);
    } catch (_) {}
    if (_keyboardOverlap > 0) {
      await _applyKeyboardOverlap();
    }
  }

  @override
  Future<void> setActive(bool active) {
    if (_active == active) return Future<void>.value();
    _active = active;
    _activeQueue = _activeQueue
        .then((_) => _applyActive(active))
        .catchError((_) {});
    return _activeQueue;
  }

  Future<void> _applyActive(bool active) async {
    if (_active != active) return;
    if (!active) {
      try {
        await _c.runJavaScript(AppWeb.powerPauseJs);
      } catch (_) {}
      if (_active) return;
      try {
        await _c.setJavaScriptMode(JavaScriptMode.disabled);
      } catch (_) {}
    } else {
      try {
        await _c.setJavaScriptMode(JavaScriptMode.unrestricted);
      } catch (_) {}
      if (!_active) return;
      try {
        await _c.runJavaScript(AppWeb.powerResumeJs);
      } catch (_) {}
      await _installPageScripts();
    }
  }

  Future<void> _applyKeyboardOverlap() async {
    if (!_active) return;
    try {
      await _c.runJavaScript(
        AppWeb.keyboardOverlapJs(_keyboardOverlap),
      );
    } catch (_) {}
  }

  @override
  Future<void> setKeyboardOverlap(double overlap) async {
    final next = overlap.isFinite && overlap > 0 ? overlap : 0.0;
    if ((next - _keyboardOverlap).abs() < 0.01) return;
    _keyboardOverlap = next;
    await _applyKeyboardOverlap();
  }

  @override
  Widget buildView() => WebViewWidget(controller: _c);

  @override
  Future<void> loadUrl(String url) => _c.loadRequest(_prepareUri(url));

  @override
  Future<void> reload() => _c.reload();

  @override
  Future<void> goBack() => _c.goBack();

  @override
  Future<void> goForward() => _c.goForward();

  @override
  Future<void> clearCache() => _c.clearCache();

  @override
  void dispose() {
    _active = false;
    _c.setJavaScriptMode(JavaScriptMode.disabled).catchError((_) {});
    _c.loadRequest(Uri.parse('about:blank'));
  }

  static Future<List<String>> _handleFileSelection(
    FileSelectorParams params,
  ) async {
    try {
      final allowMultiple = params.mode == FileSelectorMode.openMultiple;
      FilePickerResult? result;
      final accept = params.acceptTypes.where((e) => e.isNotEmpty).toList();
      final imageOnly =
          accept.isNotEmpty && accept.every((t) => t.startsWith('image/'));
      final videoOnly =
          accept.isNotEmpty && accept.every((t) => t.startsWith('video/'));
      final audioOnly =
          accept.isNotEmpty && accept.every((t) => t.startsWith('audio/'));
      if (imageOnly) {
        result = await FilePicker.pickFiles(
          type: FileType.image,
          allowMultiple: allowMultiple,
        );
      } else if (videoOnly) {
        result = await FilePicker.pickFiles(
          type: FileType.video,
          allowMultiple: allowMultiple,
        );
      } else if (audioOnly) {
        result = await FilePicker.pickFiles(
          type: FileType.audio,
          allowMultiple: allowMultiple,
        );
      } else {
        result = await FilePicker.pickFiles(
          type: FileType.any,
          allowMultiple: allowMultiple,
        );
      }
      if (result == null) return [];
      return result.files
          .where((f) => f.path != null)
          .map(
            (f) => f.path!.startsWith('file://')
                ? f.path!
                : 'file://${f.path!.replaceAll('\\', '/')}',
          )
          .toList();
    } catch (e) {
      debugPrint('文件选择失败: $e');
      return [];
    }
  }
}
