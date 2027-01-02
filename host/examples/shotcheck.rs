//! The other half of scripts/check-fbshot.sh: unpacks what os/netbsd/nano68k/fbshot-test.c packed and compares.
//! Compiles with rustc alone: `shotcheck DIR [sizes]`.
#[path = "../src/shot.rs"]
#[allow(dead_code)]
mod shot;

use std::path::Path;

fn one(dir: &Path, entry: &str) -> Result<usize, String> {
    let mut words = entry.split(' ');
    let name = words.next().ok_or("an empty entry")?;
    let n: Vec<usize> = words.map(|w| w.parse().map_err(|_| "not a number")).collect::<Result<_, _>>()?;
    let read = |end: &str| std::fs::read(dir.join(format!("{name}{end}"))).map_err(|e| e.to_string());
    let (text, raw) = (read(".txt")?, read(".raw")?);
    // As the tty sends it, between other output; after typing ahead the prompt stands in the line.
    let mut wire = Vec::new();
    for &b in &text {
        if b == b'\n' {
            wire.push(b'\r');
        }
        wire.push(b);
    }
    let all = [b"fbshot\r\n# ".as_slice(), &wire, b"# "].concat();
    if text.split(|&b| b == b'\n').any(|l| l.len() > 76) {
        return Err("a line of more than 76 characters".into());
    }
    let mut filter = shot::Filter::default();
    let (mut console, mut shots) = (Vec::new(), Vec::new());
    let (mut at, mut random) = (0, 1u32);
    while at < all.len() {
        random = random.wrapping_mul(1_103_515_245).wrapping_add(12_345);
        let end = all.len().min(at + 1 + (random >> 16) as usize % 300);
        filter.feed(0, &all[at..end], &mut console, &mut shots);
        at = end;
    }
    filter.poll(100, &mut console, &mut shots);
    let [Ok(p)] = &shots[..] else {
        return Err(format!("no picture: {:?}", shots.iter().map(|s| s.as_ref().err()).collect::<Vec<_>>()));
    };
    if (p.width, p.height, usize::from(p.depth)) != (n[0], n[1], n[2]) {
        return Err("another size".into());
    }
    if p.data != raw {
        return Err("the bytes differ".into());
    }
    if console != b"fbshot\r\n# \r\n# " {
        return Err("the console around it changed".into());
    }
    if n[3] > 0 && wire.len() > n[3] {
        return Err(format!("{} bytes, expected at most {}", wire.len(), n[3]));
    }
    Ok(wire.len())
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let dir = Path::new(&args[0]);
    let list = std::fs::read_to_string(dir.join("list")).expect("no list");
    let mut count = 0;
    for entry in list.lines() {
        let size = one(dir, entry).unwrap_or_else(|e| {
            eprintln!("{entry}: {e}");
            std::process::exit(1);
        });
        count += 1;
        let name = entry.split(' ').next().unwrap_or_default();
        if args.get(1).is_some() && !name.starts_with("small") {
            let seconds = size as f64 / 11_520.0;
            println!("{name:34} {size:7} bytes  {seconds:5.1} s");
            assert!(seconds < 40.0, "{name}: more than 40 s");
        }
    }
    println!("{count} pictures agree");
}
