import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/lua/lua_log.dart';
import '../../widgets/water_glass_effects.dart';

/// Lua 运行日志页。
///
/// 直接读取 [LuaLog] 的全局缓冲，与脚本状态解耦：即使 main.lua 加载失败或
/// 被清空，也能查看 print / host.log / 加载与运行错误。
class LuaLogPage extends StatelessWidget {
  const LuaLogPage({super.key});

  Color _levelColor(LuaLogLevel level) {
    switch (level) {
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

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: LuaLog.instance.revision,
      builder: (context, _, __) {
        final entries = LuaLog.instance.entries;
        return Scaffold(
          appBar: AppBar(
            title: Text('Lua 日志 (${entries.length})'),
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
          body: entries.isEmpty
              ? const Center(
                  child: Text(
                    '暂无 Lua 日志',
                    style: TextStyle(color: Colors.grey),
                  ),
                )
              : ListView.builder(
                  reverse: true,
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                  itemCount: entries.length,
                  itemBuilder: (context, index) {
                    // reverse: true 时 index 0 在底部，这里倒序取最新的日志。
                    final entry = entries[entries.length - 1 - index];
                    final color = _levelColor(entry.level);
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
                              fontFeatures: [FontFeature.tabularFigures()],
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
        );
      },
    );
  }
}
