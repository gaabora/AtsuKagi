#Include ..\..\..\lib\LayeredPaint.ahk
; The Windows part of pictures: read and write the clipboard, take a part of the screen, make a small preview. Another system needs a class with the same methods.
; A picture is {Bytes, Width, Height, Hash}: Bytes is a Buffer with a PNG file, Hash is its SHA-256 as 64 hex digits.
class ClipboardImage {
  static CF_BITMAP := 2
  ; A larger PNG is not recorded.
  static MAX_BYTES := 50000000
  static WHITE := 0xFFFFFFFF

  ; The picture on the clipboard, or 0.
  static FromClipboard() {
    pngFormat := ClipboardImage._pngFormat()
    if (!DllCall("IsClipboardFormatAvailable", "UInt", pngFormat, "Int") && !DllCall("IsClipboardFormatAvailable", "UInt", ClipboardImage.CF_BITMAP, "Int"))
      return 0
    if (!ClipboardImage._open())
      return 0
    bitmap := 0, bytes := 0
    LayeredPaint.Start()
    try {
      ; Some programs give a PNG too. It keeps the transparent parts.
      data := DllCall("GetClipboardData", "UInt", pngFormat, "Ptr")
      if (data && (address := DllCall("GlobalLock", "Ptr", data, "Ptr"))) {
        size := ClipboardImage.PngSize(address, DllCall("GlobalSize", "Ptr", data, "UPtr"))
        if (size) {
          bytes := Buffer(size)
          DllCall("RtlMoveMemory", "Ptr", bytes, "Ptr", address, "UPtr", size)
        }
        DllCall("GlobalUnlock", "Ptr", data)
      }
      if (!bytes && (picture := DllCall("GetClipboardData", "UInt", ClipboardImage.CF_BITMAP, "Ptr")))
        DllCall("gdiplus\GdipCreateBitmapFromHBITMAP", "Ptr", picture, "Ptr", 0, "Ptr*", &bitmap)
    } finally
      DllCall("CloseClipboard")
    return bytes ? ClipboardImage.FromBytes(bytes) : ClipboardImage._take(bitmap)
  }

  ; A rectangle of the screen in screen pixels, or 0.
  static FromScreen(left, top, width, height) {
    if (width < 1 || height < 1)
      return 0
    screenDc := DllCall("GetDC", "Ptr", 0, "Ptr")
    picture := ClipboardImage.FromContext(screenDc, left, top, width, height)
    DllCall("ReleaseDC", "Ptr", 0, "Ptr", screenDc)
    return picture
  }

  ; A rectangle of a drawing context (the screen, or a picture in memory), or 0.
  static FromContext(sourceDc, left, top, width, height) {
    if (width < 1 || height < 1)
      return 0
    LayeredPaint.Start()
    memoryDc := DllCall("CreateCompatibleDC", "Ptr", sourceDc, "Ptr")
    picture := DllCall("CreateCompatibleBitmap", "Ptr", sourceDc, "Int", width, "Int", height, "Ptr")
    previous := DllCall("SelectObject", "Ptr", memoryDc, "Ptr", picture, "Ptr")
    ; SRCCOPY | CAPTUREBLT.
    DllCall("BitBlt", "Ptr", memoryDc, "Int", 0, "Int", 0, "Int", width, "Int", height, "Ptr", sourceDc, "Int", left, "Int", top, "UInt", 0x40CC0020)
    DllCall("SelectObject", "Ptr", memoryDc, "Ptr", previous)
    DllCall("gdiplus\GdipCreateBitmapFromHBITMAP", "Ptr", picture, "Ptr", 0, "Ptr*", &bitmap := 0)
    DllCall("DeleteObject", "Ptr", picture)
    DllCall("DeleteDC", "Ptr", memoryDc)
    return ClipboardImage._take(bitmap)
  }

  ; The picture of a PNG file in memory, or 0 when it is damaged or too large.
  static FromBytes(bytes) {
    if (bytes.Size > ClipboardImage.MAX_BYTES || !(bitmap := ClipboardImage._load(bytes)))
      return 0
    DllCall("gdiplus\GdipGetImageWidth", "Ptr", bitmap, "UInt*", &width := 0)
    DllCall("gdiplus\GdipGetImageHeight", "Ptr", bitmap, "UInt*", &height := 0)
    DllCall("gdiplus\GdipDisposeImage", "Ptr", bitmap)
    return {Bytes: bytes, Width: width, Height: height, Hash: ClipboardImage._hash(bytes)}
  }

  ; Puts the picture on the clipboard as a PNG and as a normal bitmap. False when another program holds the clipboard.
  static ToClipboard(bytes) {
    bitmap := ClipboardImage._load(bytes)
    if (!bitmap)
      return false
    DllCall("gdiplus\GdipCreateHBITMAPFromBitmap", "Ptr", bitmap, "Ptr*", &picture := 0, "UInt", ClipboardImage.WHITE)
    DllCall("gdiplus\GdipDisposeImage", "Ptr", bitmap)
    ; GMEM_MOVEABLE.
    memory := DllCall("GlobalAlloc", "UInt", 2, "UPtr", bytes.Size, "Ptr")
    DllCall("RtlMoveMemory", "Ptr", DllCall("GlobalLock", "Ptr", memory, "Ptr"), "Ptr", bytes, "UPtr", bytes.Size)
    DllCall("GlobalUnlock", "Ptr", memory)
    if (!ClipboardImage._open()) {
      DllCall("GlobalFree", "Ptr", memory), DllCall("DeleteObject", "Ptr", picture)
      return false
    }
    DllCall("EmptyClipboard")
    ; After a good call the data belongs to Windows.
    if (!DllCall("SetClipboardData", "UInt", ClipboardImage._pngFormat(), "Ptr", memory, "Ptr"))
      DllCall("GlobalFree", "Ptr", memory)
    if (!DllCall("SetClipboardData", "UInt", ClipboardImage.CF_BITMAP, "Ptr", picture, "Ptr"))
      DllCall("DeleteObject", "Ptr", picture)
    DllCall("CloseClipboard")
    return true
  }

  ; The picture as a PNG data address for the page, not larger than the given size. "" for a damaged picture.
  static Preview(bytes, maxWidth, maxHeight) {
    bitmap := ClipboardImage._load(bytes)
    if (!bitmap)
      return ""
    DllCall("gdiplus\GdipGetImageWidth", "Ptr", bitmap, "UInt*", &width := 0)
    DllCall("gdiplus\GdipGetImageHeight", "Ptr", bitmap, "UInt*", &height := 0)
    scale := Min(1, maxWidth / width, maxHeight / height)
    if (scale < 1) {
      smallWidth := Max(1, Round(width * scale)), smallHeight := Max(1, Round(height * scale))
      ; PixelFormat32bppARGB. InterpolationModeHighQualityBicubic.
      DllCall("gdiplus\GdipCreateBitmapFromScan0", "Int", smallWidth, "Int", smallHeight, "Int", 0, "Int", 0x26200A, "Ptr", 0, "Ptr*", &small := 0)
      DllCall("gdiplus\GdipGetImageGraphicsContext", "Ptr", small, "Ptr*", &graphics := 0)
      DllCall("gdiplus\GdipSetInterpolationMode", "Ptr", graphics, "Int", 7)
      DllCall("gdiplus\GdipDrawImageRectI", "Ptr", graphics, "Ptr", bitmap, "Int", 0, "Int", 0, "Int", smallWidth, "Int", smallHeight)
      DllCall("gdiplus\GdipDeleteGraphics", "Ptr", graphics)
      DllCall("gdiplus\GdipDisposeImage", "Ptr", bitmap)
      bitmap := small
      bytes := ClipboardImage._save(bitmap)
    }
    DllCall("gdiplus\GdipDisposeImage", "Ptr", bitmap)
    return ClipboardImage.DataUrl(bytes)
  }

  ; The PNG file as a data address for a page.
  static DataUrl(bytes) {
    ; CRYPT_STRING_BASE64 | CRYPT_STRING_NOCRLF.
    DllCall("crypt32\CryptBinaryToStringW", "Ptr", bytes, "UInt", bytes.Size, "UInt", 0x40000001, "Ptr", 0, "UInt*", &characters := 0)
    text := Buffer(characters * 2)
    DllCall("crypt32\CryptBinaryToStringW", "Ptr", bytes, "UInt", bytes.Size, "UInt", 0x40000001, "Ptr", text, "UInt*", &characters)
    return "data:image/png;base64," StrGet(text, "UTF-16")
  }

  ; The bytes of a Base64 text as a Buffer, or 0 for a text that is not Base64.
  static FromBase64(text) {
    ; CRYPT_STRING_BASE64.
    if (text = "" || !DllCall("crypt32\CryptStringToBinaryW", "Str", text, "UInt", 0, "UInt", 1, "Ptr", 0, "UInt*", &size := 0, "Ptr", 0, "Ptr", 0) || !size)
      return 0
    bytes := Buffer(size)
    DllCall("crypt32\CryptStringToBinaryW", "Str", text, "UInt", 0, "UInt", 1, "Ptr", bytes, "UInt*", &size, "Ptr", 0, "Ptr", 0)
    return bytes
  }

  ; The length of the PNG at this address, or 0 for other data. Windows can give more memory than the file needs, so the end is the IEND part.
  static PngSize(address, available) {
    if (available < 20 || NumGet(address, 0, "Int64") != 0x0A1A0A0D474E5089)
      return 0
    offset := 8
    while (offset + 12 <= available) {
      ; The length has its highest byte first.
      length := NumGet(address, offset, "UChar") << 24 | NumGet(address, offset + 1, "UChar") << 16 | NumGet(address, offset + 2, "UChar") << 8 | NumGet(address, offset + 3, "UChar")
      isEnd := NumGet(address, offset + 4, "UInt") = 0x444E4549
      offset += 12 + length
      if (isEnd)
        return offset <= available ? offset : 0
    }
    return 0
  }

  static _pngFormat() => DllCall("RegisterClipboardFormatW", "WStr", "PNG", "UInt")

  ; Another program can hold the clipboard for a moment.
  static _open() {
    loop 10 {
      if (DllCall("OpenClipboard", "Ptr", A_ScriptHwnd, "Int"))
        return true
      Sleep(20)
    }
    return false
  }

  ; Makes the picture of a GDI+ bitmap and frees the bitmap.
  static _take(bitmap) {
    if (!bitmap)
      return 0
    bytes := ClipboardImage._save(bitmap)
    DllCall("gdiplus\GdipDisposeImage", "Ptr", bitmap)
    return bytes ? ClipboardImage.FromBytes(bytes) : 0
  }

  ; A GDI+ bitmap of the PNG, or 0.
  static _load(bytes) {
    LayeredPaint.Start()
    stream := DllCall("shlwapi\SHCreateMemStream", "Ptr", bytes, "UInt", bytes.Size, "Ptr")
    if (!stream)
      return 0
    ; GDI+ keeps the stream for the life of the bitmap.
    status := DllCall("gdiplus\GdipCreateBitmapFromStream", "Ptr", stream, "Ptr*", &bitmap := 0)
    ObjRelease(stream)
    return status = 0 ? bitmap : 0
  }

  ; The PNG file of a GDI+ bitmap as a Buffer, or 0.
  static _save(bitmap) {
    static pngEncoder := (DllCall("ole32\CLSIDFromString", "Str", "{557CF406-1A04-11D3-9A73-0000F81EF32E}", "Ptr", classId := Buffer(16)), classId)
    stream := DllCall("shlwapi\SHCreateMemStream", "Ptr", 0, "UInt", 0, "Ptr")
    status := DllCall("gdiplus\GdipSaveImageToStream", "Ptr", bitmap, "Ptr", stream, "Ptr", pngEncoder, "Ptr", 0)
    ; IStream: Seek to the end gives the length, then Read from the start.
    ComCall(5, stream, "Int64", 0, "UInt", 2, "UInt64*", &length := 0)
    ComCall(5, stream, "Int64", 0, "UInt", 0, "Ptr", 0)
    data := Buffer(length)
    ComCall(3, stream, "Ptr", data, "UInt", length, "Ptr", 0)
    ObjRelease(stream)
    return status = 0 && length ? data : 0
  }

  static _hash(bytes) {
    ; BCRYPT_ALG_HANDLE is opened once and stays for the run.
    static algorithm := (DllCall("bcrypt\BCryptOpenAlgorithmProvider", "Ptr*", &handle := 0, "WStr", "SHA256", "Ptr", 0, "UInt", 0), handle)
    digest := Buffer(32, 0)
    DllCall("bcrypt\BCryptCreateHash", "Ptr", algorithm, "Ptr*", &hash := 0, "Ptr", 0, "UInt", 0, "Ptr", 0, "UInt", 0, "UInt", 0)
    DllCall("bcrypt\BCryptHashData", "Ptr", hash, "Ptr", bytes, "UInt", bytes.Size, "UInt", 0)
    DllCall("bcrypt\BCryptFinishHash", "Ptr", hash, "Ptr", digest, "UInt", 32, "UInt", 0)
    DllCall("bcrypt\BCryptDestroyHash", "Ptr", hash)
    text := ""
    loop 32
      text .= Format("{:02x}", NumGet(digest, A_Index - 1, "UChar"))
    return text
  }
}
