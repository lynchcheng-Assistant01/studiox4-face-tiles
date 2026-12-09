# ============================================================================
#  StudioX4 面磁磚分割 (StudioX4 Face Tiles) — loader
#  © 2026 StudioX4 乘四建築師事務所 — https://www.studiox4.com
#  作者：程禮譽 Lynch Cheng / StudioX4
#  本外掛與其產生的幾何均帶有 StudioX4 數位戳印（屬性字典 "StudioX4"）。
#  免費供非商業使用。修改、再散布和商業使用須另行授權。詳見 LICENSE.txt。
# ============================================================================
#
# 選取房間的多個面（地板＋牆面）→ 指定放樣點 → 依模數貼 3D 磁磚，地磚牆磚對縫。
# 取代 2026-08-06 退役的「磁磚分割產生器」。純本機、離線。
require 'sketchup.rb'
require 'extensions.rb'
# ⚠ Extension Warehouse 技術要求：**root .rb 只能註冊外掛，不可以載入任何程式**。
#   共用層（studiox4_shared）改由 main.rb 載入 —— 這樣外掛被停用時就完全不會載入，
#   才符合「停用即不載入」的規定。

module StudioX4
  module FaceTiles
    unless defined?(@loaded) && @loaded
      ROOT = File.join(File.dirname(__FILE__), 'studiox4_face_tiles')
      ext = SketchupExtension.new('X4面磁磚分割系統', File.join(ROOT, 'main'))
      ext.description = '選取房間的多個面（地板＋牆面，角度不限），指定放樣點後依磁磚模數一鍵分割；' \
                        '地磚與牆磚自動對縫，對不到的面明確警示。打底＋磁磚雙層 3D，厚度可調；' \
                        '支援齊縫／錯縫（running bond）與三種凸角收法。' \
                        '產生的每個群組都帶 StudioX4 數位戳印。' \
                        '免費供非商業使用，修改及商業使用須另行授權。' \
                        'https://www.studiox4.com'
      ext.version   = '1.13.0'
      ext.creator   = 'StudioX4 乘四建築師事務所（www.studiox4.com）'
      ext.copyright = '© 2026 StudioX4 — https://www.studiox4.com'
      Sketchup.register_extension(ext, true)
      @loaded = true
    end
  end
end
