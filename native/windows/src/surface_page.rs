//! The window of the on-screen control surface and what it needs while it is open: the volume of Windows and the lights of the buttons.
//! The rules of the messages are in `haribol_core::control_surface`.

use crate::input::InputMessage;
use crate::page_window::{PageKind, PageLook, PagePlaces, PageWindow};
use crate::sound::SoundLink;
use haribol_core::control_surface::{state_message, SoundChange, SoundReport};
use haribol_core::json::{object, Json};
use std::sync::mpsc;

/// The name of the window in `InputMessage::Page`.
pub const SURFACE_PAGE: &str = "ControlSurface";

struct OpenSurface {
    window: PageWindow,
    sound: SoundLink,
    report: SoundReport,
    /// The actions of the buttons. None until the page tells them.
    watched: Option<Vec<String>>,
    /// The last state that the page got.
    told: Option<Json>,
}

pub struct SurfacePage {
    sender: mpsc::Sender<InputMessage>,
    open: Option<OpenSurface>,
}

impl SurfacePage {
    pub fn new(sender: mpsc::Sender<InputMessage>) -> SurfacePage {
        SurfacePage { sender, open: None }
    }

    pub fn is_open(&self) -> bool {
        self.open.is_some()
    }

    pub fn close(&mut self) {
        self.open = None;
    }

    pub fn open(&mut self, places: PagePlaces, files: &Json) {
        let look = PageLook { title: "Haribol control surface", page: "plugins/ControlSurface/ui/dist/index.html", size: (760, 420), kind: PageKind::Tool, is_shown: true, app: None };
        let (page_sender, sound_sender) = (self.sender.clone(), self.sender.clone());
        let window = PageWindow::open(look, places, move |event| {
            let _ = page_sender.send(InputMessage::Page(SURFACE_PAGE, event));
        });
        window.post(files);
        let sound = SoundLink::start(move |report| {
            let _ = sound_sender.send(InputMessage::Sound(report));
        });
        self.open = Some(OpenSurface { window, sound, report: SoundReport::default(), watched: None, told: None });
    }

    pub fn post(&self, message: &Json) {
        if let Some(open) = &self.open {
            open.window.post(message);
        }
    }

    pub fn on_sound(&mut self, report: SoundReport) {
        if let Some(open) = &mut self.open {
            open.report = report;
        }
    }

    /// Does what the page wants. The answer is the text of an action that the program must run.
    pub fn on_message(&mut self, text: &str) -> Option<String> {
        let (open, message) = (self.open.as_mut()?, Json::parse(text).ok()?);
        match message.text_of("type") {
            "action" => return Some(message.text_of("text").to_string()),
            "sound" => {
                if let Some(change) = SoundChange::read(&message) {
                    open.sound.send(change);
                }
            }
            // The page made its buttons new, so it needs the whole state again.
            "watch" => {
                open.watched = Some(message.get("actions").and_then(Json::list).unwrap_or_default().iter().filter_map(Json::text).map(str::to_string).collect());
                open.told = None;
            }
            _ => {}
        }
        None
    }

    pub fn tell_problem(&self, action: &str, problem: String) {
        self.post(&object([("type", "actionError".into()), ("text", action.into()), ("error", problem.into())]));
    }

    /// Sends the sound and the lights when they changed.
    pub fn tell_state(&mut self, is_lit: &dyn Fn(&str) -> bool) {
        let Some(open) = &mut self.open else { return };
        let Some(watched) = &open.watched else { return };
        let state = state_message(open.report, watched, is_lit);
        if open.told.as_ref() != Some(&state) {
            open.window.post(&state);
            open.told = Some(state);
        }
    }
}