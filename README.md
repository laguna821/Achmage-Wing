# Achmage Wing

Windows 11 x64용 데스크톱 통합판입니다. **1.0.0-dev.1 개발 소스**입니다. 아직 일반 PC에 권장하는 설치본이 없습니다. [English](README.en.md) · [검증 기준](docs/acceptance.md) · [라이선스와 출처](THIRD-PARTY-NOTICES.md)

## Smooth 설정에서 시작하기

작업표시줄의 설정 버튼이나 우클릭 메뉴에서 Wing 통합 설정을 엽니다. 네 메뉴의 변경 사항을 모아 **적용**하면 필요한 데스크톱 구성이 다시 시작됩니다. **취소**는 적용 전 변경을 되돌립니다. 기존 Smooth의 모양, 작업표시줄, 알림, 언어 설정은 그대로 사용할 수 있습니다.

| 메뉴 | 선택하는 기능 |
|---|---|
| 데스크톱 | Smooth 작업표시줄, 시작 메뉴, Alt+Tab, LeopardWM, 좌우 순환, 상하 교환, 휠 동작, 전체 보기, 긴급 복구 단축키 |
| 파일과 앱 | RustyFiles, Win+E, 내장 파일명 색인, WinRust의 메모장·계산기·사진·미디어, 기본 앱 후보 등록 |
| 캡처와 자원 | 영역 캡처, 화면 녹화, Argus와 각 단축키 |
| 시작과 복구 | 로그인 시작, 이전 데스크톱 복원, 긴급 복구, Windows 설치된 앱 열기 |

처음 설치하거나 Wing 작업표시줄이 꺼진 상태에서는 `aw settings`가 독립 설정 창을 엽니다. 설정 24개는 같은 [항목 목록](installer/features.json)을 사용합니다. 기능을 끄면 실행과 연결을 해제합니다. 설치 파일에는 오프라인 사용을 위한 앱이 함께 들어갑니다.

## 파일 검색

RustyFiles 폴더의 **찾기**에서 입력하면 그 폴더 아래를 검색합니다. 홈에서 찾으면 준비된 색인 전체를 검색합니다. `aw find "회의 2026 !초안 ext:pdf"`도 RustyFiles에 검색어를 전달합니다.

- 공백은 모든 단어 포함, `!`는 제외, `|`는 하나라도 포함, 큰따옴표는 구절입니다. `*.txt`, `ext:pdf;docx`도 사용할 수 있습니다.
- RustyFiles 내부에서 파일 이름을 중복 없이 저장하고, 같은 이름의 항목을 함께 조회합니다. 실행 중에는 변경된 폴더를 갱신합니다. 재시작할 때는 저장된 색인과 NTFS 변경 기록을 사용합니다. 첫 색인 또는 변경 기록에 공백이 생긴 경우 백그라운드에서 폴더를 읽습니다.
- Everything 설치 파일, 별도 검색 서비스, Everything 창, SDK와 외부 질의를 사용하지 않습니다. 기존에 설치된 Everything도 건드리지 않습니다. 이 방식의 속도는 실제 데이터로 따로 검증해야 합니다.
- 아직 색인되지 않은 폴더는 그 폴더 안에서 직접 찾습니다. 클라우드 동기화 위치는 RustyFiles의 색인 범위에서 선택합니다. 문서 본문은 `content:`로 명시할 때 Windows Search를 사용할 수 있습니다. 홈 전체 검색은 파일명 색인을 대상으로 합니다.

## 명령

| 명령 | 기능 |
|---|---|
| `aw settings` · `aw start` · `aw status` | 설정, 저장된 구성 시작, 현재 상태 |
| `aw files [경로]` · `aw find "검색어" --in "폴더"` | 폴더 열기, 파일 선택, 범위 검색 |
| `aw note [파일]` · `aw calc` · `aw photo [파일]` · `aw media [파일]` | 앱 실행 |
| `aw shot` · `aw shot screen` · `aw rec start` · `aw rec stop` | 영역·전체 화면 캡처, 녹화 시작·저장 |
| `aw left` · `aw right` · `aw swap` | 좌우 이동, 상하 듀얼 교환 |
| `aw monitor` · `aw doctor --objects` | Argus 또는 읽기 전용 프로세스 참조 조사 |
| `aw off` · `aw rescue` | 이전 환경으로 복원, 긴급 Windows 작업표시줄 복구 |
| `aw plan find "회의"` | 앱을 실행하지 않고 전달할 명령 확인 |

`status`는 현재 세션에서 살아 있는 Wing 앱만 표시합니다. `doctor --objects`는 참조를 보유한 프로세스별 핸들 수와 서로 다른 대상 수를 구분합니다. 참조 수만으로 프로세스 종료나 회수 가능한 메모리를 판단할 수 없습니다. 타 앱을 강제 종료하거나 핸들을 강제로 닫지 않습니다.

## 설치와 제거

현재 사용자에게 설치합니다. 시스템 셸, 보안 화면, 다른 사용자, Windows 기본 앱 자체는 유지합니다. 일반 설치와 시작에는 관리자 권한이 필요하지 않습니다. Windows에서 직접 확정하는 [기본 앱 연결](https://learn.microsoft.com/en-us/windows/apps/develop/launch/launch-default-apps-settings)은 설정 화면으로 연결합니다.

1. 기존 Smooth 실행 상태와 로그인 등록을 기록하고 Wing 전용 설정 폴더를 만듭니다. 기존 Smooth의 설정 파일은 덮어쓰지 않습니다.
2. **Windows 설정 → 앱 → 설치된 앱 → Achmage Wing → 제거**를 사용합니다. 저장되지 않은 작업이 있는 앱과 녹화를 먼저 닫습니다. Wing이 기본 앱인 확장자는 Windows에서 다른 앱을 고른 뒤 다시 확인합니다.
3. Wing 단축키와 창 관리기를 중지하고 이전 작업표시줄과 시작 설정을 복원합니다. 설치 뒤 사용자가 바꾼 항목은 유지합니다. Wing 등록과 PATH 항목, 색인, 설치 목록에 적힌 파일만 정리합니다. 개인 문서, 녹화물과 일부 앱별 사용자 설정은 보존합니다.
4. 복원에 실패하면 복구에 필요한 파일을 남깁니다. `aw off`는 설치 상태를 유지하며 데스크톱을 복원합니다. `aw rescue`는 기본 Windows 작업표시줄이 보이도록 하는 비상 경로입니다.

실제 Windows 설정에서의 제거 및 재로그인, 충돌 복구, 다중 모니터 포커스, 장시간 성능 검증은 [릴리스 조건](docs/acceptance.md)입니다. 자동 시험만으로 통과 처리하지 않습니다.

## 소스 빌드

Windows 11 x64, MSVC C++ Build Tools, Windows SDK와 fxc, Git, Rustup, Python 3.11 이상, PowerShell 7, Unicode NSIS 3가 필요합니다. NSIS가 PATH에 없으면 `MAKENSIS`에 전체 경로를 지정합니다. 경로 길이 제한이 있는 도구를 위해 짧은 작업 폴더를 권장합니다.

```powershell
rustup toolchain install 1.100.0-x86_64-pc-windows-msvc --profile minimal
cargo test --locked
pwsh -NoProfile -File tests/rollback.ps1
python -B -m unittest discover -s tests
python scripts/package.py check-installer
python scripts/package.py build
python scripts/package.py source
```

`build`는 고정된 원본과 패치를 검증하고 구성 요소를 빌드해 `out`에 설치 파일과 SHA-256을 만듭니다. `source`는 깨끗한 체크아웃에서 해당 소스 묶음을 만듭니다. 빌드 명령은 설치·게시를 수행하지 않습니다. `check-installer`는 임시 입력으로 설치 스크립트의 컴파일만 시험합니다.
