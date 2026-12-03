# 想唸 · Thoughts Aloud

## 語音是入口，卡片是基本單位，關聯是核心機制，而思考的累積與演進才是長期價值。

「想唸」是 Android 與 iOS 的語音卡片 App。點「開始錄音」記下想法，點「暫停」就能直接修改即時逐字稿。點「繼續」後，新辨識的文字會接在修改過的稿子後面，也可以直接點「完成錄音」命名並儲存。儲存後可播放原音、收藏，以及透過標題、逐字稿或主題搜尋。內建四張範例卡片提供播放進度示範。

在卡片詳情右上角的「卡片操作」（⋮）選單點「封存卡片」，即可從一般清單與收藏中收起卡片。從卡片匣切到「已封存」可搜尋、開啟或播放封存卡片。從同一選單點「取消封存」便會回到原清單，並保留原本的收藏狀態。

## 首次使用語音辨識

錄音需要麥克風權限。即時逐字稿還需要系統的**裝置端語音辨識服務**，以及該服務用來聽懂指定語言的**離線語言模型**。手機即使已有辨識服務，仍可能需要下載台灣華語模型。模型由作業系統的辨識服務管理，就緒後可在裝置上離線轉錄。

### Android 手機與平板

本版的即時轉錄需要 Android 13 以上，以及能接收錄音串流的本機辨識服務。

1. 先連上網路。要錄台灣華語，請確認「想唸」顯示繁體中文。英文介面會使用美式英語辨識。
2. 點「開始錄音」，允許麥克風權限。App 會查詢系統提供的語言模型，優先使用已安裝的版本。若系統提供對應模型但尚未安裝，App 會請系統下載，通常不需要手動安裝語音套件。
3. 等畫面顯示「錄音中」再說話，文字會出現在「即時逐字稿」。若想立刻開始，可以在準備期間點「先只錄音」，完成後手動補稿或只儲存原音。下次開始新錄音時，App 會再檢查模型。

例如，已通過繁中逐字稿實測的 Redmi Pad SE 8.7 4G，系統將台灣華語模型列為 `cmn-Hant-TW`。App 會將繁中介面的 `zh-TW` 配對到這個模型，使用者不必輸入代碼。

若能錄音卻沒有逐字稿，請先確認 App 的語言，連網後再開始一段新錄音。若裝置使用 Android 12 或更舊版本，或系統沒有提供相容的辨識服務或語言模型，仍可錄音並手動填寫逐字稿。

### iPhone 與 iPad

第一次點「開始錄音」時，請允許麥克風權限。若 iOS 顯示語音辨識授權提示，也請允許。App 使用 iOS 提供的裝置端辨識，語言模型由系統管理。若曾拒絕權限，可以到系統「設定」中調整。裝置或語言缺少本機辨識支援時，仍可保留原音並手動填稿。

## 使用統計

Android 與 iOS 使用 Firebase 專案 `thoughtsaloud-1bf3b` 的 Google Analytics。使用者可在「設定 → 分享使用統計」開啟或關閉這台裝置的統計，預設關閉。開啟後，Analytics 可統計活躍使用者、工作階段、App 版本與連線的大致地區。年齡分布取決於裝置識別碼、使用者同意、Google signals 設定及報表門檻。iOS 會在啟用時詢問追蹤權限，使用者可拒絕並繼續分享基本使用統計。錄音、逐字稿、標題與 Google 帳號資料不會加入分析事件。Google 帳號登入與使用統計開關各自獨立。

## 使用行動網路

Google Drive 同步與 Gemini 預設使用 Wi-Fi。在手機上開啟「設定 → 允許使用行動網路」，這兩項功能就可透過行動網路連線。此選擇會保存在這台裝置上。若手機系統限制了「想唸」的行動數據，也需要在系統設定中允許。原音上傳仍依「上傳此裝置的原始錄音」開關決定。

## 從逐字稿建議標題

iOS 0.4.0 在完成錄音後，會用 Apple 的裝置端模型閱讀逐字稿並提出標題。點「採用」才會填入標題欄位。修改逐字稿或編輯已儲存卡片時，可以再點「用 Apple 本機模型建議標題」。長稿會依序分段濃縮，再綜合成一個標題。模型需要支援 Apple Intelligence 的 iPhone 或 iPad，並須啟用 Apple Intelligence 及下載系統模型。Foundation Models 從 iOS 26 提供，繁體中文支援從 26.1 開始。模型不可用時仍可手動命名和儲存卡片。

在 iOS 27.2 的 iPhone 17 模擬器，App 已用繁中逐字稿實際產生「取消週五上線，下週一再評估」。實體 iPhone 的模型品質與耗時仍待驗證。

Android 與 iOS 都可以在卡片匣右上角開啟「設定」→「啟用 Gemini」，打開開關，輸入自己的 Gemini API 金鑰並選擇模型。預設為 `gemini-3.5-flash-lite`。點「載入模型清單」可以更新選項，「測試連線」會用一段內建文字驗證目前輸入的金鑰與所選模型。最後點「儲存變更」。金鑰會保存在 iOS Keychain 或透過 Android Keystore 加密的本機檔案，可在設定中更換或移除。

Gemini 預設關閉。在新錄音或已儲存卡片的編輯頁點「用 Gemini 建議標題」，才會將目前的逐字稿直接交給 Google。點「採用」可將建議填入標題欄，儲存卡片後生效。Gemini 只接收逐字稿；另行啟用 Drive 原音同步才會上傳錄音。離線時仍可命名及儲存；iOS 的 Apple 本機建議可獨立使用。用量依金鑰所屬專案計算。免費服務可能使用提交的內容改善產品，並由人工審閱，含個資或機密的逐字稿請使用本機功能。[Gemini 資料使用條款](https://ai.google.dev/gemini-api/terms)

Android 的 Qwen3-0.6B 已在 Redmi Pad SE 8.7 4G 完成離線實機評估，目前保留為實驗。測量方式、原稿結尾與標題結果見 [Redmi 飛航模式測試紀錄](docs/redmi-qwen3-offline-titles.md)。

## 錄音與資料保存

- 在「卡片操作」選單點「編輯卡片」，可以修改標題與逐字稿。點「儲存變更」後，搜尋和收藏清單會顯示新內容，原始錄音可繼續播放。範例卡片也可以編輯，未修改的欄位仍會跟隨介面語言。
- 點「卡片操作」→「分享逐字稿」，可將卡片標題、空行和目前儲存的逐字稿以純文字送到其他 App。Android 可選已安裝的 Google Keep，iPhone 和 iPad 也可選 Apple「備忘錄」。接收的筆記可獨立編輯，原音與時間戳保留在想唸。只有錄音、沒有逐字稿的卡片，補上文字後即可分享。
- 在同一選單點「刪除卡片」，核對確認視窗中的卡片標題後即可刪除。刪除錄音卡會一併移除本機音檔、逐字稿與收藏。內建範例也可以刪除，重新開啟 App 後仍會保留你的選擇。
- 錄音進入背景時會暫停。返回 App 後可手動繼續。已儲存的音檔、文字與收藏可在離線或重新啟動後使用。
- 每段錄音由建立它的裝置產生 UUID。本機卡片匣、語音辨識與搜尋可在未登入時使用。

## 錄音時間戳與自動裁切

儲存新錄音時，App 在裝置上找出語音的起訖，頭尾各保留 0.5 秒。原本的空白不足 0.5 秒時保留到檔案邊界。中間停頓會完整保留，時間戳以儲存後的錄音起點計算。在卡片逐字稿下展開「原始語音時間戳」即可查看。手動修訂逐字稿後仍可對照原始辨識結果。

iOS 可提供詞或片段的起訖，支援詞級時間的 Android 辨識器可提供起點。裝置僅回傳完整辨識文字時，App 以可聽聲音的首尾標記整段文字，顯示為「整段語音時間（估計）」。自 0.6.2 起，若 Android 提供的整句起點落在安靜處，App 會比對附近的聲音，略過遠在句子之前的孤立短聲，並將推估的開口位置標示為估計值。若 Android 把第一個詞標為第 0 秒，音訊和後續詞的位置也可用來校正該詞，畫面會以「≈」標示。其餘時間戳依實際剪掉的長度前移。辨識未完成或無法確認邊界時保留完整音檔。既有卡片可照常開啟，新錄音的時間戳會隨卡片同步。

## Google 帳號與 Drive 同步

1. 開啟「設定 → Google 帳號與 Drive 同步 → 使用 Google 登入」。完成登入後，可在 [Firebase Authentication 使用者](https://console.firebase.google.com/project/thoughtsaloud-1bf3b/authentication/users) 查看帳號與最近登入時間。使用者可以只登入，或點「啟用 Drive 同步」授權讀寫想唸專用的 Drive 隱藏資料夾。既有 Drive 帳號升級後可繼續同步，主動按「使用 Google 登入」後才會建立 Firebase 登入紀錄。
2. 核對帳號、本機與雲端卡片數。勾選「合併本機卡片」會複製本機原件到該帳號；留白則直接開啟雲端卡片匣。預設同步文字與收藏，原音需另行勾選。確認後點「開始同步」。
3. 在另一台裝置連結同一個 Google 帳號。已上傳的原音會在第一次播放時下載並核對完整性。設定頁可查看待傳數量或點「立即同步」。登出會切回原本的本機卡片匣，該帳號未完成的工作留待下次連結。

刪除帳號卡片會同步到其他裝置。兩台離線修改同一段文字時，開啟卡片選擇要保留的版本。Drive 使用 Google 管理的加密金鑰。Google Cloud 專案、登入、同步格式與驗收案例見[設計與設定文件](docs/google-drive-sync-design.md)。

## 語言

從卡片匣開啟「設定 → 介面語言」，可選「跟隨系統」（預設）、「繁體中文」或「English」。選擇後立即生效，重新開啟 App 也會保留這台裝置的選擇。若已在 Android 或 iOS 系統設定中為「想唸」指定語言，「跟隨系統」會採用該設定。系統偏好的語言都無法匹配時會顯示英文。

範例卡片會隨介面切換，自己儲存的標題與逐字稿保留原文。新錄音也會依介面語言選用台灣華語或美式英語辨識。

Flutter 翻譯檔位於 `lib/l10n/app_en.arb` 與 `lib/l10n/app_zh.arb`。更新文案後可執行 `flutter gen-l10n` 重新產生 Dart 資源。

## 本機開發

建立時使用 Flutter 3.50.0 stable 與 Dart 3.14.0。從專案根目錄執行以下指令，使用 Flutter 可辨識的手機或模擬器。iOS 建置需要 macOS 與 Xcode。

```sh
flutter pub get
flutter analyze
flutter test
flutter run
```

### iPhone 模擬器專用：台灣華語即時逐字稿

以下是 iPhone 17 模擬器（iOS 27.2，24B8117）的開發測試做法。實體 iPhone、iPad 請依上方的首次使用說明授權，由 iOS 管理語音模型。

這次模擬器已下載台灣華語模型，但辨識器讀取的 `AssetData` 目錄只有 `Restore`，找不到 `mini.json`，錄音時回報 `kLSRErrorDomain 300`。展開原始映像後，辨識器雖然讀得到設定，卻只能找到為 iPhone 晶片編譯的 `H18.bundle`，語音服務隨即中止。測試時改用 Apple 較早發布的完整 `zh-TW` 離線模型（EmbeddedSpeech，build `9M5258`）。

1. 建立專用測試模擬器，將 App 語言設為繁體中文。若是全新模擬器，可在該模擬器內的 Swift 測試工具呼叫 `try await prepareTaiwanMandarin()`，等系統下載台灣華語資產。

   ```swift
   import Speech

   func prepareTaiwanMandarin() async throws {
       let transcriber = DictationTranscriber(
           locale: Locale(identifier: "zh_TW"), preset: .progressiveLongDictation)
       if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
           try await request.downloadAndInstall()
       }
   }
   ```

2. 用 `xcrun simctl list devices` 確認該模擬器的 UDID。於 `~/Library/Developer/CoreSimulator/Devices/<UDID>/data/private/var/MobileAsset/AssetsV2/com_apple_MobileAsset_UAF_Siri_Understanding/purpose_auto/` 下，找出 `Info.plist` 的 `CFBundleName` 為 `com.apple.siri.asr.assistant.zh_TW` 的 `.asset` 目錄。
3. 下載 Apple 目錄中 `Language=zh-TW`、`Build=9M5258` 的 ZIP。以 `shasum -a 256` 核對下載檔，這次實測的 SHA-256 為 `c429fe0959953cccc85f082207e8cc83fce22b97200b4c2b39984ced651dd4c0`。[Apple 模型目錄](https://mesu.apple.com/assets/com_apple_MobileAsset_EmbeddedSpeech/com_apple_MobileAsset_EmbeddedSpeech.xml) · [Apple 模型下載](https://updates.cdn-apple.com/2021/mobileassets/001-83640/F6750AFC-60FA-4929-92ED-90BE91BD3EE1/com_apple_MobileAsset_EmbeddedSpeech/c76ec47d61a36d7ac2e383a4d321d425f8396132.zip)
4. 用 `xcrun simctl shutdown <UDID>` 關閉該模擬器。在步驟 2 找到的 `.asset/AssetData/` 內保留原始 `Restore/`，將其餘既有模型檔移到模擬器外備份。解壓 ZIP，將 `AssetData/cmn-TWN-OfflineIOS-7.0.0.0-20201207-9d9965f45/` **裡面的全部內容**複製進目標 `AssetData/`。完成後，`mini.json`、`AM-RFDNN/` 和 `Restore/` 應位於同一層。
5. 用 `xcrun simctl boot <UDID>` 重新啟動，開啟「想唸」並允許麥克風與語音辨識。開始錄音，在按「完成錄音」前確認「即時逐字稿」隨語音更新，再儲存卡片核對文字。重置模擬器或系統更新模型後，可能需要重新套用。

**重測結果**（2026-11-27，App 提交 `88876b8`）

測試將兩段台灣華語合成音訊輸入模擬器的錄音回呼，由 App 的 `SFSpeechRecognizer` 即時辨識。「首次顯示文字」取自錄音尚在進行時的畫面，時間為當時的累積錄音長度。音訊循環播放，因此卡片末尾含有重複片段。

| 測試語音 | 首次顯示文字 | 儲存後核對 |
| --- | --- | --- |
| 今天是星期五，我想喝一杯咖啡。請幫我記錄這段語音。 | 1.5 秒，顯示「今天是」 | 卡片保留逐字稿，「記錄」誤辨為「進入」。 |
| 明天下午三點，我要搭火車去台北，記得帶藍色的雨傘。 | 2.0 秒，顯示「明天」 | 卡片保留完整句子。 |

2026-11-27 在已套用上述模型的 iPhone 17 模擬器（iOS 27.2）手動實測「想唸」，確認錄音正常，繁中即時逐字稿也會在說話時持續更新。

## 套件清單

[Pub 套件 SBOM](sbom/pub.cdx.json) 與 [Android Gradle 元件 SBOM](sbom/android.cdx.json) 採用 CycloneDX 格式，Pub 元件依鎖檔產生，直接、開發與間接相依關係依 `dart pub deps --json` 核對。Android 清單涵蓋應用與測試組態的 Gradle 解析結果。iOS 原生登入與 Firebase 套件依 SwiftPM 鎖檔產生 [Swift 套件 SBOM](sbom/swift.cdx.json)。
