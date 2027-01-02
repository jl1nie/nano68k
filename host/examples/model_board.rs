//! A board to try the program without one: `cargo run --example model_board`, then `--connect tcp:127.0.0.1:6868`.
#[path = "../tests/common/mod.rs"]
mod common;

fn main() -> std::io::Result<()> {
    let address = std::env::args().nth(1).unwrap_or_else(|| "127.0.0.1:6868".into());
    let (port, _model) = common::server::start(&address)?;
    println!("model board on port {port}");
    loop {
        std::thread::park();
    }
}
