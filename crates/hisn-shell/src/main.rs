slint::include_modules!();

fn main() -> Result<(), slint::PlatformError> {
    let window = ShellWindow::new()?;
    window.set_active_app("Desktop".into());
    window.set_clock("12:00".into());
    window.run()
}
