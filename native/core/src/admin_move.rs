//! The request to move a window of a program that runs with administrator rights. A program without these rights cannot move such a window, so a small helper with the rights does it.
//! The request is one text: `window|left|top|width|height|flags`. The helper checks it and moves the window; it does nothing else.

/// One move of one window. `flags` are the flags of the move call of the system.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct MoveRequest {
    pub window: u64,
    pub left: i32,
    pub top: i32,
    pub width: i32,
    pub height: i32,
    pub flags: u32,
}

impl MoveRequest {
    pub fn text(&self) -> String {
        format!("{}|{}|{}|{}|{}|{}", self.window, self.left, self.top, self.width, self.height, self.flags)
    }

    /// None for a text that is not a whole request. The helper runs with high rights, so it takes nothing that it does not know.
    pub fn parse(text: &str) -> Option<MoveRequest> {
        let parts: Vec<&str> = text.trim_end_matches('\0').split('|').collect();
        let [window, left, top, width, height, flags] = parts.as_slice() else { return None };
        let number = |text: &str| text.trim().parse::<i32>().ok();
        let request = MoveRequest { window: window.trim().parse().ok()?, left: number(left)?, top: number(top)?, width: number(width)?, height: number(height)?, flags: flags.trim().parse().ok()? };
        (request.window != 0 && request.width >= 0 && request.height >= 0).then_some(request)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_request_is_a_text_and_back() {
        let request = MoveRequest { window: 0x0012_0456, left: -20_000, top: 40, width: 800, height: 600, flags: 0x4614 };
        assert_eq!(request.text(), "1180758|-20000|40|800|600|17940");
        assert_eq!(MoveRequest::parse(&request.text()), Some(request));
        assert_eq!(MoveRequest::parse("1180758|-20000|40|800|600|17940\0"), Some(request));
        for wrong in ["", "1|2|3|4|5", "1|2|3|4|5|6|7", "0|2|3|4|5|6", "x|2|3|4|5|6", "1|2|3|-4|5|6", "1|2|3|4|5|-6", "1|2|3|4|5|run"] {
            assert_eq!(MoveRequest::parse(wrong), None, "{wrong}");
        }
    }
}
