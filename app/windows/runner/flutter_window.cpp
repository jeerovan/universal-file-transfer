#include <winsock2.h>
#include <ws2tcpip.h>
#include <iphlpapi.h>
#include <shellapi.h>

#include "flutter_window.h"

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <filesystem>
#include <optional>
#include <vector>

#include "flutter/generated_plugin_registrant.h"

namespace {
flutter::EncodableValue LanInterfaces() {
  flutter::EncodableList indexes;
  PMIB_IF_TABLE2 table = nullptr;
  if (GetIfTable2(&table) == NO_ERROR) {
    for (ULONG i = 0; i < table->NumEntries; ++i) {
      const auto& row = table->Table[i];
      if (row.OperStatus != IfOperStatusUp) continue;
      if (row.Type == IF_TYPE_IEEE80211 ||
          (row.Type == IF_TYPE_ETHERNET_CSMACD &&
           row.InterfaceAndOperStatusFlags.HardwareInterface)) {
        indexes.emplace_back(static_cast<int32_t>(row.InterfaceIndex));
      }
    }
    FreeMibTable(table);
  }
  return flutter::EncodableValue(indexes);
}

flutter::EncodableValue LanLinks() {
  flutter::EncodableList links;
  ULONG size = 15000;
  std::vector<unsigned char> buffer(size);
  auto* adapter = reinterpret_cast<IP_ADAPTER_ADDRESSES*>(buffer.data());
  ULONG status = GetAdaptersAddresses(AF_INET, 0, nullptr, adapter, &size);
  if (status == ERROR_BUFFER_OVERFLOW) {
    buffer.resize(size);
    adapter = reinterpret_cast<IP_ADAPTER_ADDRESSES*>(buffer.data());
    status = GetAdaptersAddresses(AF_INET, 0, nullptr, adapter, &size);
  }
  if (status != NO_ERROR) return flutter::EncodableValue(links);
  for (; adapter; adapter = adapter->Next) {
    if (adapter->OperStatus != IfOperStatusUp ||
        (adapter->IfType != IF_TYPE_IEEE80211 &&
         adapter->IfType != IF_TYPE_ETHERNET_CSMACD)) continue;
    MIB_IF_ROW2 row{};
    row.InterfaceIndex = adapter->IfIndex;
    if (GetIfEntry2(&row) != NO_ERROR ||
        !row.InterfaceAndOperStatusFlags.HardwareInterface) continue;
    for (auto* u = adapter->FirstUnicastAddress; u; u = u->Next) {
      auto* addr = reinterpret_cast<sockaddr_in*>(u->Address.lpSockaddr);
      if (!addr || addr->sin_family != AF_INET ||
          u->DadState != IpDadStatePreferred) continue;
      char ip[INET_ADDRSTRLEN];
      if (!inet_ntop(AF_INET, &addr->sin_addr, ip, sizeof(ip))) continue;
      if ((ntohl(addr->sin_addr.s_addr) >> 16) == 0xa9fe) continue;
      links.emplace_back(std::string(ip) + "/" +
                         std::to_string(u->OnLinkPrefixLength));
    }
  }
  return flutter::EncodableValue(links);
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
  flutter::MethodChannel<flutter::EncodableValue> files(
      flutter_controller_->engine()->messenger(), "com.jeerovan.uft/files",
      &flutter::StandardMethodCodec::GetInstance());
  files.SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() != "open") {
      result->NotImplemented();
      return;
    }
    const auto path = std::filesystem::u8path(std::get<std::string>(*call.arguments()));
    SHELLEXECUTEINFOW info{};
    info.cbSize = sizeof(info);
    info.fMask = SEE_MASK_FLAG_NO_UI | SEE_MASK_NOASYNC;
    info.hwnd = GetHandle();
    info.lpVerb = L"open";
    info.lpFile = path.c_str();
    info.nShow = SW_SHOWNORMAL;
    result->Success(flutter::EncodableValue(ShellExecuteExW(&info) != FALSE));
  });
  flutter::MethodChannel<flutter::EncodableValue> wifi(
      flutter_controller_->engine()->messenger(), "com.jeerovan.uft/wifi",
      &flutter::StandardMethodCodec::GetInstance());
  wifi.SetMethodCallHandler([](const auto& call, auto result) {
    if (call.method_name() == "links") {
      result->Success(LanLinks());
    } else if (call.method_name() == "lanInterfaces") {
      result->Success(LanInterfaces());
    } else {
      result->NotImplemented();
    }
  });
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
