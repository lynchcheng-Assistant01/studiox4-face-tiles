# X4 面磁磚分割系統

選取 SketchUp 的地板與牆面，指定放樣點和方向，依模數產生 3D 磁磚。支援齊縫、錯縫及凸角收邊。

## 安裝

1. 下載本批正式版的 `.rbz`。[面磁磚分割 v1.12.4](https://github.com/lynchcheng-Assistant01/studiox4-face-tiles/releases/tag/v1.12.4)
2. 在 SketchUp 開啟「擴充功能管理員」，按「安裝擴充功能」並選取 `.rbz`。
3. 儲存模型並重新開啟 SketchUp。在「擴充功能 → StudioX4 → Plugins」或工具列的 **面磁磚分割** 開啟外掛。

v1.10.0 改進矩形大面排磚、放樣吸附和尺寸檢查。第二點與基準點重合或方向垂直時，可保留第一點重選。完成視窗列出整磚、裁磚和扣除磚縫的放樣淨面積，結果群組會保留這三項數據。淨面積依放樣平面計算，未含備料損耗。

v1.10.1 修正水平面對心錯縫，讓放樣點位於基準磚中心，從相鄰列開始錯縫。切換為天花時，磚縫保留同一平面位置，磚與打底朝下生成。尺寸無效或在尺寸調整提示按「取消」時，可返回剛才的輸入修改。要結束操作，可在尺寸輸入視窗取消。

目前提供的 `.rbz` 為未簽章版。SketchUp 設為「只載入已識別擴充功能」時，需要簽章版本。[SketchUp 載入政策](https://help.sketchup.com/en/extensions-loading-policy)

v1.10.1 另通過 Windows 模擬驗收，包括中文路徑安裝與升級、兩層樓板 128 片、Enter 雙重回呼防重入，以及右鍵與 Esc 取消。詳見[複雜場景與平台覆蓋](https://github.com/lynchcheng-Assistant01/studiox4-sketchup-tools/tree/qa-windows-simulation-2026-12-01/docs/windows-simulation)。

## 在 SketchUp 裡安裝與更新

v1.12.4 的 **擴充功能 → StudioX4 → Plugins** 和 **StudioX4 外掛目錄** 工具列圖示會開啟十款共用目錄，X4 Renderer 排第一。按 **檢查更新** 取得正式版號，再逐款選擇 **安裝** 或 **立即更新**。看到「已安裝，待重開」後，儲存模型、關閉並重新開啟 SketchUp。

第一次使用 X4 時，從本批正式發行任選一個 RBZ，用擴充功能管理員安裝並重開 SketchUp，就能從目錄補裝面磁磚或其他工具。[面磁磚分割 v1.12.4](https://github.com/lynchcheng-Assistant01/studiox4-face-tiles/releases/tag/v1.12.4) · [建模外掛組 v2026.12.4](https://github.com/lynchcheng-Assistant01/studiox4-sketchup-tools/releases/tag/v2026.12.4) · [X4 Renderer v3.13](https://github.com/lynchcheng-Assistant01/studiox4-render-downloads/releases/tag/v3.13)

本批功能在 macOS SketchUp 2027.0.300 完成整合安裝、重開載入、工具列及模型回歸驗證。封裝 Ruby 程式以 SketchUp 2027 的 Ruby 及 Wine 中的 Windows x64 Ruby 核對語法。Windows 桌面操作待實機驗證。[十款清單與驗證範圍](https://github.com/lynchcheng-Assistant01/studiox4-sketchup-tools/blob/v2026.12.4/docs/unified-catalog.md)

## 使用

1. 在同一個編輯層級選取地板及牆面。
2. 開啟外掛並輸入磁磚模數、勾縫寬、磁磚厚與打底厚。數值預設以毫米計，也可輸入 `60cm` 或 `0.6m`。以 600 mm 模數和 3 mm 勾縫為例，整磚是 597 mm。同一台電腦重開 SketchUp 後，尺寸與排列會沿用上次確認的設定。
3. 點一下設定放樣點，再點第二點決定磚縫方向。可改按 Enter 或從右鍵選單採用地板最長邊。第一點點錯時，從同一選單選「重選放樣基準點」。
4. 準備期間按 Esc 可取消。完成後整批可用一次「復原」撤銷。

快速測試可在新文件畫一個 2.4 × 1.8 公尺的矩形。用 600 × 600 mm 模數、3 mm 勾縫，從矩形角點沿長邊放樣，應生成 12 片。

工作量較大的選取會提示分批。退出編輯群組或來源幾何改變時，請重新選面與放樣。單獨貼天花時，可在「水平面鋪貼方向」選擇「天花」。

## 版本與回報

[歷史版本對照](VERSIONS.md)列出發行標籤與安裝包。同版號的兩份 v1.7.0 安裝包各有自己的標籤。回報問題時請附上 SketchUp 完整版本、作業系統、外掛版本和重現步驟。若需要附圖檔，請使用可公開的合成模型。

## 使用授權

StudioX4 依[非商業使用條款](LICENSE.txt)提供免費下載、安裝與非商業使用。修改、再散布或商業使用須取得 StudioX4 書面授權。歡迎分享官方下載頁面。[StudioX4 乘四建築師事務所](https://www.studiox4.com)
