#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <dwmapi.h>
#include <wincodec.h>
#include <wrl/client.h>

#include <array>
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <stdexcept>
#include <string>
#include <vector>

namespace haribol::thumbnail_smoke {

using Microsoft::WRL::ComPtr;

constexpr wchar_t fixtureClass[] = L"HaribolThumbnailCaptureSmoke";
constexpr COLORREF firstColor = RGB(218, 26, 34);
constexpr COLORREF secondColor = RGB(29, 208, 43);
constexpr COLORREF coverColor = RGB(24, 39, 215);
constexpr size_t headerSize = 12;
constexpr size_t maxBytes = headerSize + 256 * 1024;
constexpr ULONGLONG helperLimitMs = 1500;

void Require(bool condition, const char* message) {
  if (!condition) throw std::runtime_error(message);
}

void Pass(const char* message) {
  std::printf("PASS: %s\n", message);
  std::fflush(stdout);
}

struct Handle {
  HANDLE value;
  ~Handle() { this->Close(); }
  void Close() {
    if (this->value && this->value != INVALID_HANDLE_VALUE) CloseHandle(this->value);
    this->value = nullptr;
  }
};

struct Window {
  HWND value;
  ~Window() { this->Close(); }
  void Close() {
    if (this->value) DestroyWindow(this->value);
    this->value = nullptr;
  }
};

struct Apartment {
  Apartment() { Require(SUCCEEDED(CoInitializeEx(nullptr, COINIT_MULTITHREADED)), "Initialize COM"); }
  ~Apartment() { CoUninitialize(); }
};

void PaintRect(HDC context, const RECT& rect, COLORREF color) {
  SetDCBrushColor(context, color);
  FillRect(context, &rect, static_cast<HBRUSH>(GetStockObject(DC_BRUSH)));
}

LRESULT CALLBACK WindowProc(HWND hwnd, UINT message, WPARAM wParam, LPARAM lParam) {
  if (message == WM_MOUSEACTIVATE) return MA_NOACTIVATE;
  if (message != WM_PAINT) return DefWindowProcW(hwnd, message, wParam, lParam);
  PAINTSTRUCT paint{};
  HDC context = BeginPaint(hwnd, &paint);
  RECT full{};
  GetClientRect(hwnd, &full);
  if (GetWindowLongPtrW(hwnd, GWLP_USERDATA)) {
    PaintRect(context, full, coverColor);
  } else {
    RECT left{0, 0, full.right / 2, full.bottom};
    RECT right{left.right, 0, full.right, full.bottom};
    PaintRect(context, left, firstColor);
    PaintRect(context, right, secondColor);
  }
  EndPaint(hwnd, &paint);
  return 0;
}

void PaintAndFlush(HWND hwnd) {
  Require(RedrawWindow(hwnd, nullptr, nullptr, RDW_INVALIDATE | RDW_UPDATENOW), "Paint the owned window");
  Require(SUCCEEDED(DwmFlush()), "Flush the display");
}

HWND ShowFixture(int left, int top, int width, int height, bool isCover) {
  const DWORD exStyle = WS_EX_TOPMOST | (isCover ? WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW : 0);
  const DWORD style = isCover ? WS_POPUP : WS_OVERLAPPEDWINDOW;
  Window result{CreateWindowExW(exStyle, fixtureClass, L"Haribol thumbnail test", style, left, top, width, height, nullptr, nullptr, GetModuleHandleW(nullptr), nullptr)};
  Require(result.value != nullptr, "Create the owned test window");
  SetWindowLongPtrW(result.value, GWLP_USERDATA, isCover);
  Require(SetWindowPos(result.value, HWND_TOPMOST, left, top, width, height, SWP_NOACTIVATE | SWP_SHOWWINDOW), "Show the owned test window without activation");
  PaintAndFlush(result.value);
  HWND hwnd = result.value;
  result.value = nullptr;
  return hwnd;
}

struct ChildAttributes {
  std::vector<std::byte> bytes;
  LPPROC_THREAD_ATTRIBUTE_LIST value = nullptr;

  ChildAttributes() {
    SIZE_T size = 0;
    InitializeProcThreadAttributeList(nullptr, 1, 0, &size);
    Require(size > 0, "Read the child attribute size");
    this->bytes.resize(size);
    auto storage = reinterpret_cast<LPPROC_THREAD_ATTRIBUTE_LIST>(this->bytes.data());
    Require(InitializeProcThreadAttributeList(storage, 1, 0, &size), "Initialize the child attribute list");
    this->value = storage;
  }
  ~ChildAttributes() { if (this->value) DeleteProcThreadAttributeList(this->value); }
};

struct Capture {
  std::vector<BYTE> bytes;
  DWORD exitCode = 0;
  ULONGLONG durationMs = 0;
};

Capture RunHelper(const std::wstring& helper, HWND window, DWORD pid) {
  SECURITY_ATTRIBUTES inherit{sizeof(inherit), nullptr, TRUE};
  HANDLE readerHandle = nullptr;
  HANDLE writerHandle = nullptr;
  Require(CreatePipe(&readerHandle, &writerHandle, &inherit, 0), "Create the frame pipe");
  Handle reader{readerHandle};
  Handle writer{writerHandle};
  Handle nullDevice{CreateFileW(L"NUL", GENERIC_READ | GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE, &inherit, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr)};
  Require(nullDevice.value != INVALID_HANDLE_VALUE, "Open the null device for other child streams");
  HANDLE allowed[] = {writer.value, nullDevice.value};
  ChildAttributes attributes;
  Require(UpdateProcThreadAttribute(attributes.value, 0, PROC_THREAD_ATTRIBUTE_HANDLE_LIST, allowed, sizeof(allowed), nullptr, nullptr), "Limit inherited handles to child streams");

  STARTUPINFOEXW startup{};
  startup.StartupInfo.cb = sizeof(startup);
  startup.StartupInfo.dwFlags = STARTF_USESTDHANDLES;
  startup.StartupInfo.hStdOutput = writer.value;
  startup.StartupInfo.hStdError = nullDevice.value;
  startup.StartupInfo.hStdInput = nullDevice.value;
  startup.lpAttributeList = attributes.value;
  auto arguments = L"\"" + helper + L"\" " + std::to_wstring(reinterpret_cast<std::uintptr_t>(window)) + L" " + std::to_wstring(pid);
  PROCESS_INFORMATION child{};
  const auto started = GetTickCount64();
  Require(CreateProcessW(helper.c_str(), arguments.data(), nullptr, nullptr, TRUE, EXTENDED_STARTUPINFO_PRESENT | CREATE_NO_WINDOW, nullptr, nullptr, &startup.StartupInfo, &child), "Start the owned capture helper");
  Handle process{child.hProcess};
  Handle thread{child.hThread};
  writer.Close();

  Capture result;
  try {
    std::array<BYTE, 4096> chunk{};
    for (;;) {
      Require(GetTickCount64() - started < helperLimitMs, "The helper reached the 1500 ms deadline");
      DWORD ready = 0;
      const auto pipeOpen = PeekNamedPipe(reader.value, nullptr, 0, nullptr, &ready, nullptr);
      Require(pipeOpen || GetLastError() == ERROR_BROKEN_PIPE, "Read the frame pipe status");
      if (ready) {
        DWORD received = 0;
        const auto limit = static_cast<DWORD>(chunk.size());
        Require(ReadFile(reader.value, chunk.data(), ready > limit ? limit : ready, &received, nullptr), "Read the frame from memory");
        Require(received && result.bytes.size() + received <= maxBytes, "The frame must fit the pipe size limit");
        result.bytes.insert(result.bytes.end(), chunk.data(), chunk.data() + received);
        continue;
      }
      const auto status = WaitForSingleObject(process.value, 10);
      Require(status == WAIT_OBJECT_0 || status == WAIT_TIMEOUT, "Wait for the owned helper");
      if (status == WAIT_OBJECT_0 && !pipeOpen) break;
      MSG message{};
      while (PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE)) DispatchMessageW(&message);
    }
    Require(GetExitCodeProcess(process.value, &result.exitCode), "Read the helper exit code");
    result.durationMs = GetTickCount64() - started;
    return result;
  } catch (...) {
    if (WaitForSingleObject(process.value, 0) == WAIT_TIMEOUT) {
      TerminateProcess(process.value, 1);
      WaitForSingleObject(process.value, 250);
    }
    throw;
  }
}

void CheckColor(IWICFormatConverter* converter, INT left, INT top, COLORREF expected) {
  WICRect sample{left, top, 1, 1};
  std::array<BYTE, 4> pixel{};
  Require(SUCCEEDED(converter->CopyPixels(&sample, 4, 4, pixel.data())), "Read one JPEG pixel in memory");
  constexpr int tolerance = 24;
  Require(std::abs(pixel[0] - GetBValue(expected)) <= tolerance && std::abs(pixel[1] - GetGValue(expected)) <= tolerance && std::abs(pixel[2] - GetRValue(expected)) <= tolerance, "The frame must show the owned test pattern");
}

void CheckFrame(Capture frame, HWND target, const char* label) {
  if (frame.exitCode != 0) std::printf("DETAIL: helper exit %lu, %zu bytes, %llu ms\n", frame.exitCode, frame.bytes.size(), frame.durationMs);
  Require(frame.exitCode == 0, label);
  Require(frame.bytes.size() > headerSize && std::memcmp(frame.bytes.data(), "THM1", 4) == 0, "Read the THM1 frame header");
  std::uint16_t width = 0;
  std::uint16_t height = 0;
  std::uint32_t payloadSize = 0;
  std::memcpy(&width, frame.bytes.data() + 4, sizeof(width));
  std::memcpy(&height, frame.bytes.data() + 6, sizeof(height));
  std::memcpy(&payloadSize, frame.bytes.data() + 8, sizeof(payloadSize));
  RECT bounds{};
  Require(SUCCEEDED(DwmGetWindowAttribute(target, DWMWA_EXTENDED_FRAME_BOUNDS, &bounds, sizeof(bounds))), "Read the visible window bounds");
  const LONG sourceWidth = bounds.right - bounds.left;
  const LONG sourceHeight = bounds.bottom - bounds.top;
  if (width != sourceWidth / 3 || height != sourceHeight / 3) std::printf("DETAIL: JPEG %ux%u, source %ldx%ld\n", width + 0U, height + 0U, sourceWidth, sourceHeight);
  Require(width == sourceWidth / 3 && height == sourceHeight / 3, "The frame must be one third of the owned window size");
  Require(payloadSize == frame.bytes.size() - headerSize, "The frame length must match the header");

  ComPtr<IWICImagingFactory> factory;
  Require(SUCCEEDED(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(factory.GetAddressOf()))), "Create the JPEG reader");
  ComPtr<IWICStream> stream;
  Require(SUCCEEDED(factory->CreateStream(stream.GetAddressOf())), "Create an in-memory JPEG stream");
  Require(SUCCEEDED(stream->InitializeFromMemory(frame.bytes.data() + headerSize, payloadSize)), "Read the JPEG bytes from memory");
  ComPtr<IWICBitmapDecoder> decoder;
  Require(SUCCEEDED(factory->CreateDecoderFromStream(stream.Get(), nullptr, WICDecodeMetadataCacheOnDemand, decoder.GetAddressOf())), "Decode the JPEG");
  GUID format{};
  Require(SUCCEEDED(decoder->GetContainerFormat(&format)) && format == GUID_ContainerFormatJpeg, "The payload must be JPEG");
  ComPtr<IWICBitmapFrameDecode> image;
  Require(SUCCEEDED(decoder->GetFrame(0, image.GetAddressOf())), "Read the JPEG frame");
  UINT imageWidth = 0;
  UINT imageHeight = 0;
  Require(SUCCEEDED(image->GetSize(&imageWidth, &imageHeight)) && imageWidth == width && imageHeight == height, "The decoded size must match the frame header");
  ComPtr<IWICFormatConverter> converter;
  Require(SUCCEEDED(factory->CreateFormatConverter(converter.GetAddressOf())), "Create the JPEG color converter");
  Require(SUCCEEDED(converter->Initialize(image.Get(), GUID_WICPixelFormat32bppBGR, WICBitmapDitherTypeNone, nullptr, 0, WICBitmapPaletteTypeCustom)), "Convert the decoded frame to BGR");
  RECT client{};
  POINT origin{};
  Require(GetClientRect(target, &client) && ClientToScreen(target, &origin), "Read the client pattern position");
  const LONG firstLeft = origin.x + client.right / 4 - bounds.left;
  const LONG secondLeft = origin.x + client.right * 3 / 4 - bounds.left;
  const LONG sampleTop = origin.y + client.bottom / 2 - bounds.top;
  CheckColor(converter.Get(), firstLeft * width / sourceWidth, sampleTop * height / sourceHeight, firstColor);
  CheckColor(converter.Get(), secondLeft * width / sourceWidth, sampleTop * height / sourceHeight, secondColor);
  std::printf("METRIC: %ux%u, %u bytes, %llu ms\n", imageWidth, imageHeight, payloadSize, frame.durationMs);
  Pass(label);
}

void CheckRejected(const std::wstring& helper, HWND hwnd, DWORD pid, const char* label) {
  const auto result = RunHelper(helper, hwnd, pid);
  if (result.exitCode == 0 || !result.bytes.empty()) std::printf("DETAIL: helper exit %lu, %zu bytes, %llu ms\n", result.exitCode, result.bytes.size(), result.durationMs);
  Require(result.exitCode != 0 && result.bytes.empty(), label);
  Pass(label);
}

void Run(const std::wstring& helper) {
  Require(SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2), "Use exact physical window dimensions");
  Apartment apartment;
  const HWND foreground = GetForegroundWindow();
  WNDCLASSW fixture{};
  fixture.lpfnWndProc = WindowProc;
  fixture.hInstance = GetModuleHandleW(nullptr);
  fixture.lpszClassName = fixtureClass;
  Require(RegisterClassW(&fixture) != 0, "Register the owned window class");
  MONITORINFO screen{sizeof(screen)};
  Require(GetMonitorInfoW(MonitorFromPoint(POINT{}, MONITOR_DEFAULTTOPRIMARY), &screen), "Find a small area for the test window");
  const int left = screen.rcWork.right - 260;
  const int top = screen.rcWork.bottom - 190;
  const auto ownPid = GetCurrentProcessId();
  Window target{ShowFixture(left, top, 172, 136, false)};
  CheckFrame(RunHelper(helper, target.value, ownPid), target.value, "Visible window: reduced JPEG has the test pattern");
  CheckRejected(helper, target.value, MAXDWORD, "Wrong PID: no frame returned");

  Require(SetWindowPos(target.value, nullptr, left, top, 224, 160, SWP_NOACTIVATE | SWP_NOZORDER), "Resize only the owned window");
  PaintAndFlush(target.value);
  CheckFrame(RunHelper(helper, target.value, ownPid), target.value, "Resized window: frame uses the new size");
  {
    Window cover{ShowFixture(left, top, 224, 160, true)};
    Require(WindowFromPoint({left + 112, top + 80}) == cover.value, "The second test window must cover the target");
    CheckFrame(RunHelper(helper, target.value, ownPid), target.value, "Covered window: frame omits the blue cover");
  }

  SetWindowLongPtrW(target.value, GWL_EXSTYLE, GetWindowLongPtrW(target.value, GWL_EXSTYLE) | WS_EX_LAYERED);
  Require(SetLayeredWindowAttributes(target.value, 0, 255, LWA_ALPHA), "Keep the protected fixture opaque");
  Require(SetWindowDisplayAffinity(target.value, WDA_EXCLUDEFROMCAPTURE), "Protect the test window from capture");
  DWORD affinity = WDA_NONE;
  Require(GetWindowDisplayAffinity(target.value, &affinity) && affinity == WDA_EXCLUDEFROMCAPTURE, "Read the fixture protection");
  PaintAndFlush(target.value);
  CheckRejected(helper, target.value, ownPid, "Protected window: no frame returned");
  Require(SetWindowDisplayAffinity(target.value, WDA_NONE), "Remove the fixture protection before the minimize check");
  ShowWindow(target.value, SW_SHOWMINNOACTIVE);
  Require(IsIconic(target.value), "Minimize only the owned test window");
  CheckRejected(helper, target.value, ownPid, "Minimized window: no frame returned");
  const HWND closed = target.value;
  target.Close();
  Require(!IsWindow(closed), "Destroy the owned test window");
  CheckRejected(helper, closed, ownPid, "Closed window: no frame returned");
  Require(GetForegroundWindow() == foreground, "Foreground stayed unchanged");
  Pass("Foreground stayed unchanged");
}

} // namespace haribol::thumbnail_smoke

int wmain(int argc, wchar_t** argv) {
  if (argc != 2 || !std::filesystem::path(argv[1]).is_absolute()) {
    std::puts("FAIL: Pass the absolute path of the capture helper");
    return 2;
  }
  try {
    haribol::thumbnail_smoke::Run(argv[1]);
    std::puts("THUMBNAIL SMOKE PASSED");
    return 0;
  } catch (const std::exception& error) {
    std::printf("FAIL: %s\n", error.what());
    return 1;
  }
}
