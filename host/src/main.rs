mod draw;
mod gui;
mod port;
mod save;
#[cfg(windows)]
mod winhook;

use nano68k_host::keys::Layout;
use nano68k_host::script::{self, Progress, Runner};
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::process::ExitCode;
use std::time::Duration;

const HELP: &str = "nano68k-host: console, keyboard and mouse for the nano68k boards

  --port NAME       the serial port (COM7, /dev/ttyUSB1); found by itself if not given
  --connect tcp:HOST:PORT   a TCP connection instead, for tests
  --list            show the serial ports
  --log FILE        append what the console shows, as it came
  --shots DIR       where the window saves fbshot's pictures (the Pictures folder)
  --plain           never send HELLO: a plain terminal, for boards without the PC line
  --size COLSxROWS  console size (80x24)
  --font 16|20|24|32  character height in pixels (by the screen's scale)
  --script FILE     no window: run a script (- reads it from the input); see README.md
  --layout us|jp    key positions for the script's `type` and `key` (us)
";

pub struct Options {
    pub port: Option<String>,
    pub plain: bool,
    pub cols: usize,
    pub rows: usize,
    pub font: Option<usize>,
    pub log: Option<std::fs::File>,
    pub shots: Option<PathBuf>,
}

enum Run {
    Window,
    Script(String),
    List,
    Help,
}

fn arguments(args: &[String]) -> Result<(Options, Run, Layout), String> {
    let mut o = Options { port: None, plain: false, cols: 80, rows: 24, font: None, log: None, shots: None };
    let mut run = Run::Window;
    let mut layout = Layout::Us;
    let mut it = args.iter();
    while let Some(a) = it.next() {
        let mut value = || it.next().ok_or(format!("{a} needs a value"));
        match a.as_str() {
            "--port" => o.port = Some(value()?.clone()),
            "--connect" => {
                let v = value()?;
                if !v.starts_with("tcp:") {
                    return Err("--connect takes tcp:HOST:PORT".into());
                }
                o.port = Some(v.clone());
            }
            "--log" => {
                let v = value()?;
                let f = std::fs::OpenOptions::new().create(true).append(true).open(v);
                o.log = Some(f.map_err(|e| format!("{v}: {e}"))?);
            }
            "--shots" => o.shots = Some(value()?.into()),
            "--plain" => o.plain = true,
            "--size" => {
                let v = value()?;
                let size = v.split_once('x').and_then(|(c, r)| Some((c.parse().ok()?, r.parse().ok()?)));
                (o.cols, o.rows) = size.filter(|&(c, r)| (20..=300).contains(&c) && (5..=100).contains(&r)).ok_or("--size COLSxROWS")?;
            }
            "--font" => o.font = Some(value()?.parse().map_err(|_| "--font takes a number")?),
            "--script" => run = Run::Script(value()?.clone()),
            "--layout" => layout = value()?.parse()?,
            "--list" => run = Run::List,
            "--help" | "-h" => run = Run::Help,
            _ => return Err(format!("unknown argument {a}")),
        }
    }
    Ok((o, run, layout))
}

/// 0 done, 1 a wait timed out or the board did not answer, 2 the script or the port.
fn run_script(o: Options, path: &str, layout: Layout) -> Result<ExitCode, String> {
    let text = if path == "-" {
        let mut s = String::new();
        std::io::stdin().read_to_string(&mut s).map(|_| s)
    } else {
        std::fs::read_to_string(path)
    };
    let text = text.map_err(|e| format!("{path}: {e}"))?;
    let directory = Path::new(path).parent().unwrap_or(Path::new("."));
    let ops = script::parse(&text, layout, &mut |name| std::fs::read(directory.join(name)))?;
    let name = match o.port.clone().or_else(port::find) {
        Some(n) => n,
        None => return Err(format!("no board found; name its port with --port. Ports: {}", port::list().join(", "))),
    };
    let wire = port::Wire::open(&name).map_err(|e| format!("{name}: {e}"))?;
    let mut session = port::Session::new(wire, o.plain, o.log);
    let mut runner = Runner::new(ops);
    let mut console = Vec::new();
    let mut stdout = std::io::stdout();
    let result = loop {
        session.pump(&mut console).map_err(|e| format!("{name}: {e}"))?;
        let _ = stdout.write_all(&console).and_then(|_| stdout.flush());
        runner.output(&console);
        console.clear();
        for shot in session.shots.drain(..) {
            if let Err(e) = &shot {
                eprintln!("\nnano68k-host: picture spoilt: {e}");
            }
            runner.picture(shot);
        }
        match runner.step(session.now(), &mut session.line) {
            Progress::Running => std::thread::sleep(Duration::from_millis(2)),
            Progress::Save(file, picture) => {
                let path = directory.join(&file);
                if let Err(e) = save::png(&picture).and_then(|d| std::fs::write(&path, d).map_err(|e| e.to_string())) {
                    break Progress::Failed(format!("{}: {e}", path.display()));
                }
            }
            r => break r,
        }
    };
    session.close(&mut console);
    let _ = stdout.write_all(&console).and_then(|_| stdout.flush());
    Ok(match result {
        Progress::Failed(m) => {
            eprintln!("\nnano68k-host: {m}");
            ExitCode::from(1)
        }
        _ => ExitCode::SUCCESS,
    })
}

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let r = arguments(&args).and_then(|(o, run, layout)| match run {
        Run::Help => {
            print!("{HELP}");
            Ok(ExitCode::SUCCESS)
        }
        Run::List => {
            let found = port::find();
            for p in port::list() {
                let mark = found.as_deref().is_some_and(|f| p.split_whitespace().next() == Some(f));
                println!("{p}{}", if mark { "  <- would be taken" } else { "" });
            }
            Ok(ExitCode::SUCCESS)
        }
        Run::Script(path) => run_script(o, &path, layout),
        Run::Window => gui::run(o).map(|_| ExitCode::SUCCESS),
    });
    r.unwrap_or_else(|e| {
        eprintln!("nano68k-host: {e}");
        ExitCode::from(2)
    })
}
