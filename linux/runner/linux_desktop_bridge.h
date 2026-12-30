#ifndef RUNNER_LINUX_DESKTOP_BRIDGE_H_
#define RUNNER_LINUX_DESKTOP_BRIDGE_H_

#include <flutter_linux/flutter_linux.h>
#include <gio/gio.h>
#include <gtk/gtk.h>

#include <cstdint>
#include <string>

// Linux 桌面原生集成桥：
// 1. WirePlumber / JACK D-Bus ReserveDevice1（独占模式自动请 PipeWire 释放声卡，
//    退出独占或退出应用时自动归还，彻底解决 BASS_ERROR_BUSY）；
// 2. MPRIS2 媒体控制服务（org.mpris.MediaPlayer2.coriander_player），对接 KDE /
//    GNOME 媒体卡片、锁屏控制、系统媒体快捷键与蓝牙耳机 mpris-proxy 线控。
class LinuxDesktopBridge {
 public:
  LinuxDesktopBridge(GtkApplication* app, FlMethodChannel* channel);
  ~LinuxDesktopBridge();

  // 初始化会话 D-Bus 连接并注册 MPRIS2 服务。
  void Init();

  // 释放所有 D-Bus 注册与声卡独占占用（退出时调用）。
  void Shutdown();

  // 向 WirePlumber 请求释放并接管 ALSA card{card_index} 的 ReserveDevice1 占用。
  bool ReserveAudioDevice(int card_index);

  // 释放当前持有的 ReserveDevice1 占用，让 PipeWire/WirePlumber 恢复接管声卡。
  // wait_reclaim=true 时会先确认 ALSA 硬件句柄完全关闭，再释放名称并等待
  // WirePlumber 重新接管，防止 PipeWire 探活命中 EBUSY 将声卡置为 off。
  void ReleaseAudioDevice(bool wait_reclaim = true);

  // 更新 MPRIS2 曲目元数据。
  void UpdateMediaMetadata(const std::string& title,
                           const std::string& artist,
                           const std::string& album,
                           int64_t duration_ms,
                           const std::string& art_url);

  // 更新 MPRIS2 播放状态、进度与音量。
  void UpdateMediaState(const std::string& status,
                        int64_t position_ms,
                        int64_t duration_ms,
                        double volume,
                        bool seeked);

 private:
  void RegisterMpris();
  void UnregisterMpris();
  void EmitMprisPropertiesChanged(GVariant* changed_props);
  void EmitMprisSeeked(int64_t position_us);
  void DispatchMediaAction(const char* action,
                           const char* extra_key = nullptr,
                           FlValue* extra_val = nullptr);

  int64_t CurrentPositionUs() const;
  GVariant* BuildMetadataVariant() const;

  static bool HasOwnAlsaCardFds(int card_index);
  static bool WaitAlsaCardClosed(int card_index,
                                 int timeout_ms,
                                 bool check_self_fds);
  bool WaitReserveReclaimed(const std::string& bus_name, int timeout_ms);

  // D-Bus vtable 回调
  static void HandleMprisRootMethodCall(GDBusConnection* conn,
                                        const gchar* sender,
                                        const gchar* object_path,
                                        const gchar* interface_name,
                                        const gchar* method_name,
                                        GVariant* parameters,
                                        GDBusMethodInvocation* invocation,
                                        gpointer user_data);
  static GVariant* HandleMprisRootGetProperty(GDBusConnection* conn,
                                              const gchar* sender,
                                              const gchar* object_path,
                                              const gchar* interface_name,
                                              const gchar* property_name,
                                              GError** error,
                                              gpointer user_data);

  static void HandleMprisPlayerMethodCall(GDBusConnection* conn,
                                          const gchar* sender,
                                          const gchar* object_path,
                                          const gchar* interface_name,
                                          const gchar* method_name,
                                          GVariant* parameters,
                                          GDBusMethodInvocation* invocation,
                                          gpointer user_data);
  static GVariant* HandleMprisPlayerGetProperty(GDBusConnection* conn,
                                                const gchar* sender,
                                                const gchar* object_path,
                                                const gchar* interface_name,
                                                const gchar* property_name,
                                                GError** error,
                                                gpointer user_data);
  static gboolean HandleMprisPlayerSetProperty(GDBusConnection* conn,
                                               const gchar* sender,
                                               const gchar* object_path,
                                               const gchar* interface_name,
                                               const gchar* property_name,
                                               GVariant* value,
                                               GError** error,
                                               gpointer user_data);

  static void HandleReserveMethodCall(GDBusConnection* conn,
                                      const gchar* sender,
                                      const gchar* object_path,
                                      const gchar* interface_name,
                                      const gchar* method_name,
                                      GVariant* parameters,
                                      GDBusMethodInvocation* invocation,
                                      gpointer user_data);
  static GVariant* HandleReserveGetProperty(GDBusConnection* conn,
                                            const gchar* sender,
                                            const gchar* object_path,
                                            const gchar* interface_name,
                                            const gchar* property_name,
                                            GError** error,
                                            gpointer user_data);

  GtkApplication* app_ = nullptr;
  FlMethodChannel* channel_ = nullptr;
  GDBusConnection* bus_ = nullptr;

  // ReserveDevice1 状态
  int reserved_card_ = -1;
  guint reserve_reg_id_ = 0;
  std::string reserve_bus_name_;

  // MPRIS2 状态
  guint mpris_root_reg_id_ = 0;
  guint mpris_player_reg_id_ = 0;
  bool mpris_name_owned_ = false;
  uint64_t track_seq_ = 0;
  std::string title_;
  std::string artist_;
  std::string album_;
  std::string art_url_;
  int64_t duration_us_ = 0;
  std::string playback_status_ = "Stopped";
  int64_t position_us_ = 0;
  int64_t position_anchor_us_ = 0;
  double volume_ = 1.0;
};

#endif  // RUNNER_LINUX_DESKTOP_BRIDGE_H_
