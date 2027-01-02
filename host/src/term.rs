//! A VT100 screen with the usual later additions, and its scrollback.
use std::collections::VecDeque;

pub const BOLD: u8 = 1;
pub const UNDERLINE: u8 = 2;
pub const REVERSE: u8 = 4;
/// No colour set.
pub const DEFAULT: u8 = 255;
const HISTORY: usize = 5000;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Cell {
    pub c: char,
    pub attr: u8,
    pub fg: u8,
    pub bg: u8,
}

const BLANK: Cell = Cell { c: ' ', attr: 0, fg: DEFAULT, bg: DEFAULT };

#[derive(Clone, Copy)]
struct Cursor {
    x: usize,
    y: usize,
    pen: Cell,
    /// In the last column, with the next character due on the next line.
    wrap: bool,
    graphics: [bool; 2],
    shift: usize,
    origin: bool,
}

enum State {
    Ground,
    Escape,
    Charset(usize),
    Skip,
    Csi,
    /// An OSC or other string, to BEL or ESC \.
    Str,
    StrEscape,
}

pub struct Term {
    cols: usize,
    rows: usize,
    screen: Vec<Vec<Cell>>,
    /// The main screen while the other one is shown.
    main: Option<(Vec<Vec<Cell>>, Cursor)>,
    history: VecDeque<Vec<Cell>>,
    cur: Cursor,
    saved: Cursor,
    top: usize,
    bottom: usize,
    tabs: Vec<bool>,
    autowrap: bool,
    insert: bool,
    newline: bool,
    pub app_cursor: bool,
    pub cursor_visible: bool,
    pub reverse_screen: bool,
    state: State,
    params: Vec<u16>,
    private: u8,
    utf: u32,
    more: u8,
    /// Answers to the program's questions, for the line.
    pub reply: Vec<u8>,
}

fn tab_stops(cols: usize) -> Vec<bool> {
    (0..cols).map(|i| i % 8 == 0 && i != 0).collect()
}

impl Term {
    pub fn new(cols: usize, rows: usize) -> Term {
        let cur = Cursor { x: 0, y: 0, pen: BLANK, wrap: false, graphics: [false; 2], shift: 0, origin: false };
        Term {
            cols,
            rows,
            screen: vec![vec![BLANK; cols]; rows],
            main: None,
            history: VecDeque::new(),
            cur,
            saved: cur,
            top: 0,
            bottom: rows - 1,
            tabs: tab_stops(cols),
            autowrap: true,
            insert: false,
            newline: false,
            app_cursor: false,
            cursor_visible: true,
            reverse_screen: false,
            state: State::Ground,
            params: Vec::new(),
            private: 0,
            utf: 0,
            more: 0,
            reply: Vec::new(),
        }
    }

    pub fn size(&self) -> (usize, usize) {
        (self.cols, self.rows)
    }

    pub fn cursor(&self) -> (usize, usize) {
        (self.cur.x, self.cur.y)
    }

    pub fn history_len(&self) -> usize {
        self.history.len()
    }

    /// Line `n` counted through the scrollback and then the screen.
    pub fn line(&self, n: usize) -> &[Cell] {
        match self.history.get(n) {
            Some(l) => l,
            None => &self.screen[(n - self.history.len()).min(self.rows - 1)],
        }
    }

    /// A screen line as text, without its trailing blanks.
    pub fn text(&self, y: usize) -> String {
        let s: String = self.screen[y].iter().map(|c| c.c).collect();
        s.trim_end().into()
    }

    /// The text between two places of `line` numbering, both included.
    pub fn copy(&self, a: (usize, usize), b: (usize, usize)) -> String {
        let (a, b) = if (a.1, a.0) <= (b.1, b.0) { (a, b) } else { (b, a) };
        let mut out = String::new();
        for y in a.1..=b.1 {
            let l = self.line(y);
            let from = if y == a.1 { a.0.min(l.len()) } else { 0 };
            let to = if y == b.1 { (b.0 + 1).min(l.len()) } else { l.len() };
            let s: String = l[from..to.max(from)].iter().map(|c| c.c).collect();
            out.push_str(s.trim_end());
            if y != b.1 {
                out.push('\n');
            }
        }
        out
    }

    pub fn feed(&mut self, data: &[u8]) {
        for &b in data {
            self.byte(b);
        }
    }

    fn byte(&mut self, b: u8) {
        if self.more > 0 {
            if b & 0xc0 == 0x80 {
                self.utf = self.utf << 6 | u32::from(b & 0x3f);
                self.more -= 1;
                if self.more == 0 {
                    self.print(char::from_u32(self.utf).unwrap_or('\u{fffd}'));
                }
                return;
            }
            self.more = 0;
            self.print('\u{fffd}');
        }
        // Controls work inside sequences too.
        if b < 0x20 && !matches!(self.state, State::Str | State::StrEscape) {
            match b {
                0x08 => {
                    self.cur.x = self.cur.x.saturating_sub(1);
                    self.cur.wrap = false;
                }
                0x09 => {
                    let mut x = self.cur.x + 1;
                    while x < self.cols - 1 && !self.tabs[x] {
                        x += 1;
                    }
                    self.cur.x = x.min(self.cols - 1);
                }
                0x0a..=0x0c => {
                    self.index();
                    if self.newline {
                        self.cur.x = 0;
                    }
                }
                0x0d => {
                    self.cur.x = 0;
                    self.cur.wrap = false;
                }
                0x0e => self.cur.shift = 1,
                0x0f => self.cur.shift = 0,
                0x18 | 0x1a => self.state = State::Ground,
                0x1b => self.state = State::Escape,
                _ => {}
            }
            return;
        }
        match self.state {
            State::Ground => match b {
                0x7f => {}
                0..0x80 => self.print(char::from(b)),
                0xc2..=0xdf => (self.utf, self.more) = (u32::from(b & 0x1f), 1),
                0xe0..=0xef => (self.utf, self.more) = (u32::from(b & 0x0f), 2),
                0xf0..=0xf4 => (self.utf, self.more) = (u32::from(b & 0x07), 3),
                _ => self.print('\u{fffd}'),
            },
            State::Escape => self.escape(b),
            State::Charset(g) => {
                self.cur.graphics[g] = b == b'0';
                self.state = State::Ground;
            }
            State::Skip => self.state = State::Ground,
            State::Csi => self.csi(b),
            State::Str => {
                if b == 7 {
                    self.state = State::Ground;
                } else if b == 0x1b {
                    self.state = State::StrEscape;
                }
            }
            State::StrEscape => self.state = if b == b'\\' { State::Ground } else { State::Str },
        }
    }

    fn print(&mut self, c: char) {
        const GRAPHICS: &str = "♦▒␉␌␍␊°±␤␋┘┐┌└┼⎺⎻─⎼⎽├┤┴┬│≤≥π≠£·";
        let c = match c {
            '`'..='~' if self.cur.graphics[self.cur.shift] => GRAPHICS.chars().nth(c as usize - 0x60).unwrap_or(c),
            c if c.is_control() => return,
            c => c,
        };
        if self.cur.wrap && self.autowrap {
            self.cur.x = 0;
            self.index();
        }
        self.cur.wrap = false;
        if self.insert {
            let row = &mut self.screen[self.cur.y];
            row.insert(self.cur.x, BLANK);
            row.truncate(self.cols);
        }
        self.screen[self.cur.y][self.cur.x] = Cell { c, ..self.cur.pen };
        if self.cur.x + 1 < self.cols {
            self.cur.x += 1;
        } else {
            self.cur.wrap = true;
        }
    }

    fn blank(&self) -> Cell {
        Cell { bg: self.cur.pen.bg, ..BLANK }
    }

    fn scroll_up(&mut self, top: usize, n: usize) {
        for _ in 0..n.min(self.bottom + 1 - top) {
            let l = self.screen.remove(top);
            if top == 0 && self.main.is_none() {
                self.history.push_back(l);
                if self.history.len() > HISTORY {
                    self.history.pop_front();
                }
            }
            self.screen.insert(self.bottom, vec![self.blank(); self.cols]);
        }
    }

    fn scroll_down(&mut self, top: usize, n: usize) {
        for _ in 0..n.min(self.bottom + 1 - top) {
            self.screen.remove(self.bottom);
            self.screen.insert(top, vec![self.blank(); self.cols]);
        }
    }

    fn index(&mut self) {
        self.cur.wrap = false;
        if self.cur.y == self.bottom {
            self.scroll_up(self.top, 1);
        } else if self.cur.y + 1 < self.rows {
            self.cur.y += 1;
        }
    }

    fn reverse_index(&mut self) {
        self.cur.wrap = false;
        if self.cur.y == self.top {
            self.scroll_down(self.top, 1);
        } else {
            self.cur.y = self.cur.y.saturating_sub(1);
        }
    }

    /// Place the cursor; rows count from the region's top in origin mode.
    fn place(&mut self, x: usize, y: usize) {
        let (low, high) = if self.cur.origin { (self.top, self.bottom) } else { (0, self.rows - 1) };
        self.cur.x = x.min(self.cols - 1);
        self.cur.y = (y + low).min(high);
        self.cur.wrap = false;
    }

    fn escape(&mut self, b: u8) {
        self.state = State::Ground;
        match b {
            b'[' => {
                self.state = State::Csi;
                self.params.clear();
                self.params.push(0);
                self.private = 0;
            }
            b']' | b'P' | b'^' | b'_' => self.state = State::Str,
            b'(' => self.state = State::Charset(0),
            b')' => self.state = State::Charset(1),
            b'#' | b'%' | b' ' => self.state = State::Skip,
            b'7' => self.saved = self.cur,
            b'8' => self.cur = self.saved,
            b'D' => self.index(),
            b'E' => {
                self.cur.x = 0;
                self.index();
            }
            b'M' => self.reverse_index(),
            b'H' => self.tabs[self.cur.x] = true,
            b'Z' => self.reply.extend_from_slice(b"\x1b[?1;2c"),
            b'c' => {
                let history = std::mem::take(&mut self.history);
                *self = Term::new(self.cols, self.rows);
                self.history = history;
            }
            _ => {}
        }
    }

    fn csi(&mut self, b: u8) {
        match b {
            b'0'..=b'9' => {
                let p = self.params.last_mut().expect("one at least");
                *p = p.saturating_mul(10).saturating_add(u16::from(b - b'0'));
            }
            b';' if self.params.len() < 16 => self.params.push(0),
            b'?' | b'>' | b'=' => self.private = b,
            0x20..=0x2f => self.private = b'!',
            0x40..=0x7e => {
                self.state = State::Ground;
                match self.private {
                    0 => self.sequence(b),
                    b'?' if b == b'h' || b == b'l' => self.modes(b == b'h'),
                    _ => {}
                }
            }
            _ => {}
        }
    }

    fn sequence(&mut self, b: u8) {
        let p0 = usize::from(self.params[0]);
        let n = p0.max(1);
        let p1 = usize::from(self.params.get(1).copied().unwrap_or(0));
        let (x, y) = (self.cur.x, self.cur.y);
        let blank = self.blank();
        // Relative movement stops at the region's edge when it starts inside.
        let up_to = if y >= self.top { self.top } else { 0 };
        let down_to = if y <= self.bottom { self.bottom } else { self.rows - 1 };
        match b {
            b'A' | b'F' => self.cur.y = y.saturating_sub(n).max(up_to),
            b'B' | b'E' | b'e' => self.cur.y = (y + n).min(down_to),
            b'C' | b'a' => self.cur.x = (x + n).min(self.cols - 1),
            b'D' => self.cur.x = x.saturating_sub(n),
            b'G' | b'`' => self.cur.x = (n - 1).min(self.cols - 1),
            b'd' => self.place(x, n - 1),
            b'H' | b'f' => self.place(p1.max(1) - 1, n - 1),
            b'J' => {
                let (from, to) = match p0 {
                    0 => (y + 1, self.rows),
                    1 => (0, y),
                    _ => (0, self.rows),
                };
                for l in &mut self.screen[from..to] {
                    l.fill(blank);
                }
                match p0 {
                    0 => self.screen[y][x..].fill(blank),
                    1 => self.screen[y][..=x].fill(blank),
                    3 => self.history.clear(),
                    _ => {}
                }
            }
            b'K' => match p0 {
                0 => self.screen[y][x..].fill(blank),
                1 => self.screen[y][..=x].fill(blank),
                _ => self.screen[y].fill(blank),
            },
            b'X' => self.screen[y][x..(x + n).min(self.cols)].fill(blank),
            b'@' | b'P' => {
                let row = &mut self.screen[y];
                for _ in 0..n.min(self.cols - x) {
                    if b == b'@' {
                        row.insert(x, blank);
                        row.pop();
                    } else {
                        row.remove(x);
                        row.push(blank);
                    }
                }
            }
            b'L' if y >= self.top && y <= self.bottom => self.scroll_down(y, n),
            b'M' if y >= self.top && y <= self.bottom => {
                // Deleted lines are not kept.
                for _ in 0..n.min(self.bottom + 1 - y) {
                    self.screen.remove(y);
                    self.screen.insert(self.bottom, vec![blank; self.cols]);
                }
            }
            b'S' => self.scroll_up(self.top, n),
            b'T' => self.scroll_down(self.top, n),
            b'g' => match p0 {
                0 => self.tabs[x] = false,
                3 => self.tabs.fill(false),
                _ => {}
            },
            b'm' => self.rendition(),
            b'r' => {
                let bottom = if p1 == 0 { self.rows } else { p1.min(self.rows) };
                if n < bottom {
                    (self.top, self.bottom) = (n - 1, bottom - 1);
                    self.place(0, 0);
                }
            }
            b'h' | b'l' => match p0 {
                4 => self.insert = b == b'h',
                20 => self.newline = b == b'h',
                _ => {}
            },
            b's' => self.saved = self.cur,
            b'u' => self.cur = self.saved,
            b'n' if p0 == 5 => self.reply.extend_from_slice(b"\x1b[0n"),
            b'n' if p0 == 6 => {
                let row = y - if self.cur.origin { self.top } else { 0 };
                self.reply.extend(format!("\x1b[{};{}R", row + 1, x + 1).bytes());
            }
            b'c' if p0 == 0 => self.reply.extend_from_slice(b"\x1b[?1;2c"),
            _ => {}
        }
        if matches!(b, b'A'..=b'D' | b'G' | b'J' | b'K' | b'P' | b'@' | b'X') {
            self.cur.wrap = false;
        }
    }

    fn modes(&mut self, set: bool) {
        for i in 0..self.params.len() {
            match self.params[i] {
                1 => self.app_cursor = set,
                5 => self.reverse_screen = set,
                6 => {
                    self.cur.origin = set;
                    self.place(0, 0);
                }
                7 => self.autowrap = set,
                25 => self.cursor_visible = set,
                47 | 1047 | 1049 => {
                    if set && self.main.is_none() {
                        let empty = vec![vec![BLANK; self.cols]; self.rows];
                        self.main = Some((std::mem::replace(&mut self.screen, empty), self.cur));
                    } else if !set {
                        if let Some((screen, cur)) = self.main.take() {
                            self.screen = screen;
                            self.cur = cur;
                        }
                    }
                }
                _ => {}
            }
        }
    }

    fn rendition(&mut self) {
        let pen = &mut self.cur.pen;
        let mut it = self.params.iter().copied();
        while let Some(p) = it.next() {
            match p {
                0 => *pen = BLANK,
                1 => pen.attr |= BOLD,
                4 => pen.attr |= UNDERLINE,
                7 => pen.attr |= REVERSE,
                22 => pen.attr &= !BOLD,
                24 => pen.attr &= !UNDERLINE,
                27 => pen.attr &= !REVERSE,
                30..=37 => pen.fg = (p - 30) as u8,
                39 => pen.fg = DEFAULT,
                40..=47 => pen.bg = (p - 40) as u8,
                49 => pen.bg = DEFAULT,
                90..=97 => pen.fg = (p - 82) as u8,
                100..=107 => pen.bg = (p - 92) as u8,
                // 256 and true colours: their words are skipped.
                38 | 48 => {
                    let n = if it.next() == Some(2) { 3 } else { 1 };
                    for _ in 0..n {
                        it.next();
                    }
                }
                _ => {}
            }
        }
    }
}
