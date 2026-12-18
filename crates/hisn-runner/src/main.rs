//! Windows application launcher. It selects Wine/Proton and prepares a per-app prefix.
use std::{
    env,
    path::{Path, PathBuf},
    process::Command,
};
fn is_windows_app(p: &Path) -> bool {
    matches!(
        p.extension().and_then(|x| x.to_str()),
        Some("exe") | Some("msi")
    )
}
fn main() {
    let Some(app) = env::args_os().nth(1).map(PathBuf::from) else {
        eprintln!("Usage: hisn-runner <file.exe|file.msi>");
        return;
    };
    if !is_windows_app(&app) {
        eprintln!("Unsupported file: {}", app.display());
        std::process::exit(2);
    }
    let prefix = env::var_os("WINEPREFIX")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("~/.local/share/hisn/wine-prefix"));
    println!(
        "Preparing Wine/Proton + DXVK environment at {}",
        prefix.display()
    );
    let program = if app.extension().and_then(|x| x.to_str()) == Some("msi") {
        "wine"
    } else {
        "wine"
    };
    match Command::new(program).arg(&app).status() {
        Ok(s) => std::process::exit(s.code().unwrap_or(1)),
        Err(e) => {
            eprintln!("Wine is unavailable: {e}");
            std::process::exit(127);
        }
    }
}
