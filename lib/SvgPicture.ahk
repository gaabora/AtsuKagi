#Include LayeredPaint.ahk
; A small reader for the SVG icons of `assets`, so the user can change a drawing and its colors. `native/core/src/svg.rs` does the same for the Rust core; `assets/AGENTS.md` has the rules for the files.
; It knows g, path (M L H V C Z), rect, circle and ellipse, transform, colors as #RRGGBB, and a style block with :root variables. Anything else throws an error with its name, so a wrong file does not draw half a picture.
class SvgPicture {
  ; The color of the workspace: the caller gives it. The file has the value for a workspace without a color.
  static DESK := "--desk"
  ; The length of the handles of a curve that draws a quarter of a circle.
  static QUARTER := 0.5523
  ; The names of a style that a group gives to its shapes.
  static INHERITED := ["fill", "fill-opacity", "stroke", "stroke-opacity", "stroke-width", "stroke-linecap", "stroke-linejoin", "display"]

  ; A picture of the folder `assets`, read one time. A file that is missing or wrong is told once, and a plain disk in the color of the workspace takes its place.
  static Asset(name) {
    static pictures := Map()
    if (pictures.Has(name))
      return pictures[name]
    file := (A_IsCompiled ? A_ScriptDir : RegExReplace(A_LineFile, "\\[^\\]+\\[^\\]+$")) "\assets\" name
    try
      picture := SvgPicture(FileRead(file, "UTF-8"))
    catch as failure {
      TrayTip(file "`n" failure.Message, "Haribol: this icon cannot be read")
      picture := SvgPicture('<svg viewBox="0 0 100 100"><style>:root { --desk: #3D7EFF; }</style><circle cx="50" cy="50" r="40" fill="var(--desk)"/></svg>')
    }
    return pictures[name] := picture
  }

  __New(text) {
    this._variables := Map(), this._rules := [], this._shapes := [], this._looks := Map(), this._size := 0
    text := RegExReplace(text, "s)<!--.*?-->")
    this._readStyles(&text)
    this._readTags(text)
    if (!this._size)
      throw ValueError("no svg element")
    ; A wrong color shows here and not at the first drawing.
    for isLight in [false, true] {
      loop 8 {
        active := A_Index
        for shape in this._shapes
          this._colors(shape, {Active: active, Color: "", IsLight: isLight})
      }
    }
  }

  __Delete() {
    for shape in this._shapes {
      if (shape.Path)
        DllCall("gdiplus\GdipDeletePath", "Ptr", shape.Path)
    }
  }

  ; Draws the picture into a square of `size` pixels. look: {Active: 1 to 8, Color: RRGGBB of the workspace or "", IsLight: a light background, where a workspace without a color uses the -light variables}.
  Draw(canvas, look, left, top, size) {
    scale := size / this._size
    place := [scale, 0, 0, scale, left - this._left * scale, top - this._top * scale]
    turned := SvgPicture._multiply(place, SvgPicture._turn((look.Active - 1) * 45, this._left + this._size / 2, this._top + this._size / 2))
    paints := this._paints(look)
    for shape in this._shapes {
      if (shape.Workspace && shape.IsActiveRole != (shape.Workspace = look.Active))
        continue
      matrix := SvgPicture._multiply(shape.Turns ? turned : place, shape.Matrix)
      colors := paints[A_Index]
      path := SvgPicture._placedPath(shape, matrix)
      if (colors.Fill != "") {
        DllCall("gdiplus\GdipCreateSolidFill", "UInt", colors.Fill, "Ptr*", &brush := 0)
        DllCall("gdiplus\GdipFillPath", "Ptr", canvas.Graphics, "Ptr", brush, "Ptr", path)
        DllCall("gdiplus\GdipDeleteBrush", "Ptr", brush)
      }
      if (colors.Stroke != "") {
        thickness := colors.Thickness * Sqrt(Abs(matrix[1] * matrix[4] - matrix[2] * matrix[3]))
        DllCall("gdiplus\GdipCreatePen1", "UInt", colors.Stroke, "Float", thickness, "Int", 2, "Ptr*", &pen := 0)
        if (shape.IsRound) {
          DllCall("gdiplus\GdipSetPenLineCap197819", "Ptr", pen, "Int", 2, "Int", 2, "Int", 0)
          DllCall("gdiplus\GdipSetPenLineJoin", "Ptr", pen, "Int", 2)
        }
        DllCall("gdiplus\GdipDrawPath", "Ptr", canvas.Graphics, "Ptr", pen, "Ptr", path)
        DllCall("gdiplus\GdipDeletePen", "Ptr", pen)
      }
      DllCall("gdiplus\GdipDeletePath", "Ptr", path)
    }
  }

  ; The style blocks go out of the text into the rules and the variables.
  _readStyles(&text) {
    styles := ""
    while RegExMatch(text, "s)<style>(.*?)</style>", &block) {
      styles .= block[1] "`n"
      text := SubStr(text, 1, block.Pos - 1) SubStr(text, block.Pos + block.Len)
    }
    styles := RegExReplace(styles, "s)/\*.*?\*/")
    position := 1
    while RegExMatch(styles, "s)([^{}]+)\{([^}]*)\}", &rule, position) {
      position := rule.Pos + rule.Len
      for selector in StrSplit(rule[1], ",", " `t`r`n") {
        if (selector != ":root" && !RegExMatch(selector, "^[.#]?[\w-]+$"))
          throw ValueError("style " selector)
        body := SvgPicture._declarations(rule[2])
        if (selector = ":root") {
          for name, value in body
            this._variables[name] := value
        } else
          this._rules.Push({Selector: selector, Body: body})
      }
    }
  }

  _readTags(text) {
    groups := [{Style: Map(), Matrix: [1, 0, 0, 1, 0, 0], Opacity: 1, Workspace: 0, IsActiveRole: false, Turns: false}]
    ; The open tags of a part that draws nothing.
    ignored := 0, position := 1
    while RegExMatch(text, "s)<(/?)([\w:.-]+)([^>]*?)(/?)>", &tag, position) {
      position := tag.Pos + tag.Len
      isEnd := tag[1] != "", isAlone := tag[4] != "", name := tag[2]
      if (ignored || InStr(name, ":") || name ~= "^(title|desc|metadata|defs)$") {
        if (isEnd)
          ignored := Max(0, ignored - 1)
        else if (!isAlone)
          ignored += 1
        continue
      }
      if (isEnd) {
        if ((name = "g" || name = "svg") && groups.Length > 1)
          groups.Pop()
        continue
      }
      given := SvgPicture._attributes(tag[3])
      state := this._state(groups[groups.Length], name, given)
      if (name = "svg") {
        view := SvgPicture._numbers(given.Get("viewBox", ""))
        if (view.Length != 4 || view[3] <= 0 || view[3] != view[4])
          throw ValueError("the viewBox is not a square")
        this._left := view[1], this._top := view[2], this._size := view[3]
      }
      if (name = "svg" || name = "g") {
        if (!isAlone)
          groups.Push(state)
        continue
      }
      state.Parts := SvgPicture._parts(name, given), state.Path := 0
      state.IsRound := state.Style.Get("stroke-linecap", state.Style.Get("stroke-linejoin", "")) = "round"
      if (state.Workspace || state.Style.Get("display", "") != "none")
        this._shapes.Push(state)
    }
  }

  _state(parent, tagName, given) {
    state := {Style: parent.Style.Clone(), Matrix: parent.Matrix, Opacity: parent.Opacity, Workspace: parent.Workspace, IsActiveRole: parent.IsActiveRole, Turns: parent.Turns}
    own := given.Clone(), id := given.Get("id", ""), classes := " " RegExReplace(given.Get("class", ""), "\s+", " ") " "
    ; An id is stronger than a class, and a class is stronger than the name of the element.
    for sign in ["", ".", "#"] {
      for rule in this._rules {
        first := SubStr(rule.Selector, 1, 1), rest := SubStr(rule.Selector, 2)
        isHit := sign = "" ? rule.Selector == tagName : first = sign && (sign = "." ? InStr(classes, " " rest " ", true) : rest == id)
        if (isHit) {
          for name, value in rule.Body
            own[name] := value
        }
      }
    }
    for name, value in SvgPicture._declarations(given.Get("style", ""))
      own[name] := value
    for name in SvgPicture.INHERITED {
      if (own.Has(name))
        state.Style[name] := own[name]
    }
    if (own.Has("opacity"))
      state.Opacity *= SvgPicture._number(own["opacity"])
    if (given.Has("transform"))
      state.Matrix := SvgPicture._multiply(state.Matrix, SvgPicture._transform(given["transform"]))
    if RegExMatch(id, "^(workspace|active)-([1-8])$", &role)
      state.Workspace := Integer(role[2]), state.IsActiveRole := role[1] = "active"
    if (id = "turn")
      state.Turns := true
    return state
  }

  ; The colors of all shapes for a look. They stay in memory, because the dock draws its button in each frame.
  _paints(look) {
    key := look.Color "|" look.IsLight
    if (!this._looks.Has(key)) {
      paints := []
      for shape in this._shapes
        paints.Push(this._colors(shape, look))
      this._looks[key] := paints
    }
    return this._looks[key]
  }

  ; The colors of a shape as 0xAARRGGBB, "" for none, and the thickness of its line in units of the file.
  _colors(shape, look) => {Fill: this._argb(shape, "fill", "#000000", look), Stroke: this._argb(shape, "stroke", "none", look), Thickness: SvgPicture._number(this._value(shape, "stroke-width", "1", look))}

  _argb(shape, name, fallback, look) {
    text := this._value(shape, name, fallback, look)
    if (text = "none")
      return ""
    if !RegExMatch(text, "i)^#([0-9a-f]{6}|[0-9a-f]{3})$", &digits)
      throw ValueError("the color " text)
    hex := StrLen(digits[1]) = 6 ? digits[1] : RegExReplace(digits[1], "(.)", "$1$1")
    opacity := SvgPicture._number(this._value(shape, name "-opacity", "1", look)) * shape.Opacity
    return Round(Max(0, Min(1, opacity)) * 255) << 24 | Integer("0x" hex)
  }

  ; The value of a style: var(--name) is the variable, with the -light one on a light background.
  _value(shape, name, fallback, look) {
    text := shape.Style.Get(name, fallback)
    if !RegExMatch(text, "^var\(\s*([\w-]+)\s*\)$", &variable)
      return text
    if (variable[1] = SvgPicture.DESK && look.Color != "")
      return "#" look.Color
    if (look.IsLight && look.Color = "" && this._variables.Has(variable[1] "-light"))
      return this._variables[variable[1] "-light"]
    if (!this._variables.Has(variable[1]))
      throw ValueError("no variable " variable[1])
    return this._variables[variable[1]]
  }

  ; The outline of an element as parts: ["M", x, y], ["L", x, y], ["C", x1, y1, x2, y2, x, y], ["Z"].
  static _parts(name, given) {
    value := (key, fallback:="0") => SvgPicture._number(given.Get(key, fallback))
    switch name {
      case "path":
        return SvgPicture._pathParts(given.Get("d", ""))
      case "rect":
        return SvgPicture._roundBox(value("x"), value("y"), value("width"), value("height"), value("rx", given.Get("ry", "0")), value("ry", given.Get("rx", "0")))
      case "circle":
        return SvgPicture._roundBox(value("cx") - value("r"), value("cy") - value("r"), 2 * value("r"), 2 * value("r"), value("r"), value("r"))
      case "ellipse":
        return SvgPicture._roundBox(value("cx") - value("rx"), value("cy") - value("ry"), 2 * value("rx"), 2 * value("ry"), value("rx"), value("ry"))
    }
    throw ValueError("the element " name)
  }

  static _pathParts(text) {
    parts := [], x := 0, y := 0, startX := 0, startY := 0, position := 1, text := Trim(text, " `t`r`n")
    while (position <= StrLen(text)) {
      if !RegExMatch(text, "i)\G([a-df-z])([^a-df-z]*)", &command, position)
        throw ValueError("the path at " SubStr(text, position, 10))
      position := command.Pos + command.Len
      values := SvgPicture._numbers(command[2]), kind := StrUpper(command[1]), isRelative := command[1] == StrLower(command[1])
      if (kind = "Z" && !values.Length) {
        parts.Push(["Z"]), x := startX, y := startY
        continue
      }
      count := kind = "M" || kind = "L" ? 2 : kind = "H" || kind = "V" ? 1 : kind = "C" ? 6 : 0
      if (!count || !values.Length || Mod(values.Length, count))
        throw ValueError("path command " command[1] " with " values.Length " numbers")
      loop values.Length // count {
        offset := (A_Index - 1) * count, baseX := isRelative ? x : 0, baseY := isRelative ? y : 0
        if (kind != "V")
          x := baseX + values[offset + (kind = "H" ? 1 : count - 1)]
        if (kind != "H")
          y := baseY + values[offset + count]
        ; The points after the first one of M are lines.
        if (kind = "M" && A_Index = 1)
          parts.Push(["M", x, y]), startX := x, startY := y
        else if (kind = "C")
          parts.Push(["C", baseX + values[offset + 1], baseY + values[offset + 2], baseX + values[offset + 3], baseY + values[offset + 4], x, y])
        else
          parts.Push(["L", x, y])
      }
    }
    return parts
  }

  ; A box with round corners. A circle is a box with the largest corners.
  static _roundBox(left, top, width, height, across, down) {
    across := Max(0, Min(across, width / 2)), down := Max(0, Min(down, height / 2))
    right := left + width, bottom := top + height, short := across * (1 - SvgPicture.QUARTER), low := down * (1 - SvgPicture.QUARTER)
    return [["M", left + across, top], ["L", right - across, top], ["C", right - short, top, right, top + low, right, top + down], ["L", right, bottom - down], ["C", right, bottom - low, right - short, bottom, right - across, bottom], ["L", left + across, bottom], ["C", left + short, bottom, left, bottom - low, left, bottom - down], ["L", left, top + down], ["C", left, top + low, left + short, top, left + across, top], ["Z"]]
  }

  ; The GDI+ path of a shape in pixels. The caller deletes it. The path in units of the file is made one time and stays as long as the picture.
  static _placedPath(shape, matrix) {
    if (!shape.Path)
      shape.Path := SvgPicture._gdiPath(shape.Parts)
    DllCall("gdiplus\GdipClonePath", "Ptr", shape.Path, "Ptr*", &path := 0)
    DllCall("gdiplus\GdipCreateMatrix2", "Float", matrix[1], "Float", matrix[2], "Float", matrix[3], "Float", matrix[4], "Float", matrix[5], "Float", matrix[6], "Ptr*", &gdiMatrix := 0)
    DllCall("gdiplus\GdipTransformPath", "Ptr", path, "Ptr", gdiMatrix)
    DllCall("gdiplus\GdipDeleteMatrix", "Ptr", gdiMatrix)
    return path
  }

  ; The parts as a GDI+ path in units of the file. Fill mode 1: a shape that crosses itself has no hole, as in a browser.
  static _gdiPath(parts) {
    DllCall("gdiplus\GdipCreatePath", "Int", 1, "Ptr*", &path := 0)
    x := 0, y := 0
    for part in parts {
      if (part[1] = "Z") {
        DllCall("gdiplus\GdipClosePathFigure", "Ptr", path)
        continue
      }
      if (part[1] = "M")
        DllCall("gdiplus\GdipStartPathFigure", "Ptr", path)
      else if (part[1] = "L")
        DllCall("gdiplus\GdipAddPathLine", "Ptr", path, "Float", x, "Float", y, "Float", part[2], "Float", part[3])
      else
        DllCall("gdiplus\GdipAddPathBezier", "Ptr", path, "Float", x, "Float", y, "Float", part[2], "Float", part[3], "Float", part[4], "Float", part[5], "Float", part[6], "Float", part[7])
      x := part[part.Length - 1], y := part[part.Length]
    }
    return path
  }

  static _multiply(first, second) => [first[1] * second[1] + first[3] * second[2], first[2] * second[1] + first[4] * second[2], first[1] * second[3] + first[3] * second[4], first[2] * second[3] + first[4] * second[4], first[1] * second[5] + first[3] * second[6] + first[5], first[2] * second[5] + first[4] * second[6] + first[6]]

  static _turn(degrees, x, y) {
    angle := degrees * 3.141592653589793 / 180, sine := Sin(angle), cosine := Cos(angle)
    return [cosine, sine, -sine, cosine, x - cosine * x + sine * y, y - sine * x - cosine * y]
  }

  static _transform(text) {
    matrix := [1, 0, 0, 1, 0, 0], position := 1
    while RegExMatch(text, "(\w+)\s*\(([^)]*)\)", &step, position) {
      position := step.Pos + step.Len, values := SvgPicture._numbers(step[2]), count := values.Length
      if (step[1] = "translate" && (count = 1 || count = 2))
        next := [1, 0, 0, 1, values[1], count = 2 ? values[2] : 0]
      else if (step[1] = "scale" && (count = 1 || count = 2))
        next := [values[1], 0, 0, values[count], 0, 0]
      else if (step[1] = "rotate" && (count = 1 || count = 3))
        next := SvgPicture._turn(values[1], count = 3 ? values[2] : 0, count = 3 ? values[3] : 0)
      else if (step[1] = "matrix" && count = 6)
        next := values
      else
        throw ValueError("transform " text)
      matrix := SvgPicture._multiply(matrix, next)
    }
    return matrix
  }

  static _number(text) {
    text := RegExReplace(Trim(text), "px$")
    if (!IsNumber(text))
      throw ValueError("not a number: " text)
    return Number(text)
  }

  ; The numbers of a text such as `1,2-3.5.5`.
  static _numbers(text) {
    found := [], position := 1
    while RegExMatch(text, "i)[+-]?(\d+\.?\d*|\.\d+)(e[+-]?\d+)?", &value, position)
      found.Push(Number(LTrim(value[0], "+"))), position := value.Pos + value.Len
    return found
  }

  ; `name: value; name: value`
  static _declarations(text) {
    found := Map()
    for line in StrSplit(text, ";") {
      if (split := InStr(line, ":"))
        found[Trim(SubStr(line, 1, split - 1), " `t`r`n")] := Trim(SubStr(line, split + 1), " `t`r`n")
    }
    return found
  }

  ; `name="value"`
  static _attributes(text) {
    found := Map(), position := 1
    while RegExMatch(text, "s)([\w:.-]+)\s*=\s*(?:`"([^`"]*)`"|'([^']*)')", &pair, position)
      found[pair[1]] := pair[2] pair[3], position := pair.Pos + pair.Len
    return found
  }
}
