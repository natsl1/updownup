# updownup 첫 공개 베타 준비

## 지원 범위

가장 이른 센서 근거는 MacBook Pro 2021년 M1 Pro·Max 및 MacBook Air 2022년 M2다. 사용된 칩과 모델별 증거는 [센서·모션 검증표](motion-checks.ko.md)에 정리했다.

| 대상 | 현재 증거 |
| --- | --- |
| MacBook Pro M5 Pro (Mac17,8), macOS 27.0.1 | updownup이 일반 사용자 권한에서 약 133 Hz로 센서를 읽었다. 같은 책상에서 저장한 상승·하강 4회는 재생 테스트를 통과했다. |
| MacBook Pro M3 Pro | 참고한 센서 프로젝트에서 읽기에 성공했다. 이 기기에서 updownup의 권한, 교정, 방향 판정은 별도 검증 대상이다. |
| 다른 Apple Silicon MacBook, MacBook Air, 데스크톱 Mac | 기종별 센서 지원은 미확인이다. 참고 프로젝트는 2020 M1 MacBook Pro와 M4 Max Mac Studio를 호환 불가로 명시한다. |
| Intel Mac | 현재 배포 바이너리는 arm64다. |

앱과 두 보조 실행 파일의 배포 대상은 macOS 14 이상이다. 소프트웨어의 최소 버전과 센서가 실제 작동한 OS 버전을 따로 표기한다. 센서가 없는 Apple Silicon Mac에서는 수동 자세 선택과 알림을 시험할 수 있다. 센서가 보이는 기기에서도 책상 진동이 Mac에 전달되어야 자동 추적이 가능하다. [개발 기기 실측](host.md) · [센서 프로젝트의 기종별 관찰](https://github.com/olvvier/apple-silicon-accelerometer#tested-on)

## 소스 공개

- 배포 권리자가 라이선스와 저작권 표기를 결정하고 루트에 LICENSE를 추가한다. 자유로운 재사용을 원한다면 MIT가 한 선택이다. 참고한 모션 리더에서 재사용한 코드가 있으면 해당 고지를 포함한다. [GitHub 라이선스 안내](https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/customizing-your-repository/licensing-a-repository) · [프로젝트의 출처 기록](feasibility.md)
- 버전 태그를 만들기 전에 최신 소스와 테스트를 커밋한다. 공개 범위를 정할 때 Git 이력, 원시 센서 CSV와 타임스탬프, 스크린샷을 함께 확인한다. 재배포할 수 있는 테스트 데이터와 설명만 공개본에 포함한다.
- README 첫 화면에 설치 순서, 지원 표, 센서가 없을 때의 동작, 교정과 도크 등록 방법을 둔다. 기기 호환성 제보는 모델 식별자, macOS 버전, 일반 사용자 권한의 샘플 수신 여부, 책상 상승·하강 결과로 받는다.
- macOS CI에서 swift test와 앱 패키징을 실행한다. 자동 감지 검증에는 실제 Mac과 책상이 필요하다.

현재 로컬 설치 파일은 `dist/updownup.pkg`다. macOS 설치 프로그램이 사용자별 `~/Applications/updownup.app`을 같은 위치에서 교체한다. 아래 ZIP 공증 절차는 별도의 공개 배포 경로다.

## 설치용 GitHub Release

1. 정식 번들 식별자, 버전 및 빌드 번호를 정한다. 식별자를 변경한다면 기존 알림 권한과 로그인 항목도 확인한다.
2. Apple Developer Program에서 발급받은 Developer ID Application 인증서로 두 보조 실행 파일을 먼저, 앱을 마지막으로 서명한다. Hardened Runtime과 보안 타임스탬프를 적용한다. 현행 scripts/package.sh는 개발용 ad-hoc 서명을 수행한다.
3. 서명한 앱을 ZIP으로 묶어 notarytool로 제출하고 Accepted를 확인한다. 앱에 stapler로 티켓을 첨부한 뒤 최종 앱 전용 ZIP을 다시 만든다. codesign, stapler validate, spctl로 검증한다. [Apple 직접 배포 및 공증](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)
4. 태그에 해당하는 GitHub Release에 앱 전용 ZIP을 별도 첨부한다. 파일 이름에 버전과 arm64를 넣고 릴리스 노트에 SHA-256, 최소 OS와 실측 기종을 적는다. GitHub가 자동 생성하는 소스 아카이브와 설치 파일을 구분한다. [GitHub Releases](https://docs.github.com/en/repositories/releasing-projects-on-github/about-releases)
5. 깨끗한 두 번째 Mac에서 브라우저로 릴리스 파일을 다운로드하고, 압축 해제 → Applications로 이동 → 첫 실행을 확인한다. Gatekeeper 통과 후 일반 계정에서 센서 수신, 수동 모드, 도크 분리·재연결, 업데이트 후 설정 보존을 확인한다.

사용자에게 전달할 첫 설치 경로는 **Releases → 앱 ZIP → Applications → updownup 열기**다. 소스 공개와 서명된 앱 배포는 각각 준비되는 시점에 진행할 수 있다.

## updownup 공증 명령

Apple Developer Program의 Account Holder가 Developer ID Application 인증서를 발급하고 개인 키가 있는 빌드 Mac의 키체인에 설치한다. Xcode 명령줄 도구로 아래 명령을 프로젝트 디렉터리에서 실행한다. [Apple 인증서 발급](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/)

```sh
security find-identity -v -p codesigning
xcrun notarytool store-credentials DeskTrace-Notary
```

두 번째 명령은 최초 한 번 실행한다. 대화형 안내에서 Apple 계정과 개발자 Team ID, 앱 전용 암호를 입력하거나 App Store Connect API 키를 사용한다. 다음 명령에는 위 목록에 표시된 인증서 이름과 키체인 프로필 이름을 넣는다. [Apple 공증 절차](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)

```sh
./scripts/package.sh
./scripts/notarize.sh "Developer ID Application: YOUR NAME (TEAMID)" DeskTrace-Notary
```

스크립트는 앱 복사본의 두 보조 실행 파일과 앱을 순서대로 서명하고 ZIP을 Apple에 제출한다. Accepted 이후 앱에 티켓을 첨부하고 Gatekeeper 평가를 거쳐 dist/updownup-버전-notarized.zip과 SHA-256을 출력한다. 이 ZIP을 새 Mac에서 시험한 뒤 GitHub Release에 첨부한다. 공증 상태 및 오류 상세 조회는 다음 명령을 사용한다.

```sh
xcrun notarytool history --keychain-profile DeskTrace-Notary
xcrun notarytool log SUBMISSION_ID --keychain-profile DeskTrace-Notary
```
