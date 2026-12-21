package com.diysandbox.android

import android.app.Application

/** 自定义 Application (预留)。WebUI 使用系统 WebView, 无需额外内核初始化。 */
class App : Application() {
    override fun onCreate() {
        super.onCreate()
        // 通知栏「停止运行」的原生兜底：即使 Dart 主 isolate 已被回收，
        // 也能停服务并清掉容器/终端后台进程。
        StopAll.registerStopReceiver(this)
    }
}
