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

## DMG 빌드와 공증

`./scripts/package.sh`는 로컬 테스트용 `dist/updownup.dmg`를 만든다. Finder에서 열고 updownup을 Applications 폴더로 드래그한다. 기존 0.1.0 PKG 사용자는 메뉴에서 앱을 종료하고 Finder에서 기존 앱이 있는 폴더로 드래그하여 교체할 수 있다. 예전 PKG를 재현하려면 `./scripts/package.sh pkg`를 사용한다.

Apple Developer Program의 Account Holder가 이 Mac에서 개인 키가 있는 Developer ID Application 인증서를 준비한다. 공증용 Apple 계정 인증 정보는 대화형으로 키체인에 저장한다. [인증서 발급](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/) · [Apple 공증 절차](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)

```sh
xcrun notarytool store-credentials updownup-notary
./scripts/notarize.sh "Developer ID Application: YOUR NAME (TEAMID)" updownup-notary
```

두 보조 실행 파일과 앱을 Hardened Runtime으로 서명한 뒤 압축 DMG에 개발자 서명과 타임스탬프를 추가하여 Apple에 제출한다. 승인된 DMG에 티켓을 첨부하고 Gatekeeper 평가를 통과하면 `dist/updownup-버전-notarized.dmg`와 SHA-256을 출력한다. 배포 시 이 파일을 GitHub Release에 첨부하고 README의 다운로드 링크를 갱신한다.
