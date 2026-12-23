# BASS 的 Java JNI 封装通过 Class.forName 反射加载，必须保留
-keep class com.un4seen.bass.** { *; }
-keep class com.mangtianya.coriander_player.MainActivity { *; }
-keep class com.mangtianya.coriander_player.MediaPlaybackService { *; }
# USB 独占输出桥接：JNI 通过类名 + 方法名绑定 nativeCloseUsb
-keep class com.mangtianya.coriander_player.UsbExclusiveBridge { *; }
# 高清直出（Direct PCM）桥接：native 通过反射/JNI 调用静态生命周期方法
-keep class com.mangtianya.coriander_player.DirectPcmEngine { *; }
-keepclasseswithmembernames class * {
    native <methods>;
}
