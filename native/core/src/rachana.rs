//! Sends commands to the running Rachana score editor through its local control API (`POST http://127.0.0.1:47869/__control-surface`). It follows `plugins/Rachana.ahk`.
//! Rachana owns the Zones, modifiers and hold rules of its control surface. An action here only presses, turns or sets a control of that surface.
//! The requests go out in their order from one own thread, so a Rachana that answers slowly does not stop the hotkeys.

use crate::action_text::Param;
use crate::actions::{Action, Invocation, Module};
use crate::json::{object, Json};
use std::fmt::Write as _;
use std::io::{Read, Write};
use std::net::{Ipv4Addr, SocketAddr, TcpStream};
use std::path::Path;
use std::rc::Rc;
use std::sync::mpsc;
use std::time::{Duration, Instant};

const PORT: u16 = 47869;
const CONNECT_LIMIT: Duration = Duration::from_millis(300);
const ANSWER_LIMIT: Duration = Duration::from_secs(4);
/// After a failed connection, requests are skipped for this time, so a turned wheel does not wait for each step.
const RETRY_PAUSE: Duration = Duration::from_secs(2);
/// A turned wheel repeats the same failure many times: it shows once in this time.
const SAME_FAILURE_PAUSE: Duration = Duration::from_secs(3);

struct Request {
    folder: String,
    body: String,
}

/// The same result as `encodeURIComponent` of JavaScript, which Rachana uses for the profile header.
fn uri_encode(text: &str) -> String {
    text.bytes().fold(String::new(), |mut encoded, byte| {
        if byte.is_ascii_alphanumeric() || b"-_.!~*'()".contains(&byte) {
            encoded.push(byte as char);
        } else {
            let _ = write!(encoded, "%{byte:02X}");
        }
        encoded
    })
}

/// Rachana writes a new token into this file at each start.
fn read_token(folder: &str) -> Option<String> {
    let text = std::fs::read_to_string(Path::new(folder).join("tmp").join("open-session.json")).ok()?;
    let token = Json::parse(text.trim_start_matches('\u{feff}')).ok()?.text_of("token").to_string();
    (!token.is_empty() && token.bytes().all(|byte| byte.is_ascii_hexdigit())).then_some(token)
}

/// The body of an answer that came in parts, each with its length in front.
fn join_chunks(mut rest: &[u8]) -> Vec<u8> {
    let mut body = Vec::new();
    while let Some(end) = rest.windows(2).position(|pair| pair == b"\r\n") {
        let length = std::str::from_utf8(&rest[..end]).ok().and_then(|line| usize::from_str_radix(line.split(';').next().unwrap_or_default().trim(), 16).ok()).unwrap_or(0);
        let start = end + 2;
        if length == 0 || length > rest.len() - start {
            break;
        }
        body.extend_from_slice(&rest[start..start + length]);
        rest = &rest[(start + length + 2).min(rest.len())..];
    }
    body
}

/// One POST. Returns the status and the body of the answer.
fn post(port: u16, token: &str, request: &Request) -> std::io::Result<(u16, String)> {
    let mut stream = TcpStream::connect_timeout(&SocketAddr::from((Ipv4Addr::LOCALHOST, port)), CONNECT_LIMIT)?;
    stream.set_read_timeout(Some(ANSWER_LIMIT))?;
    stream.set_write_timeout(Some(ANSWER_LIMIT))?;
    let head = format!("POST /__control-surface HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nAuthorization: Bearer {token}\r\nX-Rachana-Profile: {}\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n", uri_encode(&request.folder), request.body.len());
    stream.write_all(format!("{head}{}", request.body).as_bytes())?;
    let mut answer = Vec::new();
    stream.read_to_end(&mut answer)?;
    let broken = || std::io::Error::from(std::io::ErrorKind::InvalidData);
    let split = answer.windows(4).position(|part| part == b"\r\n\r\n").ok_or_else(broken)?;
    let head = String::from_utf8_lossy(&answer[..split]).to_ascii_lowercase();
    let status = head.split_whitespace().nth(1).and_then(|text| text.parse().ok()).ok_or_else(broken)?;
    let is_chunked = head.lines().any(|line| line.starts_with("transfer-encoding:") && line.contains("chunked"));
    let body = if is_chunked { join_chunks(&answer[split + 4..]) } else { answer[split + 4..].to_vec() };
    Ok((status, String::from_utf8_lossy(&body).into_owned()))
}

struct Failure {
    text: String,
    /// Rachana is not there, so the next requests wait.
    is_away: bool,
}

/// Sends one request. The token is read again when Rachana does not know it: Rachana has a new one after a restart.
fn send(port: u16, token: &mut Option<String>, request: &Request) -> Result<(), Failure> {
    let away = || Failure { text: format!("Rachana is not open, or its profile folder is not '{}'. Start Rachana. For a portable Rachana, set its data folder in ProfileFolder of [Rachana] in config.ini.", request.folder), is_away: true };
    for _ in 0..2 {
        let known = token.take().or_else(|| read_token(&request.folder)).ok_or_else(away)?;
        let (status, body) = post(port, &known, request).map_err(|_| away())?;
        if status == 403 {
            continue;
        }
        *token = Some(known);
        if status == 200 {
            return Ok(());
        }
        let text = Json::parse(&body).map(|answer| answer.text_of("error").to_string()).unwrap_or_default();
        return Err(Failure { text: if text.is_empty() { format!("Rachana refused the request (status {status}). Update Rachana and Haribol to matching versions.") } else { text }, is_away: false });
    }
    Err(away())
}

/// The thread that sends. It ends when the module is gone.
fn work(port: u16, requests: mpsc::Receiver<Request>, on_failure: impl Fn(String)) {
    let (mut token, mut folder, mut retry_after, mut last) = (None, String::new(), None::<Instant>, None::<(String, Instant)>);
    for request in requests {
        if request.folder != folder {
            (token, retry_after) = (None, None);
            folder = request.folder.clone();
        }
        if retry_after.is_some_and(|after| Instant::now() < after) {
            continue;
        }
        if let Err(failure) = send(port, &mut token, &request) {
            retry_after = failure.is_away.then(|| Instant::now() + RETRY_PAUSE);
            if last.as_ref().is_some_and(|(text, shown)| *text == failure.text && shown.elapsed() < SAME_FAILURE_PAUSE) {
                continue;
            }
            last = Some((failure.text.clone(), Instant::now()));
            on_failure(failure.text);
        }
    }
}

pub struct RachanaModule {
    requests: mpsc::Sender<Request>,
    /// The profile folder of Rachana as the settings have it now.
    folder: Rc<dyn Fn() -> String>,
}

impl RachanaModule {
    /// `on_failure` gets a sentence for the user, on the thread that sends.
    pub fn start(folder: Rc<dyn Fn() -> String>, on_failure: impl Fn(String) + Send + 'static) -> RachanaModule {
        let (requests, receiver) = mpsc::channel();
        std::thread::spawn(move || work(PORT, receiver, on_failure));
        RachanaModule { requests, folder }
    }
}

/// `setting` is `ProfileFolder` of `[Rachana]`. Without it the folder is the standard one.
pub fn profile_folder(setting: &str, local_data: &str) -> String {
    let folder = setting.trim().trim_end_matches(['\\', '/']);
    if folder.is_empty() { Path::new(local_data).join("Rachana").to_string_lossy().into_owned() } else { folder.to_string() }
}

fn control_body(invocation: &Invocation) -> String {
    let amount = invocation.text("amount");
    let amount = amount.trim().parse::<f64>().map_or_else(|_| Json::from(amount.as_str()), Json::from);
    object([("action", invocation.text("action").into()), ("target", invocation.text("widget").into()), ("amount", amount)]).write()
}

impl Module for RachanaModule {
    fn id(&self) -> &'static str {
        "Rachana"
    }

    fn actions(&self) -> Vec<Action> {
        let action = |name: &'static str, description: &'static str, params: Vec<Param>, body: fn(&Invocation) -> String| {
            let (requests, folder) = (self.requests.clone(), self.folder.clone());
            Action { name, description, params, handler: Box::new(move |invocation| Ok(requests.send(Request { folder: folder(), body: body(invocation) }).is_ok())) }
        };
        vec![
            action("RachanaCommand", "Run a Rachana command. It works also while the control surface of Rachana is off", vec![Param::required("command")], |invocation| object([("action", "command".into()), ("target", invocation.text("command").into())]).write()),
            action("RachanaControl", "Press, turn or set a control of the Rachana control surface: tap, press, release, turn or value", vec![Param::required("action"), Param::required("widget"), Param::optional("amount", "1")], control_body),
        ]
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::actions::{ActionRegistry, Trigger};
    use std::net::TcpListener;

    /// Answers one request after the other and gives their texts back.
    fn server(answers: Vec<&'static str>) -> (u16, std::thread::JoinHandle<Vec<String>>) {
        let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).unwrap();
        let port = listener.local_addr().unwrap().port();
        let thread = std::thread::spawn(move || {
            answers.into_iter().map(|answer| {
                let (mut stream, _) = listener.accept().unwrap();
                let (mut text, mut part) = (Vec::new(), [0; 4096]);
                while !text.ends_with(b"}") {
                    let length = stream.read(&mut part).unwrap();
                    assert!(length > 0);
                    text.extend_from_slice(&part[..length]);
                }
                stream.write_all(answer.as_bytes()).unwrap();
                String::from_utf8(text).unwrap()
            }).collect()
        });
        (port, thread)
    }

    fn profile(token: &str) -> String {
        let folder = std::env::temp_dir().join(format!("haribol-rachana-test-{}-{token}", std::process::id()));
        std::fs::create_dir_all(folder.join("tmp")).unwrap();
        std::fs::write(folder.join("tmp/open-session.json"), format!("{{\"token\": \"{token}\"}}")).unwrap();
        folder.to_string_lossy().into_owned()
    }

    #[test]
    fn a_request_has_the_token_and_a_refused_token_is_read_again() {
        let (port, thread) = server(vec!["HTTP/1.1 403 Forbidden\r\n\r\n", "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n2\r\n{}\r\n0\r\n\r\n", "HTTP/1.1 409 Conflict\r\nTransfer-Encoding: chunked\r\n\r\n9\r\n{\"error\":\r\n6\r\n\"off\"}\r\n0\r\n\r\n"]);
        let folder = profile("ab12");
        let request = Request { folder: folder.clone(), body: "{\"action\":\"command\"}".to_string() };
        let mut token = Some("old".to_string());
        assert!(send(port, &mut token, &request).is_ok() && token.as_deref() == Some("ab12"));
        let failure = send(port, &mut token, &request).err().unwrap();
        assert_eq!((failure.text.as_str(), failure.is_away), ("off", false));
        let texts = thread.join().unwrap();
        assert!(texts[0].contains("Bearer old\r\n") && texts[1].contains("Bearer ab12\r\n") && texts[1].contains(&format!("X-Rachana-Profile: {}\r\n", uri_encode(&folder))) && texts[1].ends_with(&request.body), "{texts:?}");
        std::fs::remove_dir_all(folder).unwrap();
    }

    #[test]
    fn a_missing_rachana_is_told_once() {
        let (sender, receiver) = mpsc::channel();
        let failures = std::cell::RefCell::new(Vec::new());
        for _ in 0..3 {
            sender.send(Request { folder: "no such folder".to_string(), body: String::new() }).unwrap();
        }
        drop(sender);
        work(1, receiver, |text| failures.borrow_mut().push(text));
        assert!(failures.borrow().len() == 1 && failures.borrow()[0].contains("'no such folder'"));
    }

    #[test]
    fn the_actions_make_the_body() {
        let (requests, receiver) = mpsc::channel();
        let mut registry = ActionRegistry::default();
        registry.add_module(&RachanaModule { requests, folder: Rc::new(|| profile_folder("", "data")) }).unwrap();
        for text in ["RachanaCommand(play)", "RachanaControl(turn, RotaryBig, -2)", "RachanaControl(tap, Play)"] {
            assert_eq!(registry.run(text, &Trigger::default()), Ok(true));
        }
        let requests: Vec<Request> = receiver.try_iter().collect();
        assert_eq!(requests.iter().map(|request| request.body.as_str()).collect::<Vec<_>>(), [r#"{"action":"command","target":"play"}"#, r#"{"action":"turn","target":"RotaryBig","amount":-2}"#, r#"{"action":"tap","target":"Play","amount":1}"#]);
        assert_eq!((requests[0].folder.clone(), profile_folder(" D:\\Rachana\\data\\ ", "")), (Path::new("data").join("Rachana").to_string_lossy().into_owned(), "D:\\Rachana\\data".to_string()));
        assert_eq!(uri_encode("C:\\Мои (1)"), "C%3A%5C%D0%9C%D0%BE%D0%B8%20(1)");
    }
}