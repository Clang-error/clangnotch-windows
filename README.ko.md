<p align="center">
  <img src="https://raw.githubusercontent.com/Clang-error/clangnotch/main/assets/icon.png" width="128" alt="ClangNotch 아이콘">
</p>

<h1 align="center">ClangNotch for Windows</h1>

<p align="center">
  <a href="README.md">English</a> · 한국어
</p>

<p align="center">
  내 코딩 에이전트를 화면 위쪽에서.
</p>

---

[ClangNotch](https://github.com/Clang-error/clangnotch)의 Windows판입니다. 화면 위쪽 가운데에 노치처럼 붙어, 코딩 에이전트가 지금 무슨 도구를 돌리는지, 응답이 끝났는지, 내 답을 기다리는지 보여 줍니다.

아직 초기 버전(0.2.3)이라 맥 앱의 에이전트 기능까지만 지원합니다.

## 맥과 비교

| 기능 | 맥(원본) | Windows |
|---|---|---|
| **에이전트** | 지원 | 부분지원 |
| Claude Code, Codex, Gemini 상태 | ✓ | ✓ |
| 완료 드롭다운, 세션의 터미널로 이동 | ✓ | ✓ |
| 권한 요청과 질문에 답하기, 직접 입력 | ✓ | ✓ |
| 채팅으로 한 질문 감지 | ✓ | ✓ |
| 위험하거나 긴 명령은 허용 전에 표시 | ✓ | ✓ |
| 5시간, 주간 한도와 예상 사용량 | ✓ | ✓ |
| 세션 목록 | ✓ | ✓ |
| 단계별 진행과 파일 변경이 보이는 세션 화면 | ✓ | ✗ |
| 에이전트 탭(토큰, 날짜별 작업량) | ✓ | ✗ |
| 서브에이전트 표시 | ✓ | ✓ |
| 대기 재알림, 완료음, 대기음 | ✓ | ✓ |
| SSH 호스트의 세션 | ✓ | ✗ |
| ClangNotch Mobile(아이폰) | ✓ | ✗ |
| **도구** | 지원 | 부분지원 |
| 클립보드 기록, 앱별 볼륨, 배터리, 속도 측정과 네트워크, 키보드 잠금 | ✓ | ✗ |
| 사이드카, 디스플레이 정렬, 테더링 | ✓ | ✗ |
| 미디어 드롭다운, 에어팟, 볼륨, 밝기 조절창 | ✓ | ✗ |
| **노치와 설정** | 지원 | 부분지원 |
| 리퀴드 글래스 | ✓ | ✓ |
| 그 밖의 노치 색(배경 따라, 스포이드 등) | ✓ | 틴트만 |
| 표시할 디스플레이 선택 | ✓ | ✓ |
| 전체 화면에서 숨기기 | ✓ | ✓ |
| 메뉴 막대 아이콘 / 트레이 아이콘 | ✓ | ✓ |
| 로그인 시 실행, 한국어와 영어 | ✓ | ✓ |
| 자동 업데이트 | ✓ | ✓ |

## 설치

[Releases](../../releases)에서 받습니다.

- `ClangNotch-Setup-<버전>.exe`: 대부분의 PC(x64)
- `ClangNotch-Setup-<버전>-arm64.exe`: Windows on ARM(스냅드래곤)

내 계정에만 설치되고 관리자 권한은 묻지 않습니다. 설치 파일에 서명이 없어서 처음 한 번 SmartScreen이 막는데, **추가 정보 → 실행**을 누르면 됩니다.

Windows 10 1803 이상이 필요합니다.

## 기능

- Claude Code, Codex, Gemini(Antigravity CLI)의 실시간 상태. `~/.claude/projects`, `~/.codex/sessions`, `~/.gemini`를 읽음
- 닫힌 노치 날개에 지금 도는 도구 표시, 세션이 끝나면 Done
- 끝나면 마지막 답변 첫 줄과 걸린 시간이 내려오고, 그 세션이 도는 터미널로 바로 이동하거나 확인으로 닫기
- 권한 요청과 `AskUserQuestion` 질문에 노치에서 바로 답하기. 선택지를 고르거나 직접 입력. Codex 앱 질문도 설정에서 켜면 노치에서 답함
- 위험한 명령(PowerShell, cmd 포함)은 허용 전에 표시하고, 긴 명령은 전체를 펼쳐 본 뒤에 허용
- 답을 기다리는 Claude 세션(MCP 입력, 백그라운드 에이전트)도 드롭다운으로 내려옴
- 답변이 질문으로 끝나면 '확인 필요' 드롭다운과 NEEDS YOU 카드로 알림. 설정에서 끌 수 있음
- 노치을 펼치면 Claude, Codex, Gemini의 5시간, 주간 한도와 리셋 때까지의 예상 사용량, 세션 목록. 세션을 누르면 그 터미널로 이동
- 펼친 노치과 드롭다운 바탕은 리퀴드 글래스나 틴트
- 전체 화면 앱 위에서는 숨김(설정에서 계속 표시 가능). Windows 애니메이션 설정을 따름
- 세션 수가 보이는 트레이 아이콘, 로그인 시 실행, 설정 창
- 한국어 시스템에서는 한국어, 그 밖에는 영어. 설정에서 직접 고를 수 있음
- 새 버전을 알아서 받아 두고, **재시작해서 업데이트**(설정 → 정보, 또는 트레이 메뉴)를 누르면 설치. 프로젝트 키로 서명된 설치 파일만 설치함

## 훅

처음 실행하면 `~/.claude/settings.json`에 훅이 추가되고, 원래 파일은 백업해 둡니다. 이 PC에서 Antigravity CLI를 한 번이라도 돌렸으면 `~/.gemini/config/hooks.json`에도 항목 하나를 넣습니다. `~/.codex/hooks.json`에는 Codex 질문에 노치에서 답하기를 켰을 때만 들어갑니다. 훅은 `%LOCALAPPDATA%\ClangNotch` 폴더의 소켓으로 보내고, 설정에서 에이전트를 끄면 그 훅도 뺍니다.

앱을 제거하면 `ClangNotch.exe --uninstall`이 돌아 훅과 로그인 항목을 빼고, `%LOCALAPPDATA%\ClangNotch`와 `%USERPROFILE%\.clangnotch`를 지웁니다.

## 빌드

Swift로 구축되었습니다. 에이전트 기록을 읽어 상태를 판단하는 코드는 `external/clangnotch` 서브모듈로 맥 앱의 `ClangNotch/Shared`를 그대로 씁니다.

Windows용 Swift 툴체인과 Visual Studio Build Tools(C++ 도구, Windows 11 SDK)가 필요합니다.

```powershell
git clone --recurse-submodules https://github.com/Clang-error/clangnotch-windows.git
cd clangnotch-windows
swift build -c release          # 개발 빌드, PC에 Swift 런타임 필요
tools\build-release.ps1         # 배포 빌드, Swift를 exe에 넣음
tools\build-installer.ps1       # dist\ClangNotch-Setup-<버전>.exe, Inno Setup 6 필요
tools\build-installer.ps1 -Arch arm64   # dist\ClangNotch-Setup-<버전>-arm64.exe
```

ARM64 빌드는 x64 PC에서 교차 빌드하고, Build Tools의 "MSVC v143 ARM64/ARM64EC 빌드 도구"가 더 필요합니다. 버전은 `Sources/ClangNotchWin/AppVersion.swift`에서 정합니다. 릴리즈 전에 맥에서 `swift tools/sign-update.swift dist/*.exe`로 설치 파일마다 서명하고, 나온 `.sig` 파일을 설치 파일과 함께 올립니다. 앱은 이 키로 서명된 설치 파일로만 스스로 업데이트합니다. `tools/make-ico.py`(맥에서 실행)는 맥 앱 아이콘으로 `installer\ClangNotch.ico`를 만듭니다.

`--demo`로 실행하면 에이전트 없이 상태를 차례로 보여 줍니다.

## 라이선스

[MIT](LICENSE)
