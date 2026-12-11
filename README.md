# X4 面磁磚分割系統

在 SketchUp 選取要貼磚的面，指定放樣點和方向，依模數產生 3D 磁磚。可單獨鋪牆、樑底或地板，也可一起選地板與相鄰牆面延續磚縫。

## 安裝

1. 下載本批正式版的 `.rbz`。[面磁磚分割 v1.13.1](https://github.com/lynchcheng-Assistant01/studiox4-face-tiles/releases/tag/v1.13.1)
2. 在 SketchUp 開啟「擴充功能管理員」，按「安裝擴充功能」並選取 `.rbz`。
3. 儲存模型並重新開啟 SketchUp。從 **擴充功能 → StudioX4 → X4面磁磚分割系統** 或工具列的 **面磁磚分割** 開啟外掛。

v1.10.0 改進矩形大面排磚、放樣吸附和尺寸檢查。第二點與基準點重合或方向垂直時，可保留第一點重選。完成視窗列出整磚、裁磚和扣除磚縫的放樣淨面積，結果群組會保留這三項數據。淨面積依放樣平面計算，未含備料損耗。

v1.10.1 修正水平面對心錯縫，讓放樣點位於基準磚中心，從相鄰列開始錯縫。切換為天花時，磚縫保留同一平面位置，磚與打底朝下生成。尺寸無效或在尺寸調整提示按「取消」時，可返回剛才的輸入修改。要結束操作，可在尺寸輸入視窗取消。

目前提供的 `.rbz` 為未簽章版。SketchUp 設為「只載入已識別擴充功能」時，需要簽章版本。[SketchUp 載入政策](https://help.sketchup.com/en/extensions-loading-policy)

v1.10.1 另通過 Windows 模擬驗收，包括中文路徑安裝與升級、兩層樓板 128 片、Enter 雙重回呼防重入，以及右鍵與 Esc 取消。詳見[複雜場景與平台覆蓋](https://github.com/lynchcheng-Assistant01/studiox4-sketchup-tools/tree/qa-windows-simulation-2026-12-01/docs/windows-simulation)。

## 在 SketchUp 裡安裝與更新

從 **擴充功能 → StudioX4 → 主控台 Console** 可看到十款外掛，X4 Renderer 排第一。按 **檢查更新** 取得正式版號，再逐款選擇 **安裝** 或 **立即更新**。也可以勾選要安裝的工具，或點 **全選未安裝** 批次安裝。看到「已安裝，待重開」後，儲存模型、關閉並重新開啟 SketchUp。

第一次使用 X4 時，從本批正式發行任選一個 RBZ，用擴充功能管理員安裝並重開 SketchUp，就能從目錄補裝面磁磚或其他工具。[面磁磚分割 v1.13.1](https://github.com/lynchcheng-Assistant01/studiox4-face-tiles/releases/tag/v1.13.1) · [建模外掛組 v2026.12.10](https://github.com/lynchcheng-Assistant01/studiox4-sketchup-tools/releases/tag/v2026.12.10) · [X4 Renderer v3.16](https://github.com/lynchcheng-Assistant01/studiox4-render-downloads/releases/tag/v3.16)

面磁磚 1.13.0 已在 macOS SketchUp 2027.0.300 實測水平、垂直牆磚和地坪對縫。[十款清單與驗證範圍](https://github.com/lynchcheng-Assistant01/studiox4-sketchup-tools/blob/v2026.12.9/docs/unified-catalog.md)

## 使用

1. 在同一個編輯層級選取要貼磚的面。若牆或樑是群組，先進入群組，再選取要施工的面。
2. 輸入磁磚模數、勾縫寬、磁磚厚與打底厚。裸數以 cm 計，也可輸入 `600 mm` 或 `0.6 m`。60 cm 模數搭配 0.3 cm 勾縫時，整磚為 59.7 cm。重開後沿用已確認的尺寸與排列。
3. **單獨貼牆**時，從要貼磚的一側，在牆上點希望磚縫交會或磚心所在的位置，再沿牆面點第二點。可沿水平線或鉛直線取向，也可按 Enter 自動取向。矩形磚的長邊由「牆磚方向」選擇橫放或直放。
4. **貼樑底**時，從下方直接點選樑底作為起點。「水平面用途」選「自動」時，打底和磚會朝下生成。要一起貼樑側，可在同一編輯層級選取相連的側面與底面；需要指定所有水平面朝下時，選「天花」。
5. **地板與牆面一起鋪**時，牆磚沿完成地坪起排，從收邊後看得見的地磚接縫決定相位。模數相合時可延續整列。房間按 Enter 會取所選水平面的最長外邊。第一點點錯可按右鍵選「重選放樣基準點」。
6. 準備期間按 Esc 可取消。完成後整批可用一次「復原」撤銷。

快速測試可在新文件畫一個 2.4 × 1.8 公尺的矩形。用 60 × 60 cm 模數、0.3 cm 勾縫，從矩形角點沿長邊放樣，應生成 12 片。

工作量較大的選取會提示分批。退出編輯群組或來源幾何改變時，請重新選面與放樣。單獨貼天花時，可在「水平面用途」選擇「天花」。

## 版本與回報

[歷史版本對照](VERSIONS.md)列出發行標籤與安裝包。同版號的兩份 v1.7.0 安裝包各有自己的標籤。回報問題時請附上 SketchUp 完整版本、作業系統、外掛版本和重現步驟。若需要附圖檔，請使用可公開的合成模型。

## 使用授權

StudioX4 依[非商業使用條款](LICENSE.txt)提供免費下載、安裝與非商業使用。修改、再散布或商業使用須取得 StudioX4 書面授權。歡迎分享官方下載頁面。[StudioX4 乘四建築師事務所](https://www.studiox4.com)
