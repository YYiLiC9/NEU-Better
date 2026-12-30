#include <winsock2.h>
#include <ws2tcpip.h>
#include <iphlpapi.h>

#include "flutter_window.h"

#include <shobjidl.h>
#include <wrl/client.h>

#include <cstdint>
#include <cwchar>
#include <optional>
#include <string>
#include <variant>

#include "flutter/generated_plugin_registrant.h"
#include "flutter/method_channel.h"
#include "flutter/standard_method_codec.h"
#include "resource.h"
#include "utils.h"

namespace {

std::optional<std::string> CampusWiredAddress(const SOCKADDR_INET& destination) {
  const auto wired = [](const MIB_IF_ROW2& row) {
    return row.OperStatus == IfOperStatusUp &&
           row.InterfaceAndOperStatusFlags.HardwareInterface &&
           row.Type == IF_TYPE_ETHERNET_CSMACD;
  };
  const auto route_for = [&](NET_IFINDEX index, MIB_IPFORWARD_ROW2& route,
                             std::string& address) {
    SOCKADDR_INET source{};
    char ip[INET_ADDRSTRLEN]{};
    if (GetBestRoute2(nullptr, index, nullptr, &destination, 0, &route,
                      &source) != NO_ERROR ||
        source.si_family != AF_INET ||
        InetNtopA(AF_INET, &source.Ipv4.sin_addr, ip, sizeof(ip)) == nullptr) {
      return false;
    }
    address = ip;
    return true;
  };

  DWORD index = 0;
  MIB_IF_ROW2 current{};
  if (GetBestInterface(destination.Ipv4.sin_addr.S_un.S_addr, &index) ==
      NO_ERROR) {
    current.InterfaceIndex = index;
    if (GetIfEntry2(&current) == NO_ERROR &&
        current.InterfaceAndOperStatusFlags.HardwareInterface) {
      MIB_IPFORWARD_ROW2 route{};
      std::string address;
      if (wired(current) && route_for(index, route, address)) return address;
      return std::nullopt;
    }
  }

  // A TUN adapter can own the best route while a physical Ethernet adapter
  // still carries the campus IPv4 session.
  MIB_IF_TABLE2* interfaces = nullptr;
  if (GetIfTable2(&interfaces) != NO_ERROR) return std::nullopt;
  std::optional<std::string> address;
  uint64_t best_metric = 0;
  UINT8 best_prefix = 0;
  for (ULONG i = 0; i < interfaces->NumEntries; ++i) {
    const auto& row = interfaces->Table[i];
    if (!wired(row)) continue;
    MIB_IPFORWARD_ROW2 route{};
    std::string candidate;
    if (!route_for(row.InterfaceIndex, route, candidate)) continue;
    MIB_IPINTERFACE_ROW ip_interface{};
    InitializeIpInterfaceEntry(&ip_interface);
    ip_interface.Family = AF_INET;
    ip_interface.InterfaceIndex = row.InterfaceIndex;
    if (GetIpInterfaceEntry(&ip_interface) != NO_ERROR) continue;
    const uint64_t metric =
        static_cast<uint64_t>(route.Metric) + ip_interface.Metric;
    const UINT8 prefix = route.DestinationPrefix.PrefixLength;
    if (!address || prefix > best_prefix ||
        (prefix == best_prefix && metric < best_metric)) {
      address = candidate;
      best_metric = metric;
      best_prefix = prefix;
    }
  }
  FreeMibTable(interfaces);
  return address;
}

HRESULT PickFontFile(HWND owner, std::string& path) {
  Microsoft::WRL::ComPtr<IFileOpenDialog> dialog;
  HRESULT status = CoCreateInstance(CLSID_FileOpenDialog, nullptr,
                                    CLSCTX_INPROC_SERVER,
                                    IID_PPV_ARGS(dialog.GetAddressOf()));
  if (FAILED(status)) return status;
  const COMDLG_FILTERSPEC filters[] = {{L"Fonts (*.ttf, *.otf)", L"*.ttf;*.otf"}};
  status = dialog->SetFileTypes(1, filters);
  if (FAILED(status)) return status;
  FILEOPENDIALOGOPTIONS options;
  status = dialog->GetOptions(&options);
  if (FAILED(status)) return status;
  status = dialog->SetOptions(options | FOS_FORCEFILESYSTEM | FOS_FILEMUSTEXIST);
  if (FAILED(status)) return status;
  status = dialog->Show(owner);
  if (FAILED(status)) return status;
  Microsoft::WRL::ComPtr<IShellItem> item;
  status = dialog->GetResult(item.GetAddressOf());
  if (FAILED(status)) return status;
  PWSTR selected = nullptr;
  status = item->GetDisplayName(SIGDN_FILESYSPATH, &selected);
  if (FAILED(status)) return status;
  path = Utf8FromUtf16(selected);
  CoTaskMemFree(selected);
  return path.empty() ? E_FAIL : S_OK;
}

constexpr UINT kTrayCallbackMessage = WM_APP + 1;
constexpr UINT kStartDragMessage = WM_APP + 2;
constexpr UINT kTrayIconId = 1;

// Tray right-click menu command identifiers.
constexpr UINT kTrayShowCommand = 1001;
constexpr UINT kTrayExitCommand = 1002;
constexpr UINT kTrayCampusStatusCommand = 1003;
constexpr UINT kTrayCampusLoginCommand = 1004;
constexpr UINT kTrayCampusLogoutCommand = 1005;
constexpr UINT kTrayCampusRefreshCommand = 1006;
constexpr UINT kTrayCampusOpenCommand = 1007;

// Menu labels. Written as \u escapes so they render correctly regardless of
// the source file's encoding under MSVC.
constexpr const wchar_t kTrayShowLabel[] = L"\u663e\u793a";
constexpr const wchar_t kTrayExitLabel[] = L"\u9000\u51fa";
constexpr const wchar_t kTrayCampusStatusFallback[] =
    L"\u6821\u56ed\u7f51\uff1a\u72b6\u6001\u5f85\u68c0\u6d4b";
constexpr const wchar_t kTrayCampusLoginLabel[] =
    L"\u767b\u5f55\u6821\u56ed\u7f51";
constexpr const wchar_t kTrayCampusLogoutLabel[] =
    L"\u767b\u51fa\u6821\u56ed\u7f51";
constexpr const wchar_t kTrayCampusRefreshLabel[] =
    L"\u5237\u65b0\u7f51\u7edc\u72b6\u6001";
constexpr const wchar_t kTrayCampusOpenLabel[] =
    L"\u6253\u5f00\u7f51\u7edc\u8fde\u63a5";

// Loads the app icon as an HICON of the requested size. LoadImageW can fail
// (return null) when the ICO lacks a matching frame, so fall back to the
// default full-size icon before giving up.
HICON LoadAppIcon(int width, int height) {
  HICON icon = static_cast<HICON>(LoadImageW(
      GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON,
      width, height, LR_DEFAULTCOLOR | LR_SHARED));
  if (icon == nullptr) {
    icon = LoadIconW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON));
  }
  if (icon == nullptr) {
    // Never hand the shell a null HICON: fall back to the stock application
    // icon so the tray entry is always created with a real icon.
    icon = LoadIconW(nullptr, IDI_APPLICATION);
  }
  return icon;
}

// Converts a UTF-8 string into a UTF-16 wide string for Win32 APIs.
std::wstring Utf8ToWide(const std::string& utf8) {
  if (utf8.empty()) {
    return std::wstring();
  }

  const int size = MultiByteToWideChar(CP_UTF8, 0, utf8.data(),
                                       static_cast<int>(utf8.size()), nullptr,
                                       0);
  if (size <= 0) {
    return std::wstring();
  }

  std::wstring wide(size, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()),
                      wide.data(), size);
  return wide;
}

// Timer used to retry promoting the tray icon until the shell has created the
// per-app NotifyIconSettings entry.
constexpr UINT_PTR kPromoteTimerId = 0xBEEF;

// Returns the full path of the running executable.
std::wstring CurrentExecutablePathW() {
  wchar_t buffer[MAX_PATH] = {0};
  const DWORD len = GetModuleFileNameW(nullptr, buffer, MAX_PATH);
  if (len == 0 || len >= MAX_PATH) {
    return std::wstring();
  }
  return std::wstring(buffer, len);
}

// Windows 11 files every new notification-area icon into the "hidden icons"
// overflow by default, so a correctly registered icon can still look missing
// from the taskbar tray. The shell records each icon's visibility under
// HKCU\Control Panel\NotifyIconSettings\<appid-hash> as a DWORD "IsPromoted";
// setting it to 1 is exactly what the Settings > Taskbar > "Other system tray
// icons" toggle does. Promote our own entry so the app icon is shown directly
// in the notification area without any manual step.
bool PromoteSelfInNotifyIconSettings() {
  const std::wstring exe = CurrentExecutablePathW();
  if (exe.empty()) {
    return false;
  }
  HKEY root = nullptr;
  if (RegOpenKeyExW(HKEY_CURRENT_USER, L"Control Panel\\NotifyIconSettings", 0,
                    KEY_READ | KEY_WRITE, &root) != ERROR_SUCCESS) {
    return false;
  }
  bool promoted = false;
  DWORD index = 0;
  wchar_t subkey[256];
  while (true) {
    DWORD name_len =
        static_cast<DWORD>(sizeof(subkey) / sizeof(subkey[0]));
    const LONG enum_ret =
        RegEnumKeyExW(root, index, subkey, &name_len, nullptr, nullptr, nullptr,
                      nullptr);
    if (enum_ret == ERROR_NO_MORE_ITEMS) {
      break;
    }
    if (enum_ret != ERROR_SUCCESS) {
      ++index;
      continue;
    }
    const std::wstring child_path =
        std::wstring(L"Control Panel\\NotifyIconSettings\\") + subkey;
    HKEY child = nullptr;
    if (RegOpenKeyExW(HKEY_CURRENT_USER, child_path.c_str(), 0,
                      KEY_READ | KEY_WRITE, &child) == ERROR_SUCCESS) {
      wchar_t value[MAX_PATH] = {0};
      DWORD value_size = sizeof(value);
      DWORD value_type = 0;
      if (RegQueryValueExW(child, L"ExecutablePath", nullptr, &value_type,
                           reinterpret_cast<LPBYTE>(value), &value_size) ==
              ERROR_SUCCESS &&
          value_type == REG_SZ && _wcsicmp(value, exe.c_str()) == 0) {
        const DWORD one = 1;
        if (RegSetValueExW(child, L"IsPromoted", 0, REG_DWORD,
                           reinterpret_cast<const BYTE*>(&one),
                           sizeof(one)) == ERROR_SUCCESS) {
          promoted = true;
        }
      }
      RegCloseKey(child);
    }
    ++index;
  }
  RegCloseKey(root);
  return promoted;
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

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
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  // Expose a small window-control API to Dart.
  window_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "neu_better/window",
          &flutter::StandardMethodCodec::GetInstance());
  window_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() == "setTitle") {
          const auto* title = std::get_if<std::string>(call.arguments());
          if (title == nullptr) {
            result->Error("invalid_arguments", "setTitle expects a string");
            return;
          }
          const std::wstring wide_title = Utf8ToWide(*title);
          SetWindowTextW(GetHandle(), wide_title.c_str());
          result->Success();
          return;
        }

        if (call.method_name() == "setTrayTooltip") {
          const auto* tooltip = std::get_if<std::string>(call.arguments());
          if (tooltip == nullptr) {
            result->Error("invalid_arguments",
                          "setTrayTooltip expects a string");
            return;
          }
          UpdateTrayTooltip(Utf8ToWide(*tooltip));
          result->Success();
          return;
        }

        if (call.method_name() == "setTrayCampusNetworkState") {
          const auto* args =
              std::get_if<flutter::EncodableMap>(call.arguments());
          if (args == nullptr) {
            result->Error("invalid_arguments",
                          "setTrayCampusNetworkState expects a map");
            return;
          }
          const auto get_bool = [args](const char* key, bool fallback) {
            const auto it = args->find(flutter::EncodableValue(std::string(key)));
            if (it == args->end()) return fallback;
            const auto* val = std::get_if<bool>(&it->second);
            return val != nullptr ? *val : fallback;
          };
          tray_campus_visible_ = get_bool("visible", false);
          tray_campus_can_login_ = get_bool("canLogin", false);
          tray_campus_can_logout_ = get_bool("canLogout", false);
          tray_campus_busy_ = get_bool("busy", false);
          const auto status_it =
              args->find(flutter::EncodableValue(std::string("statusLabel")));
          if (status_it != args->end()) {
            const auto* status = std::get_if<std::string>(&status_it->second);
            tray_campus_status_ =
                status != nullptr ? Utf8ToWide(*status) : std::wstring();
          } else {
            tray_campus_status_.clear();
          }
          result->Success();
          return;
        }

        if (call.method_name() == "setCloseBehavior") {
          const auto* minimize = std::get_if<bool>(call.arguments());
          if (minimize == nullptr) {
            result->Error("invalid_arguments",
                          "setCloseBehavior expects a bool");
            return;
          }
          minimize_on_close_ = *minimize;
          result->Success();
          return;
        }

        if (call.method_name() == "setWindowVisible") {
          const auto* visible = std::get_if<bool>(call.arguments());
          if (visible == nullptr) {
            result->Error("invalid_arguments",
                          "setWindowVisible expects a bool");
            return;
          }
          if (*visible) {
            ShowWindow(GetHandle(), SW_SHOW);
            SetForegroundWindow(GetHandle());
          } else {
            ShowWindow(GetHandle(), SW_HIDE);
          }
          result->Success();
          return;
        }

        if (call.method_name() == "setTrayIconVisible") {
          const auto* visible = std::get_if<bool>(call.arguments());
          if (visible == nullptr) {
            result->Error("invalid_arguments",
                          "setTrayIconVisible expects a bool");
            return;
          }
          show_tray_icon_ = *visible;
          if (show_tray_icon_) {
            AddTrayIcon();
          } else {
            RemoveTrayIcon();
          }
          result->Success();
          return;
        }

        if (call.method_name() == "setMinimumSize") {
          const auto* args =
              std::get_if<flutter::EncodableMap>(call.arguments());
          if (args == nullptr) {
            result->Error("invalid_arguments",
                          "setMinimumSize expects a map");
            return;
          }
          const auto width_it =
              args->find(flutter::EncodableValue(std::string("width")));
          const auto height_it =
              args->find(flutter::EncodableValue(std::string("height")));
          if (width_it == args->end() || height_it == args->end()) {
            result->Error("invalid_arguments",
                          "setMinimumSize expects width and height");
            return;
          }
          const auto* width = std::get_if<int32_t>(&width_it->second);
          const auto* height = std::get_if<int32_t>(&height_it->second);
          if (width == nullptr || height == nullptr) {
            result->Error("invalid_arguments",
                          "setMinimumSize width/height must be integers");
            return;
          }
          SetMinimumSize(*width, *height);
          result->Success();
          return;
        }

        if (call.method_name() == "campusWiredAddress") {
          const auto* address = std::get_if<std::string>(call.arguments());
          SOCKADDR_INET destination{};
          destination.si_family = AF_INET;
          if (address == nullptr ||
              InetPtonA(AF_INET, address->c_str(), &destination.Ipv4.sin_addr) !=
                  1) {
            result->Error("invalid_arguments", "Expected an IPv4 address");
            return;
          }
          const auto address_on_wire = CampusWiredAddress(destination);
          if (address_on_wire) {
            result->Success(flutter::EncodableValue(*address_on_wire));
          } else {
            result->Success();
          }
          return;
        }

        if (call.method_name() == "startDrag") {
          result->Success();
          PostMessage(GetHandle(), kStartDragMessage, 0, 0);
          return;
        }

        if (call.method_name() == "minimize") {
          ShowWindow(GetHandle(), SW_MINIMIZE);
          result->Success();
          return;
        }

        if (call.method_name() == "toggleMaximize") {
          HWND hwnd = GetHandle();
          ShowWindow(hwnd, IsZoomed(hwnd) ? SW_RESTORE : SW_MAXIMIZE);
          NotifyMaximizedState(hwnd);
          result->Success();
          return;
        }

        if (call.method_name() == "close") {
          PostMessage(GetHandle(), WM_CLOSE, 0, 0);
          result->Success();
          return;
        }

        if (call.method_name() == "quitForUpdate") {
          result->Success();
          QuitNow();
          return;
        }

        if (call.method_name() == "isMaximized") {
          result->Success(
              flutter::EncodableValue(IsZoomed(GetHandle()) != FALSE));
          return;
        }

        if (call.method_name() == "setDarkMode") {
          const auto* is_dark = std::get_if<bool>(call.arguments());
          if (is_dark == nullptr) {
            result->Error("invalid_arguments", "setDarkMode expects a bool");
            return;
          }
          SetDarkMode(*is_dark);
          result->Success();
          return;
        }

        if (call.method_name() == "pickFontFile") {
          std::string path;
          const HRESULT status = PickFontFile(GetHandle(), path);
          if (status == HRESULT_FROM_WIN32(ERROR_CANCELLED)) {
            result->Success();
          } else if (FAILED(status)) {
            result->Error("font_file_dialog", "Unable to select a font file");
          } else {
            result->Success(flutter::EncodableValue(path));
          }
          return;
        }

        result->NotImplemented();
      });

  AddTrayIcon();

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::AddTrayIcon() {
  if (tray_icon_added_ || !show_tray_icon_) {
    return;
  }

  tray_icon_data_.cbSize = sizeof(tray_icon_data_);
  tray_icon_data_.hWnd = GetHandle();
  tray_icon_data_.uID = kTrayIconId;
  tray_icon_data_.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
  tray_icon_data_.uCallbackMessage = kTrayCallbackMessage;
  tray_icon_data_.hIcon = LoadAppIcon(16, 16);
  if (tray_icon_data_.hIcon == nullptr) {
    // Retry once with the 32x32 frame; the tray scales it down.
    tray_icon_data_.hIcon = LoadAppIcon(32, 32);
  }
  // Short, stable tooltip; Dart replaces it with a concise electricity hint
  // (e.g. "dorm power 49 kWh") once the prefs are loaded.
  wcsncpy_s(tray_icon_data_.szTip, 128, L"NEU Better", _TRUNCATE);
  // Promote our NotifyIconSettings entry *before* re-adding: explorer reads the
  // IsPromoted flag when it creates the icon, so doing it first is what makes
  // the icon land directly in the visible notification area (not the overflow).
  const bool promoted_before = PromoteSelfInNotifyIconSettings();
  // Clear any phantom entry left by a force-killed instance or a failed
  // add before registering; NIM_DELETE on a missing entry is a no-op.
  Shell_NotifyIconW(NIM_DELETE, &tray_icon_data_);
  tray_icon_added_ = Shell_NotifyIconW(NIM_ADD, &tray_icon_data_) != FALSE;

  // First ever run has no NotifyIconSettings record until the shell writes one
  // on NIM_ADD; promote again now and retry from a timer if it is still absent.
  promote_retries_ = 0;
  if (tray_icon_added_ && !promoted_before) {
    if (!PromoteSelfInNotifyIconSettings()) {
      SetTimer(GetHandle(), kPromoteTimerId, 800, nullptr);
    }
  }
}

void FlutterWindow::RemoveTrayIcon() {
  if (!tray_icon_added_) {
    return;
  }
  Shell_NotifyIconW(NIM_DELETE, &tray_icon_data_);
  tray_icon_added_ = false;
}

void FlutterWindow::UpdateTrayTooltip(const std::wstring& tooltip) {
  wcsncpy_s(tray_icon_data_.szTip, 128, tooltip.c_str(), _TRUNCATE);
  if (tray_icon_added_) {
    tray_icon_data_.uFlags = NIF_TIP;
    Shell_NotifyIconW(NIM_MODIFY, &tray_icon_data_);
  }
}

void FlutterWindow::ShowTrayMenu(HWND hwnd) {
  HMENU menu = CreatePopupMenu();
  if (menu == nullptr) {
    return;
  }
  AppendMenuW(menu, MF_STRING, kTrayShowCommand, kTrayShowLabel);
  if (tray_campus_visible_) {
    AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
    const wchar_t* status_text = tray_campus_status_.empty()
                                     ? kTrayCampusStatusFallback
                                     : tray_campus_status_.c_str();
    AppendMenuW(menu, MF_STRING | MF_GRAYED | MF_DISABLED,
                kTrayCampusStatusCommand, status_text);
    if (tray_campus_can_logout_) {
      const UINT flags =
          MF_STRING | (tray_campus_busy_ ? (MF_GRAYED | MF_DISABLED) : 0);
      AppendMenuW(menu, flags, kTrayCampusLogoutCommand, kTrayCampusLogoutLabel);
    } else {
      const UINT flags =
          MF_STRING |
          ((!tray_campus_can_login_ || tray_campus_busy_)
               ? (MF_GRAYED | MF_DISABLED)
               : 0);
      AppendMenuW(menu, flags, kTrayCampusLoginCommand, kTrayCampusLoginLabel);
    }
    const UINT refresh_flags =
        MF_STRING | (tray_campus_busy_ ? (MF_GRAYED | MF_DISABLED) : 0);
    AppendMenuW(menu, refresh_flags, kTrayCampusRefreshCommand,
                kTrayCampusRefreshLabel);
    AppendMenuW(menu, MF_STRING, kTrayCampusOpenCommand, kTrayCampusOpenLabel);
  }
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, kTrayExitCommand, kTrayExitLabel);

  POINT cursor;
  GetCursorPos(&cursor);
  // SetForegroundWindow is required so the popup dismisses when the user
  // clicks elsewhere (standard Win32 tray-menu workaround).
  SetForegroundWindow(hwnd);
  const UINT command = TrackPopupMenu(
      menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON, cursor.x, cursor.y,
      0, hwnd, nullptr);
  PostMessage(hwnd, WM_NULL, 0, 0);
  DestroyMenu(menu);

  if (command == kTrayShowCommand) {
    ShowWindow(hwnd, SW_RESTORE);
    SetForegroundWindow(hwnd);
  } else if (command == kTrayCampusLoginCommand && window_channel_) {
    window_channel_->InvokeMethod(
        "onTrayAction",
        std::make_unique<flutter::EncodableValue>(std::string("campus_login")));
  } else if (command == kTrayCampusLogoutCommand && window_channel_) {
    window_channel_->InvokeMethod(
        "onTrayAction", std::make_unique<flutter::EncodableValue>(
                            std::string("campus_logout")));
  } else if (command == kTrayCampusRefreshCommand && window_channel_) {
    window_channel_->InvokeMethod(
        "onTrayAction", std::make_unique<flutter::EncodableValue>(
                            std::string("campus_refresh")));
  } else if (command == kTrayCampusOpenCommand) {
    ShowWindow(hwnd, SW_RESTORE);
    SetForegroundWindow(hwnd);
    if (window_channel_) {
      window_channel_->InvokeMethod(
          "onTrayAction", std::make_unique<flutter::EncodableValue>(
                              std::string("campus_open")));
    }
  } else if (command == kTrayExitCommand) {
    // Exit without the WM_DESTROY path: third-party IME hooks can crash the
    // Flutter view teardown, so terminate the process directly.
    QuitNow();
  }
}

void FlutterWindow::NotifyMaximizedState(HWND hwnd) {
  if (!window_channel_ || hwnd == nullptr) {
    return;
  }
  const bool zoomed = IsZoomed(hwnd) != FALSE;
  if (zoomed == last_maximized_) {
    return;
  }
  last_maximized_ = zoomed;
  window_channel_->InvokeMethod(
      "onMaximizedChanged", std::make_unique<flutter::EncodableValue>(zoomed));
}

void FlutterWindow::QuitNow() {
  RemoveTrayIcon();
  ::TerminateProcess(::GetCurrentProcess(), 0);
}

void FlutterWindow::OnDestroy() {
  RemoveTrayIcon();
  window_channel_ = nullptr;

  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // explorer.exe rebuilds the taskbar (after a restart or a crash) and
  // broadcasts TaskbarCreated, which invalidates the old tray icon.
  // Re-add it so the tray entry self-heals.
  static const UINT kTaskbarCreated = RegisterWindowMessageW(L"TaskbarCreated");
  if (message == kTaskbarCreated) {
    if (tray_icon_added_) {
      RemoveTrayIcon();
    }
    AddTrayIcon();
    // Fall through so Flutter plugins can react to the message too.
  }

  // Retry promoting the notification-area icon until the shell has written the
  // per-app NotifyIconSettings record (it can lag behind NIM_ADD).
  if (message == WM_TIMER && wparam == kPromoteTimerId) {
    ++promote_retries_;
    if (PromoteSelfInNotifyIconSettings() || promote_retries_ >= 6) {
      KillTimer(hwnd, kPromoteTimerId);
    }
    return 0;
  }

  // Clicking the notification-area icon restores the main window; right-click
  // opens the tray menu (show / exit).
  if (message == kTrayCallbackMessage) {
    if (lparam == WM_LBUTTONUP || lparam == WM_LBUTTONDBLCLK) {
      ShowWindow(hwnd, SW_RESTORE);
      SetForegroundWindow(hwnd);
    } else if (lparam == WM_RBUTTONUP || lparam == WM_CONTEXTMENU) {
      ShowTrayMenu(hwnd);
    }
    return 0;
  }

  if (message == kStartDragMessage) {
    ReleaseCapture();
    SendMessage(hwnd, WM_NCLBUTTONDOWN, HTCAPTION, 0);
    HWND child = GetChildContent();
    if (child != nullptr && IsWindow(child)) {
      POINT pt{};
      GetCursorPos(&pt);
      ScreenToClient(child, &pt);
      PostMessage(child, WM_LBUTTONUP, 0, MAKELPARAM(pt.x, pt.y));
    }
    return 0;
  }

  if (message == WM_SIZE && wparam != SIZE_MINIMIZED) {
    NotifyMaximizedState(hwnd);
  }

  // Handle WM_CLOSE before handing it to Flutter/plugins: hiding to the tray
  // when configured, otherwise hard-exit (avoids a flaky teardown crash caused
  // by third-party IME hooks).
  if (message == WM_CLOSE) {
    if (minimize_on_close_) {
      ShowWindow(hwnd, SW_HIDE);
      return 0;
    }
    QuitNow();
    return 0;
  }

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
