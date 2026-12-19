#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <d3d11.h>
#include <dwmapi.h>
#include <objidl.h>
#include <wincodec.h>
#include <windows.graphics.capture.interop.h>
#include <windows.graphics.directx.direct3d11.interop.h>
#include <winrt/Windows.Foundation.Metadata.h>
#include <winrt/Windows.Graphics.Capture.h>

#include <algorithm>
#include <cstdint>
#include <limits>
#include <memory>
#include <cwchar>

namespace haribol::thumbnail {

using winrt::Windows::Graphics::Capture::Direct3D11CaptureFramePool;
using winrt::Windows::Graphics::Capture::GraphicsCaptureItem;
using winrt::Windows::Graphics::Capture::GraphicsCaptureSession;
using winrt::Windows::Graphics::DirectX::DirectXPixelFormat;
using winrt::Windows::Graphics::DirectX::Direct3D11::IDirect3DDevice;

constexpr DWORD frameWaitMs = 600;
constexpr std::uint64_t maxSourcePixels = 16'777'216;
constexpr std::uint32_t maxImageBytes = 256 * 1024;

enum CaptureExit : int {
  invalidArguments = 2, unavailableTarget = 3, unsupportedCapture = 4, missingFrame = 5,
  changedSize = 6, rejectedImage = 7, pipeFailure = 8, unexpectedFailure = 9,
  createItem = 10, createDevice = 11, configureCapture = 12, waitForFrame = 13, copyFrame = 14,
  closeCapture = 15, prepareImage = 16, prepareEncoder = 17, writeImage = 18, bindItem = 19, readSize = 20, invalidSurface = 21
};

struct ThumbnailHeader {
  char magic[4] = {'T', 'H', 'M', '1'};
  std::uint16_t width = 0;
  std::uint16_t height = 0;
  std::uint32_t byteCount = 0;
};
static_assert(sizeof(ThumbnailHeader) == 12);

struct ComApartment {
  ComApartment() { winrt::init_apartment(); }
  ~ComApartment() { winrt::uninit_apartment(); }
};

// One Direct3D device for every capture of a serve session. A failed capture drops it, and the next request creates a new one.
struct CaptureDevice {
  winrt::com_ptr<ID3D11Device> device;
  winrt::com_ptr<ID3D11DeviceContext> context;
  IDirect3DDevice direct3D{nullptr};

  void Ensure() {
    if (this->device) return;
    winrt::check_hresult(D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr, D3D11_CREATE_DEVICE_BGRA_SUPPORT, nullptr, 0, D3D11_SDK_VERSION, this->device.put(), nullptr, this->context.put()));
    winrt::com_ptr<IInspectable> inspectable;
    winrt::check_hresult(CreateDirect3D11DeviceFromDXGIDevice(this->device.as<IDXGIDevice>().get(), inspectable.put()));
    this->direct3D = inspectable.as<IDirect3DDevice>();
  }

  void Reset() {
    this->direct3D = nullptr;
    this->context = nullptr;
    this->device = nullptr;
  }
};

struct MappedPixels {
  ID3D11DeviceContext* context;
  ID3D11Texture2D* staging;
  ~MappedPixels() { this->context->Unmap(this->staging, 0); }
};

template <typename UInt>
bool ParseDecimal(const wchar_t* text, UInt& value) {
  value = 0;
  for (; *text; ++text) {
    if (*text < L'0' || *text > L'9') return false;
    auto digit = static_cast<UInt>(*text - L'0');
    if (value > (std::numeric_limits<UInt>::max() - digit) / 10) return false;
    value = value * 10 + digit;
  }
  return value != 0;
}

bool IsTargetAvailable(HWND window, DWORD expectedPid) {
  DWORD livePid = 0;
  if (!GetWindowThreadProcessId(window, &livePid) || livePid != expectedPid || GetAncestor(window, GA_ROOT) != window) return false;
  if (!IsWindowVisible(window) || IsIconic(window) || IsHungAppWindow(window)) return false;
  DWORD cloaked = 0;
  if (FAILED(DwmGetWindowAttribute(window, DWMWA_CLOAKED, &cloaked, sizeof(cloaked))) || cloaked) return false;
  DWORD affinity = WDA_NONE;
  return !GetWindowDisplayAffinity(window, &affinity) || affinity == WDA_NONE;
}

bool IsSourceSizeSafe(int width, int height) {
  return width >= 3 && height >= 3 && static_cast<std::uint64_t>(width) * height <= maxSourcePixels;
}

bool ContainsVisibleColor(const D3D11_MAPPED_SUBRESOURCE& pixels, UINT width, UINT height) {
  auto row = static_cast<const BYTE*>(pixels.pData);
  for (UINT rowIndex = 0; rowIndex < height; ++rowIndex, row += pixels.RowPitch) {
    for (UINT columnIndex = 0; columnIndex < width; ++columnIndex) {
      auto pixel = row + columnIndex * 4;
      if (pixel[3] && (pixel[0] || pixel[1] || pixel[2])) return true;
    }
  }
  return false;
}

winrt::com_ptr<IStream> EncodeJpeg(const D3D11_MAPPED_SUBRESOURCE& pixels, UINT width, UINT height, ThumbnailHeader& header, CaptureExit& failure) {
  auto scale = std::min({1.0 / 3.0, 1280.0 / width, 720.0 / height});
  header.width = static_cast<std::uint16_t>(width * scale);
  header.height = static_cast<std::uint16_t>(height * scale);
  if (!header.width || !header.height || !ContainsVisibleColor(pixels, width, height)) return {};

  failure = prepareImage;
  auto factory = winrt::create_instance<IWICImagingFactory>(CLSID_WICImagingFactory, CLSCTX_INPROC_SERVER);
  winrt::com_ptr<IWICBitmap> bitmap;
  winrt::check_hresult(factory->CreateBitmapFromMemory(width, height, GUID_WICPixelFormat32bppPBGRA, pixels.RowPitch, pixels.RowPitch * (height - 1) + width * 4, static_cast<BYTE*>(pixels.pData), bitmap.put()));
  winrt::com_ptr<IWICBitmapScaler> scaled;
  winrt::check_hresult(factory->CreateBitmapScaler(scaled.put()));
  winrt::check_hresult(scaled->Initialize(bitmap.get(), header.width, header.height, WICBitmapInterpolationModeFant));

  winrt::com_ptr<IWICFormatConverter> converter;
  winrt::check_hresult(factory->CreateFormatConverter(converter.put()));
  winrt::check_hresult(converter->Initialize(scaled.get(), GUID_WICPixelFormat24bppBGR, WICBitmapDitherTypeNone, nullptr, 0, WICBitmapPaletteTypeCustom));
  failure = prepareEncoder;
  winrt::com_ptr<IStream> stream;
  winrt::check_hresult(CreateStreamOnHGlobal(nullptr, TRUE, stream.put()));
  winrt::com_ptr<IWICBitmapEncoder> encoder;
  winrt::check_hresult(factory->CreateEncoder(GUID_ContainerFormatJpeg, nullptr, encoder.put()));
  winrt::check_hresult(encoder->Initialize(stream.get(), WICBitmapEncoderNoCache));
  winrt::com_ptr<IWICBitmapFrameEncode> frame;
  winrt::check_hresult(encoder->CreateNewFrame(frame.put(), nullptr));
  winrt::check_hresult(frame->Initialize(nullptr));
  winrt::check_hresult(frame->SetSize(header.width, header.height));
  WICPixelFormatGUID pixelFormat = GUID_WICPixelFormat24bppBGR;
  winrt::check_hresult(frame->SetPixelFormat(&pixelFormat));
  if (pixelFormat != GUID_WICPixelFormat24bppBGR) return {};
  failure = writeImage;
  winrt::check_hresult(frame->WriteSource(converter.get(), nullptr));
  winrt::check_hresult(frame->Commit());
  winrt::check_hresult(encoder->Commit());

  STATSTG stat{};
  winrt::check_hresult(stream->Stat(&stat, STATFLAG_NONAME));
  if (!stat.cbSize.QuadPart || stat.cbSize.QuadPart > maxImageBytes) return {};
  header.byteCount = static_cast<std::uint32_t>(stat.cbSize.QuadPart);
  return stream;
}

// A GDI bitmap that PrintWindow draws into. The pixels are BGRA, top row first.
struct PrintBitmap {
  HDC memory = nullptr;
  HBITMAP bitmap = nullptr;
  HGDIOBJ previous = nullptr;
  BYTE* bits = nullptr;

  PrintBitmap(int width, int height) {
    this->memory = CreateCompatibleDC(nullptr);
    BITMAPINFO info{};
    info.bmiHeader.biSize = sizeof(info.bmiHeader);
    info.bmiHeader.biWidth = width;
    info.bmiHeader.biHeight = -height;
    info.bmiHeader.biPlanes = 1;
    info.bmiHeader.biBitCount = 32;
    void* data = nullptr;
    if (this->memory) this->bitmap = CreateDIBSection(this->memory, &info, DIB_RGB_COLORS, &data, nullptr, 0);
    if (!this->bitmap) return;
    this->bits = static_cast<BYTE*>(data);
    this->previous = SelectObject(this->memory, this->bitmap);
  }
  PrintBitmap(const PrintBitmap&) = delete;
  PrintBitmap& operator=(const PrintBitmap&) = delete;
  ~PrintBitmap() {
    if (this->previous) SelectObject(this->memory, this->previous);
    if (this->bitmap) DeleteObject(this->bitmap);
    if (this->memory) DeleteDC(this->memory);
  }
};

// Windows Graphics Capture gives no picture of a window outside every monitor. PrintWindow asks DWM for the last content of that window. It does not move, show, or activate the window.
// A window that stops answering blocks this call. The parent then stops the helper at its reply timeout.
winrt::com_ptr<IStream> PrintHiddenWindow(HWND window, ThumbnailHeader& header, CaptureExit& failure) {
  constexpr UINT renderFullContent = 2; // PW_RENDERFULLCONTENT.
  constexpr int maxInvisibleBorder = 12;
  failure = changedSize;
  RECT area{};
  if (!GetWindowRect(window, &area)) return {};
  const int width = area.right - area.left;
  const int height = area.bottom - area.top;
  if (!IsSourceSizeSafe(width, height)) return {};
  failure = copyFrame;
  PrintBitmap picture(width, height);
  if (!picture.bits || !PrintWindow(window, picture.memory, renderFullContent)) return {};
  GdiFlush();

  failure = rejectedImage;
  auto pixels = reinterpret_cast<std::uint32_t*>(picture.bits);
  const auto pixelCount = static_cast<std::size_t>(width) * height;
  for (std::size_t index = 0; index < pixelCount; ++index) pixels[index] |= 0xFF000000; // GDI does not write alpha.
  auto isBlackLine = [&](std::size_t start, std::size_t step, int count) {
    for (int index = 0; index < count; ++index) {
      if (pixels[start + step * index] != 0xFF000000) return false;
    }
    return true;
  };
  // The window rectangle includes the invisible resize border, which is black here.
  const auto stride = static_cast<std::size_t>(width);
  int left = 0, top = 0, right = width, bottom = height;
  while (left < maxInvisibleBorder && left < right - 3 && isBlackLine(left, stride, height)) ++left;
  while (width - right < maxInvisibleBorder && right > left + 3 && isBlackLine(static_cast<std::size_t>(right) - 1, stride, height)) --right;
  while (top < maxInvisibleBorder && top < bottom - 3 && isBlackLine(stride * top, 1, width)) ++top;
  while (height - bottom < maxInvisibleBorder && bottom > top + 3 && isBlackLine(stride * (static_cast<std::size_t>(bottom) - 1), 1, width)) --bottom;

  // A program that dropped its content while hidden gives one flat color. The icon card is better than that.
  constexpr int samples = 64;
  const auto firstColor = pixels[stride * (top + (bottom - top) / (2 * samples)) + left + (right - left) / (2 * samples)];
  bool isFlat = true;
  for (int rowIndex = 0; isFlat && rowIndex < samples; ++rowIndex) {
    const auto row = stride * (top + (bottom - top) * (2 * rowIndex + 1) / (2 * samples));
    for (int columnIndex = 0; isFlat && columnIndex < samples; ++columnIndex) isFlat = pixels[row + left + (right - left) * (2 * columnIndex + 1) / (2 * samples)] == firstColor;
  }
  if (isFlat) return {};

  D3D11_MAPPED_SUBRESOURCE mapped{};
  mapped.pData = pixels + stride * top + left;
  mapped.RowPitch = static_cast<UINT>(stride * 4);
  return EncodeJpeg(mapped, static_cast<UINT>(right - left), static_cast<UINT>(bottom - top), header, failure);
}

winrt::com_ptr<IStream> CaptureWindow(HWND window, DWORD expectedPid, CaptureDevice& captureDevice, ThumbnailHeader& header, CaptureExit& failure) {
  using winrt::Windows::Foundation::Metadata::ApiInformation;
  using Windows::Graphics::DirectX::Direct3D11::IDirect3DDxgiInterfaceAccess;
  failure = unsupportedCapture;
  if (!GraphicsCaptureSession::IsSupported() || !ApiInformation::IsPropertyPresent(L"Windows.Graphics.Capture.GraphicsCaptureSession", L"IsCursorCaptureEnabled")) return {};
  failure = createItem;
  auto factory = winrt::get_activation_factory<GraphicsCaptureItem, IGraphicsCaptureItemInterop>();
  GraphicsCaptureItem item{nullptr};
  failure = bindItem;
  winrt::check_hresult(factory->CreateForWindow(window, winrt::guid_of<GraphicsCaptureItem>(), winrt::put_abi(item)));
  failure = readSize;
  auto size = item.Size();
  if (!IsSourceSizeSafe(size.Width, size.Height)) {
    failure = changedSize;
    return {};
  }

  failure = createDevice;
  captureDevice.Ensure();
  auto device = captureDevice.device;
  auto context = captureDevice.context;
  failure = configureCapture;
  auto pool = Direct3D11CaptureFramePool::CreateFreeThreaded(captureDevice.direct3D, DirectXPixelFormat::B8G8R8A8UIntNormalized, 1, size);
  auto session = pool.CreateCaptureSession(item);
  session.IsCursorCaptureEnabled(false);
  if (ApiInformation::IsPropertyPresent(L"Windows.Graphics.Capture.GraphicsCaptureSession", L"IncludeSecondaryWindows")) session.IncludeSecondaryWindows(false);

  auto ready = std::make_shared<winrt::handle>(CreateEventW(nullptr, TRUE, FALSE, nullptr));
  failure = unavailableTarget;
  if (!*ready || !IsTargetAvailable(window, expectedPid)) return {};
  failure = waitForFrame;
  auto connection = pool.FrameArrived(winrt::auto_revoke, [ready](auto const&, auto const&) noexcept { SetEvent(ready->get()); });
  session.StartCapture();
  auto waitResult = WaitForSingleObject(ready->get(), frameWaitMs);
  connection.revoke();
  auto frame = waitResult == WAIT_OBJECT_0 ? pool.TryGetNextFrame() : nullptr;
  if (!frame) {
    failure = missingFrame;
    pool.Close();
    session.Close();
    return {};
  }

  failure = changedSize;
  auto content = frame.ContentSize();
  if (!IsSourceSizeSafe(content.Width, content.Height)) return {};
  const auto contentWidth = static_cast<UINT>(content.Width);
  const auto contentHeight = static_cast<UINT>(content.Height);
  winrt::com_ptr<ID3D11Texture2D> texture;
  winrt::check_hresult(frame.Surface().as<IDirect3DDxgiInterfaceAccess>()->GetInterface(__uuidof(ID3D11Texture2D), texture.put_void()));
  D3D11_TEXTURE2D_DESC desc{};
  texture->GetDesc(&desc);
  failure = invalidSurface;
  if (desc.Width < contentWidth || desc.Height < contentHeight || static_cast<std::uint64_t>(desc.Width) * desc.Height > maxSourcePixels || desc.Format != DXGI_FORMAT_B8G8R8A8_UNORM) return {};
  failure = copyFrame;
  desc.Usage = D3D11_USAGE_STAGING;
  desc.BindFlags = 0;
  desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
  desc.MiscFlags = 0;
  winrt::com_ptr<ID3D11Texture2D> staging;
  winrt::check_hresult(device->CreateTexture2D(&desc, nullptr, staging.put()));
  context->CopyResource(staging.get(), texture.get());
  D3D11_MAPPED_SUBRESOURCE pixels{};
  winrt::check_hresult(context->Map(staging.get(), 0, D3D11_MAP_READ, 0, &pixels));
  MappedPixels mapped{context.get(), staging.get()};
  failure = closeCapture;
  texture = nullptr;
  frame.Close();
  pool.Close();
  session.Close();
  failure = rejectedImage;
  return EncodeJpeg(pixels, contentWidth, contentHeight, header, failure);
}

bool WriteBytes(HANDLE pipe, const void* data, DWORD size) {
  auto cursor = static_cast<const BYTE*>(data);
  while (size) {
    DWORD written = 0;
    if (!WriteFile(pipe, cursor, size, &written, nullptr) || !written) return false;
    size -= written;
    cursor += written;
  }
  return true;
}

bool ReadBytes(HANDLE pipe, void* data, DWORD size) {
  auto cursor = static_cast<BYTE*>(data);
  while (size) {
    DWORD read = 0;
    if (!ReadFile(pipe, cursor, size, &read, nullptr) || !read) return false;
    size -= read;
    cursor += read;
  }
  return true;
}

// Capture one target. Returns 0 and the image stream, or a failure code.
int CaptureTarget(HWND window, DWORD expectedPid, CaptureDevice& captureDevice, ThumbnailHeader& header, winrt::com_ptr<IStream>& image) {
  auto failure = unexpectedFailure;
  try {
    winrt::handle process{OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION | SYNCHRONIZE, FALSE, expectedPid)};
    if (!process || WaitForSingleObject(process.get(), 0) != WAIT_TIMEOUT || !IsTargetAvailable(window, expectedPid)) return unavailableTarget;
    image = MonitorFromWindow(window, MONITOR_DEFAULTTONULL)
      ? CaptureWindow(window, expectedPid, captureDevice, header, failure)
      : PrintHiddenWindow(window, header, failure);
    if (!image) return failure;
    if (WaitForSingleObject(process.get(), 0) != WAIT_TIMEOUT || !IsTargetAvailable(window, expectedPid)) {
      image = nullptr;
      return unavailableTarget;
    }
    return 0;
  } catch (const winrt::hresult_error& error) {
    image = nullptr;
    captureDevice.Reset();
    return (static_cast<int>(failure) << 16) | HRESULT_CODE(error.code().value);
  }
}

bool WriteImage(HANDLE output, const ThumbnailHeader& header, IStream* image) {
  HGLOBAL memory = nullptr;
  if (FAILED(GetHGlobalFromStream(image, &memory))) return false;
  auto data = GlobalLock(memory);
  if (!data) return false;
  auto written = WriteBytes(output, &header, sizeof(header)) && WriteBytes(output, data, header.byteCount);
  GlobalUnlock(memory);
  return written;
}

// One-shot mode: one HWND and PID on the command line, one image or a nonzero exit code.
int RunOnce(int argc, wchar_t** argv) {
  auto output = GetStdHandle(STD_OUTPUT_HANDLE);
  std::uintptr_t handleValue = 0;
  DWORD expectedPid = 0;
  if (argc != 3 || GetFileType(output) != FILE_TYPE_PIPE || !ParseDecimal(argv[1], handleValue) || !ParseDecimal(argv[2], expectedPid)) return invalidArguments;
  ComApartment apartment;
  CaptureDevice captureDevice;
  ThumbnailHeader header;
  winrt::com_ptr<IStream> image;
  auto result = CaptureTarget(reinterpret_cast<HWND>(handleValue), expectedPid, captureDevice, header, image);
  if (result) return result;
  return WriteImage(output, header, image.get()) ? 0 : pipeFailure;
}

struct ThumbnailRequest {
  char magic[4];
  std::uint32_t processId;
  std::uint64_t windowHandle;
};
static_assert(sizeof(ThumbnailRequest) == 16);

// Serve mode: read requests from stdin until it closes. Each request gets exactly one reply: a THM1 image, or a THX1 header whose byte count is the failure code.
int RunServe() {
  auto input = GetStdHandle(STD_INPUT_HANDLE);
  auto output = GetStdHandle(STD_OUTPUT_HANDLE);
  if (GetFileType(input) != FILE_TYPE_PIPE || GetFileType(output) != FILE_TYPE_PIPE) return invalidArguments;
  ComApartment apartment;
  CaptureDevice captureDevice;
  ThumbnailRequest request{};
  while (ReadBytes(input, &request, sizeof(request))) {
    if (request.magic[0] != 'T' || request.magic[1] != 'H' || request.magic[2] != 'Q' || request.magic[3] != '1' || !request.processId || !request.windowHandle) return invalidArguments;
    ThumbnailHeader header;
    winrt::com_ptr<IStream> image;
    auto result = CaptureTarget(reinterpret_cast<HWND>(static_cast<std::uintptr_t>(request.windowHandle)), request.processId, captureDevice, header, image);
    if (!result) {
      if (!WriteImage(output, header, image.get())) return pipeFailure;
      continue;
    }
    ThumbnailHeader refusal;
    refusal.magic[2] = 'X';
    refusal.byteCount = static_cast<std::uint32_t>(result);
    if (!WriteBytes(output, &refusal, sizeof(refusal))) return pipeFailure;
  }
  return 0;
}

} // namespace haribol::thumbnail

int wmain(int argc, wchar_t** argv) {
  SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2); // Window rectangles in real pixels.
  try {
    if (argc == 2 && wcscmp(argv[1], L"--serve") == 0) return haribol::thumbnail::RunServe();
    return haribol::thumbnail::RunOnce(argc, argv);
  }
  catch (...) { return haribol::thumbnail::unexpectedFailure; }
}
