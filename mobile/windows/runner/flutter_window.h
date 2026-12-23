#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <d3d11.h>
#include <wrl/client.h>

#include <memory>

#include "win32_window.h"

class FlutterWindow : public Win32Window {
 public:
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

  // Set before Create(): how many times this process chain has already been
  // relaunched after a GPU loss, and whether the first frame should stay
  // hidden in the tray (the previous window was hidden).
  void SetGpuRelaunchCount(int count) { gpu_relaunch_count_ = count; }
  void SetStartHidden(bool hidden) { start_hidden_ = hidden; }

 protected:
  bool OnCreate() override;
  void OnDestroy() override;
  void OnVisibilityChanged(bool visible) override;
  void RequestExit() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  void SetupDeviceChannel();
  void HandleDeviceCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  // GPU device loss: Flutter's ANGLE renderer cannot recover from a removed
  // D3D device, so the window keeps its last frame forever. A tiny D3D11
  // device on the same adapter notices the loss; the app then saves and
  // relaunches itself.
  void StartGpuWatch();
  void FinishExit();
  void CheckGpu();
  void OnGpuLost();
  void FinishGpuRecovery();
  void RelaunchAfterGpuLoss();
  bool CanRelaunchAfterGpuLoss() const;

  flutter::DartProject project_;
  Microsoft::WRL::ComPtr<ID3D11Device> gpu_probe_;
  ULONGLONG started_at_ = 0;
  int gpu_relaunch_count_ = 0;
  bool start_hidden_ = false;
  bool exit_requested_ = false;
  bool gpu_lost_ = false;
  bool gpu_recovery_done_ = false;
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      device_channel_;
  bool minimized_ = false;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
