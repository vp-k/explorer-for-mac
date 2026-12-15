# 릴리스 배포

이 Mac에서 사용 중인 배포 설정:

- Developer ID: `Developer ID Application: Bitlab (X8265KB9W8)`
- notarytool 키체인 프로필: `remote-sessions-bitlab`
- 저장소: `vp-k/explorer-for-mac`, 브랜치: `main`
- Homebrew cask: `vp-k/homebrew-tap`의 `Casks/explorer-for-mac.rb`

2026-12-15 이 프로필로 Apple 공증 이력을 조회해 기존 Explorer 1.3.0 배포가 Accepted인 것을 확인했다. 프로필 이름은 Remote Sessions를 포함한 같은 팀의 앱들이 공유한다. 과거 기록의 `murmur-notary`는 현재 키체인에 없었다.

## 배포 순서

1. `Resources/Info.plist`의 `CFBundleShortVersionString`과 `CFBundleVersion`을 올린다. 기존 공개 버전의 파일을 덮어쓰지 않는다.
2. 변경에 맞는 테스트와 `python3 scripts/check-strings.py`를 실행한다. 건너뛴 테스트와 미검증 항목을 기록한다.
3. 다음 명령으로 유니버설 릴리스 빌드, Developer ID 서명, Apple 공증, 티켓 부착, ZIP 생성을 진행한다.

   ```sh
   SIGN_IDENTITY='Developer ID Application: Bitlab (X8265KB9W8)' \
   NOTARY_PROFILE=remote-sessions-bitlab \
   scripts/package.sh
   ```

4. `lipo -archs build/Explorer.app/Contents/MacOS/Explorer`, `codesign --verify --strict build/Explorer.app`, `xcrun stapler validate build/Explorer.app`, `spctl --assess --type execute --verbose build/Explorer.app`로 확인한다.
5. 버전 변경과 배포 기록을 커밋하고 푸시한다. 해당 커밋을 가리키는 `v<버전>` 태그와 GitHub Release를 만들고 `build/Explorer-<버전>.zip`을 첨부한다. 릴리스 노트에 변경 내용, 설치 방법, 미검증 항목, 최종 ZIP의 SHA-256을 쓴다.
6. 실제 업로드한 파일을 다시 내려받아 SHA-256과 앱 버전을 확인한다.
7. Homebrew cask의 버전과 SHA-256을 실제 업로드 파일 기준으로 갱신하고 푸시한다. 기존 `scripts/update-tap.sh <버전>`가 절차를 설명한다. 파일 편집에는 적용 중인 AGENTS.md 지침을 따른다.

인증 확인이 필요하면 `xcrun notarytool history --keychain-profile remote-sessions-bitlab --output-format json`을 사용한다. 프로필이 없으면 로컬 작업 기록과 키체인 설정부터 확인한다.
