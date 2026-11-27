# 실시간 방향 표시와 모션 예외 검증

## 센서와 지원 기종

updownup은 MacBook 본체의 3축 가속도와 3축 각속도를 읽는다. 이 M5 Pro에서 macOS I/O Registry의 AppleSPUHIDDevice 두 개가 각각 accel(usage 3)과 gyro(usage 9)로 확인됐다. 두 장치의 vendor usage page는 0xFF00이다. desk-sensor는 22바이트 리포트의 6·10·14번째 바이트 오프셋에서 축별 Int32를 읽고 65,536으로 나눈다. 가속도는 g, 각속도는 °/s다. 방향에는 중력 축에 투영한 출발·제동 가속도와 이동 중 진동을 사용한다. 각속도가 크면 노트북 회전으로 처리한다. 가속도만 들어오면 회전 판별에 사용할 정보가 줄어든다. 도크 USB 식별자는 책상 연결 여부만 제공한다.

| 계열 | 가장 이른 근거와 검증 수준 |
| --- | --- |
| MacBook Pro 14·16형 | 2021년 M1 Pro·M1 Max 세대에서 같은 방식의 센서 도구 작동 제보가 있다. 14형 분해에서 Bosch BMI282가 식별됐다. [분해 사진과 부품 식별](https://documents.cdn.ifixit.com/pdf/ifixit/guide_145718_en.pdf) · [두 칩의 작동 제보](https://github.com/taigrr/spank/issues/13) |
| MacBook Air | 2022년 M2 Air 보드에서 Bosch 6축 MEMS 가속도계·자이로를 확인했다. 이 기기의 updownup 자동 판정은 미검증이다. [M2 Air 보드 분해](https://www.ifixit.com/Teardown/Macbook+Air+(M2+2022)+Logic+Board+and+Chip+Identification/151816) |
| 13형 MacBook Pro M2 및 그 밖의 MacBook | M2 계열은 호환 후보지만 개별 기종에서 일반 사용자 권한의 샘플 수신과 분류 검증이 필요하다. [센서 리더 요구사항](https://github.com/section9-lab/AppleSPUAccelerometer) |
| MacBook Pro M3 Pro / M5 Pro | M3 Pro는 센서 리더 개발자가 실측했다. M5 Pro Mac17,8은 updownup로 직접 실측한 모델이다. M5 Pro IMU의 정확한 상용 부품번호는 확인되지 않았다. [센서 리더 실측](https://github.com/olvvier/apple-silicon-accelerometer#tested-on) · [updownup 개발 기기](host.md) |
| 초기 기본형 M1 및 데스크톱 | 2020년 기본 M1 MacBook Pro와 M4 Max Mac Studio는 센서 리더의 비호환 목록에 있다. 기본 M1 Air도 미지원 제보가 있다. Intel Mac은 현 arm64 앱의 배포 대상에서 제외한다. [비호환 목록](https://github.com/olvvier/apple-silicon-accelerometer#known-incompatible) · [기본 M1 제보](https://github.com/taigrr/spank/issues/13) |

앱은 arm64, macOS 14 이상을 대상으로 한다. 개별 Mac에서는 Diagnostics의 Live hardware, 실제 샘플 속도와 움직이는 가속도 축, Gyro 값 유무를 확인할 수 있다. I/O Registry에 이름이 보여도 일반 사용자 프로세스에 데이터가 전달되는지는 별도 확인이 필요하다.

## 현재 프로필로 확인하는 법

교정은 다시 할 필요가 없다. **Settings → Diagnostics**에서 시나리오를 고르고 **Record CSV**를 누른다. 한 파일에는 한 동작을 넣고 앞뒤로 2초 정도 정지 구간을 둔 뒤 **Save CSV**를 누른다. **Show files**에서 CSV를 확인한다. 모터가 실제로 움직이기 시작하고 멈춘 시각을 독립적으로 기록하면 표시 지연도 잴 수 있다.

프로젝트 폴더에서 현재 방향 프로필과 저장된 CSV를 읽기 전용으로 재생한다. 다음 예시는 이미 있는 네 이동에 같은 검사를 적용한다. 새 녹음은 마지막 네 경로 대신 해당 CSV 경로를 전달한다. trace는 기본 민감도 1.00×에서 동작한다.

```sh
~/Applications/updownup.app/Contents/MacOS/deskdiag trace \
  "$HOME/Library/Application Support/DeskTrace/profile.json" \
  recordings/desk-trips/{A,B,C,D}.csv
```

Rising·Lowering은 이동 도중의 임시 표시, Preview ended는 표시 종료, UP·DOWN은 제동까지 확인한 최종 방향이다. 마지막 줄의 match는 템플릿 일치 점수다. 재생은 사용자 기록을 수정하지 않는다.

| 테스트 동작 | 확인할 결과 |
| --- | --- |
| 정상 상승·하강, 출발 때 타이핑 | 이동 중 올바른 표시 1회, 종료 후 방향 확정 1회. 최초 표시 시각과 최종 확정 시각을 따로 비교한다. |
| 책상이 멈춘 상태에서 타이핑·트랙패드·책상 기대기·가벼운 충격 | 이동 표시 0회, 확정 0회. UNCERTAIN이나 UNRELATED_MOVEMENT 진단은 자세 전환에 포함하지 않는다. |
| Mac만 들어 올리거나 회전해 다시 놓기 | 도크가 연결된 상태에서도 자세 전환 0회가 목표다. 기울임 없는 수직 이동은 책상과 비슷한 신호를 낼 수 있어 따로 측정한다. |
| 잠깐 움직여 정지·도중 반전 | 방향 모드에서는 짧아도 출발·제동이 분명하면 그 방향을 확정할 수 있다. 한 구간을 두 번 세거나 애매한 신호로 자세를 바꾸는지 확인한다. 반전은 구간별 실제 방향을 적는다. |
| 이동 중 센서 공백·도크 분리, 이후 재연결 | 임시 표시가 사라지고 공백 양쪽을 하나의 전환으로 합치지 않아야 한다. 마지막 확정 자세가 유지되어야 한다. |

네 원본과 같은 네 원본의 출발 2.2초에 27 Hz, 진폭 0.035 g 진동을 더한 변형을 검사했다. 수정 전에는 변형 네 개 모두 임시 표시가 빠지고 최종 방향만 검출됐다. 수정 후 원본과 변형 모두 올바른 임시 표시 한 번과 최종 확정 한 번이 나왔다. 검출기 기준 출발 후보부터 최초 표시까지 원본은 약 0.9초, 변형은 약 2.6~2.9초였다. 네 원본에는 사람이 찍은 모터 시작 마커가 없다. 변형은 추가 실측 표본에서 제외한다. 일상 오탐은 책상이 멈춰 있던 총 관찰 시간과 잘못 뜬 임시 표시·최종 확정 횟수를 각각 기록해 평가한다.

설치용 앱의 Today 창에서도 원래 속도로 재생했다. 현재 방향 프로필의 복사본과 출발 진동을 추가한 C·D 구간을 사용했다. 화면은 Position unknown → Rising → Standing → Lowering → Sitting 순서로 바뀌었다. 실물 책상을 새로 움직인 시험은 아니며, 실제 사용자 기록에는 반영하지 않았다.
