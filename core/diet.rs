use super::*;

fn build_args(args: &[String]) -> Result<(&'static str, Vec<String>), String> {
    if args.first().map(String::as_str) == Some("insights") {
        if args.len() != 1 { return Err("Usage: aw insights".into()); }
        return Ok(("insights.ps1", vec![]));
    }
    let action = args.get(1).map(String::as_str).unwrap_or("panel");
    if !matches!(action, "panel" | "scan" | "report" | "apply" | "restore") {
        return Err("Usage: aw diet [scan|report|apply|restore|panel]".into());
    }
    let mut ps = vec!["-Action".to_owned(), action.to_owned()];
    let mut tail = args.iter().skip(2);
    let (mut select, mut review, mut json) = (false, false, false);
    while let Some(flag) = tail.next() {
        match flag.as_str() {
            "--selection" if !select && matches!(action, "apply" | "restore") => {
                let ids = tail.next().ok_or("Missing selection")?;
                if ids.len() > 2048 || ids.split(',').any(|s| s.is_empty()
                    || !s.as_bytes()[0].is_ascii_alphanumeric()
                    || !s.bytes().all(|b| b.is_ascii_alphanumeric() || matches!(b,b'-'|b'_'))) {
                    return Err("Invalid diet IDs".into());
                }
                ps.extend(["-Selection".into(),ids.clone()]);
                select=true;
            }
            "--review" if !review && action == "apply" => {
                let id=tail.next().ok_or("Missing review digest")?;
                if id.len()!=64 || !id.bytes().all(|b| b.is_ascii_hexdigit()) {
                    return Err("Invalid review digest".into());
                }
                ps.extend(["-Review".into(),id.clone()]);
                review=true;
            }
            "--json" if !json && action != "panel" => {ps.push("-Json".into());json=true;}
            _ => return Err("Unknown or repeated diet option".into()),
        }
    }
    if action=="apply" && !(select && review) {
        return Err("Review first: aw diet panel, or aw diet apply --review SHA256 --selection id,id".into());
    }
    Ok(("diet.ps1",ps))
}

pub fn run(root:&Path, args:&[String]) -> Result<(),String>{
    let (file,ps)=build_args(args)?;
    let host=PathBuf::from(env::var_os("SystemRoot").ok_or("Windows missing")?)
        .join(r"System32\WindowsPowerShell\v1.0\powershell.exe");
    let mut cmd=Command::new(host);
    cmd.args(["-NoProfile","-NonInteractive","-Sta","-ExecutionPolicy","RemoteSigned","-File"])
        .arg(root.join(file)).args(ps);
    status(&mut cmd)
}

#[cfg(test)]
mod tests{
    use super::*;
    fn valid(s:&str)->bool {build_args(&s.split_whitespace().map(String::from).collect::<Vec<_>>()).is_ok()}
    #[test]
    fn requires_explicit_review_and_rejects_unknown_arguments(){
        let digest="a".repeat(64);
        assert!(valid("diet") && valid("diet scan --json") && valid("diet restore --selection welcome-tips"));
        assert!(valid(&format!("diet apply --selection widgets-prelaunch,welcome-tips --review {digest}")));
        for x in ["diet apply","diet apply --selection foo","diet report --json --json","diet restore --selection -NoProfile","diet restore --selection foo;bar","insights something","diet panel --json"]{
            assert!(!valid(x),"{x}");
        }
    }
}
