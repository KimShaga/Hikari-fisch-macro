# Terminus 시련

낚시 탭에서 **Terminus → 시련 전용**을 체크한다. 처음부터 도전할 때는 **01. Frostwyrm**을 선택한다. 이미 시련 중이라면 **시작 어종**을 현재 어종으로 바꾼다.

1. 게임에서 매크로 시작 키(기본 **F1**)를 한 번 누른다.
2. 아직 시련을 시작하지 않았다면 게임에서 직접 Terminus를 사용한다. 매크로는 릴이 나타날 때까지 기다린다.
3. 릴이 끝나면 다음 어종으로 자동 전환한다. 단계마다 F1을 다시 누를 필요가 없다. 중지할 때만 시작 키를 다시 누른다.

시련 중에는 재투척과 자동 아이템 사용을 건너뛴다. 매크로가 종료되면 시작 어종 선택은 그대로 남는다. 일반 낚시로 돌아갈 때는 **시련 전용**을 해제한다. 프로그램을 다시 열면 체크가 풀린 상태에서 시작한다.

## 어종 순서와 기본 Resilience

[Terminus 시련 설명](https://fischipedia.org/wiki/Terminus)과 [두 번째 순서표](https://games.gg/roblox/guides/fisch-how-to-solve-all-halibut-harpoon-mastery-riddles/)를 대조했다. 25마리를 연속으로 상대하며 한 번 실패하면 시련이 끝난다. 아래는 [프로젝트 수치 표](resilience.tsv)의 어종 기본 점수다. 장비와 효과가 더해지기 전의 값이다.

| 단계 | 어종 | 기본 점수 |
|---:|---|---:|
| 1 | Frostwyrm | -20 |
| 2 | Livyatan | -50 |
| 3 | Scylla | 1 |
| 4 | Plesiosaur | -10 |
| 5 | Colossal Ethereal Dragon | -100 |
| 6 | Ancient Goldwraith | -50 |
| 7 | Bloop Fish | -40 |
| 8 | Wyvern | -50 |
| 9 | Ancestral Pliosaur | -15 |
| 10 | Elder Mossjaw | -50 |
| 11 | Awakened Omnithal | -50 |
| 12 | Profane Leviathan | -50 |
| 13 | Colossus Reef Titan | -80 |
| 14 | Ancient Kraken | 1 |
| 15 | Skeletal Leviathan | -100 |
| 16 | Ancestral Abaia | 12 |
| 17 | Veiled Charybdis | -70 |
| 18 | Photic Terrosunder | -50 |
| 19 | Tidecrasher Archon | -5 |
| 20 | Helios Sunray | -50 |
| 21 | Kerauno Wyrm | -100 |
| 22 | Legionnaire Lamprey | -10 |
| 23 | Styx Angler | -10 |
| 24 | Skolopendra | -100 |
| 25 | Olympian Devil | -150 |

## 릴 제어와 확인 방법

- **추정**은 현재 단계의 기본 점수에 시련 모드를 켤 때 확인한 낚싯대·미끼·인챈트·상태·날씨를 반영한다. 누락된 장비나 수치가 확인되지 않은 가변 효과는 더하지 않는다. 이 경우 **부분 추정**으로 표시한다. 시작한 후 바뀐 버프나 날씨는 추정값에 자동으로 반영되지 않는다.
- **실측**은 현재 어종과 릴이 일치하고 두 수치가 일치하는 경우다. 판독이 끊기거나 150ms를 넘으면 단계별 추정값으로 돌아간다. 이전 어종 수치는 사용하지 않는다.
- 일반 낚싯대·할리벗 하푼·노이즈 폼은 공통 릴 제어기에 위 점수를 전달한다. [기존 이동 공식](resilience.md)에 따라 `R = max(0.2, 점수 / 100)`을 적용한다. 별도 기믹 제어기에는 추가 보정을 적용하지 않는다.
- 진행률이 99.7% 이상이면 입력을 놓는다. 진행률이 65% 이하로 내려가고 12ms 이상 유지되면 다음 단계로 넘어간다. 마지막 프레임을 놓친 경우에는 직전 92% 이상에서 40% 이하로 급락한 뒤 유지되는지 확인한다. 화면이 깜빡이거나 릴이 교체된 것만으로 단계를 올리지 않는다.
- 완료·실패 알림이 감지되면 중지한다. 릴이 사라지거나 완료 상태에서 8초간 다음 릴을 확인하지 못하면 재투척하지 않고 정지한다. 실제 시련 로그 두 건에서 각각 12단계와 14단계까지의 전환을 확인했다. 25단계 전체는 모의 재생으로 검증했다.
- **파일 로그**를 켜면 `%APPDATA%\OpenMacro\XTernal\terminus.log`에 시작, 전환, 종료 시점의 단계와 점수를 기록한다. `source=estimate`는 추정, `source=memory`는 실측이다. 순서가 어긋나면 F1로 중지하고 현재 어종을 선택한 뒤 다시 시작한다.

## 크라켄 공격 후 입력 복구

[고대 크라켄](https://fischipedia.org/wiki/Ancient_Kraken#Gameplay_Notes)은 1.4초, [일반 크라켄](https://fischipedia.org/wiki/The_Kraken#Gameplay_Notes)은 1초 동안 릴 입력 방향을 강제한다. 시련에서는 14단계 어종을 사용한다. 일반 낚시에서는 현재 릴에서 `The Kraken` 또는 `Ancient Kraken`이 확인돼야 한다. 별도 설정은 없다.

- 공격 시작 시각을 직접 읽지 않는다. 같은 방향의 복귀 명령이 이어진 시간을 기준으로 잠금 시간을 추정한다. 바가 명령을 따라 이동한 시간은 제외한다.
- 추정 잠금 시간에 20ms를 더한 뒤에도 물고기가 바 밖에 있고 바가 반대쪽 끝에서 80ms 이상 벗어나지 못하면 입력을 잠깐 반대로 바꾼다. 최소 24ms 뒤 원래 방향을 다시 요청하며 각 낚싯대의 입력 지연 설정을 지킨다.
- 복귀 입력 뒤 320ms가 지나도 계속 막혀 있으면 한 번만 더 시도한다. 릴 교체, 방향 변경, 어종 전환, 매크로 중지 시에는 복구 상태를 초기화한다. 복구 때문에 시련을 재시작하거나 단계를 넘기지 않는다.
- **낚시 PID 오버레이**와 **파일 로그**를 함께 켜면 `reel-debug.log`에 `reason=kraken_rearm`과 `reason=kraken_resume`이 남는다. `inputEvents`는 보낸 입력이고, 실제 바가 이동했는지는 `sampleBar`로 확인한다.
