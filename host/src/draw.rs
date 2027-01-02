//! Text into the window's pixels (0x00RRGGBB). Font: Noto Sans Mono (SIL OFL 1.1), as the noto-sans-mono-bitmap crate
//! has it; the line-drawing characters of the VT100 are drawn here.
use noto_sans_mono_bitmap::{get_raster, get_raster_width, FontWeight, RasterHeight};

pub struct Canvas<'a> {
    pub pixels: &'a mut [u32],
    pub width: usize,
    pub height: usize,
}

#[derive(Clone, Copy)]
pub struct Font {
    size: RasterHeight,
    pub width: usize,
    pub height: usize,
}

impl Font {
    /// The nearest size there is.
    pub fn new(height: usize) -> Font {
        let size = match height {
            0..=17 => RasterHeight::Size16,
            18..=21 => RasterHeight::Size20,
            22..=27 => RasterHeight::Size24,
            _ => RasterHeight::Size32,
        };
        Font { size, width: get_raster_width(FontWeight::Regular, size), height: size.val() }
    }
}

fn mix(a: u32, b: u32, t: u8) -> u32 {
    let t = u32::from(t);
    let part = |s: u32| (((a >> s & 0xff) * (255 - t) + (b >> s & 0xff) * t) / 255) << s;
    part(16) | part(8) | part(0)
}

impl Canvas<'_> {
    pub fn fill(&mut self, x: usize, y: usize, w: usize, h: usize, color: u32) {
        for row in y..(y + h).min(self.height) {
            let from = row * self.width + x.min(self.width);
            let to = row * self.width + (x + w).min(self.width);
            self.pixels[from..to].fill(color);
        }
    }

    fn put(&mut self, x: usize, y: usize, color: u32) {
        if x < self.width && y < self.height {
            self.pixels[y * self.width + x] = color;
        }
    }

    /// A line-drawing character: arms from the middle, or a scan line.
    fn lines(&mut self, f: Font, x: usize, y: usize, c: char, fg: u32) -> bool {
        let (mx, my, t) = (f.width / 2, f.height / 2, (f.height / 16).max(1));
        let scan = match c {
            '⎺' => Some(0),
            '⎻' => Some(f.height / 4),
            '⎼' => Some(f.height * 3 / 4),
            '⎽' => Some(f.height - t),
            _ => None,
        };
        if let Some(row) = scan {
            self.fill(x, y + row, f.width, t, fg);
            return true;
        }
        // up, down, left, right
        let arms = match c {
            '┘' => [true, false, true, false],
            '┐' => [false, true, true, false],
            '┌' => [false, true, false, true],
            '└' => [true, false, false, true],
            '┼' => [true, true, true, true],
            '─' => [false, false, true, true],
            '│' => [true, true, false, false],
            '├' => [true, true, false, true],
            '┤' => [true, true, true, false],
            '┴' => [true, false, true, true],
            '┬' => [false, true, true, true],
            _ => return false,
        };
        if arms[0] {
            self.fill(x + mx, y, t, my + t, fg);
        }
        if arms[1] {
            self.fill(x + mx, y + my, t, f.height - my, fg);
        }
        if arms[2] {
            self.fill(x, y + my, mx + t, t, fg);
        }
        if arms[3] {
            self.fill(x + mx, y + my, f.width - mx, t, fg);
        }
        true
    }

    /// One character cell.
    #[allow(clippy::too_many_arguments)]
    pub fn cell(&mut self, f: Font, x: usize, y: usize, c: char, fg: u32, bg: u32, bold: bool) {
        self.fill(x, y, f.width, f.height, bg);
        if c == ' ' || self.lines(f, x, y, c, fg) {
            return;
        }
        let glyph = get_raster(c, FontWeight::Regular, f.size).or_else(|| get_raster('\u{fffd}', FontWeight::Regular, f.size));
        let Some(glyph) = glyph.or_else(|| get_raster('?', FontWeight::Regular, f.size)) else { return };
        for (row, line) in glyph.raster().iter().enumerate() {
            for (col, &v) in line.iter().enumerate() {
                if v > 0 {
                    let color = mix(bg, fg, v);
                    self.put(x + col, y + row, color);
                    // Bold: once more, a pixel to the right.
                    if bold && col + 1 < f.width && v > 96 {
                        self.put(x + col + 1, y + row, color);
                    }
                }
            }
        }
    }

    pub fn text(&mut self, f: Font, x: usize, y: usize, s: &str, fg: u32, bg: u32) {
        for (i, c) in s.chars().enumerate() {
            self.cell(f, x + i * f.width, y, c, fg, bg, false);
        }
    }
}
