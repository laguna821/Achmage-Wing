//! Only Wing-owned settings and named actions are accepted here.
use super::*;
pub(crate) fn mode(home: &Path) -> &'static str {
    match fs::read_to_string(home.join("power-mode"))
        .unwrap_or_default()
        .trim()
    {
        "extreme" => "extreme",
        "normal" => "normal",
        _ => "saver",
    }
}
fn action(args: &[String]) -> Result<&str, String> {
    match args {
        [] => Ok("status"),
        [a] if matches!(
            a.as_str(),
            "normal"
                | "saver"
                | "extreme"
                | "restore"
                | "status"
                | "panel"
                | "vendors-on"
                | "vendors-off"
        ) =>
        {
            Ok(a)
        }
        _ => Err(
            "aw power [status|normal|saver|extreme|restore|panel|vendors-on|vendors-off]".into(),
        ),
    }
}
pub fn run(root: &Path, args: &[String]) -> Result<(), String> {
    let name = action(args)?;
    let host = PathBuf::from(env::var_os("SystemRoot").ok_or("Windows missing")?)
        .join(r"System32\WindowsPowerShell\v1.0\powershell.exe");
    let mut cmd = Command::new(host);
    cmd.args([
        "-NoProfile",
        "-NonInteractive",
        "-Sta",
        "-ExecutionPolicy",
        "RemoteSigned",
        "-File",
    ])
    .arg(root.join("power.ps1"))
    .arg("-Action")
    .arg(name);
    status(&mut cmd)
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn named_actions_only() {
        assert_eq!(action(&[]).unwrap(), "status");
        assert!(action(&["saver".into()]).is_ok());
        assert!(action(&["saver".into(), "-File".into()]).is_err());
        assert!(action(&["foo;exit".into()]).is_err());
    }
}
