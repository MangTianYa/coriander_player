#include "linux_desktop_bridge.h"

#include <dirent.h>
#include <unistd.h>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <fstream>
#include <sstream>

namespace {

constexpr int32_t kReservePriority = 100;
constexpr const char* kMprisBusName = "org.mpris.MediaPlayer2.coriander_player";
constexpr const char* kMprisObjectPath = "/org/mpris/MediaPlayer2";

const char kMprisIntrospectionXml[] = R"XML(
<node>
  <interface name='org.mpris.MediaPlayer2'>
    <method name='Raise'/>
    <method name='Quit'/>
    <property name='CanQuit' type='b' access='read'/>
    <property name='Fullscreen' type='b' access='readwrite'/>
    <property name='CanSetFullscreen' type='b' access='read'/>
    <property name='CanRaise' type='b' access='read'/>
    <property name='HasTrackList' type='b' access='read'/>
    <property name='Identity' type='s' access='read'/>
    <property name='DesktopEntry' type='s' access='read'/>
    <property name='SupportedUriSchemes' type='as' access='read'/>
    <property name='SupportedMimeTypes' type='as' access='read'/>
  </interface>
  <interface name='org.mpris.MediaPlayer2.Player'>
    <method name='Next'/>
    <method name='Previous'/>
    <method name='Pause'/>
    <method name='PlayPause'/>
    <method name='Stop'/>
    <method name='Play'/>
    <method name='Seek'>
      <arg direction='in' name='Offset' type='x'/>
    </method>
    <method name='SetPosition'>
      <arg direction='in' name='TrackId' type='o'/>
      <arg direction='in' name='Position' type='x'/>
    </method>
    <method name='OpenUri'>
      <arg direction='in' name='Uri' type='s'/>
    </method>
    <signal name='Seeked'>
      <arg name='Position' type='x'/>
    </signal>
    <property name='PlaybackStatus' type='s' access='read'/>
    <property name='Rate' type='d' access='readwrite'/>
    <property name='Metadata' type='a{sv}' access='read'/>
    <property name='Volume' type='d' access='readwrite'/>
    <property name='Position' type='x' access='read'/>
    <property name='MinimumRate' type='d' access='read'/>
    <property name='MaximumRate' type='d' access='read'/>
    <property name='CanGoNext' type='b' access='read'/>
    <property name='CanGoPrevious' type='b' access='read'/>
    <property name='CanPlay' type='b' access='read'/>
    <property name='CanPause' type='b' access='read'/>
    <property name='CanSeek' type='b' access='read'/>
    <property name='CanControl' type='b' access='read'/>
  </interface>
</node>
)XML";

const char kReserveIntrospectionXml[] = R"XML(
<node>
  <interface name='org.freedesktop.ReserveDevice1'>
    <method name='RequestRelease'>
      <arg direction='in' name='priority' type='i'/>
      <arg direction='out' name='result' type='b'/>
    </method>
    <property name='Priority' type='i' access='read'/>
    <property name='ApplicationName' type='s' access='read'/>
    <property name='ApplicationDeviceName' type='s' access='read'/>
  </interface>
</node>
)XML";

}  // namespace

LinuxDesktopBridge::LinuxDesktopBridge(GtkApplication* app,
                                       FlMethodChannel* channel)
    : app_(app), channel_(channel) {}

LinuxDesktopBridge::~LinuxDesktopBridge() { Shutdown(); }

void LinuxDesktopBridge::Init() {
  if (bus_ != nullptr) return;
  g_autoptr(GError) err = nullptr;
  bus_ = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, &err);
  if (bus_ == nullptr) {
    g_warning("[linux bridge] session D-Bus unavailable: %s",
              err ? err->message : "unknown");
    return;
  }
  RegisterMpris();
}

void LinuxDesktopBridge::Shutdown() {
  ReleaseAudioDevice(/*wait_reclaim=*/false);
  UnregisterMpris();
  g_clear_object(&bus_);
  channel_ = nullptr;
}

bool LinuxDesktopBridge::HasOwnAlsaCardFds(int card_index) {
  if (card_index < 0) return false;
  const std::string pcm_prefix =
      "/dev/snd/pcmC" + std::to_string(card_index) + "D";
  const std::string ctl_path =
      "/dev/snd/controlC" + std::to_string(card_index);
  DIR* dir = opendir("/proc/self/fd");
  if (dir == nullptr) return false;
  bool found = false;
  while (struct dirent* ent = readdir(dir)) {
    if (ent->d_name[0] == '.') continue;
    std::string link_path = std::string("/proc/self/fd/") + ent->d_name;
    char target[256];
    const ssize_t n = readlink(link_path.c_str(), target, sizeof(target) - 1);
    if (n <= 0) continue;
    target[n] = '\0';
    if (std::strncmp(target, pcm_prefix.c_str(), pcm_prefix.size()) == 0 ||
        std::strcmp(target, ctl_path.c_str()) == 0) {
      found = true;
      break;
    }
  }
  closedir(dir);
  return found;
}

bool LinuxDesktopBridge::WaitAlsaCardClosed(int card_index,
                                            int timeout_ms,
                                            bool check_self_fds) {
  const std::string card_dir =
      "/proc/asound/card" + std::to_string(card_index);
  const int64_t deadline = g_get_monotonic_time() + timeout_ms * 1000LL;
  while (true) {
    bool any_open = check_self_fds && HasOwnAlsaCardFds(card_index);
    if (!any_open) {
      DIR* dir = opendir(card_dir.c_str());
      if (dir != nullptr) {
        while (struct dirent* ent = readdir(dir)) {
          if (std::strncmp(ent->d_name, "pcm", 3) != 0) continue;
          const std::string pcm_dir = card_dir + "/" + ent->d_name;
          DIR* sdir = opendir(pcm_dir.c_str());
          if (sdir == nullptr) continue;
          while (struct dirent* sent = readdir(sdir)) {
            if (std::strncmp(sent->d_name, "sub", 3) != 0) continue;
            const std::string hw_path =
                pcm_dir + "/" + sent->d_name + "/hw_params";
            std::ifstream ifs(hw_path);
            if (!ifs.is_open()) continue;
            std::string first_line;
            std::getline(ifs, first_line);
            if (!first_line.empty() && first_line != "closed") {
              any_open = true;
              break;
            }
          }
          closedir(sdir);
          if (any_open) break;
        }
        closedir(dir);
      }
    }
    if (!any_open) return true;
    if (g_get_monotonic_time() >= deadline) return false;
    g_usleep(20000);  // 20 ms
  }
}

bool LinuxDesktopBridge::WaitReserveReclaimed(const std::string& bus_name,
                                              int timeout_ms) {
  if (bus_ == nullptr || bus_name.empty()) return false;
  const gchar* my_unique = g_dbus_connection_get_unique_name(bus_);
  const int64_t deadline = g_get_monotonic_time() + timeout_ms * 1000LL;
  while (true) {
    g_autoptr(GError) err = nullptr;
    g_autoptr(GVariant) reply = g_dbus_connection_call_sync(
        bus_, "org.freedesktop.DBus", "/org/freedesktop/DBus",
        "org.freedesktop.DBus", "GetNameOwner",
        g_variant_new("(s)", bus_name.c_str()), G_VARIANT_TYPE("(s)"),
        G_DBUS_CALL_FLAGS_NONE, 200, nullptr, &err);
    if (reply != nullptr) {
      const gchar* owner = nullptr;
      g_variant_get(reply, "(&s)", &owner);
      if (owner != nullptr && owner[0] != '\0' &&
          (my_unique == nullptr || std::strcmp(owner, my_unique) != 0)) {
        return true;
      }
    }
    if (g_get_monotonic_time() >= deadline) return false;
    g_usleep(25000);  // 25 ms
  }
}

bool LinuxDesktopBridge::ReserveAudioDevice(int card_index) {
  if (card_index < 0) return false;
  if (reserved_card_ == card_index && !reserve_bus_name_.empty()) {
    WaitAlsaCardClosed(card_index, 500, /*check_self_fds=*/false);
    return true;
  }

  ReleaseAudioDevice(/*wait_reclaim=*/true);

  if (bus_ == nullptr) {
    g_autoptr(GError) err = nullptr;
    bus_ = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, &err);
    if (bus_ == nullptr) {
      return false;
    }
  }

  const std::string bus_name =
      "org.freedesktop.ReserveDevice1.Audio" + std::to_string(card_index);
  const std::string obj_path =
      "/org/freedesktop/ReserveDevice1/Audio" + std::to_string(card_index);

  // 1. 先向当前持有者（通常是 WirePlumber，priority=-20）请求释放设备
  {
    g_autoptr(GError) err = nullptr;
    g_autoptr(GVariant) reply = g_dbus_connection_call_sync(
        bus_, bus_name.c_str(), obj_path.c_str(),
        "org.freedesktop.ReserveDevice1", "RequestRelease",
        g_variant_new("(i)", kReservePriority), G_VARIANT_TYPE("(b)"),
        G_DBUS_CALL_FLAGS_NONE, 1000, nullptr, &err);
    if (reply != nullptr) {
      gboolean released = FALSE;
      g_variant_get(reply, "(b)", &released);
      if (!released) {
        g_warning("[linux reserve] holder refused to release %s",
                  bus_name.c_str());
        return false;
      }
    }
    // 若当前无持有者（NameHasNoOwner），继续直接注册并抢占名称
  }

  // 2. 注册我方的 ReserveDevice1 对象，供其他高优先级音频服务查询
  g_autoptr(GError) parse_err = nullptr;
  g_autoptr(GDBusNodeInfo) node_info =
      g_dbus_node_info_new_for_xml(kReserveIntrospectionXml, &parse_err);
  if (node_info != nullptr && node_info->interfaces != nullptr &&
      node_info->interfaces[0] != nullptr) {
    static const GDBusInterfaceVTable kReserveVTable = {
        HandleReserveMethodCall,
        HandleReserveGetProperty,
        nullptr,
    };
    g_autoptr(GError) reg_err = nullptr;
    reserve_reg_id_ = g_dbus_connection_register_object(
        bus_, obj_path.c_str(), node_info->interfaces[0], &kReserveVTable, this,
        nullptr, &reg_err);
  }

  // 3. 同步申请成为该 ReserveDevice1 名称的拥有者（REPLACE_EXISTING | ALLOW_REPLACEMENT）
  {
    // DBUS_NAME_FLAG_ALLOW_REPLACEMENT = 0x1, DBUS_NAME_FLAG_REPLACE_EXISTING = 0x2,
    // DBUS_NAME_FLAG_DO_NOT_QUEUE = 0x4
    constexpr guint32 kFlags = 0x1 | 0x2 | 0x4;
    g_autoptr(GError) err = nullptr;
    g_autoptr(GVariant) reply = g_dbus_connection_call_sync(
        bus_, "org.freedesktop.DBus", "/org/freedesktop/DBus",
        "org.freedesktop.DBus", "RequestName",
        g_variant_new("(su)", bus_name.c_str(), kFlags), G_VARIANT_TYPE("(u)"),
        G_DBUS_CALL_FLAGS_NONE, 1000, nullptr, &err);
    if (reply != nullptr) {
      guint32 code = 0;
      g_variant_get(reply, "(u)", &code);
      // 1 = PRIMARY_OWNER, 4 = ALREADY_OWNER
      if (code == 1 || code == 4) {
        reserved_card_ = card_index;
        reserve_bus_name_ = bus_name;
      }
    }
  }

  if (reserved_card_ != card_index) {
    if (reserve_reg_id_ != 0) {
      g_dbus_connection_unregister_object(bus_, reserve_reg_id_);
      reserve_reg_id_ = 0;
    }
    return false;
  }

  // 4. 等待 WirePlumber / PipeWire 彻底关闭内核 ALSA PCM 句柄并留出缓冲余量
  WaitAlsaCardClosed(card_index, 800, /*check_self_fds=*/false);
  g_usleep(25000);
  return true;
}

void LinuxDesktopBridge::ReleaseAudioDevice(bool wait_reclaim) {
  const int card = reserved_card_;
  const std::string bus_name = reserve_bus_name_;

  // 必须先确保本进程与内核侧 ALSA PCM/control 句柄全部关闭再释放 ReserveDevice1，
  // 否则 WirePlumber 立即探活遇到 EBUSY 会将声卡 Profile 永久置为 off（导致其他应用无声）。
  if (card >= 0) {
    WaitAlsaCardClosed(card, 1200, /*check_self_fds=*/true);
    g_usleep(40000);  // 40 ms 内核 ALSA 设备句柄回收余量
  }

  if (bus_ != nullptr) {
    if (!bus_name.empty()) {
      g_autoptr(GError) err = nullptr;
      g_autoptr(GVariant) reply = g_dbus_connection_call_sync(
          bus_, "org.freedesktop.DBus", "/org/freedesktop/DBus",
          "org.freedesktop.DBus", "ReleaseName",
          g_variant_new("(s)", bus_name.c_str()), G_VARIANT_TYPE("(u)"),
          G_DBUS_CALL_FLAGS_NONE, 500, nullptr, &err);
    }
    if (reserve_reg_id_ != 0) {
      g_dbus_connection_unregister_object(bus_, reserve_reg_id_);
      reserve_reg_id_ = 0;
    }
  }
  reserve_bus_name_.clear();
  reserved_card_ = -1;

  // 等待 WirePlumber / PulseAudio 重新认领 ReserveDevice1 并完成 Sink 恢复，
  // 避免随后 BASS_Init(-1) 抢跑连到错误 Sink 或 Dummy Output。
  if (wait_reclaim && !bus_name.empty()) {
    if (WaitReserveReclaimed(bus_name, 1000)) {
      g_usleep(220000);  // 220 ms 等待 WirePlumber 恢复默认 Sink 与音量
    }
  }
}

void LinuxDesktopBridge::HandleReserveMethodCall(
    GDBusConnection* /*conn*/, const gchar* /*sender*/,
    const gchar* /*object_path*/, const gchar* /*interface_name*/,
    const gchar* method_name, GVariant* parameters,
    GDBusMethodInvocation* invocation, gpointer /*user_data*/) {
  if (std::strcmp(method_name, "RequestRelease") == 0) {
    gint32 priority = 0;
    g_variant_get(parameters, "(i)", &priority);
    const gboolean allow = (priority > kReservePriority) ? TRUE : FALSE;
    g_dbus_method_invocation_return_value(invocation,
                                          g_variant_new("(b)", allow));
    return;
  }
  g_dbus_method_invocation_return_error(invocation, G_DBUS_ERROR,
                                        G_DBUS_ERROR_UNKNOWN_METHOD,
                                        "Unknown method %s", method_name);
}

GVariant* LinuxDesktopBridge::HandleReserveGetProperty(
    GDBusConnection* /*conn*/, const gchar* /*sender*/,
    const gchar* /*object_path*/, const gchar* /*interface_name*/,
    const gchar* property_name, GError** /*error*/, gpointer user_data) {
  auto* self = static_cast<LinuxDesktopBridge*>(user_data);
  if (std::strcmp(property_name, "Priority") == 0) {
    return g_variant_new_int32(kReservePriority);
  }
  if (std::strcmp(property_name, "ApplicationName") == 0) {
    return g_variant_new_string("Coriander Player");
  }
  if (std::strcmp(property_name, "ApplicationDeviceName") == 0) {
    const std::string dev =
        "hw:" + std::to_string(std::max(0, self->reserved_card_)) + ",0";
    return g_variant_new_string(dev.c_str());
  }
  return nullptr;
}

void LinuxDesktopBridge::RegisterMpris() {
  if (bus_ == nullptr || mpris_root_reg_id_ != 0) return;
  g_autoptr(GError) parse_err = nullptr;
  g_autoptr(GDBusNodeInfo) node_info =
      g_dbus_node_info_new_for_xml(kMprisIntrospectionXml, &parse_err);
  if (node_info == nullptr || node_info->interfaces == nullptr ||
      node_info->interfaces[0] == nullptr ||
      node_info->interfaces[1] == nullptr) {
    g_warning("[mpris2] failed to parse introspection XML: %s",
              parse_err ? parse_err->message : "unknown");
    return;
  }

  static const GDBusInterfaceVTable kRootVTable = {
      HandleMprisRootMethodCall,
      HandleMprisRootGetProperty,
      nullptr,
  };
  static const GDBusInterfaceVTable kPlayerVTable = {
      HandleMprisPlayerMethodCall,
      HandleMprisPlayerGetProperty,
      HandleMprisPlayerSetProperty,
  };

  g_autoptr(GError) err1 = nullptr;
  mpris_root_reg_id_ = g_dbus_connection_register_object(
      bus_, kMprisObjectPath, node_info->interfaces[0], &kRootVTable, this,
      nullptr, &err1);

  g_autoptr(GError) err2 = nullptr;
  mpris_player_reg_id_ = g_dbus_connection_register_object(
      bus_, kMprisObjectPath, node_info->interfaces[1], &kPlayerVTable, this,
      nullptr, &err2);

  g_autoptr(GError) name_err = nullptr;
  g_autoptr(GVariant) reply = g_dbus_connection_call_sync(
      bus_, "org.freedesktop.DBus", "/org/freedesktop/DBus",
      "org.freedesktop.DBus", "RequestName",
      g_variant_new("(su)", kMprisBusName, static_cast<guint32>(0x4)),
      G_VARIANT_TYPE("(u)"), G_DBUS_CALL_FLAGS_NONE, 1000, nullptr, &name_err);
  if (reply != nullptr) {
    guint32 code = 0;
    g_variant_get(reply, "(u)", &code);
    mpris_name_owned_ = (code == 1 || code == 4);
  }
}

void LinuxDesktopBridge::UnregisterMpris() {
  if (bus_ != nullptr) {
    if (mpris_name_owned_) {
      g_autoptr(GError) err = nullptr;
      g_autoptr(GVariant) reply = g_dbus_connection_call_sync(
          bus_, "org.freedesktop.DBus", "/org/freedesktop/DBus",
          "org.freedesktop.DBus", "ReleaseName",
          g_variant_new("(s)", kMprisBusName), G_VARIANT_TYPE("(u)"),
          G_DBUS_CALL_FLAGS_NONE, 500, nullptr, &err);
      mpris_name_owned_ = false;
    }
    if (mpris_player_reg_id_ != 0) {
      g_dbus_connection_unregister_object(bus_, mpris_player_reg_id_);
      mpris_player_reg_id_ = 0;
    }
    if (mpris_root_reg_id_ != 0) {
      g_dbus_connection_unregister_object(bus_, mpris_root_reg_id_);
      mpris_root_reg_id_ = 0;
    }
  }
}

int64_t LinuxDesktopBridge::CurrentPositionUs() const {
  int64_t pos = position_us_;
  if (playback_status_ == "Playing" && position_anchor_us_ > 0) {
    const int64_t elapsed = g_get_monotonic_time() - position_anchor_us_;
    if (elapsed > 0) pos += elapsed;
  }
  if (duration_us_ > 0 && pos > duration_us_) pos = duration_us_;
  return std::max<int64_t>(0, pos);
}

GVariant* LinuxDesktopBridge::BuildMetadataVariant() const {
  GVariantBuilder b;
  g_variant_builder_init(&b, G_VARIANT_TYPE("a{sv}"));

  if (!title_.empty() || duration_us_ > 0) {
    const std::string track_id =
        "/com/mangtianya/coriander_player/track/" + std::to_string(track_seq_);
    g_variant_builder_add(&b, "{sv}", "mpris:trackid",
                          g_variant_new_object_path(track_id.c_str()));
    if (duration_us_ > 0) {
      g_variant_builder_add(&b, "{sv}", "mpris:length",
                            g_variant_new_int64(duration_us_));
    }
    if (!title_.empty()) {
      g_variant_builder_add(&b, "{sv}", "xesam:title",
                            g_variant_new_string(title_.c_str()));
    }
    if (!artist_.empty()) {
      GVariantBuilder ab;
      g_variant_builder_init(&ab, G_VARIANT_TYPE("as"));
      g_variant_builder_add(&ab, "s", artist_.c_str());
      g_variant_builder_add(&b, "{sv}", "xesam:artist",
                            g_variant_builder_end(&ab));
    }
    if (!album_.empty()) {
      g_variant_builder_add(&b, "{sv}", "xesam:album",
                            g_variant_new_string(album_.c_str()));
    }
    if (!art_url_.empty()) {
      g_variant_builder_add(&b, "{sv}", "mpris:artUrl",
                            g_variant_new_string(art_url_.c_str()));
    }
  }
  return g_variant_builder_end(&b);
}

void LinuxDesktopBridge::EmitMprisPropertiesChanged(GVariant* changed_props) {
  if (bus_ == nullptr || mpris_player_reg_id_ == 0) {
    if (changed_props != nullptr) g_variant_unref(changed_props);
    return;
  }
  GVariantBuilder invalidated;
  g_variant_builder_init(&invalidated, G_VARIANT_TYPE("as"));
  g_autoptr(GError) err = nullptr;
  g_dbus_connection_emit_signal(
      bus_, nullptr, kMprisObjectPath, "org.freedesktop.DBus.Properties",
      "PropertiesChanged",
      g_variant_new("(s@a{sv}as)", "org.mpris.MediaPlayer2.Player",
                    changed_props, &invalidated),
      &err);
}

void LinuxDesktopBridge::EmitMprisSeeked(int64_t position_us) {
  if (bus_ == nullptr || mpris_player_reg_id_ == 0) return;
  g_autoptr(GError) err = nullptr;
  g_dbus_connection_emit_signal(
      bus_, nullptr, kMprisObjectPath, "org.mpris.MediaPlayer2.Player",
      "Seeked", g_variant_new("(x)", position_us), &err);
}

void LinuxDesktopBridge::UpdateMediaMetadata(const std::string& title,
                                             const std::string& artist,
                                             const std::string& album,
                                             int64_t duration_ms,
                                             const std::string& art_url) {
  ++track_seq_;
  title_ = title;
  artist_ = artist;
  album_ = album;
  duration_us_ = std::max<int64_t>(0, duration_ms) * 1000LL;
  art_url_ = art_url;

  GVariantBuilder changed;
  g_variant_builder_init(&changed, G_VARIANT_TYPE("a{sv}"));
  g_variant_builder_add(&changed, "{sv}", "Metadata", BuildMetadataVariant());
  EmitMprisPropertiesChanged(g_variant_builder_end(&changed));
}

void LinuxDesktopBridge::UpdateMediaState(const std::string& status,
                                          int64_t position_ms,
                                          int64_t duration_ms,
                                          double volume,
                                          bool seeked) {
  const bool status_changed = (status != playback_status_);
  const bool vol_changed = (std::abs(volume - volume_) > 0.005);
  const int64_t new_dur_us = std::max<int64_t>(0, duration_ms) * 1000LL;
  const bool dur_changed = (new_dur_us > 0 && new_dur_us != duration_us_);

  playback_status_ = status;
  position_us_ = std::max<int64_t>(0, position_ms) * 1000LL;
  position_anchor_us_ = g_get_monotonic_time();
  volume_ = std::clamp(volume, 0.0, 1.0);
  if (dur_changed) {
    duration_us_ = new_dur_us;
  }

  if (status_changed || vol_changed || dur_changed) {
    GVariantBuilder changed;
    g_variant_builder_init(&changed, G_VARIANT_TYPE("a{sv}"));
    if (status_changed) {
      g_variant_builder_add(&changed, "{sv}", "PlaybackStatus",
                            g_variant_new_string(playback_status_.c_str()));
    }
    if (vol_changed) {
      g_variant_builder_add(&changed, "{sv}", "Volume",
                            g_variant_new_double(volume_));
    }
    if (dur_changed) {
      g_variant_builder_add(&changed, "{sv}", "Metadata",
                            BuildMetadataVariant());
    }
    EmitMprisPropertiesChanged(g_variant_builder_end(&changed));
  }
  if (seeked) {
    EmitMprisSeeked(position_us_);
  }
}

void LinuxDesktopBridge::DispatchMediaAction(const char* action,
                                             const char* extra_key,
                                             FlValue* extra_val) {
  if (channel_ == nullptr) {
    if (extra_val != nullptr) fl_value_unref(extra_val);
    return;
  }
  g_autoptr(FlValue) args = fl_value_new_map();
  fl_value_set_string_take(args, "action", fl_value_new_string(action));
  if (extra_key != nullptr && extra_val != nullptr) {
    fl_value_set_string_take(args, extra_key, extra_val);
  }
  fl_method_channel_invoke_method(channel_, "mediaAction", args, nullptr,
                                  nullptr, nullptr);
}

void LinuxDesktopBridge::HandleMprisRootMethodCall(
    GDBusConnection* /*conn*/, const gchar* /*sender*/,
    const gchar* /*object_path*/, const gchar* /*interface_name*/,
    const gchar* method_name, GVariant* /*parameters*/,
    GDBusMethodInvocation* invocation, gpointer user_data) {
  auto* self = static_cast<LinuxDesktopBridge*>(user_data);
  if (std::strcmp(method_name, "Raise") == 0) {
    if (self->app_ != nullptr) {
      GList* wins = gtk_application_get_windows(self->app_);
      if (wins != nullptr) {
        gtk_window_present(GTK_WINDOW(wins->data));
      }
    }
    g_dbus_method_invocation_return_value(invocation, nullptr);
    return;
  }
  if (std::strcmp(method_name, "Quit") == 0) {
    self->DispatchMediaAction("quit");
    g_dbus_method_invocation_return_value(invocation, nullptr);
    return;
  }
  g_dbus_method_invocation_return_error(invocation, G_DBUS_ERROR,
                                        G_DBUS_ERROR_UNKNOWN_METHOD,
                                        "Unknown method %s", method_name);
}

GVariant* LinuxDesktopBridge::HandleMprisRootGetProperty(
    GDBusConnection* /*conn*/, const gchar* /*sender*/,
    const gchar* /*object_path*/, const gchar* /*interface_name*/,
    const gchar* property_name, GError** /*error*/, gpointer /*user_data*/) {
  if (std::strcmp(property_name, "CanQuit") == 0) {
    return g_variant_new_boolean(TRUE);
  }
  if (std::strcmp(property_name, "CanRaise") == 0) {
    return g_variant_new_boolean(TRUE);
  }
  if (std::strcmp(property_name, "Fullscreen") == 0 ||
      std::strcmp(property_name, "CanSetFullscreen") == 0 ||
      std::strcmp(property_name, "HasTrackList") == 0) {
    return g_variant_new_boolean(FALSE);
  }
  if (std::strcmp(property_name, "Identity") == 0) {
    return g_variant_new_string("Coriander Player");
  }
  if (std::strcmp(property_name, "DesktopEntry") == 0) {
    return g_variant_new_string(APPLICATION_ID);
  }
  if (std::strcmp(property_name, "SupportedUriSchemes") == 0) {
    const char* schemes[] = {"file", nullptr};
    return g_variant_new_strv(schemes, -1);
  }
  if (std::strcmp(property_name, "SupportedMimeTypes") == 0) {
    const char* mimes[] = {
        "audio/flac", "audio/mpeg", "audio/mp4",  "audio/aac",
        "audio/ogg",  "audio/opus", "audio/wav",  "audio/x-ape",
        "audio/x-wavpack", "audio/x-dsf", nullptr};
    return g_variant_new_strv(mimes, -1);
  }
  return nullptr;
}

void LinuxDesktopBridge::HandleMprisPlayerMethodCall(
    GDBusConnection* /*conn*/, const gchar* /*sender*/,
    const gchar* /*object_path*/, const gchar* /*interface_name*/,
    const gchar* method_name, GVariant* parameters,
    GDBusMethodInvocation* invocation, gpointer user_data) {
  auto* self = static_cast<LinuxDesktopBridge*>(user_data);
  if (std::strcmp(method_name, "Play") == 0) {
    self->DispatchMediaAction("play");
  } else if (std::strcmp(method_name, "Pause") == 0) {
    self->DispatchMediaAction("pause");
  } else if (std::strcmp(method_name, "PlayPause") == 0) {
    self->DispatchMediaAction("toggle");
  } else if (std::strcmp(method_name, "Stop") == 0) {
    self->DispatchMediaAction("stop");
  } else if (std::strcmp(method_name, "Next") == 0) {
    self->DispatchMediaAction("next");
  } else if (std::strcmp(method_name, "Previous") == 0) {
    self->DispatchMediaAction("prev");
  } else if (std::strcmp(method_name, "Seek") == 0) {
    gint64 offset_us = 0;
    g_variant_get(parameters, "(x)", &offset_us);
    const int64_t target_ms =
        std::max<int64_t>(0, (self->CurrentPositionUs() + offset_us) / 1000LL);
    self->DispatchMediaAction("seekTo", "position",
                              fl_value_new_int(target_ms));
  } else if (std::strcmp(method_name, "SetPosition") == 0) {
    const gchar* track_id = nullptr;
    gint64 pos_us = 0;
    g_variant_get(parameters, "(&ox)", &track_id, &pos_us);
    const int64_t target_ms = std::max<int64_t>(0, pos_us / 1000LL);
    self->DispatchMediaAction("seekTo", "position",
                              fl_value_new_int(target_ms));
  } else if (std::strcmp(method_name, "OpenUri") == 0) {
    // 暂不从外部打开任意 URI
  } else {
    g_dbus_method_invocation_return_error(invocation, G_DBUS_ERROR,
                                          G_DBUS_ERROR_UNKNOWN_METHOD,
                                          "Unknown method %s", method_name);
    return;
  }
  g_dbus_method_invocation_return_value(invocation, nullptr);
}

GVariant* LinuxDesktopBridge::HandleMprisPlayerGetProperty(
    GDBusConnection* /*conn*/, const gchar* /*sender*/,
    const gchar* /*object_path*/, const gchar* /*interface_name*/,
    const gchar* property_name, GError** /*error*/, gpointer user_data) {
  auto* self = static_cast<LinuxDesktopBridge*>(user_data);
  if (std::strcmp(property_name, "PlaybackStatus") == 0) {
    return g_variant_new_string(self->playback_status_.c_str());
  }
  if (std::strcmp(property_name, "Rate") == 0 ||
      std::strcmp(property_name, "MinimumRate") == 0 ||
      std::strcmp(property_name, "MaximumRate") == 0) {
    return g_variant_new_double(1.0);
  }
  if (std::strcmp(property_name, "Metadata") == 0) {
    return self->BuildMetadataVariant();
  }
  if (std::strcmp(property_name, "Volume") == 0) {
    return g_variant_new_double(self->volume_);
  }
  if (std::strcmp(property_name, "Position") == 0) {
    return g_variant_new_int64(self->CurrentPositionUs());
  }
  if (std::strcmp(property_name, "CanGoNext") == 0 ||
      std::strcmp(property_name, "CanGoPrevious") == 0 ||
      std::strcmp(property_name, "CanPlay") == 0 ||
      std::strcmp(property_name, "CanPause") == 0 ||
      std::strcmp(property_name, "CanSeek") == 0 ||
      std::strcmp(property_name, "CanControl") == 0) {
    return g_variant_new_boolean(TRUE);
  }
  return nullptr;
}

gboolean LinuxDesktopBridge::HandleMprisPlayerSetProperty(
    GDBusConnection* /*conn*/, const gchar* /*sender*/,
    const gchar* /*object_path*/, const gchar* /*interface_name*/,
    const gchar* property_name, GVariant* value, GError** /*error*/,
    gpointer user_data) {
  auto* self = static_cast<LinuxDesktopBridge*>(user_data);
  if (std::strcmp(property_name, "Volume") == 0) {
    const double vol = std::clamp(g_variant_get_double(value), 0.0, 1.0);
    self->volume_ = vol;
    self->DispatchMediaAction("setVolume", "fraction",
                              fl_value_new_float(vol));
    return TRUE;
  }
  return TRUE;
}
