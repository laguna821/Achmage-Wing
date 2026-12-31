//! GUI entry points for shell associations and launchers that focus an
//! already running process by executable path. No shell command parsing.
#![windows_subsystem = "windows"]

use std::ffi::{OsStr, OsString};
use std::path::Path;
use std::process::{Command, ExitCode};
mod place;
use place::at_home;

fn route(exe: &Path, args: &[OsString]) -> Option<&'static str> {
    let name = exe.file_stem()?.to_str()?.to_ascii_lowercase();
    let command = match name.as_str() {
        "wing files" => "files",
        "wing search" => "lookup",
        "wing notepad" => "note",
        "wing calculator" => "calc",
        "wing photoview" => "photo",
        "wing media player" => "media",
        "wing capture" => "shot",
        "wing argus" => "monitor",
        _ => return None,
    };
    match args {
        [] => Some(command),
        [path]
            if command == "files"
                && matches!(
                    path.to_str(),
                    Some("shell:MyComputerFolder" | "shell:RecycleBinFolder" | "shell:HomeFolder")
                ) =>
        {
            Some(command)
        }
        [path]
            if matches!(command, "files" | "note" | "photo" | "media")
                && Path::new(path).is_absolute() =>
        {
            Some(command)
        }
        _ => None,
    }
}

fn session_action(args: &[OsString]) -> Option<&str> {
    match args {
        [op] => match op.to_str()? {
            key @ ("start" | "settings" | "rescue" | "repair" | "defaults" | "check") => Some(key),
            _ => None,
        },
        _ => None,
    }
}

fn main() -> ExitCode {
    let Ok(exe) = std::env::current_exe() else {
        return ExitCode::FAILURE;
    };
    let args: Vec<_> = std::env::args_os().skip(1).collect();
    if exe.file_name() == Some(OsStr::new("wing-session.exe")) {
        let (Some(root), Some(op)) = (exe.parent(), session_action(&args)) else {
            return ExitCode::FAILURE;
        };
        let mut cmd = if op == "check" {
            Command::new(root.join("WingCheck.exe"))
        } else {
            let mut cmd = Command::new(root.join("aw.exe"));
            cmd.arg(op);
            cmd
        };
        #[cfg(windows)]
        {
            use std::os::windows::process::CommandExt;
            cmd.creation_flags(0x08000000);
        }
        if matches!(at_home(&mut cmd).status(), Ok(code) if code.success()) {
            return ExitCode::SUCCESS;
        }
        if !matches!(op, "check" | "rescue") {
            let _ = at_home(&mut Command::new(root.join("WingCheck.exe"))).spawn();
        }
        return ExitCode::FAILURE;
    }
    let (Some(op), Some(dir)) = (route(&exe, &args), exe.parent()) else {
        return ExitCode::FAILURE;
    };
    if dir.file_name() != Some(OsStr::new("launchers")) {
        return ExitCode::FAILURE;
    }
    let Some(root) = dir.parent() else {
        return ExitCode::FAILURE;
    };
    let mut command = Command::new(root.join("aw.exe"));
    at_home(&mut command).arg(op).args(args);
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        command.creation_flags(0x08000000);
    }
    match command.status() {
        Ok(status) if status.success() => ExitCode::SUCCESS,
        _ => ExitCode::FAILURE,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn gui_session_only_allows_fixed_actions() {
        for action in ["start","settings","repair","check","rescue","defaults"] {
            assert_eq!(session_action(&[action.into()]),Some(action));
        }
        assert_eq!(session_action(&["start".into(), "extra".into()]),None);
        assert_eq!(session_action(&["__keys".into()]),None);
        assert_eq!(session_action(&["finish".into()]),None);
    }
    #[test]
    fn restrict_operations_and_preserve_file_arguments() {
        for (name, op) in [
            ("Files", "files"),
            ("Search", "lookup"),
            ("Notepad", "note"),
            ("Calculator", "calc"),
            ("PhotoView", "photo"),
            ("Media Player", "media"),
            ("Capture", "shot"),
            ("Argus", "monitor"),
        ] {
            let exe = format!("Wing {name}.exe");
            let exe = Path::new(&exe);
            assert_eq!(route(exe, &[]), Some(op));
            assert_eq!(route(exe, &["--help".into()]), None);
            assert_eq!(route(exe, &["a".into(), "b".into()]), None);
            let file = std::env::temp_dir()
                .join("한글 공백 & 01.txt")
                .into_os_string();
            let result = route(exe, &[file]);
            assert_eq!(
                result,
                matches!(op, "files" | "note" | "photo" | "media").then_some(op)
            );
        }
        assert_eq!(route(Path::new("other.exe"), &[]), None);
    }
}
