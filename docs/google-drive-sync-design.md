# 想唸的 Google Drive 個人同步設計

**0.5.0 測試版。** 預設使用本機卡片匣，由使用者自行開啟同步，並另外選擇是否上傳錄音。Android 與 iOS 直接存取同一位使用者的 Drive。Google Cloud 專案 `thoughtaloud` 已啟用 Drive API，OAuth 採 External／Testing，已建立 Android、iOS 與 Web 用戶端。Redmi Pad SE 8.7 4G 從 0.4.0 升級後已用測試帳號完成授權及首次同步，待傳變更與原音數量均歸零。iPhone 模擬器已開啟 Google 登入流程。第二台實機下載、播放及雙向同步仍待驗收。[專案 OAuth 設定](https://console.cloud.google.com/auth/overview?project=thoughtaloud)

## 1. 使用者第一次要做什麼

1. **準備想用的 Google 帳號。** 現有的個人 Google 帳號即可。沒有帳號可以用現有電子郵件地址申請 Google 帳號。使用者不必建立 Google Cloud 專案、申請 API key、安裝 Drive App 或手動建資料夾。[建立 Google 帳號](https://support.google.com/accounts/answer/27441?hl=zh-Hant) · [Drive 的 App 專用資料夾](https://developers.google.com/workspace/drive/api/guides/appdata)
2. **在第一台裝置開啟「設定 → Google Drive 同步 → 連結 Google 帳號」。** 顯示 Google 提供的帳號選擇與登入畫面，密碼與雙重驗證交由 Google 處理。選定帳號後，App 會向 Google 要求讀寫「想唸」專用資料夾的權限。授權成功後，App 會顯示帳號的電子郵件，供使用者確認同步對象。已授權時 Google 可能略過同意畫面。取消登入或拒絕授權都可繼續本機錄音。[Google 跨裝置授權](https://developers.google.com/identity/protocols/oauth2/cross-client-identity)
3. **確認哪批資料要進入這個帳號。** 授權後先讀取雲端清單，只顯示摘要，例如「此裝置 12 張錄音卡，雲端 4 張」。使用者可選「合併本機卡片」或「只開啟雲端卡片匣」。後者保留原本的本機卡片匣，可切回查看。按「開始同步」前不寫入 Drive；失去網路時保留原狀，待能讀取雲端摘要再確認。
4. **選擇這台裝置的原音是否也要上傳。** 預設同步標題、逐字稿、收藏、範例卡修改與刪除。勾選「也上傳此裝置的錄音」才排入原音上傳，確認畫面顯示檔案數與估計用量。之後開啟此選項會補傳帳號卡片匣中仍只有本機原音的卡片；關閉只會停止後續上傳，先前成功上傳的錄音仍可在其他裝置播放。
5. **在第二台裝置選同一個 Google 帳號。** 空白的新裝置直接開啟雲端卡片匣即可。先下載文字與收藏，點播放時才下載原音並快取，下載完成後可離線播放。若原裝置只同步文字，卡片標示「原音僅在錄音裝置」。Android 與 iPhone 的系統帳號可不同，兩邊在想唸選同一個 Google 帳號即可。

例如在平板錄完「週一會議」並勾選上傳原音，等平板顯示「已同步」，iPhone 開啟想唸就能收到逐字稿並下載錄音。若打算清除或淘汰舊機，先在新機播放一次，可確認錄音真的可用。

## 2. 開發者如何設定 Google Cloud

以下由 App 維護者設定一次。同一個發行環境的 Android、iOS 與下列 Web 用戶端，都放進**同一個 Google Cloud 專案**。讓兩個平台代表同一款 App，是跨平台讀到同一份 App 專用資料的前提。測試時用兩台裝置實際互讀檔案驗證。[Google 跨用戶端身分](https://developers.google.com/identity/protocols/oauth2/cross-client-identity)

可從主控台直接開啟以下設定頁。先核對頁首選取的專案，再建立用戶端。[Google Drive API](https://console.cloud.google.com/apis/library/drive.googleapis.com) · [Google Auth Platform](https://console.cloud.google.com/auth/overview) · [OAuth 用戶端清單](https://console.cloud.google.com/auth/clients)

| 順序 | 設定位置 | 填寫內容或操作 |
| --- | --- | --- |
| 1 | Google Cloud Console → 專案選擇器 | 建立或選取想唸使用的專案，記下 Project ID。在「APIs & Services → Library」搜尋 **Google Drive API**，按 **Enable**。[啟用 API](https://developers.google.com/workspace/guides/enable-apis) |
| 2 | Google Auth Platform → Branding | 首次點 **Get started**。填 App 名稱、支援信箱與開發者聯絡信箱。對外發行前補齊正式首頁、隱私權政策與主控台要求的品牌資料。[設定同意畫面](https://developers.google.com/workspace/guides/configure-oauth-consent) |
| 3 | Audience、Data Access | 一般個人 Google 帳號使用 **External**。開發期設為 **Testing**，在 **Test users** 加入測試帳號。Drive 只宣告 `https://www.googleapis.com/auth/drive.appdata`；登入的基本身分權限由登入 SDK 使用。這是 Google 列為非敏感的 Drive scope。[Drive 權限](https://developers.google.com/workspace/drive/api/guides/api-specific-auth) |
| 4 | Clients → Create client → Android | Package name 填 **`io.github.simonchung.thoughts_aloud`**，填入實際安裝版本的簽署憑證 SHA-1。於專案的 `android/` 執行 `./gradlew :app:signingReport` 核對本機變體。目前 release 配置沿用 debug 簽章；正式版另登記正式憑證。Google Play 分發時取 Play Console 的 **App signing key certificate** SHA-1。不同簽章分別建立 Android 用戶端。[Android 憑證說明](https://developers.google.com/android/guides/client-auth) |
| 5 | Clients → Create client → iOS | Bundle ID 填 **`io.github.simonchung.thoughtsAloud`**，大小寫照填。將 iOS Client ID 設為 Runner 的 `GIDClientID`，並將該 ID 的反向值加入 `CFBundleURLTypes → CFBundleURLSchemes`，讓 Google 登入後回到想唸。[Google iOS 設定](https://developers.google.com/identity/sign-in/ios/start-integrating) |
| 6 | Clients → Create client → Web application | 本案擬採 Flutter 官方 `google_sign_in`，以程式在 Android 初始化，將此 **Web Client ID** 傳給 `serverClientId`。這是 Android 外掛的設定；此設計可直接使用 Drive API，無須架網站或登入後端。App 只帶公開的 Client ID，絕不封裝 Web client secret。[Flutter Android 設定](https://pub.dev/packages/google_sign_in_android) |
| 7 | Audience → 發布 | 先以測試名單完成 Android 與 iOS 雙機驗收，再依 Console 提示發布到 Production 與完成適用的品牌驗證。External／Testing 申請 Drive 權限時，測試使用者的授權七天後到期，測試畫面要能重新授權。[Google 測試與發布狀態](https://support.google.com/cloud/answer/15549945) |

**Firebase 登入與 Drive 授權。** Firebase 專案為 `thoughtsaloud-1bf3b`。在 Authentication 的 Google 提供者設定中，將原 Drive 專案的 Web Client ID（Android 登入的 audience）及 iOS Client ID 加入外部用戶端許可清單。使用者主動登入時，App 使用 Google ID token 向 Firebase 驗證身分。Firebase 工作階段由 SDK 保存。連結 Drive 時會核對該使用者的 Google 提供者 ID；舊版已連結的 Drive 帳號繼續使用原同步流程。

**Drive 授權。** 啟動時讓 SDK 嘗試恢復先前的工作階段。連結帳號後先用該帳號的 `authorizationForScopes` 查權限，需要互動時才由使用者點按觸發 `authorizeScopes`。呼叫 Drive 時使用該帳號授權的 OAuth **access token**。Google 的穩定帳號 ID（`sub`）用來隔離本機卡片匣、同步游標與待傳資料；電子郵件僅供選擇帳號時辨認。權杖交給平台 SDK 管理，App 日誌只記操作結果及錯誤類型。[Flutter 登入與授權](https://pub.dev/packages/google_sign_in) · [Google 帳號識別碼](https://developers.google.com/identity/openid-connect/openid-connect)

## 3. 資料存在哪裡

資料流為「本機卡片匣 ⇄ 使用者 Google Drive 的 `appDataFolder` ⇄ 其他已授權裝置」。所有已連結同一帳號的裝置均可建立、編輯與刪除卡片。這個資料夾由 Drive 在首次寫入時建立，只能透過該 App 存取，Drive 的一般檔案列表不會顯示。檔案占用使用者自己的容量；本機錄音、閱讀、搜尋與收藏可離線使用。[Drive 專用空間](https://developers.google.com/workspace/drive/api/guides/appdata)

| 內容 | 第一版的處理 |
| --- | --- |
| 自製卡片 | 沿用原卡片 UUID 與建立時間，新增來源安裝 UUID。傳送標題、逐字稿、時長及收藏狀態；顯示日期只供排序。同名錄音各自保留。 |
| 內建範例卡 | 用固定範例代號對應兩端的同一張卡，只傳使用者修改過的欄位、收藏與刪除狀態。未修改的文字繼續使用各裝置的介面語言。 |
| 原始錄音 | 以 UUID 為檔名存原始位元組，記錄格式、長度、SHA-256 與 Drive 檔案 ID。原檔上傳並驗證完成後才發布「原音可下載」。接收端先下載至暫存檔，核對長度及 SHA-256 後才標示可播放。保留原始 WAV／CAF，必要時在裝置上轉成可播放的快取。 |
| 裝置私有資料 | 草稿、Gemini API 金鑰、登入權杖、下載快取與本機檔案路徑都留在本機。同步開關與 Gemini 建議標題各自取得同意。新增的儲存目錄沿用現有的系統備份排除設定。 |

**隱私邊界。** 在此方案中，卡片沒有經過想唸的後端，其他使用者也不能瀏覽。第一版提案使用 Drive 的傳輸及伺服器儲存加密，Google 管理加密金鑰。若產品要承諾「只有自己的裝置能解密」，須另行設計裝置端加密、新機取回金鑰及遺失復原；發布說明應準確描述實際採用的保護。[Google 加密說明](https://support.google.com/drive/answer/10519333)

## 4. 同步如何進行

**本機先保存。** 在現有 `CardStore` 邊界內引入本機 SQLite，管理卡片、版本、待傳操作與接收進度。音檔仍放 App 私有目錄。卡片修改與待傳操作在同一筆交易提交；原音先寫到暫存檔，完整後原子移入，再提交索引。啟動時補處理中斷的匯入與孤立暫存檔。資料表主鍵使用 UUID，以資料庫唯一約束防止重複套用同一操作。綁定帳號的工作以交易領取，重試即使與前一個工作重疊也須安全。

**首次匯入。** 版本化遷移讀取現有卡片資料夾、`card.json`、音檔、收藏、範例修改與刪除標記，保留原錄音卡 UUID 及關聯。先核對筆數、音檔與可讀性，再切換本機資料來源。舊資料通常沒有可證明的原始裝置，記錄本次匯入裝置，原始來源標為未知。舊版已清除的自製錄音卡沒有歷史刪除紀錄，無法補推過去的刪除；此限制從啟用新版同步後才消除。

**Drive 上傳。** 每次修改寫成獨立的小檔，內含格式版本、操作 UUID、來源裝置、卡片識別碼、依據的前一版本及本次修改欄位。每項操作和音檔各用 `files.generateIds(space=appDataFolder)` 取得 Drive 檔案 ID，先存在本機待傳交易，再用原 ID 呼叫 `files.create`。伺服器已收件但回應遺失時可用同一 ID 重試；遇到 409 須讀回驗證操作或檔案內容一致才算成功。大型音檔用可續傳上傳，中斷後續傳或以原 ID 重開。先同步卡片文字，原音另顯示上傳進度。[Drive 預配檔案 ID](https://developers.google.com/workspace/drive/api/reference/rest/v3/files/generateIds) · [上傳、續傳與安全重試](https://developers.google.com/workspace/drive/api/guides/manage-uploads)

**拉取與觸發。** 首次先取得 `changes.getStartPageToken`，再分頁執行 `files.list(spaces=appDataFolder)`，最後從剛取得的游標用 `changes.list(spaces=appDataFolder)` 補抓掃描期間的變更。往後於啟動、回前景、恢復網路、儲存卡片後及按「立即同步」時執行。目標是 App 在前景且網路正常時，數十秒內開始處理文字變更；原音耗時隨大小及網速而變。兩台 App 均在背景時，下一次回前景補齊。[Drive 增量同步](https://developers.google.com/workspace/drive/api/guides/manage-changes) · [限定變更查詢範圍](https://developers.google.com/workspace/drive/api/reference/rest/v3/changes/list)

每頁逐筆將操作與前置版本寫入 SQLite 交易，整頁寫入成功才保存下一頁位置。缺少前一版本時，保留操作並重新掃描補抓。所有已知相依都已套用且沒有待傳資料時，才顯示「已同步」。中途關閉可從已持久化的頁面重試；需重建游標時重新掃描並按操作 UUID 去重。收到尚未支援的格式版本時暫停同步、提示更新並保存本機工作。格式版本、SQLite 遷移與舊版共存案例納入版本管理。

每台裝置保留各欄位已知的版本。使用者解決衝突時，將已檢視的所有版本列為前置版本；過程中另一台又有新修改，就再次提示。刪除記錄可獨立套用，優先終止該卡片的待傳及待套用工作。即使歷史文字已清除，換機重建仍可判定這張卡已刪除。兩台裝置同時首次匯入同一張既有卡時，以卡片 UUID 合併，相同內容只顯示一份，相異內容保留供核對。

封存與取消封存使用格式版本 2 的 `archived` 布林欄位，沿用既有的交易、待傳佇列與逐欄版本規則。舊卡預設未封存。若兩台裝置同時對同一卡片送出相反的封存狀態，合併時會保留封存，使用者之後可再取消。刪除仍優先。只有含封存欄位的操作使用版本 2，舊版 App 收到這類操作時會提示更新，升級後可從原游標繼續同步。

### 同時編輯與刪除

| 發生的事 | 兩台裝置最後看到的結果 |
| --- | --- |
| 平板改逐字稿，手機加收藏 | 比對操作引用的前一版本，按欄位合併，保留兩項修改。手機時鐘快慢不影響結果。 |
| 兩台離線改了同一段逐字稿 | 兩份文字都留下，卡片顯示「有兩個版本」。使用者可挑選或合併；解決操作引用兩個版本，另一台也會同步到該結果。並行收藏變更若同值則合併，若相反則採「保留收藏」。 |
| 手機刪除卡片，平板仍有舊編輯 | 新版的刪除會保存不含正文的刪除記錄，這個卡片 UUID 以刪除為最終狀態。平板上尚未發布的文字可由本人另存成新卡。舊編輯或重複傳送都不能讓原卡重新出現。 |
| 刪除傳到 Drive | 先確認刪除記錄已發布，再永久清除該卡在專用資料夾中的錄音與含正文的歷史操作。重試未完成的清理；發現晚到的舊上傳也清除。第一版持續保留最小刪除記錄；其他裝置連線後才會清除各自快取。專用資料夾不支援移到 Drive 垃圾桶。[Drive 限制](https://developers.google.com/workspace/drive/api/guides/appdata) |

## 5. 換帳號與異常時，畫面怎麼說

| 情境 | 使用者看見／可執行的動作 |
| --- | --- |
| 斷線、暫時限流或服務異常 | 顯示「已儲存在此裝置，待同步」與待傳數。恢復連線後以退避間隔重試。區分「文字已同步」和「錄音待上傳」。 |
| 空間已滿 | 顯示是哪個 Google 帳號空間不足，保留未上傳的原音與本機文字，暫停受影響的上傳。釋出空間後可按「立即同步」。 |
| 登入過期或使用者撤銷 Drive 權限 | 先透過 SDK 更新授權。確實需要本人互動時才顯示「重新連結原帳號」，保留待傳佇列與離線資料。[Drive 錯誤處理](https://developers.google.com/workspace/drive/api/guides/handle-errors) |
| 登出、改用帳號 B | 顯示 A 尚未上傳的筆數，再停止 A 的工作並隔離其卡片匣。只有重新連回 A 才能查看或繼續上傳 A 的資料；B 只開啟自己的卡片匣。登出不會刪除 Drive 檔案。進行中的網路回呼須核對原帳號與工作階段，防止切換後寫進 B。 |
| 使用者從 Drive 清除了 App 資料 | 已連結裝置若發現先前確認上傳的整批資料消失，停止自動回填並提示。「重新從本機上傳」須由使用者確認，避免其他裝置把已清除的資料靜默傳回。 |

## 6. 第一版驗收

以一台實體 Android 平板、一支實體 iPhone，以及 A、B 兩個 Google 測試帳號驗收。使用測試錄音即可。

1. 舊版升級後離線開啟。核對錄音、逐字稿、收藏、範例卡修改與刪除，重啟後仍可播放。取消登入、拒絕授權均保有這些資料。
2. 兩端用 A 連結。Android 新增一張卡，iPhone 看得到且可離線播放下載完成的 WAV；反向驗證既有 iOS CAF 在 Android 的播放、時長與進度。文字模式則確認 Drive 中沒有原音檔。
3. 在兩邊同時編輯不同欄位、同一段文字，以及一端刪除另一端仍離線編輯。交換連線順序並調整裝置時鐘，核對最終內容、衝突提示與刪除結果一致。
4. 模擬伺服器已收件但回應遺失、音檔傳到一半、相依亂序、磁碟或 Drive 空間不足。重啟與重試後，兩邊各只有一張卡，原音指紋相同，未完成者有明確狀態。
5. A 有待傳錄音時切到 B，確認 B 看不到 A 的卡片，Drive 也沒有收到 A 的檔案；切回 A 可恢復。再測撤銷權限、測試授權到期、清除 Drive App 資料及兩台裝置同時首次連結。

本機卡片匣沿用舊檔案格式；選擇合併時將錄音與既有資料複製到該帳號的 SQLite 卡片匣。本機原件保留，登出即可切回。本版每個帳號在該裝置可匯入原有本機卡片匣一次。文字衝突可逐欄挑選版本，再於編輯器整理；遠端刪除遇到尚未傳送的本機文字時，可在同步設定另存成新卡。自動化測試使用兩個獨立 SQLite 卡片匣與模擬 Drive 驗證合併、重試與刪除。另外用本機 HTTP 伺服器模擬錄音上傳中斷，核對重試沿用上傳工作階段、從伺服器確認的位置續傳，以及完成後的檔案指紋。實機 Google 授權與雙向傳輸需使用測試名單內的帳號。[本機儲存](../lib/card_store.dart) · [同步實作](../lib/sync/drive_sync.dart) · [同步測試](../test/drive_sync_test.dart) · [錄音續傳測試](../test/drive_upload_test.dart)
