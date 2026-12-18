slint::include_modules!();

fn main() -> Result<(), slint::PlatformError> {
    let window = FilesWindow::new()?;
    window.set_current_path(
        std::env::args()
            .nth(1)
            .unwrap_or_else(|| "~/".into())
            .into(),
    );
    window.run()
}
