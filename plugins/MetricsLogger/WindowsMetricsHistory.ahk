class WindowsMetricsHistory {
  __New(path) {
    this._handle := 0
    ; Keep SQLite loaded while its database handle is in use.
    this._library := DllCall("LoadLibraryW", "WStr", A_WinDir "\System32\winsqlite3.dll", "Ptr")
    if !this._library
      throw OSError()
    try {
      handle := 0
      result := DllCall("winsqlite3\sqlite3_open16", "WStr", path, "Ptr*", &handle, "CDecl Int")
      this._handle := handle
      if result
        throw Error("Cannot open metrics history (SQLite " result ")")
      DllCall("winsqlite3\sqlite3_busy_timeout", "Ptr", handle, "Int", 200, "CDecl Int")
      this._execute("CREATE TABLE IF NOT EXISTS metrics_hourly (hour INTEGER, source TEXT, name TEXT, metric TEXT, samples INTEGER, total INTEGER, peak INTEGER, latest INTEGER, PRIMARY KEY(hour,source,name,metric)) WITHOUT ROWID;")
    } catch Error as failure {
      this.Close()
      throw failure
    }
  }

  Save(hour, sources) {
    values := ""
    for source, groups in sources {
      for name, metrics in groups {
        for metric, value in metrics
          values .= (values = "" ? "" : ",") "(" hour "," this._quote(source) "," this._quote(name) "," this._quote(metric) ",1," value "," value "," value ")"
      }
    }
    if (values = "")
      return
    sql := "INSERT INTO metrics_hourly VALUES " values
    sql .= " ON CONFLICT(hour,source,name,metric) DO UPDATE SET samples=samples+1, total=total+excluded.total, peak=max(peak,excluded.peak), latest=excluded.latest;"
    this._execute(sql)
  }

  Report(startHour, endHour) {
    sql := "WITH ranked AS (SELECT *, row_number() OVER (PARTITION BY source,name,metric ORDER BY hour DESC) AS recent FROM metrics_hourly WHERE hour >= " startHour " AND hour < " endHour ")"
    sql .= " SELECT source,name,metric,sum(samples),total(total),max(peak),max(CASE WHEN recent=1 THEN latest END) FROM ranked GROUP BY source,name,metric ORDER BY source DESC,name,metric;"
    rows := []
    callback := CallbackCreate(this._appendRow.Bind(this, rows), "C", 4)
    try this._execute(sql, callback)
    finally CallbackFree(callback)
    return rows
  }

  ; Reads rows with a new read-only connection, so a reader can never change the history or hold the writer's handle.
  ; values are bound to ?1, ?2, ... in order (Integer or String), never pasted into the SQL text. Returns at most maxRows rows.
  static ReadRows(path, sql, values, maxRows) {
    static SQLITE_OPEN_READONLY := 1, SQLITE_ROW := 100, SQLITE_DONE := 101, SQLITE_TRANSIENT := -1
    library := DllCall("LoadLibraryW", "WStr", A_WinDir "\System32\winsqlite3.dll", "Ptr")
    if !library
      throw OSError()
    handle := 0, statement := 0
    try {
      utf8Path := Buffer(StrPut(path, "UTF-8"))
      StrPut(path, utf8Path, "UTF-8")
      result := DllCall("winsqlite3\sqlite3_open_v2", "Ptr", utf8Path, "Ptr*", &handle, "Int", SQLITE_OPEN_READONLY, "Ptr", 0, "CDecl Int")
      if result
        throw Error("Cannot open metrics history (SQLite " result ")")
      DllCall("winsqlite3\sqlite3_busy_timeout", "Ptr", handle, "Int", 200, "CDecl Int")
      if DllCall("winsqlite3\sqlite3_prepare16_v2", "Ptr", handle, "WStr", sql, "Int", -1, "Ptr*", &statement, "Ptr", 0, "CDecl Int")
        throw Error("Metrics history: " StrGet(DllCall("winsqlite3\sqlite3_errmsg16", "Ptr", handle, "CDecl Ptr"), "UTF-16"))
      for idx, value in values {
        if (value is Integer)
          DllCall("winsqlite3\sqlite3_bind_int64", "Ptr", statement, "Int", idx, "Int64", value, "CDecl Int")
        else
          DllCall("winsqlite3\sqlite3_bind_text16", "Ptr", statement, "Int", idx, "WStr", "" value, "Int", -1, "Ptr", SQLITE_TRANSIENT, "CDecl Int")
      }
      columns := DllCall("winsqlite3\sqlite3_column_count", "Ptr", statement, "CDecl Int")
      rows := []
      while (rows.Length < maxRows) {
        step := DllCall("winsqlite3\sqlite3_step", "Ptr", statement, "CDecl Int")
        if (step = SQLITE_DONE)
          break
        if (step != SQLITE_ROW)
          throw Error("Metrics history: " StrGet(DllCall("winsqlite3\sqlite3_errmsg16", "Ptr", handle, "CDecl Ptr"), "UTF-16"))
        row := []
        Loop columns
          row.Push(WindowsMetricsHistory._columnValue(statement, A_Index - 1))
        rows.Push(row)
      }
      return rows
    } finally {
      if statement
        DllCall("winsqlite3\sqlite3_finalize", "Ptr", statement, "CDecl Int")
      if handle
        DllCall("winsqlite3\sqlite3_close_v2", "Ptr", handle, "CDecl Int")
      DllCall("FreeLibrary", "Ptr", library)
    }
  }

  static _columnValue(statement, column) {
    switch DllCall("winsqlite3\sqlite3_column_type", "Ptr", statement, "Int", column, "CDecl Int") {
      case 1: return DllCall("winsqlite3\sqlite3_column_int64", "Ptr", statement, "Int", column, "CDecl Int64")
      case 2: return DllCall("winsqlite3\sqlite3_column_double", "Ptr", statement, "Int", column, "CDecl Double")
      case 5: return ""
      default:
        text := DllCall("winsqlite3\sqlite3_column_text16", "Ptr", statement, "Int", column, "CDecl Ptr")
        return text ? StrGet(text, "UTF-16") : ""
    }
  }

  Close() {
    if this._handle {
      DllCall("winsqlite3\sqlite3_close_v2", "Ptr", this._handle, "CDecl Int")
      this._handle := 0
    }
    if this._library {
      DllCall("FreeLibrary", "Ptr", this._library)
      this._library := 0
    }
  }

  _execute(sql, callback:=0) {
    utf8 := Buffer(StrPut(sql, "UTF-8"))
    StrPut(sql, utf8, "UTF-8")
    result := DllCall("winsqlite3\sqlite3_exec", "Ptr", this._handle, "Ptr", utf8, "Ptr", callback, "Ptr", 0, "Ptr", 0, "CDecl Int")
    if result {
      message := DllCall("winsqlite3\sqlite3_errmsg", "Ptr", this._handle, "CDecl Ptr")
      throw Error("Metrics history: " StrGet(message, "UTF-8"))
    }
  }

  _appendRow(rows, context, columns, values, names) {
    row := []
    Loop columns
      row.Push(StrGet(NumGet(values, (A_Index - 1) * A_PtrSize, "Ptr"), "UTF-8"))
    rows.Push(row)
    return 0
  }

  _quote(value) => "'" StrReplace(value, "'", "''") "'"
}
