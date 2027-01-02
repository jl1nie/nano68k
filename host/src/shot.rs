//! Takes the pictures that `fbshot` sends as text out of the console bytes (docs/host/README.md, The picture as text).
//! No port and no clock: the caller passes the time in milliseconds. Needs nothing but std, so that
//! scripts/check-fbshot.sh compiles it alone.

const START: &[u8] = b"FBSHOT1 ";
/// So long a line that may become `FBSHOT1` waits for its next byte.
const HOLD_MS: u64 = 50;
/// A picture without a byte for so long is spoilt.
const SILENT_MS: u64 = 5000;
const MAX_SIDE: usize = 2048;
const HEADER_MAX: usize = 48;
const ENCODED: usize = 76;

/// A line is `width * depth / 8` bytes, the leftmost pixel in the highest bits, 0 black.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Picture {
    pub width: usize,
    pub height: usize,
    pub depth: u8,
    pub data: Vec<u8>,
}

/// A finished picture, or why there is none.
pub type Shot = Result<Picture, String>;

#[derive(Clone, Copy)]
enum Step {
    /// The byte P before a line.
    Above,
    Code,
    Literal(usize),
    Repeat(usize),
}

struct Pending {
    picture: Picture,
    step: Step,
    /// P of the present line.
    above: usize,
    /// The last byte of the picture.
    last: u64,
    /// Reported; what still looks like the picture is swallowed.
    spoilt: bool,
}

#[derive(Default)]
pub struct Filter {
    /// The present line so far, while it is held.
    line: Vec<u8>,
    /// The present line is ordinary output: its bytes pass at once.
    passing: bool,
    picture: Option<Pending>,
    last: u64,
}

fn crc32(data: &[u8]) -> u32 {
    !data.iter().fold(!0u32, |c, &b| (0..8).fold(c ^ u32::from(b), |c, _| (c >> 1) ^ (0xedb8_8320 & 0u32.wrapping_sub(c & 1))))
}

fn trimmed(line: &[u8]) -> &[u8] {
    let end = line.iter().rposition(|&b| b != b'\r' && b != b'\n').map_or(0, |i| i + 1);
    &line[..end]
}

/// May still become, or is, a `FBSHOT1` line.
fn header_shape(line: &[u8]) -> bool {
    let n = line.len().min(START.len());
    line[..n] == START[..n] && line.len() <= HEADER_MAX && line[n..].iter().all(|&b| b.is_ascii_digit() || b" \r\n".contains(&b))
}

/// May still become, or is, a line of base64 or the `FBEND` line.
fn body_shape(line: &[u8]) -> bool {
    let text = trimmed(line);
    let base64 = text.len() <= ENCODED && text.iter().all(|&b| b.is_ascii_alphanumeric() || b"+/=".contains(&b));
    let end = text.starts_with(b"FBEND ") && text.len() <= HEADER_MAX && text[6..].iter().all(|&b| b.is_ascii_hexdigit() || b == b' ');
    // Only a line end may follow a CR.
    line.len() <= ENCODED + 8 && (base64 || end) && line[text.len()..].iter().all(|&b| b == b'\r' || b == b'\n')
}

fn base64(text: &[u8]) -> Option<Vec<u8>> {
    if text.is_empty() || !text.len().is_multiple_of(4) {
        return None;
    }
    let pad = text.iter().rev().take_while(|&&b| b == b'=').count();
    if pad > 2 {
        return None;
    }
    let mut out = Vec::with_capacity(text.len() / 4 * 3);
    let (mut bits, mut have) = (0u32, 0);
    for &c in &text[..text.len() - pad] {
        let v = match c {
            b'A'..=b'Z' => c - b'A',
            b'a'..=b'z' => c - b'a' + 26,
            b'0'..=b'9' => c - b'0' + 52,
            b'+' => 62,
            b'/' => 63,
            _ => return None,
        };
        bits = bits << 6 | u32::from(v);
        have += 6;
        if have >= 8 {
            have -= 8;
            out.push((bits >> have) as u8);
        }
    }
    Some(out)
}

/// `FBSHOT1 WIDTH HEIGHT DEPTH TURN`: four decimal numbers, or it is not a header.
fn header(text: &[u8]) -> Option<[usize; 4]> {
    let mut words = std::str::from_utf8(text.strip_prefix(START)?).ok()?.split_ascii_whitespace();
    let mut n = [0; 4];
    for v in &mut n {
        *v = words.next()?.parse().ok()?;
    }
    words.next().is_none().then_some(n)
}

impl Pending {
    fn line_bytes(&self) -> usize {
        self.picture.width * usize::from(self.picture.depth) / 8
    }

    /// PackBits and the XOR with the line above.
    fn unpack(&mut self, data: &[u8]) -> Result<(), &'static str> {
        let len = self.line_bytes();
        for &b in data {
            let have = self.picture.data.len() % len;
            match self.step {
                Step::Above => {
                    let y = self.picture.data.len() / len;
                    if y == self.picture.height {
                        return Err("more data than the picture has");
                    }
                    if !matches!(b, 0 | 1 | 2 | 4) || usize::from(b) > y {
                        return Err("a line refers to a wrong line above");
                    }
                    self.above = usize::from(b);
                    self.step = Step::Code;
                }
                Step::Code => {
                    let (n, step) = match b {
                        0..=127 => (usize::from(b) + 1, Step::Literal(usize::from(b) + 1)),
                        128 => return Err("the unused code 128"),
                        _ => (257 - usize::from(b), Step::Repeat(257 - usize::from(b))),
                    };
                    if n > len - have {
                        return Err("a run crosses a line");
                    }
                    self.step = step;
                }
                Step::Literal(n) => {
                    self.put(b, 1);
                    self.step = if n > 1 { Step::Literal(n - 1) } else { self.after(len) };
                }
                Step::Repeat(n) => {
                    self.put(b, n);
                    self.step = self.after(len);
                }
            }
        }
        Ok(())
    }

    fn put(&mut self, b: u8, times: usize) {
        let back = self.above * self.line_bytes();
        let data = &mut self.picture.data;
        for _ in 0..times {
            let above = if back > 0 { data[data.len() - back] } else { 0 };
            data.push(b ^ above);
        }
    }

    fn after(&self, len: usize) -> Step {
        if self.picture.data.len().is_multiple_of(len) {
            Step::Above
        } else {
            Step::Code
        }
    }

    /// `FBEND LENGTH CRC`.
    fn finish(self, text: &[u8]) -> Shot {
        let words: Vec<&str> = std::str::from_utf8(text).unwrap_or("").split_ascii_whitespace().collect();
        let numbers = match words[..] {
            ["FBEND", length, crc] if crc.len() == 8 => length.parse::<usize>().ok().zip(u32::from_str_radix(crc, 16).ok()),
            _ => None,
        };
        let (length, crc) = numbers.ok_or("a wrong FBEND line")?;
        let whole = self.line_bytes() * self.picture.height;
        if !matches!(self.step, Step::Above) || self.picture.data.len() != whole || length != whole {
            return Err(format!("{} of {whole} bytes arrived", self.picture.data.len()));
        }
        if crc32(&self.picture.data) != crc {
            return Err("the check sum is wrong".into());
        }
        Ok(self.picture)
    }
}

impl Filter {
    /// Console bytes in any pieces: ordinary ones are appended to `console`, finished pictures to `shots`.
    pub fn feed(&mut self, now: u64, data: &[u8], console: &mut Vec<u8>, shots: &mut Vec<Shot>) {
        self.silence(now, console, shots);
        for &b in data {
            self.byte(now, b, console, shots);
        }
    }

    /// The passage of time without a byte.
    pub fn poll(&mut self, now: u64, console: &mut Vec<u8>, shots: &mut Vec<Shot>) {
        self.silence(now, console, shots);
        let good = self.picture.as_ref().is_some_and(|p| !p.spoilt);
        if !good && now.saturating_sub(self.last) >= HOLD_MS {
            self.release(console);
        }
    }

    /// No more bytes will come: what is held goes to the console.
    pub fn finish(&mut self, console: &mut Vec<u8>) {
        self.release(console);
    }

    fn silence(&mut self, now: u64, console: &mut Vec<u8>, shots: &mut Vec<Shot>) {
        if self.picture.as_ref().is_some_and(|p| now.saturating_sub(p.last) >= SILENT_MS) {
            self.spoil("nothing for 5 s", shots);
            self.picture = None;
            self.release(console);
        }
    }

    fn release(&mut self, console: &mut Vec<u8>) {
        if !self.line.is_empty() {
            console.append(&mut self.line);
            self.passing = true;
        }
    }

    fn spoil(&mut self, why: &str, shots: &mut Vec<Shot>) {
        if let Some(p) = self.picture.as_mut().filter(|p| !p.spoilt) {
            p.spoilt = true;
            p.picture.data = Vec::new();
            shots.push(Err(why.into()));
        }
    }

    fn byte(&mut self, now: u64, b: u8, console: &mut Vec<u8>, shots: &mut Vec<Shot>) {
        self.last = now;
        if let Some(p) = self.picture.as_mut().filter(|p| !p.spoilt) {
            p.last = now;
        }
        // Outside a picture a CR starts a line too.
        let end = b == b'\n' || (b == b'\r' && self.picture.is_none());
        if self.passing {
            console.push(b);
            self.passing = !end;
            return;
        }
        self.line.push(b);
        if header_shape(&self.line) || (self.picture.is_some() && body_shape(&self.line)) {
            if b == b'\n' {
                self.complete(now, console, shots);
            }
            return;
        }
        self.spoil("other text in between", shots);
        console.append(&mut self.line);
        self.passing = !end;
    }

    /// A held line has ended.
    fn complete(&mut self, now: u64, console: &mut Vec<u8>, shots: &mut Vec<Shot>) {
        let line = std::mem::take(&mut self.line);
        let text = trimmed(&line);
        if let Some([width, height, depth, turn]) = header(text) {
            self.spoil("another picture began", shots);
            let sane = matches!(depth, 1 | 2)
                && (1..=MAX_SIDE).contains(&width)
                && (1..=MAX_SIDE).contains(&height)
                && (width * depth).is_multiple_of(8)
                && turn <= 2;
            let picture = Picture { width, height, depth: depth as u8, data: Vec::new() };
            self.picture = Some(Pending { picture, step: Step::Above, above: 0, last: now, spoilt: !sane });
            if !sane {
                shots.push(Err(format!("a header that cannot be: {width} {height} {depth} {turn}")));
            }
            return;
        }
        if text.starts_with(b"FBEND ") {
            if let Some(p) = self.picture.take() {
                if !p.spoilt {
                    shots.push(p.finish(text));
                }
                return;
            }
        }
        if let (Some(p), Some(data)) = (self.picture.as_mut(), base64(text)) {
            if p.spoilt {
                p.last = now;
            } else if let Err(e) = p.unpack(&data) {
                self.spoil(e, shots);
            }
            return;
        }
        self.spoil("other text in between", shots);
        console.extend(line);
    }
}
