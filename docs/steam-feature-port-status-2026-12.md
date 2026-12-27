# SteamOS 기능 포팅 및 Plug 구현 상태 — 2026년 12월

현재 Plug는 최신 SteamOS 기능을 완성한 OS가 아니다. HoloISO Reborn의 Arch 기반 이미지 빌더와 Steam/Gamescope 구성요소를 이용하는 초기 파생물이다. 2026년 12월 21일 기준 공식 SteamOS 최신 공개 트랙은 안정판 3.9.10과 베타 3.10.3이며, HoloISO Reborn 소스 체크아웃의 HEAD는 2026년 10월 2일 커밋 `5e8394fc42f6528dee0a3614a3d8b75723a981d3`이다. 두 프로젝트의 구성요소 버전을 같다고 볼 근거는 없으므로 패키지 버전만 복사하지 않는다.[1] [2] [3] [12]

## 저장소 구조와 빌드 위험

HoloISO Reborn은 `build.sh`, `presets/*.sh`, `pacman-*-*.conf`, `postcopy_*`를 사용해 Arch 기반 Btrfs 시스템 root를 만든다. `build.sh`는 root 권한을 요구하고 실행 전에 작업 디렉터리의 `*.img*`와 `work.img`를 지운다. 따라서 별도 폐기 가능 디렉터리 외에서 호출하면 안 된다.[3]

beta와 release pacman 구성에는 활성 `SigLevel = Never` 항목이 있다. 이 설정은 SteamOS 저장소를 포함한 원격 저장소 패키지의 서명 확인을 끈다. Plug는 이 상태에서 root 빌드를 시작하지 않도록 읽기 전용 `tools/audit-upstream-readiness.sh` 검사를 추가했다. 저장소 공개 키의 출처와 패키지 서명 정책이 검증되기 전에는 빌드가 차단된다.

`HoloISO-Reborn` GitHub 계정의 `buildroot`, `postcopy`, `installer-image-beta`, `HoloISO_builder`, `holoiso-installer` 저장소를 확인했다. 특히 `installer-image-beta`는 `mkarchiso` 기반 UEFI 설치 미디어이며, 오프라인 설치용 `<IMAGEFILE>.img.zst`를 airootfs의 `/etc/holoinstall`에 넣는 구조다. `HoloISO_builder`는 OS payload 빌드와 installer-image 빌드를 별도 단계로 조정한다. 이 upstream ISO는 USB 자체에서 설치된 OS로 바로 부팅해 `/home`을 영구 보존하는 목표와 다르므로, Plug는 기존 시스템 디스크의 ESP/root/var/home 파일시스템을 ISO9660 볼륨 뒤에 추가 GPT 파티션으로 보존하는 별도 조립기를 사용한다.[13] [14]

## 기능별 포팅 판단

| 기능 | 현재 HoloISO/Plug 코드 근거 | 구현 상태와 결정 |
|---|---|---|
| Gaming Mode | HoloISO preset에 `steam-jupiter-stable`, `gamescope`, `gamescope-session` 구성이 있다. Plug의 SDDM은 upstream `gamescope-wayland.desktop`을 선택한다. | 기존 구성 사용. 부팅·세션·컨트롤러 실기 시험은 미실시. |
| Gamescope | AMD/Intel/NVIDIA 및 nested·embedded 동작은 upstream Gamescope와 드라이버/커널 의존성이 좌우한다. 현재 preset에는 Gamescope가 포함된다.[4] | 최신 SteamOS 코드를 통째로 가져오지 않는다. 버전·의존성·커널 조합을 함께 시험한 뒤 선택한다. |
| Steam Input | HoloISO preset에 `steam-im-modules`가 있고, Steam 클라이언트가 입력 설정을 제공한다. | Plug 전용 커널 모듈이나 임의 udev 규칙은 추가하지 않는다. Xbox/PlayStation/Steam 컨트롤러 시험 필요. |
| Steam Runtime | Steam Runtime은 게임·클라이언트와 호스트 시스템 사이의 ABI 및 그래픽 드라이버 경계를 다룬다.[5] | HoloISO 호스트 패키지를 runtime 컨테이너 패키지와 혼합하지 않는다. 32-bit 그래픽 드라이버가 필요한지 확인한다. |
| Proton | Proton은 Wine 수정판과 그래픽 API 구현을 이용하는 Steam의 호환성 도구다.[6] | Proton 바이너리를 시스템 패키지로 복제하지 않는다. Steam 내 버전 선택과 게임별 검증을 사용한다. |
| KDE Plasma | HoloISO preset은 `plasma-meta`를 설치한다. SteamOS 3.9 안정판은 Plasma 6.7.3을, 3.10.3 베타는 6.8.2를 기록한다.[1] [2] | HoloISO 저장소의 정확한 해결 버전과 의존성을 확인하지 않고 버전만 강제하지 않는다. Wayland/X11 세션 및 외부 디스플레이 시험 필요. |
| 시스템 업데이트 | Plug 디스크 이미지는 Btrfs root snapshot과 별도 `/var`, `/home`을 갖지만 Plug 전용 검증된 A/B 업데이트·롤백 코드는 아직 없다. Valve는 이전 OS로 사용자 데이터를 보존하는 rollback을 제공한다.[7] | 미구현. 업데이트와 부트로더 전환 설계를 별도 모듈로 만들고 전원 차단 복구를 시험해야 한다. |
| 시스템 복구 | Valve 공식 절차는 재이미징, 보존형 repair, 복구 도구를 구분한다.[8] Plug 저장소에는 별도 Plug Recovery 환경이 없다. | 미구현. 복구 매체를 만들기 전에 데이터 보존·초기화 동작을 구분하고 확인 대화상자 및 테스트가 필요하다. |
| 게임별 설정 | 해당 설정은 Steam 클라이언트의 게임별 기능이다. | OS 설정 파일을 임의로 덮어쓰지 않는다. 라이브러리 경로 및 재부팅 유지 시험 필요. |
| 컨트롤러 설정 | Steam의 컨트롤러 테스트/설정 화면이 제공된다.[9] | 커널·`steam-im-modules` 입력 경로를 보존한다. USB/Bluetooth, 재연결, Desktop/Game Mode 전환 시험 필요. |
| 전원 관리 | 커널, 펌웨어, systemd, ACPI 및 기기별 드라이버에 의존한다. SteamOS 3.9 릴리스에는 RDNA1/2 discrete GPU의 suspend/resume 수정이 포함됐다.[2] | 범용 튜닝 값이나 강제 절전 설정을 추가하지 않는다. suspend/resume, 팬, 충전 한도, 재개 후 네트워크를 기기별로 검증한다. |
| 디스플레이 | Gamescope와 Plasma가 해상도·주사율·출력 경로를 구성한다. | Plug 전용 오버라이드는 없다. EDID 누락, 고주사율, 다중 모니터, 노트북 내장 패널 시험 필요. |
| HDR/VRR | 3.10.3 베타에는 AMD HDMI 2.1 VRR/FRL/ALLM 지원 및 VRR/HDR 수정, NVIDIA 안정성 변경이 있다.[1] | SteamOS 베타 기능을 HoloISO에서 그대로 사용할 수 있다고 간주하지 않는다. 커널 DRM, Gamescope, Mesa/NVIDIA, 디스플레이 조합별 시험이 필요하다. |
| FSR | Valve Gamescope는 FSR 1.0 업스케일 옵션을 제공한다.[4] | Gamescope 옵션에 의존한다. 전체 화면/성능 효과는 GPU·해상도별로 측정한다. |
| AMDGPU/RADV | Mesa RADV는 Linux kernel의 `amdgpu` DRM 드라이버 위에서 동작하는 Vulkan 사용자 공간 드라이버다.[10] | HoloISO의 kernel/Mesa/firmware 조합을 유지하며 PCI 세대별 실기 시험한다. 최신 패키지 강제 갱신은 하지 않는다. |
| Intel ANV | ANV는 Intel Vulkan 사용자 공간 드라이버이며 일부 최신 세대는 추가 firmware가 필요하다.[11] | `vulkan-intel` 설치만으로 호환성을 선언하지 않는다. iGPU/dGPU, GuC firmware, Gamescope 세션 시험 필요. |
| NVIDIA | HoloISO는 별도 NVIDIA preset과 proprietary 패키지를 둔다. Gamescope 요구사항은 NVIDIA 드라이버와 DRM KMS 설정에 따라 달라진다.[4] | NVIDIA를 기본 이미지에 강제하지 않는다. 전용 빌드 flavor에서 지원 카드 범위를 제한하고 KMS, Vulkan, suspend/resume을 확인한다. |
| Optimus/하이브리드 GPU | 두 개 이상 GPU가 있는 PC에서 PRIME offload와 출력 연결이 플랫폼별로 달라진다. | 자동 GPU 선택이나 전역 환경변수는 추가하지 않는다. 내장/외장 GPU와 각 물리 출력에 대해 개별 시험한다. |
| Plug 브랜딩 | 기존 patch는 preset의 이름·hostname을 바꾸지만 기존 OS 설명에 HoloISO가 노출됐다. | `PRETTY_NAME=Plug OS`, `ID=plug`, `LOGO=plug`로 사용자-facing OS 식별을 수정했다. 커널·패키지·문서의 출처 표기는 별도 문서에 남긴다. Plymouth는 아직 generic `spinner`이며, Installer/Recovery UI는 저장소에 없어 Plug 브랜딩이 미완성이다. |
| Pre-installed USB 시스템 | Plug는 GPT/UEFI raw disk image를 만들고, `tools/build-plug-iso.sh`는 ISO9660/El Torito 볼륨과 xorriso GPT p1 예약 간격 뒤에 p2 EFI, p3 Btrfs root, p4 ext4 `/var`, p5 ext4 `/home`을 추가한다. 빈 p6 `Gap1`을 제거하며, `/home` 확장 전에 USB 끝으로 backup GPT를 옮긴다. | `PlugOS-x86_64.iso` 생성 경로와 구조 검증을 구현했다. GPT 두 사본의 CRC, ISO9660 descriptor, El Torito record, p1–p5 순서를 확인한다. BIOS/실제 USB 부팅, OS 이미지 빌드 및 first-boot 용량 확장 검증은 미실시. |

## 현재 코드 변경

`tools/audit-upstream-readiness.sh`는 upstream commit pin, branding patch 적용 가능성, 활성 `Never`/`TrustAll` 서명 정책을 읽기 전용으로 점검한다. 부팅 전 hardware audit은 이제 PCI 그래픽 장치의 bound kernel driver를 출력하고 `vulkaninfo --summary`에서 Vulkan 장치·드라이버 정보를 읽는다. 이 명령은 장치를 변경하지 않는다.

Branding helper와 upstream patch는 OS의 사용자-facing 이름을 `Plug OS`로 맞추고 `LOGO=plug`를 설정한다. HoloISO 출처와 MIT 고지는 레포 문서와 라이선스 파일에 유지한다. Boot splash는 기존 generic spinner라서 아직 Plug 로고가 아니다.

## 다음 실제 구현 순서

1. HoloISO 패키지 저장소의 서명 키와 검증 정책을 upstream 관리자와 확인하고, 키 지문을 독립 채널에서 검증한다. 그다음에만 signature-required 구성을 별도 패치로 작성한다.
2. 업데이트/롤백은 Btrfs snapshot만으로 완료됐다고 보지 않는다. A/B root와 boot entry 전환, 실패 시 이전 root 선택, 사용자 데이터 보존을 설계하고 QEMU에서 전원 중단 시나리오를 시험한다.
3. Plug Recovery는 비파괴 진단, 파일시스템 점검, 선택적 재설치, 전체 초기화를 분리한다. 초기화 전에 장치와 데이터 삭제 범위를 표시하고 명시적 확인을 요구한다.
4. GPU support matrix를 kernel/Mesa/firmware/Gamescope 조합으로 고정한다. AMD, Intel, NVIDIA, Optimus는 각각 별도 flavor 또는 별도 검증 결과를 갖게 한다.
5. QEMU UEFI 부팅, first boot, GRUB 재부팅, USB 전체 용량 확장, 업데이트 롤백, 그래픽 세션을 통과시킨 뒤 실기에서 Wi-Fi, audio, suspend/resume, HDR/VRR, 고주사율, controller, 재부팅 후 `/home` 유지를 기록한다.

CI smoke/ShellCheck와 `git diff --check`가 통과했다. 추가로 임시 FAT32/Btrfs/ext4 파일시스템과 더미 EFI 파일을 이용해 `build-plug-iso.sh` end-to-end synthetic integration을 실행했다. ISO9660 PVD, UEFI El Torito 레코드, p1–p5 순서, primary/backup GPT CRC 및 SHA-256을 검증했다. 더미 EFI 파일은 실제 실행 가능한 부트로더가 아니므로 이 결과는 구조 검증일 뿐이다. 전체 Plug rootfs/OS 빌드, 실제 USB/QEMU 부팅, first-boot 대용량 확장 검증은 수행하지 않았다. 실제 산출물과 해당 시험을 완료한 뒤에만 부팅 가능성과 hardware 지원을 완료로 표시한다.

## References

[1]: https://store.steampowered.com/news/app/1675200/view/562550611789219396 "SteamOS 3.10.3 Beta"
[2]: https://store.steampowered.com/news/app/1675200/view/694275728822244963 "SteamOS 3.9 stable release notes"
[3]: https://github.com/HoloISO-Reborn/buildroot/tree/5e8394fc42f6528dee0a3614a3d8b75723a981d3 "HoloISO Reborn buildroot source at pinned revision"
[4]: https://github.com/ValveSoftware/gamescope "Valve Gamescope source and documentation"
[5]: https://github.com/ValveSoftware/steam-runtime/blob/master/doc/goals.md "Steam Runtime requirements and goals"
[6]: https://partner.steamgames.com/doc/steamhardware/proton "Steamworks Proton documentation"
[7]: https://help.steampowered.com/en/faqs/view/1B71-EDF2-EB6D-2BB3 "SteamOS Recovery and Troubleshooting"
[8]: https://help.steampowered.com/en/faqs/view/65B4-2AA3-5F37-4227 "SteamOS Installation and Repair"
[9]: https://help.steampowered.com/en/faqs/view/69E3-14AF-9764-4C28 "Steam Deck basic use and controller input testing"
[10]: https://docs.mesa3d.org/drivers/radv.html "Mesa RADV driver documentation"
[11]: https://docs.mesa3d.org/drivers/anv.html "Mesa ANV driver documentation"
[12]: https://www.steamdeck.com/en/news "Valve Steam Deck News and Updates"
[13]: https://github.com/HoloISO-Reborn/installer-image-beta "HoloISO Reborn UEFI installer-image profile and mkarchiso build"
[14]: https://github.com/HoloISO-Reborn/HoloISO_builder "HoloISO Reborn build orchestration for payload and installer images"
[15]: https://manpages.debian.org/bookworm/xorriso/xorrisofs.1.en.html "xorrisofs manual: appended partitions, GPT and El Torito options; local layout findings are recorded in docs/hybrid-iso-source-notes.md"
