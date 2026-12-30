//! `claude` のプラグインと iPhone をつなぐ、Mac 側の小さなサーバー。

mod edge;
mod prim;
mod step;

fn main() -> std::process::ExitCode {
    edge::run::start()
}
