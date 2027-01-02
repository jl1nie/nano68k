//! The window: a status line, the console pane and the input pane. The port has a thread of its own.
use crate::draw::{Canvas, Font};
use crate::{port, save, Options};
use nano68k_host::keys::{self, console_bytes, ConsoleKey, RCTRL};
use nano68k_host::line::{machine_name, Mode, Status};
use nano68k_host::shot::Shot;
use nano68k_host::term::{self, Term};
use std::num::NonZeroU32;
use std::path::PathBuf;
use std::rc::Rc;
use std::sync::mpsc::{channel, Receiver, RecvTimeoutError, Sender, TryRecvError};
use std::time::{Duration, Instant};
use winit::application::ApplicationHandler;
use winit::dpi::{PhysicalPosition, PhysicalSize};
use winit::event::{DeviceEvent, DeviceId, ElementState, KeyEvent, MouseButton, MouseScrollDelta, StartCause, WindowEvent};
use winit::event_loop::{ActiveEventLoop, ControlFlow, EventLoop, EventLoopProxy};
use winit::keyboard::{Key, ModifiersState, NamedKey};
use winit::platform::scancode::PhysicalKeyExtScancode;
use winit::window::{CursorGrabMode, Window, WindowId};

/// To the port's thread.
enum Cmd {
    Console(Vec<u8>),
    Key(u8, bool),
    Button(u8, bool),
    Motion(i32, i32, i32),
    ReleaseAll,
    Quit,
}

/// To the window.
enum Event {
    Output(Vec<u8>),
    Shot(Shot),
    State { port: String, status: Option<Status> },
    #[cfg(windows)]
    Hook,
    Closed,
}

/// The font has no Japanese (or other) letters for the system's messages: say the kind of error instead.
fn plain(e: &std::io::Error) -> String {
    let text = e.to_string();
    if text.is_ascii() {
        text
    } else {
        format!("cannot be used: {:?} (os error {})", e.kind(), e.raw_os_error().unwrap_or_default())
    }
}

fn port_thread(mut o: Options, cmds: Receiver<Cmd>, events: EventLoopProxy<Event>) {
    let say = |port: String, status| {
        let _ = events.send_event(Event::State { port, status });
    };
    let mut log = o.log.take();
    loop {
        // Open the port, or try again in a second.
        let name = o.port.clone().or_else(port::find);
        let wire = match &name {
            Some(n) => port::Wire::open(n).map_err(|e| format!("{n}: {}", plain(&e))),
            None => Err("no board found (--list shows the ports)".into()),
        };
        match wire {
            Ok(wire) => {
                let name = name.unwrap_or_default();
                let mut s = port::Session::new(wire, o.plain, log.take());
                let mut shown: Option<Status> = None;
                let error = loop {
                    let wait = Duration::from_millis(s.line.idle_ms(s.now()).min(4));
                    let mut next = match cmds.recv_timeout(wait) {
                        Ok(c) => Some(c),
                        Err(RecvTimeoutError::Timeout) => None,
                        Err(RecvTimeoutError::Disconnected) => Some(Cmd::Quit),
                    };
                    let mut console = Vec::new();
                    let mut quit = false;
                    while let Some(c) = next {
                        match c {
                            Cmd::Console(d) => s.line.send_console(&d),
                            Cmd::Key(k, down) => s.line.key(k, down),
                            Cmd::Button(b, down) => s.line.button(b, down),
                            Cmd::Motion(x, y, w) => s.line.motion(x, y, w),
                            Cmd::ReleaseAll => s.line.release_all(),
                            Cmd::Quit => quit = true,
                        }
                        next = cmds.try_recv().ok();
                    }
                    if quit {
                        s.close(&mut console);
                        let _ = events.send_event(Event::Closed);
                        return;
                    }
                    let r = s.pump(&mut console);
                    if !console.is_empty() {
                        let _ = events.send_event(Event::Output(console));
                    }
                    for shot in s.shots.drain(..) {
                        let _ = events.send_event(Event::Shot(shot));
                    }
                    if let Err(e) = r {
                        break e;
                    }
                    if shown != Some(s.line.status()) {
                        shown = Some(s.line.status());
                        say(name.clone(), shown);
                    }
                };
                log = s.log.take();
                say(format!("{name}: {}", plain(&error)), None);
            }
            Err(e) => say(e, None),
        }
        // What is typed without a port is thrown away.
        let until = Instant::now() + Duration::from_secs(1);
        while Instant::now() < until {
            match cmds.try_recv() {
                Ok(Cmd::Quit) | Err(TryRecvError::Disconnected) => {
                    let _ = events.send_event(Event::Closed);
                    return;
                }
                Ok(_) => {}
                Err(TryRecvError::Empty) => std::thread::sleep(Duration::from_millis(20)),
            }
        }
    }
}

const BACK: u32 = 0x101418;
const FORE: u32 = 0xd0d0d0;
const PALETTE: [u32; 16] = [
    0x000000, 0xcd3131, 0x0dbc79, 0xe5e510, 0x2472c8, 0xbc3fbc, 0x11a8cd, 0xcccccc, 0x666666, 0xf14c4c, 0x23d18b,
    0xf5f543, 0x3b8eea, 0xd670d6, 0x29b8db, 0xffffff,
];

struct Gui {
    options: Option<Options>,
    proxy: EventLoopProxy<Event>,
    cmds: Sender<Cmd>,
    cmds_there: Option<Receiver<Cmd>>,
    window: Option<Rc<Window>>,
    surface: Option<softbuffer::Surface<Rc<Window>, Rc<Window>>>,
    font: Font,
    font_wanted: Option<usize>,
    term: Term,
    port: String,
    status: Option<Status>,
    captured: bool,
    notice: &'static str,
    /// For the status line, until the next key: what became of a picture.
    shot: String,
    shots: PathBuf,
    mods: ModifiersState,
    mouse: PhysicalPosition<f64>,
    /// Movement not yet a whole unit.
    rest: (f64, f64, f64),
    /// Lines of scrollback above the screen.
    scroll: usize,
    selection: Option<((usize, usize), (usize, usize))>,
    selecting: bool,
    clipboard: Option<arboard::Clipboard>,
    closing: Option<Instant>,
    #[cfg(windows)]
    hook: Option<crate::winhook::Hook>,
}

impl Gui {
    fn margin(&self) -> usize {
        self.font.width / 2
    }

    /// Top of the console pane, and of the input pane.
    fn panes(&self) -> (usize, usize) {
        let top = self.font.height + 2 * self.margin();
        (top, top + self.term.size().1 * self.font.height + self.margin())
    }

    fn wanted_size(&self) -> PhysicalSize<u32> {
        let w = self.term.size().0 * self.font.width + 2 * self.margin();
        let h = self.panes().1 + 3 * self.font.height + 2 * self.margin();
        PhysicalSize::new(w as u32, h as u32)
    }

    /// The console cell under the pointer, in the numbering of Term::line.
    fn cell_at(&self, p: PhysicalPosition<f64>) -> (usize, usize) {
        let (cols, rows) = self.term.size();
        let x = (p.x as usize).saturating_sub(self.margin()) / self.font.width;
        let y = (p.y as usize).saturating_sub(self.panes().0) / self.font.height;
        (x.min(cols - 1), self.term.history_len() - self.scroll + y.min(rows - 1))
    }

    fn redraw(&mut self) {
        if let Some(w) = &self.window {
            w.request_redraw();
        }
    }

    fn send(&self, c: Cmd) {
        let _ = self.cmds.send(c);
    }

    fn scroll_by(&mut self, lines: isize) {
        self.scroll = self.scroll.saturating_add_signed(lines).min(self.term.history_len());
        self.redraw();
    }

    fn capture(&mut self) {
        let Some(w) = self.window.clone() else { return };
        if self.status.map(|s| s.mode) != Some(Mode::Framed) {
            self.notice = "No answer from the board: keyboard and mouse cannot be sent.";
            self.redraw();
            return;
        }
        if w.set_cursor_grab(CursorGrabMode::Locked).is_err() && w.set_cursor_grab(CursorGrabMode::Confined).is_err() {
            self.notice = "The pointer cannot be held; not captured.";
            self.redraw();
            return;
        }
        w.set_cursor_visible(false);
        self.captured = true;
        self.notice = "";
        self.rest = (0.0, 0.0, 0.0);
        self.recentre();
        #[cfg(windows)]
        {
            use winit::raw_window_handle::{HasWindowHandle, RawWindowHandle};
            if let Ok(RawWindowHandle::Win32(h)) = w.window_handle().map(|h| h.as_raw()) {
                let proxy = self.proxy.clone();
                let wake = Box::new(move || {
                    let _ = proxy.send_event(Event::Hook);
                });
                self.hook = crate::winhook::Hook::set(h.hwnd.get(), wake);
                if self.hook.is_none() {
                    self.notice = "No keyboard hook: Windows keeps its system keys.";
                }
            }
        }
        self.redraw();
    }

    fn recentre(&self) {
        if let Some(w) = &self.window {
            let s = w.inner_size();
            let y = self.panes().1 as u32 + self.font.height as u32;
            let _ = w.set_cursor_position(PhysicalPosition::new(s.width / 2, y.min(s.height.saturating_sub(2))));
        }
    }

    fn release(&mut self) {
        if !self.captured {
            return;
        }
        self.captured = false;
        #[cfg(windows)]
        {
            self.hook = None;
        }
        if let Some(w) = &self.window {
            let _ = w.set_cursor_grab(CursorGrabMode::None);
            w.set_cursor_visible(true);
        }
        self.send(Cmd::ReleaseAll);
        self.redraw();
    }

    /// A key while captured.
    fn board_key(&mut self, usage: u8, down: bool, tap: bool) {
        if usage == RCTRL {
            if down {
                self.release();
            }
        } else if tap {
            if down {
                self.send(Cmd::Key(usage, true));
                self.send(Cmd::Key(usage, false));
            }
        } else {
            self.send(Cmd::Key(usage, down));
        }
    }

    fn copy(&mut self) {
        if let (Some((a, b)), Some(c)) = (self.selection, &mut self.clipboard) {
            let _ = c.set_text(self.term.copy(a, b));
        }
    }

    fn paste(&mut self) {
        if let Some(text) = self.clipboard.as_mut().and_then(|c| c.get_text().ok()) {
            let text = text.replace("\r\n", "\r").replace('\n', "\r");
            self.send(Cmd::Console(text.into_bytes()));
        }
    }

    fn key_event(&mut self, e: KeyEvent, synthetic: bool) {
        let down = e.state == ElementState::Pressed;
        if down && !self.shot.is_empty() {
            self.shot.clear();
            self.redraw();
        }
        if self.captured {
            // With the hook only releases it did not take come here.
            if !(down && (synthetic || e.repeat)) {
                let code = e.physical_key.to_scancode();
                #[cfg(windows)]
                let usage = code.and_then(keys::from_windows);
                #[cfg(not(windows))]
                let usage = code.and_then(keys::from_evdev);
                if let Some(u) = usage {
                    self.board_key(u, down, false);
                }
            }
            return;
        }
        if !down || synthetic {
            return;
        }
        let (shift, ctrl, alt) = (self.mods.shift_key(), self.mods.control_key(), self.mods.alt_key());
        let named = match &e.logical_key {
            Key::Named(n) => Some(*n),
            _ => None,
        };
        let page = self.term.size().1 as isize - 1;
        match named {
            Some(NamedKey::PageUp) if shift => return self.scroll_by(page),
            Some(NamedKey::PageDown) if shift => return self.scroll_by(-page),
            Some(NamedKey::Insert) if shift => return self.paste(),
            Some(NamedKey::Insert) if ctrl => return self.copy(),
            _ => {}
        }
        if let (true, true, Key::Character(c)) = (ctrl, shift, &e.logical_key) {
            match c.to_ascii_lowercase().as_str() {
                "c" => return self.copy(),
                "v" => return self.paste(),
                _ => {}
            }
        }
        use ConsoleKey as K;
        let text = e.text.as_deref().unwrap_or("");
        let key = match (named, &e.logical_key) {
            (Some(n), _) => match n {
                NamedKey::Enter => K::Enter,
                NamedKey::Backspace => K::Backspace,
                NamedKey::Tab => K::Tab,
                NamedKey::Escape => K::Escape,
                NamedKey::Space => K::Text(" "),
                NamedKey::ArrowUp => K::Up,
                NamedKey::ArrowDown => K::Down,
                NamedKey::ArrowRight => K::Right,
                NamedKey::ArrowLeft => K::Left,
                NamedKey::Home => K::Home,
                NamedKey::End => K::End,
                NamedKey::PageUp => K::PageUp,
                NamedKey::PageDown => K::PageDown,
                NamedKey::Insert => K::Insert,
                NamedKey::Delete => K::Delete,
                NamedKey::F1 => K::F(1),
                NamedKey::F2 => K::F(2),
                NamedKey::F3 => K::F(3),
                NamedKey::F4 => K::F(4),
                NamedKey::F5 => K::F(5),
                NamedKey::F6 => K::F(6),
                NamedKey::F7 => K::F(7),
                NamedKey::F8 => K::F(8),
                NamedKey::F9 => K::F(9),
                NamedKey::F10 => K::F(10),
                NamedKey::F11 => K::F(11),
                NamedKey::F12 => K::F(12),
                _ => return,
            },
            // With Ctrl or Alt alone the text is a control character or nothing; the key's own is wanted.
            (None, Key::Character(c)) if ctrl != alt => K::Text(c),
            _ if !text.is_empty() => K::Text(text),
            _ => return,
        };
        let bytes = console_bytes(key, shift, ctrl, alt, self.term.app_cursor);
        self.scroll = 0;
        self.selection = None;
        self.send(Cmd::Console(bytes));
        self.redraw();
    }

    fn status_text(&self) -> String {
        // In place of the counters, which would push the name out of the window.
        if !self.shot.is_empty() {
            return format!("{} | {}", self.port, self.shot);
        }
        match self.status {
            None => self.port.clone(),
            Some(s) => {
                let line = match s.mode {
                    Mode::Looking => "looking".into(),
                    Mode::Plain => "plain terminal (no answer)".into(),
                    Mode::Framed => format!("framed, {}", s.machine.map(machine_name).unwrap_or_default()),
                };
                format!("{} | {line} | bad {}+{} lost {}", self.port, s.board_bad, s.bad, s.board_lost)
            }
        }
    }

    fn paint(&mut self) {
        let Some(window) = self.window.clone() else { return };
        let size = window.inner_size();
        let status = self.status_text();
        let (top, input) = self.panes();
        let (font, margin) = (self.font, self.margin());
        let Some(surface) = &mut self.surface else { return };
        let (Some(w), Some(h)) = (NonZeroU32::new(size.width), NonZeroU32::new(size.height)) else { return };
        if surface.resize(w, h).is_err() {
            return;
        }
        let Ok(mut pixels) = surface.buffer_mut() else { return };
        let mut c = Canvas { pixels: &mut pixels, width: size.width as usize, height: size.height as usize };
        c.fill(0, 0, c.width, c.height, BACK);
        c.fill(0, 0, c.width, top - margin / 2, 0x283038);
        c.text(font, margin, margin, &status, FORE, 0x283038);

        let (cols, rows) = self.term.size();
        let first = self.term.history_len() - self.scroll;
        let (cx, cy) = self.term.cursor();
        let selected = self.selection.map(|(a, b)| {
            let (a, b) = ((a.1, a.0), (b.1, b.0));
            (a.min(b), a.max(b))
        });
        for row in 0..rows {
            let line = self.term.line(first + row);
            for (col, cell) in line.iter().take(cols).enumerate() {
                let mut fg = match cell.fg {
                    term::DEFAULT => FORE,
                    n => PALETTE[usize::from(n & 15)],
                };
                let mut bg = match cell.bg {
                    term::DEFAULT => BACK,
                    n => PALETTE[usize::from(n & 15)],
                };
                let cursor = self.scroll == 0 && self.term.cursor_visible && !self.captured && (col, row) == (cx, cy);
                let inside = selected.is_some_and(|(a, b)| (a..=b).contains(&(first + row, col)));
                if (cell.attr & term::REVERSE != 0) ^ self.term.reverse_screen ^ cursor ^ inside {
                    std::mem::swap(&mut fg, &mut bg);
                }
                let (x, y) = (margin + col * font.width, top + row * font.height);
                c.cell(font, x, y, cell.c, fg, bg, cell.attr & term::BOLD != 0);
                if cell.attr & term::UNDERLINE != 0 {
                    c.fill(x, y + font.height - 1, font.width, 1, fg);
                }
            }
        }

        let back = if self.captured { 0x7a2e2e } else { 0x1e2a36 };
        c.fill(0, input, c.width, c.height.saturating_sub(input), back);
        let text: [&str; 3] = if self.captured {
            let framed = self.status.map(|s| s.mode) == Some(Mode::Framed);
            let note = if framed { self.notice } else { "NO ANSWER from the board: nothing is sent." };
            ["CAPTURED: keyboard and mouse go to the board.", "Right Ctrl releases them.", note]
        } else {
            [
                "INPUT PANE: click here to give keyboard and mouse to the board.",
                "Console: type above. Ctrl+Shift+C/V or right click copy/paste, Shift+PgUp.",
                self.notice,
            ]
        };
        for (i, t) in text.iter().enumerate() {
            c.text(font, margin, input + margin + i * font.height, t, 0xffffff, back);
        }
        let _ = pixels.present();
    }
}

impl ApplicationHandler<Event> for Gui {
    fn resumed(&mut self, el: &ActiveEventLoop) {
        if self.window.is_some() {
            return;
        }
        let attributes = Window::default_attributes().with_title("nano68k").with_inner_size(self.wanted_size());
        let window = match el.create_window(attributes) {
            Ok(w) => Rc::new(w),
            Err(e) => {
                eprintln!("nano68k-host: {e}");
                return el.exit();
            }
        };
        // Now the screen's scale is known.
        let height = self.font_wanted.unwrap_or((16.0 * window.scale_factor()).round() as usize);
        self.font = Font::new(height);
        let _ = window.request_inner_size(self.wanted_size());
        let surface = softbuffer::Context::new(window.clone()).and_then(|c| softbuffer::Surface::new(&c, window.clone()));
        match surface {
            Ok(s) => self.surface = Some(s),
            Err(e) => {
                eprintln!("nano68k-host: {e}");
                return el.exit();
            }
        }
        self.window = Some(window);
        if let (Some(options), Some(cmds)) = (self.options.take(), self.cmds_there.take()) {
            let proxy = self.proxy.clone();
            std::thread::spawn(move || port_thread(options, cmds, proxy));
        }
    }

    fn new_events(&mut self, el: &ActiveEventLoop, _: StartCause) {
        // Should the port's thread hang, the window closes all the same.
        if self.closing.is_some_and(|t| t.elapsed() > Duration::from_secs(2)) {
            el.exit();
        }
    }

    fn user_event(&mut self, el: &ActiveEventLoop, event: Event) {
        match event {
            Event::Output(data) => {
                let before = self.term.history_len();
                self.term.feed(&data);
                if !self.term.reply.is_empty() {
                    let reply = std::mem::take(&mut self.term.reply);
                    self.send(Cmd::Console(reply));
                }
                // A scrolled-back view stays where it is.
                if self.scroll > 0 {
                    self.scroll = (self.scroll + self.term.history_len() - before).min(self.term.history_len());
                }
                self.redraw();
            }
            Event::Shot(shot) => {
                self.shot = match shot.and_then(|p| save::new_file(&self.shots, &p)) {
                    Ok(name) => format!("saved {name}"),
                    Err(e) => format!("no picture: {e}"),
                };
                self.redraw();
            }
            Event::State { port, status } => {
                self.port = port;
                self.status = status;
                if status.is_none() {
                    self.release();
                }
                self.redraw();
            }
            #[cfg(windows)]
            Event::Hook => {
                for k in crate::winhook::Hook::take() {
                    if !self.captured {
                        break;
                    }
                    if let Some((usage, tap)) = keys::from_windows_hook(k.vk, k.scan, k.extended) {
                        self.board_key(usage, k.down, tap);
                    }
                }
            }
            Event::Closed => el.exit(),
        }
    }

    fn window_event(&mut self, el: &ActiveEventLoop, _: WindowId, event: WindowEvent) {
        match event {
            WindowEvent::CloseRequested => {
                self.release();
                if self.closing.is_some() {
                    return el.exit();
                }
                self.closing = Some(Instant::now());
                self.send(Cmd::Quit);
                el.set_control_flow(ControlFlow::wait_duration(Duration::from_millis(2100)));
            }
            WindowEvent::RedrawRequested => self.paint(),
            WindowEvent::Resized(_) => self.redraw(),
            WindowEvent::ModifiersChanged(m) => self.mods = m.state(),
            WindowEvent::Focused(false) => {
                self.release();
                self.selecting = false;
            }
            WindowEvent::KeyboardInput { event, is_synthetic, .. } => self.key_event(event, is_synthetic),
            WindowEvent::CursorMoved { position, .. } => {
                self.mouse = position;
                if self.selecting {
                    let end = self.cell_at(position);
                    if let Some(s) = &mut self.selection {
                        s.1 = end;
                    }
                    self.redraw();
                }
            }
            WindowEvent::MouseInput { state, button, .. } => {
                let down = state == ElementState::Pressed;
                if self.captured {
                    let n = match button {
                        MouseButton::Left => 0,
                        MouseButton::Right => 1,
                        MouseButton::Middle => 2,
                        _ => return,
                    };
                    return self.send(Cmd::Button(n, down));
                }
                let (top, input) = self.panes();
                let y = self.mouse.y as usize;
                match button {
                    MouseButton::Left if down && y >= input => self.capture(),
                    MouseButton::Left if down && y >= top => {
                        let at = self.cell_at(self.mouse);
                        self.selection = Some((at, at));
                        self.selecting = true;
                        self.redraw();
                    }
                    MouseButton::Left if !down => {
                        self.selecting = false;
                        if self.selection.is_some_and(|s| s.0 == s.1) {
                            self.selection = None;
                            self.redraw();
                        }
                    }
                    MouseButton::Right if down && (top..input).contains(&y) => self.paste(),
                    _ => {}
                }
            }
            WindowEvent::MouseWheel { delta, .. } => {
                let notches = match delta {
                    MouseScrollDelta::LineDelta(_, y) => f64::from(y),
                    MouseScrollDelta::PixelDelta(p) => p.y / 40.0,
                };
                if self.captured {
                    self.rest.2 += notches;
                    let whole = self.rest.2.trunc();
                    self.rest.2 -= whole;
                    if whole != 0.0 {
                        self.send(Cmd::Motion(0, 0, whole as i32));
                    }
                } else {
                    self.scroll_by((notches * 3.0) as isize);
                }
            }
            _ => {}
        }
    }

    fn device_event(&mut self, _: &ActiveEventLoop, _: DeviceId, event: DeviceEvent) {
        if let (true, DeviceEvent::MouseMotion { delta }) = (self.captured, event) {
            self.rest.0 += delta.0;
            self.rest.1 += delta.1;
            let (x, y) = (self.rest.0.trunc(), self.rest.1.trunc());
            self.rest.0 -= x;
            self.rest.1 -= y;
            if x != 0.0 || y != 0.0 {
                self.send(Cmd::Motion(x as i32, y as i32, 0));
            }
            self.recentre();
        }
    }
}

pub fn run(o: Options) -> Result<(), String> {
    let events = EventLoop::<Event>::with_user_event().build().map_err(|e| e.to_string())?;
    let (cmds, cmds_there) = channel();
    let mut gui = Gui {
        proxy: events.create_proxy(),
        cmds,
        cmds_there: Some(cmds_there),
        window: None,
        surface: None,
        font: Font::new(o.font.unwrap_or(16)),
        font_wanted: o.font,
        term: Term::new(o.cols, o.rows),
        port: "opening the port".into(),
        status: None,
        captured: false,
        notice: "",
        shot: String::new(),
        shots: o.shots.clone().unwrap_or_else(save::default_folder),
        mods: ModifiersState::empty(),
        mouse: PhysicalPosition::new(0.0, 0.0),
        rest: (0.0, 0.0, 0.0),
        scroll: 0,
        selection: None,
        selecting: false,
        clipboard: arboard::Clipboard::new().ok(),
        closing: None,
        options: Some(o),
        #[cfg(windows)]
        hook: None,
    };
    events.run_app(&mut gui).map_err(|e| e.to_string())
}
