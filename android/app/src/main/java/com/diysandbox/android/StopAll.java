package com.diysandbox.android;

import android.app.ActivityManager;
import android.app.Application;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.util.Log;

import androidx.core.app.NotificationManagerCompat;

import com.pravera.flutter_foreground_task.PreferencesKey;
import com.pravera.flutter_foreground_task.models.ForegroundServiceAction;
import com.pravera.flutter_foreground_task.service.ForegroundService;

import java.io.BufferedReader;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.FileReader;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/**
 * 「彻底停止」统一入口：结束前台服务、终端/容器子进程、同 UID 的 love 进程、
 * 通知与最近任务，最后结束本进程。
 *
 * <p>通知栏「停止运行」的按钮回调运行在 flutter_foreground_task 的后台 isolate 里，
 * 它只能通过 sendDataToMain 把指令送回主 isolate。一旦主 isolate 已被回收/冻结，
 * 旧实现只剩一个“停服务”的兜底，Lua 后台任务和 proot/python/node 会继续跑。
 * 这里在 Application 里额外注册一个同一 action 的广播接收器：按钮点击时无论
 * 主 isolate 是否活着，都会先走本类的原生清理路径，保证「停止 = 全停」。</p>
 */
public final class StopAll {
    private static final String TAG = "SandboxStopAll";

    /** flutter_foreground_task 通知按钮广播的 action（插件内部常量）。 */
    private static final String ACTION_NOTIFICATION_BUTTON_PRESSED =
            "onNotificationButtonPressed";
    /** 插件把 NotificationButton.id 放在这个 extra 里。 */
    private static final String EXTRA_INTENT_DATA = "intentData";
    private static final String STOP_BUTTON_ID = "btn_stop";

    private static final String USER_STOP_FLAG_FILE = "last_exit_user_stopped";
    private static final String USER_STOP_MARKER_FILE = "user_stop_requested";

    private static boolean registered = false;
    private static boolean stopping = false;

    private StopAll() {
    }

    /**
     * 在 Application 创建时注册通知按钮兜底接收器。
     *
     * <p>与插件自己注册的接收器同时生效：插件负责通知后台 isolate，本接收器
     * 负责不依赖 Dart 的原生清理。</p>
     */
    public static void registerStopReceiver(Application app) {
        if (registered) return;
        registered = true;
        BroadcastReceiver receiver = new BroadcastReceiver() {
            @Override
            public void onReceive(Context context, Intent intent) {
                if (intent == null) return;
                if (!ACTION_NOTIFICATION_BUTTON_PRESSED.equals(intent.getAction())) {
                    return;
                }
                String id = intent.getStringExtra(EXTRA_INTENT_DATA);
                if (!STOP_BUTTON_ID.equals(id)) return;
                Log.i(TAG, "通知栏「停止运行」：开始原生彻底停止");
                stopEverything(context.getApplicationContext());
            }
        };
        IntentFilter filter = new IntentFilter(ACTION_NOTIFICATION_BUTTON_PRESSED);
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                app.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED);
            } else {
                app.registerReceiver(receiver, filter);
            }
        } catch (Throwable e) {
            Log.e(TAG, "注册停止接收器失败", e);
        }
    }

    /**
     * 彻底停止：落盘用户停止标记 → 移除最近任务 → 停止前台服务 → 杀掉所有进程 →
     * 清掉通知 → 结束本进程。
     *
     * <p>可重复调用（通知广播与 exit_app 可能同时到达），只执行一次。</p>
     */
    public static synchronized void stopEverything(Context context) {
        if (stopping) return;
        stopping = true;

        markUserStopped(context);
        finishTasks(context);
        stopForegroundService(context);
        // 先按进程树杀（从叶子往根），再按 UID 兜底：
        // nohup / setsid / 双 fork 之类会让进程被 init 收养，ppid 不再是本进程，
        // 只靠进程树会漏掉，必须按“属于本应用的 UID”再扫一遍。
        killDescendantProcesses();
        killSameUidProcesses();
        killStaleLoveProcesses(context);
        cancelNotifications(context);

        // 给服务 stopService / 通知移除留一点时间，再结束进程。
        new Handler(Looper.getMainLooper()).postDelayed(() -> {
            Log.i(TAG, "彻底停止：结束本进程");
            android.os.Process.killProcess(android.os.Process.myPid());
        }, 1000);
    }

    /** 写入一次性「用户主动停止」标记，供下次冷启动判断是否自动恢复后台服务。 */
    public static void markUserStopped(Context context) {
        try (FileOutputStream fos = new FileOutputStream(
                new File(context.getFilesDir(), USER_STOP_MARKER_FILE))) {
            fos.write('1');
        } catch (Throwable ignored) {
        }
    }

    /** 移除本应用的最近任务卡片（不依赖 Activity 实例）。 */
    private static void finishTasks(Context context) {
        try {
            ActivityManager am =
                    (ActivityManager) context.getSystemService(Context.ACTIVITY_SERVICE);
            if (am == null) return;
            for (ActivityManager.AppTask task : am.getAppTasks()) {
                try {
                    task.finishAndRemoveTask();
                } catch (Throwable ignored) {
                }
            }
        } catch (Throwable ignored) {
        }
    }

    /**
     * 原生停止 flutter_foreground_task 的前台服务。
     *
     * <p>必须先把它自己的 SharedPreferences 状态改成 API_STOP，否则插件的
     * onDestroy 会认为“服务没有正常停止”，5 秒后通过 RestartReceiver 重新拉起。</p>
     */
    private static void stopForegroundService(Context context) {
        try {
            context.getSharedPreferences(
                            PreferencesKey.FOREGROUND_SERVICE_STATUS_PREFS,
                            Context.MODE_PRIVATE)
                    .edit()
                    .putString(
                            PreferencesKey.FOREGROUND_SERVICE_ACTION,
                            ForegroundServiceAction.API_STOP)
                    .commit();
        } catch (Throwable ignored) {
        }
        try {
            context.stopService(new Intent(context, ForegroundService.class));
        } catch (Throwable e) {
            Log.e(TAG, "停止前台服务失败", e);
        }
    }

    private static void cancelNotifications(Context context) {
        try {
            NotificationManagerCompat.from(context).cancelAll();
        } catch (Throwable ignored) {
        }
    }

    /**
     * 结束本进程的所有后代进程（proot / python / node / uv / cloudflared 等）。
     */
    public static void killDescendantProcesses() {
        int myPid = android.os.Process.myPid();
        Map<Integer, List<Integer>> children = new HashMap<>();
        File[] procEntries = new File("/proc").listFiles();
        if (procEntries != null) {
            for (File entry : procEntries) {
                String name = entry.getName();
                if (name.isEmpty() || !Character.isDigit(name.charAt(0))) continue;
                int pid;
                try {
                    pid = Integer.parseInt(name);
                } catch (NumberFormatException e) {
                    continue;
                }
                if (pid == myPid) continue;
                int ppid = readParentPid(entry);
                if (ppid <= 0) continue;
                children.computeIfAbsent(ppid, k -> new ArrayList<>()).add(pid);
            }
        }
        List<Integer> order = new ArrayList<>();
        collectDescendants(myPid, children, order);
        // 先叶子后父进程，避免杀掉父进程后子进程被收养、更难追踪。
        for (int i = order.size() - 1; i >= 0; i--) {
            try {
                android.os.Process.sendSignal(order.get(i), 9);
            } catch (Throwable ignored) {
            }
        }
    }

    /**
     * 结束所有与本进程同 UID 的进程（除自己）。
     *
     * <p>这是「彻底停止」的关键兜底：容器里的 nohup / 守护进程被 init 收养后
     * ppid 变成 1，进程树扫描找不到；但它们的内核 UID 仍然是本应用 UID。</p>
     */
    public static void killSameUidProcesses() {
        int myPid = android.os.Process.myPid();
        int myUid = android.os.Process.myUid();
        File[] procEntries = new File("/proc").listFiles();
        if (procEntries == null) return;
        for (File entry : procEntries) {
            String name = entry.getName();
            if (name.isEmpty() || !Character.isDigit(name.charAt(0))) continue;
            int pid;
            try {
                pid = Integer.parseInt(name);
            } catch (NumberFormatException e) {
                continue;
            }
            if (pid == myPid) continue;
            if (readUid(entry) != myUid) continue;
            try {
                android.os.Process.sendSignal(pid, 9);
            } catch (Throwable ignored) {
            }
        }
    }

    /**
     * 结束本包残留的 love 子进程（:love0 ~ :love9）。
     *
     * <p>每个 love 画布 / 音频引擎都跑在独立进程里，不是主进程的子进程。
     * 主进程被结束或回收后它们可能仍然存活，而 SDL 无法在同一进程内重新初始化：
     * 下次启动再绑定到旧进程时 LoveHost.start 会失败，表现为「停止运行后音乐
     * 再也起不来，只有强行停止（会杀光所有进程）才恢复」。</p>
     */
    public static void killStaleLoveProcesses(Context context) {
        final String prefix = context.getPackageName() + ":love";
        final int myPid = android.os.Process.myPid();
        final File[] procEntries = new File("/proc").listFiles();
        if (procEntries == null) return;
        for (File entry : procEntries) {
            final String name = entry.getName();
            if (name.isEmpty() || !Character.isDigit(name.charAt(0))) continue;
            final int pid;
            try {
                pid = Integer.parseInt(name);
            } catch (NumberFormatException e) {
                continue;
            }
            if (pid == myPid) continue;
            final String cmdline = readCmdline(entry);
            if (cmdline == null || !cmdline.startsWith(prefix)) continue;
            try {
                android.os.Process.sendSignal(pid, 9);
            } catch (Throwable ignored) {
            }
        }
    }

    /** 读取 /proc/&lt;pid&gt;/cmdline（首个 NUL 之前的内容），失败返回 null。 */
    private static String readCmdline(File procDir) {
        try (FileInputStream in = new FileInputStream(new File(procDir, "cmdline"))) {
            byte[] buf = new byte[256];
            int n = in.read(buf);
            if (n <= 0) return null;
            int end = 0;
            while (end < n && buf[end] != 0) end++;
            return new String(buf, 0, end, "UTF-8").trim();
        } catch (Throwable ignored) {
            return null;
        }
    }

    /** 读取 /proc/&lt;pid&gt;/status 的 Uid 行（取第一个字段），失败返回 -1。 */
    private static int readUid(File procDir) {
        try (BufferedReader reader = new BufferedReader(
                new FileReader(new File(procDir, "status")))) {
            String line;
            while ((line = reader.readLine()) != null) {
                if (!line.startsWith("Uid:")) continue;
                String[] parts = line.substring(4).trim().split("\\s+");
                if (parts.length == 0) return -1;
                return Integer.parseInt(parts[0]);
            }
        } catch (Throwable ignored) {
        }
        return -1;
    }

    /** 读取 /proc/&lt;pid&gt;/stat 的第 4 个字段 (ppid)。 */
    private static int readParentPid(File procDir) {
        try (BufferedReader reader = new BufferedReader(
                new FileReader(new File(procDir, "stat")))) {
            String line = reader.readLine();
            if (line == null) return -1;
            int close = line.lastIndexOf(')');
            if (close < 0) return -1;
            String[] rest = line.substring(close + 1).trim().split("\\s+");
            if (rest.length < 2) return -1;
            return Integer.parseInt(rest[1]);
        } catch (Throwable ignored) {
            return -1;
        }
    }

    private static void collectDescendants(int pid, Map<Integer, List<Integer>> children,
                                           List<Integer> out) {
        List<Integer> direct = children.get(pid);
        if (direct == null) return;
        for (int child : direct) {
            out.add(child);
            collectDescendants(child, children, out);
        }
    }
}
