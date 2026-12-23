#include "flutter_window.h"

#include <commdlg.h>
#include <dxgi.h>
#include <flutter/method_result_functions.h>
#include <flutter/standard_method_codec.h>
#include <shellapi.h>
#include <shlobj.h>
#include <shobjidl.h>

#include <cstring>
#include <fstream>
#include <optional>
#include <string>
#include <vector>

#include "flutter/generated_plugin_registrant.h"
#include "utils.h"

namespace {

constexpr size_t kMaxImageBytes = 10 * 1024 * 1024;

constexpr UINT_PTR kGpuProbeTimer = 0x4C47;
constexpr UINT_PTR kGpuRecoveryTimer = 0x4C48;
constexpr UINT_PTR kExitTimer = 0x4C49;
constexpr UINT kGpuRelaunchMessage = WM_APP + 3;
constexpr UINT kFinishExitMessage = WM_APP + 4;
// How long quitting may wait for Dart to finish writing the library.
constexpr UINT kExitTimeoutMs = 5000;
constexpr UINT kGpuProbeIntervalMs = 2000;
// How long Dart gets to write the library to disk before the relaunch.
constexpr UINT kGpuRecoveryTimeoutMs = 5000;
// A relaunched process relaunches again only after this much uptime, so a
// GPU that keeps failing can't turn into a chain of new windows.
constexpr ULONGLONG kGpuRelaunchCooldownMs = 10 * 60 * 1000;

std::wstring Utf16FromUtf8(const std::string& utf8) {
  if (utf8.empty()) return L"";
  int needed = MultiByteToWideChar(CP_UTF8, 0, utf8.data(),
                                   static_cast<int>(utf8.size()), nullptr, 0);
  if (needed <= 0) return L"";
  std::wstring wide(static_cast<size_t>(needed), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()),
                      wide.data(), needed);
  return wide;
}

std::wstring ResolveLocalAppDataBase() {
  wchar_t buffer[MAX_PATH] = {};
  DWORD len = GetEnvironmentVariableW(L"LOCALAPPDATA", buffer, MAX_PATH);
  std::wstring base;
  if (len > 0 && len < MAX_PATH) {
    base.assign(buffer, len);
  } else {
    PWSTR known = nullptr;
    if (SUCCEEDED(SHGetKnownFolderPath(FOLDERID_LocalAppData, 0, nullptr, &known)) &&
        known != nullptr) {
      base.assign(known);
      CoTaskMemFree(known);
    }
  }
  return base;
}

std::wstring ResolvePointerFilePath() {
  std::wstring base = ResolveLocalAppDataBase();
  if (base.empty()) return L"";
  std::wstring root = base + L"\\LettList";
  SHCreateDirectoryExW(nullptr, root.c_str(), nullptr);
  return root + L"\\flutter_storage.txt";
}

std::wstring ResolveDefaultStoragePath() {
  std::wstring base = ResolveLocalAppDataBase();
  if (base.empty()) return L"";
  std::wstring path = base + L"\\LettList\\flutter";
  SHCreateDirectoryExW(nullptr, path.c_str(), nullptr);
  return path;
}

bool IsUsableDirectory(const std::wstring& path) {
  if (path.empty()) return false;
  SHCreateDirectoryExW(nullptr, path.c_str(), nullptr);
  DWORD attr = GetFileAttributesW(path.c_str());
  return attr != INVALID_FILE_ATTRIBUTES && (attr & FILE_ATTRIBUTE_DIRECTORY) != 0;
}

std::wstring ResolveStoragePath() {
  std::wstring ptr = ResolvePointerFilePath();
  if (!ptr.empty()) {
    std::ifstream in(ptr, std::ios::binary);
    if (in.is_open()) {
      std::string raw((std::istreambuf_iterator<char>(in)),
                      std::istreambuf_iterator<char>());
      while (!raw.empty() &&
             (raw.back() == '\r' || raw.back() == '\n' || raw.back() == ' ' ||
              raw.back() == '\t')) {
        raw.pop_back();
      }
      if (raw.size() >= 3 &&
          static_cast<unsigned char>(raw[0]) == 0xEF &&
          static_cast<unsigned char>(raw[1]) == 0xBB &&
          static_cast<unsigned char>(raw[2]) == 0xBF) {
        raw.erase(0, 3);
      }
      if (!raw.empty()) {
        std::wstring custom = Utf16FromUtf8(raw);
        if (IsUsableDirectory(custom)) {
          return custom;
        }
      }
    }
  }
  return ResolveDefaultStoragePath();
}

bool SaveStoragePointer(const std::string& utf8_path) {
  std::wstring ptr = ResolvePointerFilePath();
  if (ptr.empty()) return false;
  if (utf8_path.empty()) {
    DeleteFileW(ptr.c_str());
    return true;
  }
  std::wstring custom = Utf16FromUtf8(utf8_path);
  if (!IsUsableDirectory(custom)) return false;
  std::ofstream out(ptr, std::ios::binary | std::ios::trunc);
  if (!out.is_open()) return false;
  out.write(utf8_path.data(), static_cast<std::streamsize>(utf8_path.size()));
  out.flush();
  return out.good();
}

std::optional<std::vector<uint8_t>> PickImageBytes(HWND owner) {
  wchar_t file_path[MAX_PATH * 4] = {};
  OPENFILENAMEW ofn{};
  ofn.lStructSize = sizeof(ofn);
  ofn.hwndOwner = owner;
  ofn.lpstrFilter =
      L"Изображения (*.png;*.jpg;*.jpeg;*.webp;*.bmp)\0*.png;*.jpg;*.jpeg;*.webp;*.bmp\0"
      L"Все файлы (*.*)\0*.*\0";
  ofn.lpstrFile = file_path;
  ofn.nMaxFile = static_cast<DWORD>(sizeof(file_path) / sizeof(wchar_t));
  ofn.Flags = OFN_FILEMUSTEXIST | OFN_PATHMUSTEXIST | OFN_NOCHANGEDIR;
  if (!GetOpenFileNameW(&ofn)) {
    return std::nullopt;
  }

  std::ifstream stream(file_path, std::ios::binary | std::ios::ate);
  if (!stream.is_open()) {
    return std::nullopt;
  }
  std::streamoff size = stream.tellg();
  if (size <= 0 || static_cast<size_t>(size) > kMaxImageBytes) {
    return std::nullopt;
  }
  stream.seekg(0, std::ios::beg);
  std::vector<uint8_t> bytes(static_cast<size_t>(size));
  if (!stream.read(reinterpret_cast<char*>(bytes.data()), size)) {
    return std::nullopt;
  }
  return bytes;
}

std::optional<std::string> PickFolderPath(HWND owner) {
  HRESULT hr_init = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE);
  bool did_init = SUCCEEDED(hr_init);

  IFileOpenDialog* dialog = nullptr;
  std::optional<std::string> result;
  HRESULT hr = CoCreateInstance(CLSID_FileOpenDialog, nullptr, CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(&dialog));
  if (SUCCEEDED(hr) && dialog != nullptr) {
    DWORD options = 0;
    if (SUCCEEDED(dialog->GetOptions(&options))) {
      dialog->SetOptions(options | FOS_PICKFOLDERS | FOS_FORCEFILESYSTEM |
                         FOS_PATHMUSTEXIST);
    }
    dialog->SetTitle(L"Выберите папку данных LettList");
    if (SUCCEEDED(dialog->Show(owner))) {
      IShellItem* item = nullptr;
      if (SUCCEEDED(dialog->GetResult(&item)) && item != nullptr) {
        PWSTR path = nullptr;
        if (SUCCEEDED(item->GetDisplayName(SIGDN_FILESYSPATH, &path)) &&
            path != nullptr) {
          result = Utf8FromUtf16(path);
          CoTaskMemFree(path);
        }
        item->Release();
      }
    }
    dialog->Release();
  }

  if (did_init) {
    CoUninitialize();
  }
  return result;
}

struct ClipboardGuard {
  explicit ClipboardGuard(HWND owner) : open(OpenClipboard(owner) != FALSE) {}
  ~ClipboardGuard() {
    if (open) CloseClipboard();
  }
  bool open;
};

std::optional<std::vector<uint8_t>> ReadClipboardImageBytes(HWND owner) {
  ClipboardGuard clip(owner);
  if (!clip.open) return std::nullopt;

  UINT png_fmt = RegisterClipboardFormatW(L"PNG");
  if (png_fmt != 0 && IsClipboardFormatAvailable(png_fmt)) {
    HANDLE handle = GetClipboardData(png_fmt);
    if (handle != nullptr) {
      SIZE_T sz = GlobalSize(handle);
      const void* ptr = GlobalLock(handle);
      if (ptr != nullptr && sz > 0 && sz <= kMaxImageBytes) {
        std::vector<uint8_t> out(sz);
        std::memcpy(out.data(), ptr, sz);
        GlobalUnlock(handle);
        return out;
      }
      if (ptr != nullptr) GlobalUnlock(handle);
    }
  }

  UINT dib_fmt = 0;
  if (IsClipboardFormatAvailable(CF_DIBV5)) {
    dib_fmt = CF_DIBV5;
  } else if (IsClipboardFormatAvailable(CF_DIB)) {
    dib_fmt = CF_DIB;
  }
  if (dib_fmt == 0) return std::nullopt;

  HANDLE handle = GetClipboardData(dib_fmt);
  if (handle == nullptr) return std::nullopt;
  SIZE_T dib_size = GlobalSize(handle);
  const void* ptr = GlobalLock(handle);
  if (ptr == nullptr || dib_size < sizeof(BITMAPINFOHEADER) ||
      dib_size + sizeof(BITMAPFILEHEADER) > kMaxImageBytes) {
    if (ptr != nullptr) GlobalUnlock(handle);
    return std::nullopt;
  }

  BITMAPINFOHEADER bih{};
  std::memcpy(&bih, ptr, sizeof(BITMAPINFOHEADER));
  if (bih.biSize < sizeof(BITMAPINFOHEADER) || bih.biSize > dib_size) {
    GlobalUnlock(handle);
    return std::nullopt;
  }

  DWORD palette_bytes = 0;
  if (bih.biClrUsed > 0) {
    palette_bytes = bih.biClrUsed * 4;
  } else if (bih.biBitCount > 0 && bih.biBitCount <= 8) {
    palette_bytes = (1u << bih.biBitCount) * 4u;
  } else if (bih.biSize == sizeof(BITMAPINFOHEADER) &&
             bih.biCompression == BI_BITFIELDS) {
    palette_bytes = 12;
  }

  DWORD offset = static_cast<DWORD>(sizeof(BITMAPFILEHEADER)) + bih.biSize + palette_bytes;
  if (offset > sizeof(BITMAPFILEHEADER) + dib_size) {
    offset = static_cast<DWORD>(sizeof(BITMAPFILEHEADER)) + bih.biSize;
  }

  BITMAPFILEHEADER bmfh{};
  bmfh.bfType = 0x4D42;  // 'BM'
  bmfh.bfSize = static_cast<DWORD>(sizeof(BITMAPFILEHEADER) + dib_size);
  bmfh.bfOffBits = offset;

  std::vector<uint8_t> bmp(sizeof(BITMAPFILEHEADER) + dib_size);
  std::memcpy(bmp.data(), &bmfh, sizeof(BITMAPFILEHEADER));
  std::memcpy(bmp.data() + sizeof(BITMAPFILEHEADER), ptr, dib_size);
  GlobalUnlock(handle);
  return bmp;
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

  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetupDeviceChannel();
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    if (!start_hidden_) {
      this->Show();
    }
  });
  StartGpuWatch();

  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::SetupDeviceChannel() {
  device_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(),
          "app.lettcups.lettlist/device",
          &flutter::StandardMethodCodec::GetInstance());
  device_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        HandleDeviceCall(call, std::move(result));
      });
}

void FlutterWindow::HandleDeviceCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const std::string& method = call.method_name();
  HWND hwnd = GetHandle();

  if (method == "storage") {
    std::wstring path = ResolveStoragePath();
    if (path.empty()) {
      result->Error("STORAGE", "Could not resolve local app data path.");
      return;
    }
    result->Success(flutter::EncodableValue(Utf8FromUtf16(path.c_str())));
    return;
  }

  if (method == "defaultStorage") {
    std::wstring path = ResolveDefaultStoragePath();
    if (path.empty()) {
      result->Error("STORAGE", "Could not resolve default storage path.");
      return;
    }
    result->Success(flutter::EncodableValue(Utf8FromUtf16(path.c_str())));
    return;
  }

  if (method == "setStoragePath") {
    const auto* path = std::get_if<std::string>(call.arguments());
    if (path == nullptr || !SaveStoragePointer(*path)) {
      result->Error("STORAGE", "Could not save storage folder.");
      return;
    }
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "pickFolder") {
    auto picked = PickFolderPath(hwnd);
    if (!picked) {
      result->Success();
      return;
    }
    result->Success(flutter::EncodableValue(*picked));
    return;
  }

  if (method == "openFolder") {
    const auto* arg = std::get_if<std::string>(call.arguments());
    std::wstring target =
        (arg != nullptr && !arg->empty()) ? Utf16FromUtf8(*arg) : ResolveStoragePath();
    if (target.empty()) {
      result->Error("STORAGE", "Could not resolve folder path.");
      return;
    }
    SHCreateDirectoryExW(nullptr, target.c_str(), nullptr);
    ShellExecuteW(hwnd, L"explore", target.c_str(), nullptr, nullptr, SW_SHOWNORMAL);
    result->Success();
    return;
  }

  if (method == "openUrl") {
    const auto* url = std::get_if<std::string>(call.arguments());
    if (url == nullptr ||
        (url->rfind("http://", 0) != 0 && url->rfind("https://", 0) != 0)) {
      result->Error("INVALID_URL", "Only http and https URLs are allowed.");
      return;
    }
    std::wstring wide_url = Utf16FromUtf8(*url);
    ShellExecuteW(hwnd, L"open", wide_url.c_str(), nullptr, nullptr,
                  SW_SHOWNORMAL);
    result->Success();
    return;
  }

  if (method == "pickAvatar" || method == "pickImage") {
    auto bytes = PickImageBytes(hwnd);
    if (!bytes) {
      result->Success();
      return;
    }
    result->Success(flutter::EncodableValue(*bytes));
    return;
  }

  if (method == "readClipboardImage") {
    auto bytes = ReadClipboardImageBytes(hwnd);
    if (!bytes) {
      result->Success();
      return;
    }
    result->Success(flutter::EncodableValue(*bytes));
    return;
  }

  if (method == "windowMinimize") {
    if (hwnd) ShowWindow(hwnd, SW_MINIMIZE);
    result->Success();
    return;
  }

  if (method == "windowMaximizeToggle") {
    if (hwnd) {
      ShowWindow(hwnd, IsZoomed(hwnd) ? SW_RESTORE : SW_MAXIMIZE);
    }
    result->Success();
    return;
  }

  if (method == "windowIsMaximized") {
    bool zoomed = hwnd != nullptr && IsZoomed(hwnd) != FALSE;
    result->Success(flutter::EncodableValue(zoomed));
    return;
  }

  if (method == "windowClose") {
    HideToTray();
    result->Success();
    return;
  }

  if (method == "windowExit") {
    RequestExit();
    result->Success();
    return;
  }

  if (method == "windowStartDrag") {
    if (hwnd) {
      ReleaseCapture();
      SendMessageW(hwnd, WM_NCLBUTTONDOWN, HTCAPTION, 0);
    }
    result->Success();
    return;
  }

  if (method == "windowSetAlwaysOnTop") {
    const auto* topmost = std::get_if<bool>(call.arguments());
    bool enabled = topmost != nullptr && *topmost;
    if (hwnd) {
      SetWindowPos(hwnd, enabled ? HWND_TOPMOST : HWND_NOTOPMOST, 0, 0, 0, 0,
                   SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
    }
    result->Success();
    return;
  }

  if (method == "trimMemory") {
    SetProcessWorkingSetSize(GetCurrentProcess(), static_cast<SIZE_T>(-1),
                             static_cast<SIZE_T>(-1));
    result->Success();
    return;
  }

  if (method == "alerts" || method == "enableAlerts") {
    result->Success();
    return;
  }

  result->NotImplemented();
}

void FlutterWindow::OnVisibilityChanged(bool visible) {
  if (device_channel_) {
    device_channel_->InvokeMethod(
        "windowVisibilityChanged",
        std::make_unique<flutter::EncodableValue>(visible));
  }
}

void FlutterWindow::RequestExit() {
  if (exit_requested_) return;
  HWND hwnd = GetHandle();
  if (!hwnd || !device_channel_ || gpu_lost_) {
    ExitApplication();
    return;
  }
  exit_requested_ = true;
  // The window goes away at once; the process stays until the last edits are
  // on disk. The timer covers a Dart side that never answers.
  ShowWindow(hwnd, SW_HIDE);
  SetTimer(hwnd, kExitTimer, kExitTimeoutMs, nullptr);
  device_channel_->InvokeMethod(
      "flush", nullptr,
      std::make_unique<flutter::MethodResultFunctions<flutter::EncodableValue>>(
          [this](const flutter::EncodableValue*) { FinishExit(); },
          [this](const std::string&, const std::string&,
                 const flutter::EncodableValue*) { FinishExit(); },
          [this]() { FinishExit(); }));
}

void FlutterWindow::FinishExit() {
  HWND hwnd = GetHandle();
  if (hwnd) {
    KillTimer(hwnd, kExitTimer);
    // Leave the engine callback first: exiting destroys the engine.
    PostMessageW(hwnd, kFinishExitMessage, 0, 0);
  }
}

void FlutterWindow::StartGpuWatch() {
  started_at_ = GetTickCount64();
  IDXGIAdapter* raw_adapter = nullptr;
  if (!flutter_controller_->engine()->GetGraphicsAdapter(&raw_adapter) ||
      raw_adapter == nullptr) {
    return;  // Software rendering: there is no GPU device to lose.
  }
  Microsoft::WRL::ComPtr<IDXGIAdapter> adapter;
  adapter.Attach(raw_adapter);
  // The probe lives on the adapter Flutter already renders with, so it
  // keeps no extra GPU awake. It never draws anything.
  HRESULT hr = D3D11CreateDevice(adapter.Get(), D3D_DRIVER_TYPE_UNKNOWN,
                                 nullptr, 0, nullptr, 0, D3D11_SDK_VERSION,
                                 gpu_probe_.GetAddressOf(), nullptr, nullptr);
  if (FAILED(hr)) {
    gpu_probe_.Reset();
    return;
  }
  SetTimer(GetHandle(), kGpuProbeTimer, kGpuProbeIntervalMs, nullptr);
}

void FlutterWindow::CheckGpu() {
  if (gpu_lost_) return;
  bool lost = gpu_probe_ && FAILED(gpu_probe_->GetDeviceRemovedReason());
  wchar_t simulate[8] = {};
  if (!lost &&
      GetEnvironmentVariableW(L"LETTLIST_SIMULATE_GPU_LOSS", simulate, 8) > 0 &&
      simulate[0] == L'1' && GetTickCount64() - started_at_ > 8000) {
    lost = true;  // Manual test hook for the recovery path.
  }
  if (lost) {
    OnGpuLost();
  }
}

bool FlutterWindow::CanRelaunchAfterGpuLoss() const {
  return gpu_relaunch_count_ == 0 ||
         GetTickCount64() - started_at_ >= kGpuRelaunchCooldownMs;
}

void FlutterWindow::OnGpuLost() {
  gpu_lost_ = true;
  HWND hwnd = GetHandle();
  if (hwnd) KillTimer(hwnd, kGpuProbeTimer);
  gpu_probe_.Reset();
  if (!CanRelaunchAfterGpuLoss()) {
    return;  // Just relaunched and lost the GPU again: stay put, no loop.
  }
  // Dart still runs (only drawing is dead): let it finish writing the
  // library, then relaunch. The timer covers a Dart side that never answers.
  if (hwnd) SetTimer(hwnd, kGpuRecoveryTimer, kGpuRecoveryTimeoutMs, nullptr);
  if (device_channel_) {
    device_channel_->InvokeMethod(
        "gpuLost", nullptr,
        std::make_unique<flutter::MethodResultFunctions<flutter::EncodableValue>>(
            [this](const flutter::EncodableValue*) { FinishGpuRecovery(); },
            [this](const std::string&, const std::string&,
                   const flutter::EncodableValue*) { FinishGpuRecovery(); },
            [this]() { FinishGpuRecovery(); }));
  }
}

void FlutterWindow::FinishGpuRecovery() {
  if (gpu_recovery_done_) return;
  gpu_recovery_done_ = true;
  HWND hwnd = GetHandle();
  if (hwnd) {
    KillTimer(hwnd, kGpuRecoveryTimer);
    // Leave the engine callback first: the relaunch destroys the engine.
    PostMessageW(hwnd, kGpuRelaunchMessage, 0, 0);
  }
}

void FlutterWindow::RelaunchAfterGpuLoss() {
  HWND hwnd = GetHandle();

  wchar_t exe[MAX_PATH * 4] = {};
  DWORD len = GetModuleFileNameW(nullptr, exe, MAX_PATH * 4);
  if (len == 0 || len >= MAX_PATH * 4) return;
  bool hidden = hwnd == nullptr || !IsWindowVisible(hwnd) || IsIconic(hwnd);
  std::wstring cmd = L"\"" + std::wstring(exe) + L"\" --gpu-relaunch=" +
                     std::to_wstring(gpu_relaunch_count_ + 1);
  if (hidden) cmd += L" --start-hidden";
  STARTUPINFOW si{};
  si.cb = sizeof(si);
  PROCESS_INFORMATION pi{};
  if (!CreateProcessW(exe, cmd.data(), nullptr, nullptr, FALSE, 0, nullptr,
                      nullptr, &si, &pi)) {
    return;  // Keep the frozen window rather than vanish without a successor.
  }
  CloseHandle(pi.hThread);
  CloseHandle(pi.hProcess);
  // The new process waits for this one's single-instance mutex.
  ExitApplication();
}

void FlutterWindow::OnDestroy() {
  device_channel_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_TIMER:
      if (wparam == kGpuProbeTimer) {
        CheckGpu();
        return 0;
      }
      if (wparam == kExitTimer) {
        FinishExit();
        return 0;
      }
      if (wparam == kGpuRecoveryTimer) {
        FinishGpuRecovery();
        return 0;
      }
      break;

    case kFinishExitMessage:
      ExitApplication();
      return 0;

    case kGpuRelaunchMessage:
      RelaunchAfterGpuLoss();
      return 0;

    case WM_POWERBROADCAST:
      if (wparam == PBT_APMRESUMEAUTOMATIC || wparam == PBT_APMRESUMESUSPEND) {
        CheckGpu();
      }
      break;

    case WM_DISPLAYCHANGE:
      CheckGpu();
      break;

    case WM_FONTCHANGE:
      if (flutter_controller_) {
        flutter_controller_->engine()->ReloadSystemFonts();
      }
      break;

    case WM_SIZE:
      if (wparam == SIZE_MINIMIZED) {
        if (!minimized_) {
          minimized_ = true;
          OnVisibilityChanged(false);
        }
      } else if (wparam == SIZE_MAXIMIZED || wparam == SIZE_RESTORED) {
        if (minimized_) {
          minimized_ = false;
          OnVisibilityChanged(true);
        }
        if (device_channel_) {
          device_channel_->InvokeMethod(
              "windowMaximizedChanged",
              std::make_unique<flutter::EncodableValue>(
                  wparam == SIZE_MAXIMIZED));
        }
      }
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
