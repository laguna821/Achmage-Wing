//! Where the programs that Wing starts do their work.
use std::{env, path::Path, process::Command};

/// A program hands its working folder on to everything that it opens, and Windows neither renames nor
/// deletes the working folder of a running program. An app that the user opened from the taskbar must
/// not hold the folder of Wing: the next version has to go there.
pub fn at_home(cmd: &mut Command) -> &mut Command {
    if let Some(home) = env::var_os("USERPROFILE").filter(|p| Path::new(p).is_dir()) {
        cmd.current_dir(home);
    }
    cmd
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn programs_start_in_the_folder_of_the_user() {
        let mut cmd = Command::new("aw.exe");
        cmd.current_dir(r"C:\Achmage Wing");
        let home = env::var_os("USERPROFILE").unwrap();
        assert_eq!(at_home(&mut cmd).get_current_dir(), Some(Path::new(&home)));
    }
}
