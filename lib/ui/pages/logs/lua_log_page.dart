import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/lua/lua_log.dart';
import '../../widgets/water_glass_effects.dart';

/// Lua 运行日志页。
///
/// 直接读取 [LuaLog] 的全局缓冲，与脚本状态解耦：即使 main.lua 加载失败或
/// 被清空，也能查看 print / host.log / 加载与运行错误。
class LuaLogPage extends StatefulWidget {
  const LuaLogPage({super.key});

  @override
  State<LuaLogPage> createState() => _LuaLogPageState();
}

class _LuaLogPageState extends State<LuaLogPage> {
  /// 当前日志分类筛选；null 表示全部。
  LuaLogLevel? _levelFilter;

  static const List<LuaLogLevel?> _filters = [
    null,
    LuaLogLevel.error,
    LuaLogLevel.debug,
    LuaLogLevel.warn,
    LuaLogLevel.info,
  ];

  String _filterLabel(LuaLogLevel? level) {
    switch (level) {
      case null:
        return '全部';
      case LuaLogLevel.error:
        return '错误';
      case LuaLogLevel.debug:
        return '调试';
      case LuaLogLevel.warn:
        return '警告';
      case LuaLogLevel.info:
        return '信息';
    }
  }

  Color _levelColor(LuaLogLevel? level, BuildContext context) {
    switch (level) {
      case null:
        return Theme.of(context).colorScheme.primary;
      case LuaLogLevel.debug:
        return Colors.blueGrey;
      case LuaLogLevel.info:
        return Colors.blue;
      case LuaLogLevel.warn:
        return Colors.orange;
      case LuaLogLevel.error:
        return Colors.red;
    }
  }

  Future<void> _copyAll(BuildContext context) async {
    final text = LuaLog.instance.dump();
    await Clipboard.setData(ClipboardData(text: text));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text('已复制 ${LuaLog.instance.entries.length} 条日志')),
      );
  }

  void _clear(BuildContext context) {
    LuaLog.instance.clear();
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('日志已清空')));
  }

  Widget _filterBar(BuildContext context, List<LuaLogEntry> entries) {
    final counts = <LuaLogLevel, int>{
      for (final level in LuaLogLevel.values)
        level: entries.where((e) => e.level == level).length,
    };
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Row(
        children: [
          for (final level in _filters) ...[
            _filterChip(
              context,
              level: level,
              count: level == null ? entries.length : (counts[level] ?? 0),
            ),
            if (level != _filters.last) const SizedBox(width: 6),
          ],
        ],
      ),
    );
  }

  Widget _filterChip(
    BuildContext context, {
    required LuaLogLevel? level,
    required int count,
  }) {
    final selected = _levelFilter == level;
    final active = _levelColor(level, context);
    final ink = Theme.of(context).colorScheme.onSurface;
    return WaterGlassInteractive(
      kind: WaterGlassPressKind.chip,
      glowClipRadius: 20,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _levelFilter = level),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: selected
                ? active.withValues(alpha: 0.20)
                : Colors.white.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: selected ? active.withValues(alpha: 0.55) : Colors.black12,
              width: selected ? 1.4 : 1,
            ),
          ),
          child: Text(
            '${_filterLabel(level)} ($count)',
            maxLines: 1,
            style: TextStyle(
              fontSize: 12,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
              color: selected ? active : ink,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: LuaLog.instance.revision,
      builder: (context, _, __) {
        final entries = LuaLog.instance.entries;
        final filtered = _levelFilter == null
            ? entries
            : entries
                  .where((entry) => entry.level == _levelFilter)
                  .toList(growable: false);
        final titleCount = _levelFilter == null
            ? '${entries.length}'
            : '${filtered.length}/${entries.length}';
        return Scaffold(
          appBar: AppBar(
            title: Text('Lua 日志 ($titleCount)'),
            actions: [
              WaterGlassInteractive(
                kind: WaterGlassPressKind.icon,
                glowClipRadius: 22,
                child: IconButton(
                  tooltip: '复制全部',
                  icon: const Icon(Icons.copy_all_outlined),
                  onPressed: entries.isEmpty ? null : () => _copyAll(context),
                ),
              ),
              WaterGlassInteractive(
                kind: WaterGlassPressKind.icon,
                glowClipRadius: 22,
                child: IconButton(
                  tooltip: '清空日志',
                  icon: const Icon(Icons.delete_sweep_outlined),
                  onPressed: entries.isEmpty ? null : () => _clear(context),
                ),
              ),
            ],
          ),
          body: Column(
            children: [
              _filterBar(context, entries),
              Expanded(
                child: filtered.isEmpty
                    ? Center(
                        child: Text(
                          entries.isEmpty ? '暂无 Lua 日志' : '该分类暂无日志',
                          style: const TextStyle(color: Colors.grey),
                        ),
                      )
                    : ListView.builder(
                        reverse: true,
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                        itemCount: filtered.length,
                        itemBuilder: (context, index) {
                          // reverse: true 时 index 0 在底部，这里倒序取最新的日志。
                          final entry = filtered[filtered.length - 1 - index];
                          final color = _levelColor(entry.level, context)!;
                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 3),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  entry.timeText,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: Colors.grey,
                                    fontFeatures: [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                SizedBox(
                                  width: 44,
                                  child: Text(
                                    entry.levelText,
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                      color: color,
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: SelectableText(
                                    entry.message,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      height: 1.35,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}
