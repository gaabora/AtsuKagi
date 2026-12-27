//! The settings window without its content: where it opens, and the script that joins its page (`ui/`) to this core.
//! The size follows `includes/SettingsWindowBounds.ahk` and uses the same file, so both versions open the window at the same place.

use crate::json::{object, Json};
use crate::Rect;

/// The size at 96 DPI.
pub const DEFAULT_SIZE: (i32, i32) = (820, 560);
const MINIMUM_SIZE: (i32, i32) = (640, 420);

/// Runs in the page before its own scripts. The page calls the functions of its host as `chrome.webview.hostObjects.sync.Name(...)`, and the AutoHotkey version answers at once.
/// Here each call is a message, and its answer is a promise. The page waits for its answers, so it works with both.
/// `gui.Minimize` is an object of the AutoHotkey version. A reply is `{type:"reply", id, value}`, and `{type:"bridge", name, arguments}` calls a function of `SettingsPageBridge`.
pub const PAGE_SCRIPT: &str = r#"(() => {
  const web = window.chrome && window.chrome.webview;
  if (!web || window.top !== window) return;
  let last = 0;
  const waiting = new Map();
  const call = (name, args) => new Promise(resolve => {
    last += 1;
    waiting.set(last, resolve);
    web.postMessage({ type: "call", id: last, name, arguments: args });
  });
  const sync = new Proxy({}, { get(_target, name) {
    if (typeof name !== "string" || name === "then") return undefined;
    if (name === "gui") return { Minimize: () => { void call("Minimize", []); } };
    return (...args) => call(name, args);
  } });
  const shown = new Proxy(web, { get(target, name) {
    if (name === "hostObjects") return { sync };
    const value = target[name];
    return typeof value === "function" ? value.bind(target) : value;
  } });
  Object.defineProperty(window, "chrome", { configurable: true, value: { webview: shown } });
  web.addEventListener("message", event => {
    const message = event.data;
    if (message.type === "reply") {
      const resolve = waiting.get(message.id);
      waiting.delete(message.id);
      if (resolve) resolve(message.value);
    } else if (message.type === "bridge") {
      const bridge = window.SettingsPageBridge;
      if (bridge && typeof bridge[message.name] === "function") bridge[message.name](...message.arguments);
    } else if (message.type === "recorded") {
      if (typeof window._onAhkHotkeyRecorded === "function") window._onAhkHotkeyRecorded(message.value);
    }
  });
  document.addEventListener("DOMContentLoaded", () => web.postMessage({ type: "ready" }));
})();"#;

/// The answer to a call of the page.
pub fn reply(id: f64, value: Json) -> Json {
    object([("type", "reply".into()), ("id", id.into()), ("value", value)])
}

/// Calls a function of `window.SettingsPageBridge`, for example `applyState`.
pub fn bridge(name: &str, arguments: Vec<Json>) -> Json {
    object([("type", "bridge".into()), ("name", name.into()), ("arguments", arguments.into())])
}

/// The text `left,top,width,height` of the file.
pub fn parse_bounds(text: &str) -> Option<Rect> {
    let numbers: Vec<i32> = text.trim().split(',').map(|part| part.parse().ok().filter(|number: &i32| number.abs() < 10_000_000)).collect::<Option<_>>()?;
    match numbers[..] {
        [left, top, width, height] if width > 0 && height > 0 => Some(Rect { left, top, width, height }),
        _ => None,
    }
}

pub fn bounds_text(bounds: Rect) -> String {
    format!("{},{},{},{}", bounds.left, bounds.top, bounds.width, bounds.height)
}

/// The place of the window: the saved one inside the monitor that shows most of it, or the middle of `fallback`. `scale` is the DPI divided by 96.
pub fn fit(saved: Option<Rect>, work_areas: &[Rect], fallback: Rect, scale: f64) -> Rect {
    let scaled = |value: i32| (f64::from(value) * scale).round() as i32;
    let overlap = |area: &Rect| {
        let Some(saved) = saved else { return 0 };
        let width = (area.left + area.width).min(saved.left + saved.width) - area.left.max(saved.left);
        let height = (area.top + area.height).min(saved.top + saved.height) - area.top.max(saved.top);
        i64::from(width.max(0)) * i64::from(height.max(0))
    };
    let best = work_areas.iter().filter(|area| overlap(area) > 0).max_by_key(|area| overlap(area));
    let area = best.copied().unwrap_or(fallback);
    let wanted = saved.map_or((scaled(DEFAULT_SIZE.0), scaled(DEFAULT_SIZE.1)), |saved| (saved.width, saved.height));
    let width = wanted.0.max(scaled(MINIMUM_SIZE.0)).min(area.width);
    let height = wanted.1.max(scaled(MINIMUM_SIZE.1)).min(area.height);
    match (saved, best) {
        (Some(saved), Some(_)) => Rect { left: saved.left.min(area.left + area.width - width).max(area.left), top: saved.top.min(area.top + area.height - height).max(area.top), width, height },
        _ => Rect { left: area.left + (area.width - width) / 2, top: area.top + (area.height - height) / 2, width, height },
    }
}

/// What the page opens first, as parts of its state. `target` is the name of a page, or `plugin-Automations edit <id>` with `edit` or `extend` for one automation. The page does each `token` one time.
pub fn open_parts(target: &str, token: u32) -> Vec<(&'static str, Json)> {
    let mut words = target.splitn(3, ' ');
    let mut parts = vec![("openPage", words.next().unwrap_or_default().into())];
    if let (Some(mode), Some(id)) = (words.next(), words.next()) {
        parts.push(("pageRequest", object([("kind", "automation".into()), ("mode", mode.into()), ("automationId", id.into()), ("token", token.to_string().into())])));
    }
    parts
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_target_is_a_page_or_one_automation() {
        assert_eq!(open_parts("plugin-Clipboard", 1), [("openPage", "plugin-Clipboard".into())]);
        let parts = open_parts("plugin-Automations extend a b", 2);
        assert_eq!((parts[0].1.text(), parts[1].0, parts[1].1.write()), (Some("plugin-Automations"), "pageRequest", "{\"kind\":\"automation\",\"mode\":\"extend\",\"automationId\":\"a b\",\"token\":\"2\"}".to_string()));
    }

    const LEFT: Rect = Rect { left: 0, top: 0, width: 1000, height: 800 };
    const RIGHT: Rect = Rect { left: 1000, top: 0, width: 2000, height: 1000 };

    #[test]
    fn the_file_keeps_four_numbers() {
        let bounds = Rect { left: -20, top: 5, width: 820, height: 560 };
        assert_eq!(parse_bounds(&bounds_text(bounds)), Some(bounds));
        assert_eq!([parse_bounds(""), parse_bounds("1,2,3"), parse_bounds("1,2,0,4"), parse_bounds("1,2,3,4,5"), parse_bounds("1,2,3,99999999")], [None; 5]);
    }

    #[test]
    fn the_window_opens_inside_a_monitor() {
        let areas = [LEFT, RIGHT];
        assert_eq!(fit(None, &areas, RIGHT, 1.0), Rect { left: 1590, top: 220, width: 820, height: 560 });
        let mostly_right = Rect { left: 900, top: 700, width: 900, height: 600 };
        assert_eq!(fit(Some(mostly_right), &areas, LEFT, 1.0), Rect { left: 1000, top: 400, width: 900, height: 600 });
        // The monitor of the saved place is gone.
        assert_eq!(fit(Some(Rect { left: 9000, top: 0, width: 700, height: 500 }), &areas, LEFT, 1.0), Rect { left: 150, top: 150, width: 700, height: 500 });
        assert_eq!(fit(Some(Rect { left: 0, top: 0, width: 100, height: 100 }), &areas, LEFT, 1.5), Rect { left: 0, top: 0, width: 960, height: 630 });
        assert_eq!(fit(Some(Rect { left: 0, top: 0, width: 5000, height: 5000 }), &areas, RIGHT, 1.0), RIGHT);
    }

    #[test]
    fn messages_for_the_page_have_a_type() {
        assert_eq!(reply(3.0, true.into()).write(), "{\"type\":\"reply\",\"id\":3,\"value\":true}");
        assert_eq!(bridge("requestClose", Vec::new()).write(), "{\"type\":\"bridge\",\"name\":\"requestClose\",\"arguments\":[]}");
    }
}
