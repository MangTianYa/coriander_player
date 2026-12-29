#include "my_application.h"

#include <flutter_linux/flutter_linux.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include <cstring>
#include <string>

#include "flutter/generated_plugin_registrant.h"
#include "linux_desktop_bridge.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  FlMethodChannel* platform_channel;
  LinuxDesktopBridge* desktop_bridge;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

namespace {

// 在可执行文件同级 data/ 目录查找已打包的应用图标。
void ApplyWindowIcon(GtkWindow* window) {
  g_autofree gchar* exe_path = g_file_read_link("/proc/self/exe", nullptr);
  if (exe_path == nullptr) return;
  g_autofree gchar* exe_dir = g_path_get_dirname(exe_path);
  g_autofree gchar* icon_path =
      g_build_filename(exe_dir, "data", "coriander_player.png", nullptr);
  if (g_file_test(icon_path, G_FILE_TEST_EXISTS)) {
    GError* err = nullptr;
    gtk_window_set_icon_from_file(window, icon_path, &err);
    if (err != nullptr) {
      g_error_free(err);
    }
  }
}

struct FileDialogContext {
  FlMethodCall* method_call;
  GtkFileChooserNative* native;
};

void OnFileDialogResponse(GtkNativeDialog* dialog, gint response_id,
                          gpointer user_data) {
  auto* ctx = static_cast<FileDialogContext*>(user_data);
  g_autoptr(FlMethodResponse) response = nullptr;

  if (response_id == GTK_RESPONSE_ACCEPT) {
    g_autofree gchar* filename =
        gtk_file_chooser_get_filename(GTK_FILE_CHOOSER(dialog));
    if (filename != nullptr && filename[0] != '\0') {
      g_autoptr(FlValue) result = fl_value_new_string(filename);
      response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
    } else {
      response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
    }
  } else {
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  }

  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond(ctx->method_call, response, &error)) {
    g_warning("Failed to respond to platform file dialog call: %s",
              error ? error->message : "unknown");
  }

  g_object_unref(ctx->native);
  g_object_unref(ctx->method_call);
  delete ctx;
}

void ShowFileChooser(GtkWindow* parent, FlMethodCall* method_call,
                     bool pick_folder) {
  const char* title = pick_folder ? "选择文件夹" : "选择背景图片";
  const GtkFileChooserAction action = pick_folder
                                          ? GTK_FILE_CHOOSER_ACTION_SELECT_FOLDER
                                          : GTK_FILE_CHOOSER_ACTION_OPEN;
  GtkFileChooserNative* native = gtk_file_chooser_native_new(
      title, parent, action, "确定", "取消");

  if (!pick_folder) {
    GtkFileFilter* img_filter = gtk_file_filter_new();
    gtk_file_filter_set_name(
        img_filter, "图片文件 (*.jpg, *.jpeg, *.png, *.bmp, *.webp, *.gif)");
    gtk_file_filter_add_pattern(img_filter, "*.jpg");
    gtk_file_filter_add_pattern(img_filter, "*.jpeg");
    gtk_file_filter_add_pattern(img_filter, "*.png");
    gtk_file_filter_add_pattern(img_filter, "*.bmp");
    gtk_file_filter_add_pattern(img_filter, "*.webp");
    gtk_file_filter_add_pattern(img_filter, "*.gif");
    gtk_file_filter_add_pattern(img_filter, "*.JPG");
    gtk_file_filter_add_pattern(img_filter, "*.JPEG");
    gtk_file_filter_add_pattern(img_filter, "*.PNG");
    gtk_file_filter_add_pattern(img_filter, "*.WEBP");
    gtk_file_chooser_add_filter(GTK_FILE_CHOOSER(native), img_filter);

    GtkFileFilter* all_filter = gtk_file_filter_new();
    gtk_file_filter_set_name(all_filter, "所有文件 (*)");
    gtk_file_filter_add_pattern(all_filter, "*");
    gtk_file_chooser_add_filter(GTK_FILE_CHOOSER(native), all_filter);
  }

  auto* ctx = new FileDialogContext{
      FL_METHOD_CALL(g_object_ref(method_call)),
      native,
  };
  g_signal_connect(native, "response", G_CALLBACK(OnFileDialogResponse), ctx);
  gtk_native_dialog_show(GTK_NATIVE_DIALOG(native));
}

void RespondBool(FlMethodCall* method_call, gboolean value) {
  g_autoptr(FlValue) res = fl_value_new_bool(value);
  g_autoptr(FlMethodResponse) resp =
      FL_METHOD_RESPONSE(fl_method_success_response_new(res));
  g_autoptr(GError) resp_err = nullptr;
  if (!fl_method_call_respond(method_call, resp, &resp_err)) {
    g_warning("Failed to respond to platform call: %s",
              resp_err ? resp_err->message : "unknown");
  }
}

void RespondNull(FlMethodCall* method_call) {
  g_autoptr(FlMethodResponse) resp =
      FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  g_autoptr(GError) resp_err = nullptr;
  if (!fl_method_call_respond(method_call, resp, &resp_err)) {
    g_warning("Failed to respond to platform call: %s",
              resp_err ? resp_err->message : "unknown");
  }
}

std::string LookupStringArg(FlValue* map, const char* key) {
  if (map == nullptr || fl_value_get_type(map) != FL_VALUE_TYPE_MAP) return "";
  FlValue* v = fl_value_lookup_string(map, key);
  if (v != nullptr && fl_value_get_type(v) == FL_VALUE_TYPE_STRING) {
    const gchar* s = fl_value_get_string(v);
    return s != nullptr ? std::string(s) : "";
  }
  return "";
}

int64_t LookupIntArg(FlValue* map, const char* key, int64_t fallback = 0) {
  if (map == nullptr || fl_value_get_type(map) != FL_VALUE_TYPE_MAP) {
    return fallback;
  }
  FlValue* v = fl_value_lookup_string(map, key);
  if (v == nullptr) return fallback;
  if (fl_value_get_type(v) == FL_VALUE_TYPE_INT) {
    return fl_value_get_int(v);
  }
  if (fl_value_get_type(v) == FL_VALUE_TYPE_FLOAT) {
    return static_cast<int64_t>(fl_value_get_float(v));
  }
  return fallback;
}

double LookupDoubleArg(FlValue* map, const char* key, double fallback = 0.0) {
  if (map == nullptr || fl_value_get_type(map) != FL_VALUE_TYPE_MAP) {
    return fallback;
  }
  FlValue* v = fl_value_lookup_string(map, key);
  if (v == nullptr) return fallback;
  if (fl_value_get_type(v) == FL_VALUE_TYPE_FLOAT) {
    return fl_value_get_float(v);
  }
  if (fl_value_get_type(v) == FL_VALUE_TYPE_INT) {
    return static_cast<double>(fl_value_get_int(v));
  }
  return fallback;
}

bool LookupBoolArg(FlValue* map, const char* key, bool fallback = false) {
  if (map == nullptr || fl_value_get_type(map) != FL_VALUE_TYPE_MAP) {
    return fallback;
  }
  FlValue* v = fl_value_lookup_string(map, key);
  if (v != nullptr && fl_value_get_type(v) == FL_VALUE_TYPE_BOOL) {
    return fl_value_get_bool(v) != FALSE;
  }
  return fallback;
}

gboolean DeferredQuitApplication(gpointer user_data) {
  auto* app = MY_APPLICATION(user_data);
  if (app->desktop_bridge != nullptr) {
    app->desktop_bridge->Shutdown();
  }
  g_application_quit(G_APPLICATION(app));
  g_object_unref(app);
  return G_SOURCE_REMOVE;
}

void HandlePlatformMethodCall(FlMethodChannel* channel,
                              FlMethodCall* method_call, gpointer user_data) {
  auto* app = MY_APPLICATION(user_data);
  GtkWindow* window = gtk_application_get_active_window(GTK_APPLICATION(app));
  const gchar* method = fl_method_call_get_name(method_call);

  if (std::strcmp(method, "pickFolder") == 0) {
    ShowFileChooser(window, method_call, true);
    return;
  }
  if (std::strcmp(method, "pickImage") == 0) {
    ShowFileChooser(window, method_call, false);
    return;
  }
  if (std::strcmp(method, "openUrl") == 0) {
    FlValue* args = fl_method_call_get_args(method_call);
    const std::string uri = LookupStringArg(args, "uri");
    if (!uri.empty()) {
      g_autoptr(GError) err = nullptr;
      const gboolean ok = gtk_show_uri_on_window(
          window, uri.c_str(), GDK_CURRENT_TIME, &err);
      RespondBool(method_call, ok);
      return;
    }
    RespondBool(method_call, FALSE);
    return;
  }
  if (std::strcmp(method, "reserveAudioDevice") == 0) {
    FlValue* args = fl_method_call_get_args(method_call);
    const int card_index =
        static_cast<int>(LookupIntArg(args, "cardIndex", -1));
    const gboolean ok =
        (app->desktop_bridge != nullptr &&
         app->desktop_bridge->ReserveAudioDevice(card_index))
            ? TRUE
            : FALSE;
    RespondBool(method_call, ok);
    return;
  }
  if (std::strcmp(method, "releaseAudioDevice") == 0) {
    if (app->desktop_bridge != nullptr) {
      app->desktop_bridge->ReleaseAudioDevice();
    }
    RespondBool(method_call, TRUE);
    return;
  }
  if (std::strcmp(method, "updateMediaMetadata") == 0) {
    FlValue* args = fl_method_call_get_args(method_call);
    if (app->desktop_bridge != nullptr) {
      app->desktop_bridge->UpdateMediaMetadata(
          LookupStringArg(args, "title"),
          LookupStringArg(args, "artist"),
          LookupStringArg(args, "album"),
          LookupIntArg(args, "durationMs", 0),
          LookupStringArg(args, "artUrl"));
    }
    RespondNull(method_call);
    return;
  }
  if (std::strcmp(method, "updateMediaState") == 0) {
    FlValue* args = fl_method_call_get_args(method_call);
    if (app->desktop_bridge != nullptr) {
      app->desktop_bridge->UpdateMediaState(
          LookupStringArg(args, "status"),
          LookupIntArg(args, "positionMs", 0),
          LookupIntArg(args, "durationMs", 0),
          LookupDoubleArg(args, "volume", 1.0),
          LookupBoolArg(args, "seeked", false));
    }
    RespondNull(method_call);
    return;
  }
  if (std::strcmp(method, "quitApplication") == 0) {
    RespondNull(method_call);
    g_idle_add(DeferredQuitApplication, g_object_ref(app));
    return;
  }

  g_autoptr(FlMethodResponse) resp =
      FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  g_autoptr(GError) resp_err = nullptr;
  if (!fl_method_call_respond(method_call, resp, &resp_err)) {
    g_warning("Failed to respond to platform call: %s",
              resp_err ? resp_err->message : "unknown");
  }
}

}  // namespace

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);

  // 单实例：已有窗口时直接唤醒置前
  GList* windows = gtk_application_get_windows(GTK_APPLICATION(application));
  if (windows != nullptr) {
    gtk_window_present(GTK_WINDOW(windows->data));
    return;
  }

  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));

  // 默认直接以无边框自绘标题栏创建窗口（避免在 KDE Plasma Wayland 下首帧先绘制
  // GtkHeaderBar 再被 window_manager 隐藏导致的标题栏闪烁）；
  // 仅当用户显式设置 CORIANDER_NATIVE_TITLEBAR=1 时启用系统原生标题栏。
  const gchar* native_tb_env = g_getenv("CORIANDER_NATIVE_TITLEBAR");
  const gboolean use_native_titlebar =
      (native_tb_env != nullptr && std::strcmp(native_tb_env, "1") == 0);

  if (use_native_titlebar) {
    gboolean use_header_bar = TRUE;
#ifdef GDK_WINDOWING_X11
    GdkScreen* screen = gtk_window_get_screen(window);
    if (GDK_IS_X11_SCREEN(screen)) {
      const gchar* wm_name = gdk_x11_screen_get_window_manager_name(screen);
      if (wm_name != nullptr && std::strcmp(wm_name, "GNOME Shell") != 0) {
        use_header_bar = FALSE;
      }
    }
#endif
    if (use_header_bar) {
      GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
      gtk_widget_show(GTK_WIDGET(header_bar));
      gtk_header_bar_set_title(header_bar, "Coriander Player");
      gtk_header_bar_set_show_close_button(header_bar, TRUE);
      gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));
    } else {
      gtk_window_set_title(window, "Coriander Player");
    }
  } else {
    gtk_window_set_title(window, "Coriander Player");
    gtk_window_set_decorated(window, FALSE);
  }

  ApplyWindowIcon(window);
  gtk_window_set_default_size(window, 1280, 756);
  gtk_widget_show(GTK_WIDGET(window));

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  FlEngine* engine = fl_view_get_engine(view);
  FlBinaryMessenger* messenger = fl_engine_get_binary_messenger(engine);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->platform_channel = fl_method_channel_new(
      messenger, "coriander_player/platform", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(
      self->platform_channel, HandlePlatformMethodCall, self, nullptr);

  delete self->desktop_bridge;
  self->desktop_bridge =
      new LinuxDesktopBridge(GTK_APPLICATION(self), self->platform_channel);
  self->desktop_bridge->Init();

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    g_warning("Failed to register: %s", error->message);
    *exit_status = 1;
    return TRUE;
  }

  g_application_activate(application);
  *exit_status = 0;

  return TRUE;
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  if (self->desktop_bridge != nullptr) {
    self->desktop_bridge->Shutdown();
    delete self->desktop_bridge;
    self->desktop_bridge = nullptr;
  }
  if (self->platform_channel != nullptr) {
    fl_method_channel_set_method_call_handler(
        self->platform_channel, nullptr, nullptr, nullptr);
  }
  g_clear_object(&self->platform_channel);
  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  if (self->desktop_bridge != nullptr) {
    self->desktop_bridge->Shutdown();
    delete self->desktop_bridge;
    self->desktop_bridge = nullptr;
  }
  g_clear_object(&self->platform_channel);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line =
      my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {}

MyApplication* my_application_new() {
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop menus to identify this application.
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(
      my_application_get_type(), "application-id", APPLICATION_ID, "flags",
#if GLIB_CHECK_VERSION(2, 74, 0)
      G_APPLICATION_DEFAULT_FLAGS,
#else
      G_APPLICATION_FLAGS_NONE,
#endif
      nullptr));
}
