use std::process::Command;
slint::include_modules!();

fn main() -> Result<(), slint::PlatformError> {
    let window = StoreWindow::new()?;
    window.on_install(|app| {
        eprintln!("Installing {app} via Flatpak");
        let _ = Command::new("flatpak")
            .args(["install", "-y", "flathub", app.as_str()])
            .spawn();
    });
    window.run()
}
