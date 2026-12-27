#include "win32_window.h"

#include <dwmapi.h>
#include <flutter_windows.h>
#include <windowsx.h>

#include "resource.h"

namespace {

/// Window attribute that enables dark mode window decorations.
///
/// Redefined in case the developer's machine has a Windows SDK older than
/// version 10.0.22000.0.
/// See: https://docs.microsoft.com/windows/win32/api/dwmapi/ne-dwmapi-dwmwindowattribute
#ifndef DWMWA_USE_IMMERSIVE_DARK_MODE
#define DWMWA_USE_IMMERSIVE_DARK_MODE 20
#endif

#ifndef DWMWA_WINDOW_CORNER_PREFERENCE
#define DWMWA_WINDOW_CORNER_PREFERENCE 33
#endif

#ifndef DWMWCP_ROUND
#define DWMWCP_ROUND 2
#endif

constexpr const wchar_t kWindowClassName[] = L"FLUTTER_RUNNER_WIN32_WINDOW";
constexpr const wchar_t kParentWindowProp[] = L"NeuBetterWin32Window";

/// Registry key for app theme preference.
///
/// A value of 0 indicates apps should use dark mode. A non-zero or missing
/// value indicates apps should use light mode.
constexpr const wchar_t kGetPreferredBrightnessRegKey[] =
  L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize";
constexpr const wchar_t kGetPreferredBrightnessRegValue[] = L"AppsUseLightTheme";

// The number of Win32Window objects that currently exist.
static int g_active_window_count = 0;

using EnableNonClientDpiScaling = BOOL __stdcall(HWND hwnd);
using GetSystemMetricsForDpiFn = int __stdcall(int nIndex, UINT dpi);

int GetSystemMetricsForDpiSafe(int index, UINT dpi) {
  static const auto fn = []() -> GetSystemMetricsForDpiFn* {
    HMODULE user32 = GetModuleHandleW(L"User32.dll");
    if (user32 == nullptr) {
      user32 = LoadLibraryW(L"User32.dll");
    }
    if (user32 == nullptr) {
      return nullptr;
    }
    return reinterpret_cast<GetSystemMetricsForDpiFn*>(
        GetProcAddress(user32, "GetSystemMetricsForDpi"));
  }();
  if (fn != nullptr && dpi > 0) {
    return fn(index, dpi);
  }
  return GetSystemMetrics(index);
}

// Scale helper to convert logical scaler values to physical using passed in
// scale factor
int Scale(int source, double scale_factor) {
  return static_cast<int>(source * scale_factor);
}

// Dynamically loads the |EnableNonClientDpiScaling| from the User32 module.
// This API is only needed for PerMonitor V1 awareness mode.
void EnableFullDpiSupportIfAvailable(HWND hwnd) {
  HMODULE user32_module = LoadLibraryA("User32.dll");
  if (!user32_module) {
    return;
  }
  auto enable_non_client_dpi_scaling =
      reinterpret_cast<EnableNonClientDpiScaling*>(
          GetProcAddress(user32_module, "EnableNonClientDpiScaling"));
  if (enable_non_client_dpi_scaling != nullptr) {
    enable_non_client_dpi_scaling(hwnd);
  }
  FreeLibrary(user32_module);
}

}  // namespace

// Manages the Win32Window's window class registration.
class WindowClassRegistrar {
 public:
  ~WindowClassRegistrar() = default;

  // Returns the singleton registrar instance.
  static WindowClassRegistrar* GetInstance() {
    if (!instance_) {
      instance_ = new WindowClassRegistrar();
    }
    return instance_;
  }

  // Returns the name of the window class, registering the class if it hasn't
  // previously been registered.
  const wchar_t* GetWindowClass();

  // Unregisters the window class. Should only be called if there are no
  // instances of the window.
  void UnregisterWindowClass();

 private:
  WindowClassRegistrar() = default;

  static WindowClassRegistrar* instance_;

  bool class_registered_ = false;
};

WindowClassRegistrar* WindowClassRegistrar::instance_ = nullptr;

const wchar_t* WindowClassRegistrar::GetWindowClass() {
  if (!class_registered_) {
    // Use WNDCLASSEX (not WNDCLASS) so the class can carry both the big and the
    // small icon; WNDCLASS has no hIconSm member.
    WNDCLASSEX window_class{};
    window_class.cbSize = sizeof(WNDCLASSEX);
    window_class.hCursor = LoadCursor(nullptr, IDC_ARROW);
    window_class.lpszClassName = kWindowClassName;
    window_class.style = CS_HREDRAW | CS_VREDRAW;
    window_class.cbClsExtra = 0;
    window_class.cbWndExtra = 0;
    window_class.hInstance = GetModuleHandle(nullptr);
    // Load the app icon at fixed, well-known sizes. LoadImage is used instead
    // of LoadIcon because it honours the requested metrics and the icon's
    // embedded frames. The class carries both a big (32x32) and a small (16x16)
    // icon so the title bar, taskbar and Alt-Tab all show the app's own logo.
    // Always fall back to LoadIcon so the class never registers with a null
    // icon (a null class icon is one path to the generic blank-document glyph).
    window_class.hIcon = static_cast<HICON>(LoadImage(
        window_class.hInstance, MAKEINTRESOURCE(IDI_APP_ICON), IMAGE_ICON, 32,
        32, LR_DEFAULTCOLOR | LR_SHARED));
    if (window_class.hIcon == nullptr) {
      window_class.hIcon = LoadIcon(window_class.hInstance,
                                    MAKEINTRESOURCE(IDI_APP_ICON));
    }
    window_class.hIconSm = static_cast<HICON>(LoadImage(
        window_class.hInstance, MAKEINTRESOURCE(IDI_APP_ICON), IMAGE_ICON, 16,
        16, LR_DEFAULTCOLOR | LR_SHARED));
    if (window_class.hIconSm == nullptr) {
      window_class.hIconSm = LoadIcon(window_class.hInstance,
                                      MAKEINTRESOURCE(IDI_APP_ICON));
    }
    window_class.hbrBackground = 0;
    window_class.lpszMenuName = nullptr;
    window_class.lpfnWndProc = Win32Window::WndProc;
    RegisterClassEx(&window_class);
    class_registered_ = true;
  }
  return kWindowClassName;
}

void WindowClassRegistrar::UnregisterWindowClass() {
  UnregisterClass(kWindowClassName, nullptr);
  class_registered_ = false;
}

Win32Window::Win32Window() {
  ++g_active_window_count;
}

Win32Window::~Win32Window() {
  --g_active_window_count;
  Destroy();
}

bool Win32Window::Create(const std::wstring& title,
                         const Point& origin,
                         const Size& size) {
  Destroy();

  const wchar_t* window_class =
      WindowClassRegistrar::GetInstance()->GetWindowClass();

  const POINT target_point = {static_cast<LONG>(origin.x),
                              static_cast<LONG>(origin.y)};
  HMONITOR monitor = MonitorFromPoint(target_point, MONITOR_DEFAULTTONEAREST);
  UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
  double scale_factor = dpi / 96.0;

  HWND window = CreateWindow(
      window_class, title.c_str(), WS_OVERLAPPEDWINDOW,
      Scale(origin.x, scale_factor), Scale(origin.y, scale_factor),
      Scale(size.width, scale_factor), Scale(size.height, scale_factor),
      nullptr, nullptr, GetModuleHandle(nullptr), this);

  if (!window) {
    return false;
  }

  UpdateTheme(window);
  ExtendFrameIntoClientArea(window);
  SetWindowPos(window, nullptr, 0, 0, 0, 0,
               SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER |
                   SWP_NOACTIVATE);

  // Explicitly assign the big/small window icons so the title bar and taskbar
  // always show the app's own icon (the class default alone is not always
  // picked up, e.g. after an explorer restart). ICON_BIG is a 32x32 icon and
  // ICON_SMALL/ICON_SMALL2 a 16x16 icon; a null handle is never sent because an
  // empty WM_SETICON makes the taskbar fall back to the generic blank glyph.
  HICON big_icon = static_cast<HICON>(LoadImage(
      GetModuleHandle(nullptr), MAKEINTRESOURCE(IDI_APP_ICON), IMAGE_ICON, 32,
      32, LR_DEFAULTCOLOR | LR_SHARED));
  if (big_icon == nullptr) {
    big_icon = LoadIcon(GetModuleHandle(nullptr), MAKEINTRESOURCE(IDI_APP_ICON));
  }
  HICON small_icon = static_cast<HICON>(LoadImage(
      GetModuleHandle(nullptr), MAKEINTRESOURCE(IDI_APP_ICON), IMAGE_ICON, 16,
      16, LR_DEFAULTCOLOR | LR_SHARED));
  if (small_icon == nullptr) {
    small_icon = LoadIcon(GetModuleHandle(nullptr),
                          MAKEINTRESOURCE(IDI_APP_ICON));
  }
  if (big_icon != nullptr) {
    SendMessage(window, WM_SETICON, ICON_BIG,
                reinterpret_cast<LPARAM>(big_icon));
  }
  if (small_icon != nullptr) {
    SendMessage(window, WM_SETICON, ICON_SMALL,
                reinterpret_cast<LPARAM>(small_icon));
    // ICON_SMALL2 is what the taskbar/Alt-Tab use on high-DPI displays.
    SendMessage(window, WM_SETICON, ICON_SMALL2,
                reinterpret_cast<LPARAM>(small_icon));
  }

  return OnCreate();
}

bool Win32Window::Show() {
  return ShowWindow(window_handle_, SW_SHOWNORMAL);
}

// static
LRESULT CALLBACK Win32Window::WndProc(HWND const window,
                                      UINT const message,
                                      WPARAM const wparam,
                                      LPARAM const lparam) noexcept {
  if (message == WM_NCCREATE) {
    auto window_struct = reinterpret_cast<CREATESTRUCT*>(lparam);
    SetWindowLongPtr(window, GWLP_USERDATA,
                     reinterpret_cast<LONG_PTR>(window_struct->lpCreateParams));

    auto that = static_cast<Win32Window*>(window_struct->lpCreateParams);
    EnableFullDpiSupportIfAvailable(window);
    that->window_handle_ = window;
  } else if (Win32Window* that = GetThisFromHandle(window)) {
    return that->MessageHandler(window, message, wparam, lparam);
  }

  return DefWindowProc(window, message, wparam, lparam);
}

LRESULT
Win32Window::MessageHandler(HWND hwnd,
                            UINT const message,
                            WPARAM const wparam,
                            LPARAM const lparam) noexcept {
  switch (message) {
    case WM_DESTROY:
      window_handle_ = nullptr;
      Destroy();
      if (quit_on_close_) {
        PostQuitMessage(0);
      }
      return 0;

    case WM_DPICHANGED: {
      auto newRectSize = reinterpret_cast<RECT*>(lparam);
      LONG newWidth = newRectSize->right - newRectSize->left;
      LONG newHeight = newRectSize->bottom - newRectSize->top;

      SetWindowPos(hwnd, nullptr, newRectSize->left, newRectSize->top, newWidth,
                   newHeight, SWP_NOZORDER | SWP_NOACTIVATE);

      return 0;
    }
    case WM_SIZE: {
      RECT rect = GetClientArea();
      if (child_content_ != nullptr) {
        // Size and position the child window.
        MoveWindow(child_content_, rect.left, rect.top, rect.right - rect.left,
                   rect.bottom - rect.top, TRUE);
      }
      return 0;
    }

    case WM_GETMINMAXINFO: {
      // Let the default handler fill in the standard max size/position values,
      // then tighten only the minimum tracking size. ptMinTrackSize is the
      // full window size in physical pixels, so scale the logical minimum by
      // the window's current DPI.
      DefWindowProc(hwnd, message, wparam, lparam);
      if (min_width_ > 0 || min_height_ > 0) {
        auto* info = reinterpret_cast<MINMAXINFO*>(lparam);
        if (info != nullptr) {
          const UINT dpi = FlutterDesktopGetDpiForMonitor(
              MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST));
          const double scale_factor = dpi > 0 ? dpi / 96.0 : 1.0;
          if (min_width_ > 0) {
            info->ptMinTrackSize.x = Scale(min_width_, scale_factor);
          }
          if (min_height_ > 0) {
            info->ptMinTrackSize.y = Scale(min_height_, scale_factor);
          }
        }
      }
      return 0;
    }

    case WM_NCCALCSIZE: {
      if (wparam == TRUE) {
        auto* params = reinterpret_cast<NCCALCSIZE_PARAMS*>(lparam);
        if (IsZoomed(hwnd)) {
          MONITORINFO monitor_info{};
          monitor_info.cbSize = sizeof(monitor_info);
          HMONITOR monitor =
              MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
          if (GetMonitorInfo(monitor, &monitor_info)) {
            params->rgrc[0] = monitor_info.rcWork;
          }
        } else {
          const UINT dpi = FlutterDesktopGetDpiForMonitor(
              MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST));
          const int frame_x =
              GetSystemMetricsForDpiSafe(SM_CXFRAME, dpi) +
              GetSystemMetricsForDpiSafe(SM_CXPADDEDBORDER, dpi);
          const int frame_y =
              GetSystemMetricsForDpiSafe(SM_CYFRAME, dpi) +
              GetSystemMetricsForDpiSafe(SM_CXPADDEDBORDER, dpi);
          params->rgrc[0].left += frame_x;
          params->rgrc[0].right -= frame_x;
          params->rgrc[0].bottom -= frame_y;
        }
        return 0;
      }
      break;
    }

    case WM_NCHITTEST: {
      const LRESULT hit = HitTestNonClient(hwnd, GET_X_LPARAM(lparam),
                                           GET_Y_LPARAM(lparam));
      if (hit != HTNOWHERE) {
        return hit;
      }
      break;
    }

    case WM_DWMCOMPOSITIONCHANGED:
      ExtendFrameIntoClientArea(hwnd);
      return 0;

    case WM_ERASEBKGND:
      return 1;

    case WM_ACTIVATE:
      if (child_content_ != nullptr) {
        SetFocus(child_content_);
      }
      return 0;

    case WM_DWMCOLORIZATIONCOLORCHANGED:
      if (has_custom_theme_) {
        BOOL enable_dark_mode = custom_dark_mode_ ? TRUE : FALSE;
        DwmSetWindowAttribute(hwnd, DWMWA_USE_IMMERSIVE_DARK_MODE,
                              &enable_dark_mode, sizeof(enable_dark_mode));
      } else {
        UpdateTheme(hwnd);
      }
      return 0;
  }

  return DefWindowProc(window_handle_, message, wparam, lparam);
}

void Win32Window::Destroy() {
  if (child_content_ != nullptr && IsWindow(child_content_)) {
    if (child_original_wndproc_ != nullptr) {
      SetWindowLongPtrW(child_content_, GWLP_WNDPROC,
                        reinterpret_cast<LONG_PTR>(child_original_wndproc_));
      child_original_wndproc_ = nullptr;
    }
    RemovePropW(child_content_, kParentWindowProp);
  }

  OnDestroy();

  if (window_handle_) {
    DestroyWindow(window_handle_);
    window_handle_ = nullptr;
  }
  if (g_active_window_count == 0) {
    WindowClassRegistrar::GetInstance()->UnregisterWindowClass();
  }
}

Win32Window* Win32Window::GetThisFromHandle(HWND const window) noexcept {
  return reinterpret_cast<Win32Window*>(
      GetWindowLongPtr(window, GWLP_USERDATA));
}

void Win32Window::SetChildContent(HWND content) {
  child_content_ = content;
  SetParent(content, window_handle_);
  SetPropW(content, kParentWindowProp, this);
  child_original_wndproc_ = reinterpret_cast<WNDPROC>(SetWindowLongPtrW(
      content, GWLP_WNDPROC, reinterpret_cast<LONG_PTR>(ChildWndProc)));
  RECT frame = GetClientArea();

  MoveWindow(content, frame.left, frame.top, frame.right - frame.left,
             frame.bottom - frame.top, true);

  SetFocus(child_content_);
}

HWND Win32Window::GetChildContent() const {
  return child_content_;
}

LRESULT CALLBACK Win32Window::ChildWndProc(HWND hwnd,
                                           UINT message,
                                           WPARAM wparam,
                                           LPARAM lparam) noexcept {
  auto* that =
      reinterpret_cast<Win32Window*>(GetPropW(hwnd, kParentWindowProp));
  const WNDPROC original =
      that != nullptr ? that->child_original_wndproc_ : nullptr;
  if (message == WM_NCHITTEST && that != nullptr &&
      that->IsPointInTopResizeBorder(GET_X_LPARAM(lparam),
                                     GET_Y_LPARAM(lparam))) {
    return HTTRANSPARENT;
  }
  if (original != nullptr) {
    return CallWindowProcW(original, hwnd, message, wparam, lparam);
  }
  return DefWindowProcW(hwnd, message, wparam, lparam);
}

void Win32Window::ExtendFrameIntoClientArea(HWND hwnd) const {
  const MARGINS margins{0, 0, 1, 0};
  DwmExtendFrameIntoClientArea(hwnd, &margins);
  const DWORD corner_preference = DWMWCP_ROUND;
  DwmSetWindowAttribute(hwnd, DWMWA_WINDOW_CORNER_PREFERENCE,
                        &corner_preference, sizeof(corner_preference));
}

bool Win32Window::IsPointInTopResizeBorder(int screen_x, int screen_y) const {
  if (window_handle_ == nullptr || IsZoomed(window_handle_)) {
    return false;
  }
  RECT rect{};
  GetWindowRect(window_handle_, &rect);
  const UINT dpi = FlutterDesktopGetDpiForMonitor(
      MonitorFromWindow(window_handle_, MONITOR_DEFAULTTONEAREST));
  const double scale_factor = dpi > 0 ? dpi / 96.0 : 1.0;
  const int top_border = Scale(5, scale_factor);
  return screen_y >= rect.top && screen_y < rect.top + top_border &&
         screen_x >= rect.left && screen_x < rect.right;
}

LRESULT Win32Window::HitTestNonClient(HWND hwnd,
                                      int screen_x,
                                      int screen_y) const {
  if (IsZoomed(hwnd)) {
    return HTNOWHERE;
  }
  RECT rect{};
  GetWindowRect(hwnd, &rect);
  const UINT dpi = FlutterDesktopGetDpiForMonitor(
      MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST));
  const double scale_factor = dpi > 0 ? dpi / 96.0 : 1.0;
  const int frame_x = GetSystemMetricsForDpiSafe(SM_CXFRAME, dpi) +
                      GetSystemMetricsForDpiSafe(SM_CXPADDEDBORDER, dpi);
  const int top_border = Scale(5, scale_factor);
  const int corner_inset = frame_x + Scale(8, scale_factor);
  if (screen_y >= rect.top && screen_y < rect.top + top_border) {
    if (screen_x < rect.left + corner_inset) {
      return HTTOPLEFT;
    }
    if (screen_x >= rect.right - corner_inset) {
      return HTTOPRIGHT;
    }
    return HTTOP;
  }
  return HTNOWHERE;
}

void Win32Window::SetDarkMode(bool is_dark) {
  has_custom_theme_ = true;
  custom_dark_mode_ = is_dark;
  if (window_handle_ != nullptr) {
    BOOL enable_dark_mode = is_dark ? TRUE : FALSE;
    DwmSetWindowAttribute(window_handle_, DWMWA_USE_IMMERSIVE_DARK_MODE,
                          &enable_dark_mode, sizeof(enable_dark_mode));
  }
}

RECT Win32Window::GetClientArea() {
  RECT frame;
  GetClientRect(window_handle_, &frame);
  return frame;
}

HWND Win32Window::GetHandle() {
  return window_handle_;
}

void Win32Window::SetQuitOnClose(bool quit_on_close) {
  quit_on_close_ = quit_on_close;
}

void Win32Window::SetMinimumSize(int width, int height) {
  min_width_ = width;
  min_height_ = height;
}

bool Win32Window::OnCreate() {
  // No-op; provided for subclasses.
  return true;
}

void Win32Window::OnDestroy() {
  // No-op; provided for subclasses.
}

void Win32Window::UpdateTheme(HWND const window) {
  DWORD light_mode;
  DWORD light_mode_size = sizeof(light_mode);
  LSTATUS result = RegGetValue(HKEY_CURRENT_USER, kGetPreferredBrightnessRegKey,
                               kGetPreferredBrightnessRegValue,
                               RRF_RT_REG_DWORD, nullptr, &light_mode,
                               &light_mode_size);

  if (result == ERROR_SUCCESS) {
    BOOL enable_dark_mode = light_mode == 0;
    DwmSetWindowAttribute(window, DWMWA_USE_IMMERSIVE_DARK_MODE,
                          &enable_dark_mode, sizeof(enable_dark_mode));
  }
}
