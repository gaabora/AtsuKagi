; Antialiased drawing with an alpha for each pixel into a layered window (GDI+ and UpdateLayeredWindow). The borders, the dock and the stash handles use it.
; Pixels with alpha 0 let the clicks through, so a window can be larger than what it shows.
class LayeredPaint {
  static Start() {
    static token := LayeredPaint._startGdiPlus()
    return token
  }

  static _startGdiPlus() {
    DllCall("LoadLibrary", "Str", "gdiplus.dll")
    NumPut("UInt", 1, startup := Buffer(24, 0))
    DllCall("gdiplus\GdiplusStartup", "Ptr*", &token := 0, "Ptr", startup, "Ptr", 0)
    return token
  }

  ; An empty path. FillMode Alternate: a second box inside the first one is a hole.
  static Path() {
    DllCall("gdiplus\GdipCreatePath", "Int", 0, "Ptr*", &path := 0)
    return path
  }

  ; box: [left, top, right, bottom]. radii: the corners from the top left, clockwise.
  static AddRoundBox(path, box, radii) {
    left := box[1], top := box[2], right := box[3], bottom := box[4]
    if (right <= left || bottom <= top)
      return
    corners := [[left, top, 180], [right, top, 270], [right, bottom, 0], [left, bottom, 90]]
    for corner in corners {
      radius := Min(radii[A_Index], (right - left) / 2, (bottom - top) / 2)
      ; The circle of the corner lies inside the box.
      cornerLeft := A_Index = 2 || A_Index = 3 ? corner[1] - 2 * radius : corner[1]
      cornerTop := A_Index >= 3 ? corner[2] - 2 * radius : corner[2]
      if (radius > 0)
        DllCall("gdiplus\GdipAddPathArc", "Ptr", path, "Float", cornerLeft, "Float", cornerTop, "Float", 2 * radius, "Float", 2 * radius, "Float", corner[3], "Float", 90)
      else
        DllCall("gdiplus\GdipAddPathLine", "Ptr", path, "Float", corner[1], "Float", corner[2], "Float", corner[1], "Float", corner[2])
    }
    DllCall("gdiplus\GdipClosePathFigure", "Ptr", path)
  }

  ; A GDI+ bitmap of an icon that keeps its alpha. The caller disposes it (GdipDisposeImage). 0 when the icon cannot be read.
  static IconBitmap(icon) {
    LayeredPaint.Start()
    iconInfo := Buffer(32, 0)
    if (!icon || !DllCall("GetIconInfo", "Ptr", icon, "Ptr", iconInfo))
      return 0
    mask := NumGet(iconInfo, 16, "Ptr"), color := NumGet(iconInfo, 24, "Ptr"), bitmap := 0
    try {
      picture := Buffer(32, 0)
      if (color && DllCall("GetObjectW", "Ptr", color, "Int", 32, "Ptr", picture) && NumGet(picture, 18, "UShort") = 32) {
        width := NumGet(picture, 4, "Int"), height := NumGet(picture, 8, "Int")
        header := Buffer(40, 0), pixels := Buffer(width * height * 4, 0)
        NumPut("UInt", 40, "Int", width, "Int", -height, "UShort", 1, "UShort", 32, header)
        screenDc := DllCall("GetDC", "Ptr", 0, "Ptr")
        DllCall("GetDIBits", "Ptr", screenDc, "Ptr", color, "UInt", 0, "UInt", height, "Ptr", pixels, "Ptr", header, "UInt", 0)
        DllCall("ReleaseDC", "Ptr", 0, "Ptr", screenDc)
        hasAlpha := false
        loop width * height {
          if (NumGet(pixels, A_Index * 4 - 1, "UChar")) {
            hasAlpha := true
            break
          }
        }
        if (hasAlpha) {
          ; PixelFormat32bppARGB in memory of GDI+, then the pixels go in (ImageLockModeWrite | ImageLockModeUserInputBuf). A clone of a bitmap on the buffer would still use the buffer.
          DllCall("gdiplus\GdipCreateBitmapFromScan0", "Int", width, "Int", height, "Int", 0, "Int", 0x26200A, "Ptr", 0, "Ptr*", &bitmap)
          rect := Buffer(16, 0), NumPut("Int", 0, "Int", 0, "Int", width, "Int", height, rect)
          data := Buffer(32, 0), NumPut("UInt", width, "UInt", height, "Int", width * 4, "Int", 0x26200A, "Ptr", pixels.Ptr, data)
          DllCall("gdiplus\GdipBitmapLockBits", "Ptr", bitmap, "Ptr", rect, "UInt", 6, "Int", 0x26200A, "Ptr", data)
          DllCall("gdiplus\GdipBitmapUnlockBits", "Ptr", bitmap, "Ptr", data)
        }
      }
      ; An old icon without alpha: GDI+ applies its mask.
      if (!bitmap)
        DllCall("gdiplus\GdipCreateBitmapFromHICON", "Ptr", icon, "Ptr*", &bitmap)
    } finally {
      if (mask)
        DllCall("DeleteObject", "Ptr", mask)
      if (color)
        DllCall("DeleteObject", "Ptr", color)
    }
    return bitmap
  }

  ; The eight pictures of a PNG of the folder `assets` as GDI+ bitmaps, read one time. They stay for the whole run and do not lock the file.
  ; Each workspace has its own bitmap, because GDI+ gives the color to the whole bitmap at each drawing: 0.8 ms and not 2.9 ms for the overview button (2026-12-26).
  static Asset(name) {
    static pictures := Map()
    if (pictures.Has(name))
      return pictures[name]
    LayeredPaint.Start()
    bytes := FileRead((A_IsCompiled ? A_ScriptDir : RegExReplace(A_LineFile, "\\[^\\]+\\[^\\]+$")) "\assets\" name, "RAW")
    stream := DllCall("shlwapi\SHCreateMemStream", "Ptr", bytes, "UInt", bytes.Size, "Ptr")
    DllCall("gdiplus\GdipCreateBitmapFromStream", "Ptr", stream, "Ptr*", &sheet := 0)
    parts := []
    loop 8 {
      ; PixelFormat32bppPARGB, the format of the canvas.
      DllCall("gdiplus\GdipCloneBitmapAreaI", "Int", (A_Index - 1) * 144, "Int", 0, "Int", 144, "Int", 288, "Int", 0xE200B, "Ptr", sheet, "Ptr*", &part := 0)
      parts.Push(part)
    }
    DllCall("gdiplus\GdipDisposeImage", "Ptr", sheet)
    ObjRelease(stream)
    return pictures[name] := parts
  }

  ; The pixels of a GDI+ bitmap as 0xAARRGGBB, for a look at its colors: {Width, Height, Get(x, y)}.
  static Pixels(bitmap) {
    DllCall("gdiplus\GdipGetImageWidth", "Ptr", bitmap, "UInt*", &width := 0)
    DllCall("gdiplus\GdipGetImageHeight", "Ptr", bitmap, "UInt*", &height := 0)
    rect := Buffer(16, 0), NumPut("Int", 0, "Int", 0, "Int", width, "Int", height, rect)
    data := Buffer(32, 0), copy := Buffer(width * height * 4, 0)
    ; ImageLockModeRead | ImageLockModeUserInputBuf: GDI+ writes into the copy, with this stride.
    NumPut("UInt", width, "UInt", height, "Int", width * 4, "Int", 0x26200A, "Ptr", copy.Ptr, data)
    DllCall("gdiplus\GdipBitmapLockBits", "Ptr", bitmap, "Ptr", rect, "UInt", 5, "Int", 0x26200A, "Ptr", data)
    DllCall("gdiplus\GdipBitmapUnlockBits", "Ptr", bitmap, "Ptr", data)
    return {Width: width, Height: height, Data: copy}
  }
}

; A picture in memory for one layered window. Make it, draw, Commit, Dispose. Clear lets a frame use it again.
class LayeredCanvas {
  __New(width, height) {
    LayeredPaint.Start()
    this.Width := Max(1, Round(width)), this.Height := Max(1, Round(height))
    info := Buffer(40, 0)
    NumPut("UInt", 40, "Int", this.Width, "Int", -this.Height, "UShort", 1, "UShort", 32, info)
    this._screenDc := DllCall("GetDC", "Ptr", 0, "Ptr")
    this._memoryDc := DllCall("CreateCompatibleDC", "Ptr", this._screenDc, "Ptr")
    this._picture := DllCall("CreateDIBSection", "Ptr", this._memoryDc, "Ptr", info, "UInt", 0, "Ptr*", &bits := 0, "Ptr", 0, "UInt", 0, "Ptr")
    this._previous := DllCall("SelectObject", "Ptr", this._memoryDc, "Ptr", this._picture, "Ptr")
    ; PixelFormat32bppPARGB on the memory of the picture. Antialias, high quality scaling, antialiased text without ClearType (ClearType needs an opaque background).
    DllCall("gdiplus\GdipCreateBitmapFromScan0", "Int", this.Width, "Int", this.Height, "Int", this.Width * 4, "Int", 0xE200B, "Ptr", bits, "Ptr*", &image := 0)
    DllCall("gdiplus\GdipGetImageGraphicsContext", "Ptr", image, "Ptr*", &graphics := 0)
    DllCall("gdiplus\GdipSetSmoothingMode", "Ptr", graphics, "Int", 4)
    DllCall("gdiplus\GdipSetInterpolationMode", "Ptr", graphics, "Int", 7)
    DllCall("gdiplus\GdipSetPixelOffsetMode", "Ptr", graphics, "Int", 4)
    DllCall("gdiplus\GdipSetTextRenderingHint", "Ptr", graphics, "Int", 4)
    this._image := image, this.Graphics := graphics
  }

  Clear() => DllCall("gdiplus\GdipGraphicsClear", "Ptr", this.Graphics, "UInt", 0)

  ; Fills the path and deletes it. color: 0xAARRGGBB.
  FillPath(path, color) {
    DllCall("gdiplus\GdipCreateSolidFill", "UInt", color, "Ptr*", &brush := 0)
    DllCall("gdiplus\GdipFillPath", "Ptr", this.Graphics, "Ptr", brush, "Ptr", path)
    DllCall("gdiplus\GdipDeleteBrush", "Ptr", brush)
    DllCall("gdiplus\GdipDeletePath", "Ptr", path)
  }

  FillRound(left, top, width, height, radius, color) {
    path := LayeredPaint.Path()
    LayeredPaint.AddRoundBox(path, [left, top, left + width, top + height], [radius, radius, radius, radius])
    this.FillPath(path, color)
  }

  ; From the first color at the top (or the left) to the second one.
  FillRoundGradient(left, top, width, height, radius, firstColor, secondColor, isVertical:=true) {
    path := LayeredPaint.Path()
    LayeredPaint.AddRoundBox(path, [left, top, left + width, top + height], [radius, radius, radius, radius])
    rect := Buffer(16), NumPut("Float", left, "Float", top, "Float", width, "Float", height, rect)
    ; LinearGradientModeVertical 1, Horizontal 0. WrapModeTileFlipXY 3, so no line shows at the end.
    DllCall("gdiplus\GdipCreateLineBrushFromRect", "Ptr", rect, "UInt", firstColor, "UInt", secondColor, "Int", isVertical ? 1 : 0, "Int", 3, "Ptr*", &brush := 0)
    DllCall("gdiplus\GdipFillPath", "Ptr", this.Graphics, "Ptr", brush, "Ptr", path)
    DllCall("gdiplus\GdipDeleteBrush", "Ptr", brush)
    DllCall("gdiplus\GdipDeletePath", "Ptr", path)
  }

  StrokeRound(left, top, width, height, radius, color, thickness:=1) {
    path := LayeredPaint.Path()
    LayeredPaint.AddRoundBox(path, [left, top, left + width, top + height], [radius, radius, radius, radius])
    DllCall("gdiplus\GdipCreatePen1", "UInt", color, "Float", thickness, "Int", 2, "Ptr*", &pen := 0)
    DllCall("gdiplus\GdipDrawPath", "Ptr", this.Graphics, "Ptr", pen, "Ptr", path)
    DllCall("gdiplus\GdipDeletePen", "Ptr", pen)
    DllCall("gdiplus\GdipDeletePath", "Ptr", path)
  }

  ; Connected straight lines with round ends and joins. points: [x1, y1, x2, y2, ...].
  Lines(points, color, thickness:=1) {
    pointBuffer := Buffer(points.Length * 4)
    for value in points
      NumPut("Float", value, pointBuffer, (A_Index - 1) * 4)
    ; LineCapRound 2 at both ends, LineJoinRound 2.
    DllCall("gdiplus\GdipCreatePen1", "UInt", color, "Float", thickness, "Int", 2, "Ptr*", &pen := 0)
    DllCall("gdiplus\GdipSetPenLineCap197819", "Ptr", pen, "Int", 2, "Int", 2, "Int", 0)
    DllCall("gdiplus\GdipSetPenLineJoin", "Ptr", pen, "Int", 2)
    DllCall("gdiplus\GdipDrawLines", "Ptr", this.Graphics, "Ptr", pen, "Ptr", pointBuffer, "Int", points.Length // 2)
    DllCall("gdiplus\GdipDeletePen", "Ptr", pen)
  }

  ; An icon of the picture, for example for the tray. The caller destroys it with DestroyIcon.
  Icon() {
    DllCall("gdiplus\GdipCreateHICONFromBitmap", "Ptr", this._image, "Ptr*", &icon := 0)
    return icon
  }

  ; A soft shadow: rings that fade outwards around the box. Each pixel is filled once, with the alpha of all the rings over it, so a long box is cheap too (a dock of 1360 pixels: 14 ms before, 2026-12-25).
  Shadow(left, top, width, height, radius, spread, alpha) {
    ; The part of the light that the rings from the outer one to this one let through.
    light := 1
    loop spread {
      step := spread - A_Index + 1, fade := (1 - step / (spread + 1)) ** 2
      light *= 1 - Round(alpha * fade / spread * 2) / 255
      path := LayeredPaint.Path()
      LayeredPaint.AddRoundBox(path, this._shadowBox(left, top, width, height, spread, step), [radius + step, radius + step, radius + step, radius + step])
      ; The next ring is a hole in this one.
      if (step > 1)
        LayeredPaint.AddRoundBox(path, this._shadowBox(left, top, width, height, spread, step - 1), [radius + step - 1, radius + step - 1, radius + step - 1, radius + step - 1])
      this.FillPath(path, Round((1 - light) * 255) << 24)
    }
  }

  _shadowBox(left, top, width, height, spread, step) => [left - step, top - step + spread / 3, left + width + step, top - step + spread / 3 + height + 2 * step]

  ; opacity 0..1.
  DrawBitmap(bitmap, left, top, width, height, opacity:=1) {
    if (opacity >= 1) {
      DllCall("gdiplus\GdipDrawImageRect", "Ptr", this.Graphics, "Ptr", bitmap, "Float", left, "Float", top, "Float", width, "Float", height)
      return
    }
    DllCall("gdiplus\GdipGetImageWidth", "Ptr", bitmap, "UInt*", &sourceWidth := 0)
    DllCall("gdiplus\GdipGetImageHeight", "Ptr", bitmap, "UInt*", &sourceHeight := 0)
    ; A color matrix that multiplies the alpha.
    matrix := Buffer(100, 0)
    loop 5
      NumPut("Float", 1, matrix, ((A_Index - 1) * 6) * 4)
    NumPut("Float", opacity, matrix, 18 * 4)
    DllCall("gdiplus\GdipCreateImageAttributes", "Ptr*", &attributes := 0)
    DllCall("gdiplus\GdipSetImageAttributesColorMatrix", "Ptr", attributes, "Int", 1, "Int", 1, "Ptr", matrix, "Ptr", 0, "Int", 0)
    DllCall("gdiplus\GdipDrawImageRectRect", "Ptr", this.Graphics, "Ptr", bitmap, "Float", left, "Float", top, "Float", width, "Float", height, "Float", 0, "Float", 0, "Float", sourceWidth, "Float", sourceHeight, "Int", 2, "Ptr", attributes, "Ptr", 0, "Ptr", 0)
    DllCall("gdiplus\GdipDisposeImageAttributes", "Ptr", attributes)
  }

  ; One workspace of the pictures of `LayeredPaint.Asset` (`assets/AGENTS.md`): the fixed part, then the white part in the color (RRGGBB as a number).
  DrawWorkspacePicture(pictures, workspace, color, left, top, size) {
    ; A color matrix that multiplies red, green and blue.
    matrix := Buffer(100, 0)
    NumPut("Float", (color >> 16 & 255) / 255, matrix, 0), NumPut("Float", (color >> 8 & 255) / 255, matrix, 24), NumPut("Float", (color & 255) / 255, matrix, 48), NumPut("Float", 1, matrix, 72), NumPut("Float", 1, matrix, 96)
    DllCall("gdiplus\GdipCreateImageAttributes", "Ptr*", &attributes := 0)
    DllCall("gdiplus\GdipSetImageAttributesColorMatrix", "Ptr", attributes, "Int", 1, "Int", 1, "Ptr", matrix, "Ptr", 0, "Int", 0)
    for rowAttributes in [0, attributes]
      DllCall("gdiplus\GdipDrawImageRectRect", "Ptr", this.Graphics, "Ptr", pictures[workspace], "Float", left, "Float", top, "Float", size, "Float", size, "Float", 8, "Float", (A_Index - 1) * 144 + 8, "Float", 128, "Float", 128, "Int", 2, "Ptr", rowAttributes, "Ptr", 0, "Ptr", 0)
    DllCall("gdiplus\GdipDisposeImageAttributes", "Ptr", attributes)
  }

  ; One line, cut with an ellipsis. align: 0 near, 1 center. size in pixels.
  DrawText(text, left, top, width, height, color, size:=13, align:=0, isBold:=false) {
    stringFormat := this._format(align), font := this._font(size, isBold)
    rect := Buffer(16), NumPut("Float", left, "Float", top, "Float", width, "Float", height, rect)
    DllCall("gdiplus\GdipCreateSolidFill", "UInt", color, "Ptr*", &brush := 0)
    DllCall("gdiplus\GdipDrawString", "Ptr", this.Graphics, "WStr", text, "Int", -1, "Ptr", font, "Ptr", rect, "Ptr", stringFormat, "Ptr", brush)
    DllCall("gdiplus\GdipDeleteBrush", "Ptr", brush)
  }

  TextWidth(text, size:=13, isBold:=false) {
    rect := Buffer(16, 0), NumPut("Float", 0, "Float", 0, "Float", 4000, "Float", 200, rect), bounds := Buffer(16, 0)
    DllCall("gdiplus\GdipMeasureString", "Ptr", this.Graphics, "WStr", text, "Int", -1, "Ptr", this._font(size, isBold), "Ptr", rect, "Ptr", this._format(0), "Ptr", bounds, "Int*", 0, "Int*", 0)
    return Ceil(NumGet(bounds, 8, "Float"))
  }

  ; Fonts and formats live as long as the program: a few sizes only.
  _font(size, isBold) {
    static fonts := Map(), family := 0
    key := size (isBold ? "b" : "")
    if (fonts.Has(key))
      return fonts[key]
    if (!family)
      DllCall("gdiplus\GdipCreateFontFamilyFromName", "WStr", "Segoe UI", "Ptr", 0, "Ptr*", &family)
    ; UnitPixel 2.
    DllCall("gdiplus\GdipCreateFont", "Ptr", family, "Float", size, "Int", isBold ? 1 : 0, "Int", 2, "Ptr*", &font := 0)
    return fonts[key] := font
  }

  _format(align) {
    static formats := Map()
    if (formats.Has(align))
      return formats[align]
    DllCall("gdiplus\GdipCreateStringFormat", "Int", 0x1000, "Int", 0, "Ptr*", &stringFormat := 0)
    DllCall("gdiplus\GdipSetStringFormatAlign", "Ptr", stringFormat, "Int", align)
    DllCall("gdiplus\GdipSetStringFormatLineAlign", "Ptr", stringFormat, "Int", 1)
    ; StringTrimmingEllipsisCharacter.
    DllCall("gdiplus\GdipSetStringFormatTrimming", "Ptr", stringFormat, "Int", 3)
    return formats[align] := stringFormat
  }

  ; Puts the picture on the window. Without a place the window keeps its own. opacity 0..255 for the whole window.
  Commit(windowHwnd, x:="", y:="", opacity:=255) {
    size := Buffer(8), NumPut("Int", this.Width, "Int", this.Height, size)
    place := 0
    if (x != "")
      place := Buffer(8), NumPut("Int", Round(x), "Int", Round(y), place)
    ; AC_SRC_OVER with AC_SRC_ALPHA. ULW_ALPHA.
    blend := Round(opacity) << 16 | 1 << 24
    return DllCall("UpdateLayeredWindow", "Ptr", windowHwnd, "Ptr", this._screenDc, "Ptr", place, "Ptr", size, "Ptr", this._memoryDc, "Int64*", 0, "UInt", 0, "UInt*", blend, "UInt", 2)
  }

  Dispose() {
    if (!this.Graphics)
      return
    DllCall("gdiplus\GdipDeleteGraphics", "Ptr", this.Graphics)
    DllCall("gdiplus\GdipDisposeImage", "Ptr", this._image)
    DllCall("SelectObject", "Ptr", this._memoryDc, "Ptr", this._previous)
    DllCall("DeleteObject", "Ptr", this._picture)
    DllCall("DeleteDC", "Ptr", this._memoryDc)
    DllCall("ReleaseDC", "Ptr", 0, "Ptr", this._screenDc)
    this.Graphics := 0
  }

  __Delete() => this.Dispose()
}
