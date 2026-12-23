#ifndef RUNNER_WIN32_WINDOW_H_
#define RUNNER_WIN32_WINDOW_H_

#include <windows.h>
#include <shellapi.h>

#include <functional>
#include <memory>
#include <string>

// A class abstraction for a high DPI-aware Win32 Window. Intended to be
// inherited from by classes that wish to specialize with custom
// rendering and input handling.
class Win32Window {
 public:
  static constexpr UINT kTrayCallbackMessage = WM_APP + 1;
  static constexpr UINT kRevealWindowMessage = WM_APP + 2;

  struct Point {
    unsigned int x;
    unsigned int y;
    Point(unsigned int x, unsigned int y) : x(x), y(y) {}
  };

  struct Size {
    unsigned int width;
    unsigned int height;
    Size(unsigned int width, unsigned int height)
        : width(width), height(height) {}
  };

  Win32Window();
  virtual ~Win32Window();

  bool Create(const std::wstring& title, const Point& origin, const Size& size);
  bool Show();
  void Reveal();
  void HideToTray();
  void ExitApplication();
  void Destroy();
  void SetChildContent(HWND content);
  HWND GetHandle();
  void SetQuitOnClose(bool quit_on_close);
  void SetHideOnClose(bool hide_on_close);
  RECT GetClientArea();

 protected:
  virtual LRESULT MessageHandler(HWND window,
                                 UINT const message,
                                 WPARAM const wparam,
                                 LPARAM const lparam) noexcept;
  virtual bool OnCreate();
  virtual void OnDestroy();
  virtual void OnVisibilityChanged(bool visible);

  // The user asked to quit. Subclasses may finish pending work first, but
  // must end up calling ExitApplication().
  virtual void RequestExit();

 private:
  friend class WindowClassRegistrar;

  static LRESULT CALLBACK WndProc(HWND const window,
                                  UINT const message,
                                  WPARAM const wparam,
                                  LPARAM const lparam) noexcept;
  static Win32Window* GetThisFromHandle(HWND const window) noexcept;
  static void UpdateTheme(HWND const window);
  void CreateTrayIcon();
  void RemoveTrayIcon();
  void ShowTrayMenu();

  bool quit_on_close_ = false;
  bool hide_on_close_ = false;
  bool exiting_ = false;
  bool tray_added_ = false;
  NOTIFYICONDATAW tray_data_{};
  // Hidden helper window that owns the tray menu, so a right click does not
  // activate (and bring forward) the main window.
  HWND tray_menu_owner_ = nullptr;

  HWND window_handle_ = nullptr;
  HWND child_content_ = nullptr;
};

#endif  // RUNNER_WIN32_WINDOW_H_
