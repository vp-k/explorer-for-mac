# Issue #3: 심볼릭 링크 검증 및 패치

- 제보: https://github.com/vp-k/explorer-for-mac/issues/3
- 기준: 2026-12-15 원격 main과 로컬 HEAD가 같은 `18c374ddf559c8614291d848f44ec48c19843578`.
- 실행 환경: macOS 26.4 (25E246), Apple Silicon, Apple Swift 6.2.4. macOS 14 최소 지원 버전에서의 실행은 미검증.

## 제보 판정

| 항목 | 확인 결과와 처리 |
| --- | --- |
| 대상 메타데이터 fallback 부재 | 코드에서 확인. 다만 이 macOS에서는 깨진 링크·자기 순환 링크·권한으로 막힌 대상의 조회도 Foundation이 부분 메타데이터를 반환할 수 있어, 항상 목록 실패를 일으킨다는 주장은 재현되지 않았다. 링크 자체의 attributes를 먼저 읽고, 대상 조회가 실제로 throw하면 링크 메타데이터로 fallback한다. 대상 조회 오류 주입 XCTest로 catch 경로를 별도 검증한다. |
| throwing map | 한 항목 조회 오류가 전체 목록을 실패시키는 구조 확인. 항목을 열거한 뒤 실제 파일을 제거하는 테스트로 오류를 재현하고 나머지 항목을 유지한다. 디렉터리 자체를 읽지 못하면 계속 throw한다. |
| 디렉터리 링크 탐색 | 기존 코드에서 마지막 경로 요소가 디렉터리 링크이면 목록 조회가 ENOTDIR로 실패함을 재현했다. 목록 열거에는 해석된 경로를 쓰고, 반환되는 항목 URL에는 원래 논리 경로를 다시 붙인다. 주소·상위 폴더·breadcrumb·방문 기록의 논리 경로를 유지한다. |
| sameLocation | 같은 대상을 가리키는 서로 다른 링크를 덮어쓸 때 원본 선택 보호가 잘못 적용되어 `item (2)`가 생기는 것을 복사와 이동에서 재현했다. 파일을 그 파일을 가리키는 링크 위에 복사하는 경우도 재현했다. 변경 작업에는 최종 링크를 따라가지 않는 sameEntry를 도입한다. |
| 별칭 중복 제거 | 기존 ResultLocations의 링크·하드 링크 중복 제거는 붙여넣기 후 선택 결과의 정책이다. 실제 작업 기록이나 링크 항목을 없애는 것이 아니다. sameLocation과 기존 테스트를 유지한다. |

## 식별 정책

- `FileItem.url/id/name`은 링크 항목을 식별한다. 정상 링크의 종류·패키지 여부는 대상으로부터 읽는다.
- 대상 정보를 얻지 못하면 탐색 가능한 디렉터리로 추측하지 않는다. 크기·날짜는 링크 자체 값으로 보완한다. 링크 항목 자체도 읽지 못하거나 열거 이후 사라지면 해당 항목을 목록에서 제외한다.
- `sameEntry`는 부모 경로만 해석하고 마지막 이름은 유지한다. `lstat`의 장치·inode 비교로 대소문자·Unicode 별칭과 기존 하드 링크 보호도 유지한다. 서로 다른 링크와 링크/대상 파일은 구분한다.
- 부모 디렉터리의 실제 위치 비교, 재귀 복사 방지, 결과 URL 중복 제거에는 기존 대상 위치 비교를 유지한다.
- 상대 링크를 옮겨 대상이 달라져도 링크에 저장된 문자열은 그대로 보존한다. 상대 링크의 재작성은 하지 않는다.

## 검증 범위

`Tests/ExplorerCoreTests/SymlinkRegressionTests.swift`에 XCTest 16개를 추가했다.

최종 `swift test`: 208개 중 207개 통과, 1개 XCTSkip, 실패 0개 (42.194초). 새 테스트는 16개 중 15개 통과, 1개 XCTSkip이다. 기존 링크/하드 링크 결과 중복 제거, 재귀 목적지 방지, 일반 파일의 볼륨 간 작업 테스트도 전체 실행에 포함됐다. `git diff --check`도 통과했다.

재실행: `swift test --filter SymlinkRegressionTests` 또는 `swift test`.

`scripts/build-app.sh` 유니버설 릴리스 빌드도 성공했다. `build/Explorer.app/Contents/MacOS/Explorer`에 arm64와 x86_64가 포함됨을 `lipo -archs`로 확인했고, ad-hoc 서명 후 `codesign --verify --strict`와 Info.plist 검증을 통과했다. `python3 scripts/check-strings.py`는 모든 번역에서 누락 0개를 보고했다. Intel 바이너리의 직접 실행은 미검증이다. 최종 배포용 Developer ID 서명과 공증은 아래 릴리스 기록을 참고한다.

## 1.3.1 릴리스 기록

- 앱 버전 1.3.1, 빌드 번호 10. 심볼릭 링크 수정은 커밋 `59d7446`에 포함된다.
- `Developer ID Application: Bitlab (X8265KB9W8)`로 hardened runtime 서명했다.
- Apple 공증 승인: `5de8161f-f806-4552-9c36-02c56faddda0` (2026-12-15).
- 티켓 부착 후 `stapler validate`, `codesign --verify --strict`, `spctl --assess`를 통과했다. Gatekeeper 결과는 `Notarized Developer ID`이다.
- 배포 ZIP: `Explorer-1.3.1.zip`.
- SHA-256: `075f44ff84f7e46b5fa6391782aff711374d461fb73ace16ed23fbb53019264b`.
- 공증 프로필과 재배포 절차는 [releasing.md](releasing.md)에 기록했다. 위 미검증 범위는 그대로 적용한다.

실제 파일시스템 테스트는 깨진 링크·순환 링크·숨김 링크, 권한 거부 대상, 디렉터리 탐색과 기록, 파일/패키지 종류, 링크와 대상의 충돌, 링크끼리 덮어쓰기 및 undo/redo, 상대 링크 복사·이동·이름 변경, 진행률 전송, 디렉터리 링크의 비병합, 부모 별칭을 통한 같은 위치 작업, 휴지통/영구 삭제의 대상 보존을 다룬다. 오류 주입은 대상 메타데이터 throw 경로에만 사용하며, 목록 경합 테스트는 열거된 파일을 실제로 삭제한다.

대소문자를 구분하는 볼륨의 `link` / `LINK` 충돌 테스트는 기본 볼륨에서 XCTSkip한다. 권한 거부를 우회하는 계정/파일시스템에서도 권한 테스트는 XCTSkip하도록 했다.

## 미검증

- 대소문자 구분 볼륨에서 서로 다른 두 링크의 case-only 이름 변경: 기본 실행에서 건너뜀. 별도 임시 APFS 볼륨과 TMPDIR로 재시도했지만 XCTest 임시 루트가 바뀌지 않아 역시 건너뜀. 통과로 계산하지 않는다.
- GUI를 직접 조작하는 더블클릭·주소 표시줄·Cmd+Z 흐름. 코어 API 및 NavigationHistory/AddressResolver 수준에서만 검증했다.
- macOS 14, 네트워크 볼륨, ACL/TCC 특유의 접근 거부, 실제 서로 다른 볼륨 사이의 **심볼릭 링크** 이동과 취소. 기존 일반 파일의 볼륨 간 이동/실행 취소 테스트와 구분한다.
- 파일시스템 작업 중 외부 프로세스가 링크 대상을 바꾸는 모든 경합에 대한 원자성은 보장하지 않는다.
