//! A picture as a PNG file (docs/host/README.md, The picture as text).
use nano68k_host::shot::Picture;
use std::fs::OpenOptions;
use std::io::Write;
use std::path::{Path, PathBuf};

/// Gray with the picture's depth.
pub fn png(p: &Picture) -> Result<Vec<u8>, String> {
    let mut out = Vec::new();
    let mut e = png::Encoder::new(&mut out, p.width as u32, p.height as u32);
    e.set_color(png::ColorType::Grayscale);
    e.set_depth(if p.depth == 1 { png::BitDepth::One } else { png::BitDepth::Two });
    e.write_header().and_then(|mut w| w.write_image_data(&p.data)).map_err(|e| e.to_string())?;
    Ok(out)
}

/// The user's Pictures folder; on Linux the home folder if there is none.
pub fn default_folder() -> PathBuf {
    let home = std::env::var_os(if cfg!(windows) { "USERPROFILE" } else { "HOME" }).map_or_else(|| ".".into(), PathBuf::from);
    let pictures = home.join("Pictures");
    if cfg!(windows) || pictures.is_dir() {
        pictures
    } else {
        home
    }
}

/// `nano68k-YYYYMMDD-HHMMSS.png` in the folder, with a number added rather than writing over a file. Gives the name.
pub fn new_file(folder: &Path, p: &Picture) -> Result<String, String> {
    let data = png(p)?;
    std::fs::create_dir_all(folder).map_err(|e| format!("{}: {e}", folder.display()))?;
    let stem = format!("nano68k-{}", chrono::Local::now().format("%Y%m%d-%H%M%S"));
    for n in 1..100 {
        let name = if n == 1 { format!("{stem}.png") } else { format!("{stem}-{n}.png") };
        match OpenOptions::new().write(true).create_new(true).open(folder.join(&name)) {
            Ok(mut f) => return f.write_all(&data).map(|_| name).map_err(|e| e.to_string()),
            Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => {}
            Err(e) => return Err(format!("{}: {e}", folder.display())),
        }
    }
    Err("too many pictures in one second".into())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_png_has_the_pictures_depth_and_bytes() {
        for depth in [1u8, 2] {
            let width = 24;
            let data: Vec<u8> = (0..width * usize::from(depth) / 8 * 5).map(|i| (i * 37) as u8).collect();
            let p = Picture { width, height: 5, depth, data };
            let file = png(&p).unwrap();
            let mut r = png::Decoder::new(std::io::Cursor::new(file)).read_info().unwrap();
            let mut out = vec![0; p.data.len()];
            let info = r.next_frame(&mut out).unwrap();
            assert_eq!((info.width, info.height, info.bit_depth as u8, info.color_type), (24, 5, depth, png::ColorType::Grayscale));
            assert_eq!(out, p.data);
        }
    }

    #[test]
    fn no_file_is_written_over() {
        let folder = std::env::temp_dir().join(format!("nano68k-save-{}", std::process::id()));
        let p = Picture { width: 8, height: 1, depth: 1, data: vec![0x5a] };
        let names: Vec<String> = (0..3).map(|_| new_file(&folder, &p).unwrap()).collect();
        assert!(names[0].starts_with("nano68k-") && names[0] != names[1] && names[1] != names[2], "{names:?}");
        assert_eq!(std::fs::read_dir(&folder).unwrap().count(), 3);
        std::fs::remove_dir_all(folder).unwrap();
    }
}
