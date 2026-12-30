//! Compiled once per search. Matching stays in the RustyFiles process.
//! Spaces are AND, pipes are OR, an initial ! excludes, and quotes group a phrase.
//! Each atom is compiled by the same filename/glob/extension matcher as a folder walk.
pub struct Query<T>(Vec<Vec<(bool, T)>>);

pub fn expression(text: &str) -> bool {
    let s = text.trim();
    s.starts_with('!') || s.contains(['"', '|']) || s.chars().any(char::is_whitespace)
}

impl<T> Query<T> {
    pub fn compile(text: &str, atom: impl Fn(&str) -> T) -> Self {
        let mut groups = Vec::new();
        let mut terms = Vec::new();
        let mut word = String::new();
        let mut quoted = false;
        let mut negative = false;
        let mut started = false;
        for ch in text.chars().chain(std::iter::once('\0')) {
            if ch == '\0' || (!quoted && (ch.is_whitespace() || ch == '|')) {
                if !word.is_empty() {
                    terms.push((negative, atom(&word)));
                    word.clear();
                }
                if (ch == '|' || ch == '\0') && !terms.is_empty() {
                    groups.push(std::mem::take(&mut terms));
                }
                negative = false;
                started = false;
            } else {
                if ch == '"' {
                    quoted = !quoted;
                } else if !started && ch == '!' {
                    negative = true;
                } else {
                    word.push(ch);
                }
                started = true;
            }
        }
        Self(groups)
    }

    pub fn matches(&self, check: impl Fn(&T) -> bool) -> bool {
        self.0
            .iter()
            .any(|group| group.iter().all(|(neg, term)| check(term) != *neg))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    fn hit(q: &str, n: &str) -> bool {
        let m = Query::compile(q, |s| s.to_lowercase());
        let n = n.to_lowercase();
        m.matches(|s| n.contains(s))
    }
    #[test]
    fn korean_terms_are_unordered() {
        assert!(hit("회의 2026", "2026년 12월 회의록.txt"));
        assert!(!hit("회의 2026", "2025년 회의록.txt"));
    }
    #[test]
    fn negatives_phrases_and_or() {
        let q = r#""최종 보고서" !초안 | memo"#;
        assert!(hit(q, "12월 최종 보고서.pdf"));
        assert!(!hit(q, "최종 보고서 초안.pdf"));
        assert!(!hit(q, "최종 새 보고서.pdf"));
        assert!(hit(q, "MEMO.txt"));
        assert!(hit(r#""!중요""#, "!중요.txt"));
    }
    #[test]
    fn typing_never_introduces_an_empty_match_all_branch() {
        assert!(!hit(" | | ", "anything.txt"));
        assert!(!hit("draft | ", "other.txt"));
        assert!(hit("\"회의 기록", "회의 기록.txt"));
        assert!(!expression("*.pdf"));
        assert!(expression("보고서 !임시"));
    }
}

pub fn initials(pattern: &str) -> bool {
    !pattern.is_empty()
        && pattern
            .chars()
            .all(|c| "ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ".contains(c))
}

pub fn initial_match(name: &str, pattern: &str) -> bool {
    const FIRST: [char; 19] = [
        'ㄱ', 'ㄲ', 'ㄴ', 'ㄷ', 'ㄸ', 'ㄹ', 'ㅁ', 'ㅂ', 'ㅃ', 'ㅅ', 'ㅆ', 'ㅇ', 'ㅈ', 'ㅉ', 'ㅊ',
        'ㅋ', 'ㅌ', 'ㅍ', 'ㅎ',
    ];
    if name.is_ascii() {
        return false;
    }
    let text: String = name
        .chars()
        .map(|c| match c {
            '가'..='힣' => FIRST[((c as u32 - 0xac00) / 588) as usize],
            x => x,
        })
        .collect();
    text.contains(pattern)
}
#[test]
fn wing_korean_initials() {
    assert!(initials("ㅎㅇ") && initial_match("주간회의록.md", "ㅎㅇ"));
    assert!(!initials("") && !initial_match("게임", "ㅎㅎ"));
}
