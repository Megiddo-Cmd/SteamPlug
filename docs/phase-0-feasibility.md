# Plug 진행 현황: HoloISO Reborn 기반 플래시형 시스템 이미지

현재 구현 경로는 HoloISO Reborn을 개발 기반으로 쓰는 Plug 커뮤니티 파생 OS와, OS가 미리 설치된 플래시용 raw 디스크 이미지다. 최종 OS 표시는 `Plug OS`로 통일하고, HoloISO Reborn 및 SteamOS 출처는 문서와 라이선스 고지에 표시한다. Plug는 Valve 공식 SteamOS 제품이 아니다.[3]

사용자는 설치기가 아니라 첫 설정만 남은 완성형 이미지를 USB에 기록하고, 해당 USB 자체를 영구 시스템 드라이브로 사용하는 `PlugOS-x86_64.iso`를 요청했다. 현재 조립기는 GPT/UEFI raw `.img` 또는 `.img.zst`만 생성한다. ISO 부팅 영역과 쓰기 가능한 OS·사용자 데이터 파티션을 함께 담는 hybrid-image 빌더는 아직 구현되지 않았다. raw 이미지에 `.iso` 확장자만 붙이지 않는다.

## USB 이미지 구조

이미지 조립 스크립트는 네 파티션을 만든다. 시스템 루트는 Btrfs 스냅샷으로, `/var`와 `/home`은 ext4로 유지한다. 첫 부팅에 `/home` 파티션 4를 USB 용량까지 확장한다.

| 파티션 | 크기·형식 | 라벨·마운트 | 역할 |
|---|---|---|---|
| EFI | 512 MiB FAT32 | `HOLO_EFI`, `/boot/efi` | UEFI 부팅 |
| 시스템 | 18 GiB Btrfs | `holo_root`, 스냅샷 하위 볼륨 | 사전 설치된 Plug OS |
| 가변 데이터 | 2 GiB ext4 | `holo_var`, `/var` | 패키지 상태 등 시스템 가변 데이터 |
| 사용자 데이터 | 나머지 공간 ext4 | `holo_home`, `/home` | 사용자 계정, Steam 설정·게임, 개인 파일 |

초기 부팅 순서는 `plug-grow-home.service → plug-user-init.service → plug-hw-prep.service → plug-oobe-guard.service → gamescope-session@<username>.service`로 구성했다. `/home` 단계는 마운트된 Plug 루트와 같은 디스크의 ext4 파티션 4만 확장한다. 계정 단계는 tty1에서 로컬 계정을 만들며 Steam 자격증명을 요청하거나 저장하지 않는다. OOBE guard는 SDDM을 upstream `gamescope-wayland.desktop` 세션에 연결해, OOBE 미완료 시 Steam 자체의 초기 설정·로그인 화면이 뜨도록 한다. `gamescope-session@`는 중복 세션을 실행하지 않고 preflight/arming만 담당하며 실제 세션 실행자는 SDDM이다. 초기화 또는 display-manager 실패는 SDDM을 중지하고 tty1 getty를 시작하는 폴백 서비스로 연결된다. Steam/Gamescope 프로세스가 SDDM 시작 후 런타임에 종료되는 모든 경우까지 감시한다고 보장하지는 않는다. 초기 설정을 마친 사용자는 `sudo plug-oobe-finish`로 로컬 OOBE 완료 마커를 기록할 수 있다. 이 도구는 Steam 파일이나 자격증명을 열지 않는다.

이 설계는 재부팅 후 사용자 데이터를 유지하도록 작성됐지만, 이미지 생성·USB 부팅·재부팅 유지 시험은 아직 하지 않았다. 다른 PC 사이의 이동 호환성도 실기 시험 전이다.

## HoloISO Reborn과 공식 SteamOS의 구분

HoloISO Reborn의 빌더는 Arch 패키지와 자체 구성으로 시스템 루트 Btrfs 스냅샷을 만들고, 별도 설치기 빌더는 그 스냅샷을 라이브 설치 환경에 넣는다. Plug는 이 설치기 흐름을 사용하지 않는다. 빌드된 Btrfs 스냅샷을 GPT 파티션이 있는 디스크 이미지에 넣도록 별도 이미지 조립기를 작성했다.[3]

2026년 12월 21일 기준 SteamOS 3.9.10 안정판과 3.10.3 베타가 공개되어 있다.[4] 3.10.3 베타에는 Linux kernel 7.3, AMD HDMI 2.1 VRR/FRL/ALLM, NVIDIA 그래픽 수정과 Plasma 6.8.2 변경이 기록되어 있다.[5] SteamOS 공식 설치·복구 문서는 기기 지원 범위를 구분한다.[2] Steam Client를 포함한 이미지의 외부 배포 조건도 별도로 검토해야 한다.[1]

## 현재 반영한 변경

- `apply-plug-branding.py`가 실제 필드를 가진 다섯 프리셋에 `Plug OS`, `ID=plug`, `LOGO=plug`, 호스트명과 generic spinner 테마를 적용한다. Boot splash에는 아직 Plug 로고가 없고, Installer/Recovery 화면도 이 레포에 없다.
- `postcopy-overlay/`에 grow-home, user-init, hw-prep, oobe-guard, Gamescope preflight/dispatcher, OOBE 완료 기록 및 tty1 실패 폴백을 분리했다. 모든 성공 단계는 `/var/lib/plug/*-done` 마커를 남기며, `apply-plug-overlay.sh`는 구형 firstboot/expand-home 유닛을 제거하고 새 체인을 HoloISO Reborn postcopy 디렉터리에 병합한다.
- upstream `build.sh`를 확인했다. 빌더는 `postcopy_<flavor>` 내용을 rootfs로 복사한 뒤 시스템 서비스를 활성화한다. 사용자 지정 overlay는 그 복사 전에 해당 디렉터리에 적용되어야 한다.
- `build-preinstalled-usb-image.sh`는 출력이 일반 파일인지 확인하고, 파티션·파일시스템을 만들고, Btrfs 스트림을 받아 UEFI GRUB을 설치하도록 작성했다. EFI 라벨/fstab 불일치, 시스템 파티션 크기 산술, 기존 출력·체크섬 덮어쓰기 방지를 수정했다.
- `host-audit.sh`는 Linux CPU·메모리·GPU·저장장치와 GPU kernel-driver binding 및 가능한 Vulkan 장치 정보를 출력하는 읽기 전용 점검 도구다. 일련번호와 파일시스템 UUID는 출력하지 않는다.
- `audit-upstream-readiness.sh`는 고정 upstream commit, branding patch 적용 가능성, active unsigned/trust-all pacman policy를 검사한다. 현재 unsigned repository 설정을 발견해 root 빌드를 차단한다.

## 검증 결과와 빌드 차단 항목

신규 Bash 스크립트의 `bash -n`, ShellCheck `-S error`, 브랜딩 Python 컴파일 및 사용자-facing OS 필드 검사, 이미지 조립기 도움말·필수 인자 처리, overlay 및 systemd smoke test가 통과했다. 새 readiness audit은 HoloISO Reborn의 고정 commit과 branding patch 상태를 확인하고 `SigLevel = Never` 때문에 예상대로 빌드를 차단했다. CI는 이미지 생성이나 QEMU·실기 부팅을 검사하지 않는다.

실제 이미지 빌드와 QEMU 부팅 검증은 실행하지 않았다. USB에 기록하거나 GPU·Wi-Fi·Bluetooth·오디오·컨트롤러·Steam 로그인 및 게임 설치를 실기 시험한 적도 없다.

HoloISO Reborn의 beta/release build와 hardware-support pacman 구성 모두에 활성 `SigLevel = Never`가 있다. 이는 패키지 서명 검증을 비활성화하므로 upstream 저장소 공개 키와 검증 정책이 확인되기 전에는 root 빌드를 시작하지 않는다. upstream 빌더는 root 권한을 요구하고 선택한 workdir의 이미지 파일을 삭제한다. 별도의 폐기 가능한 workdir을 사용해야 한다.

## 기능 범위와 다음 검증

SteamOS와 HoloISO 기능의 구현 방식, 의존성, Plug 포팅 상태는 [기능 포팅 현황](steam-feature-port-status-2026-12.md)에 기록한다. Gaming Mode, Gamescope, Steam Input, Runtime/Proton 및 FSR은 upstream 패키지/Steam 제공 기능을 사용한다. 업데이트·롤백, Recovery, Plug splash, Installer, HDR/VRR 및 하이브리드 GPU 검증은 미완성이다.

다음 작업은 신뢰 가능한 signing key와 pacman verification policy를 설정하고, Plug overlay가 포함된 Btrfs payload를 폐기 가능한 Linux 빌드 호스트에서 만드는 것이다. 그 뒤 `PlugOS-x86_64.iso`용 hybrid-image 빌더를 구현하고 QEMU UEFI 부팅, 사용자 설정, 영구 데이터 파티션, 업데이트·롤백, 재부팅 후 게임 데이터 유지 순으로 검증한다. 이후 AMD·Intel·NVIDIA PC의 Gaming/Desktop Mode와 GPU별 출력 기능을 별도로 시험한다.

## References

[1]: https://store.steampowered.com/steamos/download/?ver=steamdeck "SteamOS and Steam Client Back-Up Image EULA"
[2]: https://help.steampowered.com/en/faqs/view/65B4-2AA3-5F37-4227 "SteamOS Installation and Repair"
[3]: https://github.com/HoloISO-Reborn/buildroot "HoloISO Reborn buildroot repository"
[4]: https://www.steamdeck.com/en/news "Steam Deck official news and updates"
[5]: https://store.steampowered.com/news/app/1675200/view/562550611789219396 "SteamOS 3.10.3 Beta"
