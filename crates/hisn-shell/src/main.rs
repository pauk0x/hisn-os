use std::process::Command;
use std::time::Duration;

slint::include_modules!();

fn run_date_format(fmt: &str) -> Option<String> {
    let output = Command::new("date").arg(fmt).output().ok()?;
    if !output.status.success() {
        return None;
    }
    let text = String::from_utf8_lossy(&output.stdout).trim().to_string();
    if text.is_empty() {
        None
    } else {
        Some(text)
    }
}

fn refresh_clock(window: &ShellWindow) {
    let time = run_date_format("+%H:%M").unwrap_or_else(|| "12:00".to_string());
    let date = run_date_format("+%a, %b %d").unwrap_or_else(|| "Hisn OS".to_string());
    window.set_clock(time.into());
    window.set_date_text(date.into());
}

fn spawn_app(weak: &slint::Weak<ShellWindow>, cmd: &str, args: &[&str], label: &str) -> bool {
    let result = Command::new(cmd).args(args).spawn();
    if let Some(window) = weak.upgrade() {
        window.set_active_app(label.into());
        match result {
            Ok(_) => {
                window.set_status_message(format!("Launched {}", label).into());
                return true;
            }
            Err(err) => {
                eprintln!("hisn-shell: failed to launch '{}' ({}): {}", label, cmd, err);
                window.set_status_message(format!("Unable to launch {}", label).into());
            }
        }
    }
    false
}

fn main() -> Result<(), slint::PlatformError> {
    let window = ShellWindow::new()?;
    window.set_active_app("Desktop".into());
    refresh_clock(&window);

    // Periodically refresh top bar clock and date.
    let clock_weak = window.as_weak();
    let clock_timer = slint::Timer::default();
    clock_timer.start(
        slint::TimerMode::Repeated,
        Duration::from_secs(15),
        move || {
            if let Some(w) = clock_weak.upgrade() {
                refresh_clock(&w);
            }
        },
    );

    // Dock callbacks launching actual Hisn OS applications.
    let weak = window.as_weak();
    window.on_launch_files(move || {
        spawn_app(&weak, "hisn-files", &[], "Files");
    });

    let weak = window.as_weak();
    window.on_launch_store(move || {
        spawn_app(&weak, "hisn-store", &[], "Store");
    });

    let weak = window.as_weak();
    window.on_launch_runner(move || {
        spawn_app(&weak, "hisn-runner", &[], "Runner");
    });

    let weak = window.as_weak();
    window.on_launch_terminal(move || {
        spawn_app(&weak, "foot", &[], "Terminal");
    });

    let weak = window.as_weak();
    window.on_launch_settings(move || {
        if !spawn_app(&weak, "hisn-settings", &[], "Settings") {
            if let Some(w) = weak.upgrade() {
                w.set_status_message("Opening network settings in terminal…".into());
            }
            let _ = Command::new("foot").args(["-e", "nmtui"]).spawn();
        }
    });

    let weak = window.as_weak();
    window.on_power_clicked(move || {
        if let Some(w) = weak.upgrade() {
            w.set_status_message("Shutting down…".into());
        }
        if let Err(err) = Command::new("systemctl").arg("poweroff").spawn() {
            eprintln!("hisn-shell: poweroff failed: {}", err);
            if let Some(w) = weak.upgrade() {
                w.set_status_message("Shutdown unavailable in this environment".into());
            }
        }
    });

    window.run()
}
