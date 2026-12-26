#include "flutter_window.h"

#include <flutter/standard_method_codec.h>
#include <shobjidl.h>
#include <wrl/client.h>

#include <optional>
#include <string>

#include "flutter/generated_plugin_registrant.h"

namespace {

std::string WideToUtf8(const std::wstring& wide) {
  if (wide.empty()) return "";
  int size = ::WideCharToMultiByte(CP_UTF8, 0, wide.c_str(),
                                   static_cast<int>(wide.size()), nullptr, 0,
                                   nullptr, nullptr);
  if (size <= 0) return "";
  std::string out(static_cast<size_t>(size), '\0');
  ::WideCharToMultiByte(CP_UTF8, 0, wide.c_str(),
                        static_cast<int>(wide.size()), out.data(), size,
                        nullptr, nullptr);
  return out;
}

// 在主 Win32 STA UI 线程直接打开系统原生文件/文件夹选择对话框，
// 避免 Dart 侧因 BASS/WinRT 初始化 MTA COM 导致 filepicker_windows 抛出
// RPC_E_CHANGED_MODE，同时绑定主窗口 HWND 确保对话框始终显示在最前。
std::optional<std::string> ShowNativeOpenDialog(HWND owner, bool pick_folder) {
  Microsoft::WRL::ComPtr<IFileOpenDialog> dialog;
  HRESULT hr = ::CoCreateInstance(CLSID_FileOpenDialog, nullptr,
                                  CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&dialog));
  if (FAILED(hr) || !dialog) return std::nullopt;

  DWORD options = 0;
  if (SUCCEEDED(dialog->GetOptions(&options))) {
    options |= FOS_FORCEFILESYSTEM | FOS_PATHMUSTEXIST;
    if (pick_folder) {
      options |= FOS_PICKFOLDERS;
    } else {
      options |= FOS_FILEMUSTEXIST;
    }
    dialog->SetOptions(options);
  }

  if (pick_folder) {
    // "选择文件夹"
    dialog->SetTitle(L"\u9009\u62e9\u6587\u4ef6\u5939");
  } else {
    // "选择背景图片"
    dialog->SetTitle(L"\u9009\u62e9\u80cc\u666f\u56fe\u7247");
    static constexpr COMDLG_FILTERSPEC kImageFilters[] = {
        // "图片文件 (*.jpg;*.jpeg;*.png;*.bmp;*.webp;*.gif)"
        {L"\u56fe\u7247\u6587\u4ef6 (*.jpg;*.jpeg;*.png;*.bmp;*.webp;*.gif)",
         L"*.jpg;*.jpeg;*.png;*.bmp;*.webp;*.gif"},
        // "所有文件 (*.*)"
        {L"\u6240\u6709\u6587\u4ef6 (*.*)", L"*.*"},
    };
    dialog->SetFileTypes(static_cast<UINT>(std::size(kImageFilters)),
                         kImageFilters);
    dialog->SetFileTypeIndex(1);
  }

  hr = dialog->Show(owner);
  if (FAILED(hr)) return std::nullopt;

  Microsoft::WRL::ComPtr<IShellItem> item;
  hr = dialog->GetResult(&item);
  if (FAILED(hr) || !item) return std::nullopt;

  PWSTR psz_path = nullptr;
  hr = item->GetDisplayName(SIGDN_FILESYSPATH, &psz_path);
  if (FAILED(hr) || !psz_path) return std::nullopt;

  std::wstring wide_path(psz_path);
  ::CoTaskMemFree(psz_path);
  return WideToUtf8(wide_path);
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

void FlutterWindow::SetupPlatformChannel() {
  platform_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(),
          "coriander_player/platform",
          &flutter::StandardMethodCodec::GetInstance());
  platform_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() == "pickImage") {
          auto path = ShowNativeOpenDialog(GetHandle(), false);
          if (path.has_value()) {
            result->Success(flutter::EncodableValue(*path));
          } else {
            result->Success();
          }
        } else if (call.method_name() == "pickFolder") {
          auto path = ShowNativeOpenDialog(GetHandle(), true);
          if (path.has_value()) {
            result->Success(flutter::EncodableValue(*path));
          } else {
            result->Success();
          }
        } else {
          result->NotImplemented();
        }
      });
}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetupPlatformChannel();
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  platform_channel_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
