#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <cwchar>
#include <string>

#include "flutter_window.h"
#include "utils.h"

namespace {
constexpr const wchar_t kSingleInstanceMutex[] = L"Local\\LettList-Flutter-Windows";
constexpr UINT kRevealMessage = WM_APP + 2;
constexpr DWORD kRelaunchWaitMs = 20000;

// --gpu-relaunch=N: started by a previous instance whose GPU device was lost.
int ParseGpuRelaunchCount(const wchar_t* command_line) {
  const wchar_t* key = L"--gpu-relaunch=";
  const wchar_t* found =
      command_line != nullptr ? std::wcsstr(command_line, key) : nullptr;
  if (found == nullptr) return 0;
  int count = _wtoi(found + std::wcslen(key));
  return count > 0 ? count : 0;
}
}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t* command_line, _In_ int show_command) {
  const int gpu_relaunch_count = ParseGpuRelaunchCount(command_line);
  const bool start_hidden =
      command_line != nullptr && std::wcsstr(command_line, L"--start-hidden");
  HANDLE mutex = ::CreateMutexW(nullptr, TRUE, kSingleInstanceMutex);
  const bool already_running =
      mutex != nullptr && ::GetLastError() == ERROR_ALREADY_EXISTS;
  if (already_running && gpu_relaunch_count > 0) {
    // The instance that started us is still closing: take over its mutex.
    DWORD wait = ::WaitForSingleObject(mutex, kRelaunchWaitMs);
    if (wait != WAIT_OBJECT_0 && wait != WAIT_ABANDONED) {
      ::CloseHandle(mutex);
      return EXIT_SUCCESS;
    }
  } else if (already_running) {
    HWND existing = ::FindWindowW(L"LETTLIST_FLUTTER_WINDOW", L"LettList");
    if (existing != nullptr) {
      ::PostMessageW(existing, kRevealMessage, 0, 0);
    }
    ::CloseHandle(mutex);
    return EXIT_SUCCESS;
  }

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  window.SetGpuRelaunchCount(gpu_relaunch_count);
  window.SetStartHidden(start_hidden);
  RECT work_area{};
  ::SystemParametersInfoW(SPI_GETWORKAREA, 0, &work_area, 0);
  const int width = 1180;
  const int height = 840;
  const int area_w = static_cast<int>(work_area.right - work_area.left);
  const int area_h = static_cast<int>(work_area.bottom - work_area.top);
  const unsigned int origin_x = area_w > width
      ? static_cast<unsigned int>(work_area.left + (area_w - width) / 2)
      : 40u;
  const unsigned int origin_y = area_h > height
      ? static_cast<unsigned int>(work_area.top + (area_h - height) / 2)
      : 40u;

  Win32Window::Point origin(origin_x, origin_y);
  Win32Window::Size size(static_cast<unsigned int>(width),
                         static_cast<unsigned int>(height));
  if (!window.Create(L"LettList", origin, size)) {
    if (mutex != nullptr) {
      ::CloseHandle(mutex);
    }
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);
  window.SetHideOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  if (mutex != nullptr) {
    ::CloseHandle(mutex);
  }
  return EXIT_SUCCESS;
}
