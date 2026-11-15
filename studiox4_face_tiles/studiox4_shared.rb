# ============================================================================
#  StudioX4 SketchUp 外掛共用層 (StudioX4 Shared)
#  © 2026 StudioX4 乘四建築師事務所 — https://www.studiox4.com
#
#  給「所有」StudioX4 外掛共用。目前最重要的職責是**選單分頁只建立一次** ——
#  UI.menu('Extensions').add_submenu('StudioX4') 每呼叫一次就多一個同名分頁，
#  兩個外掛各自呼叫就會出現兩個「StudioX4」。這裡快取起來，先載入的建立、其餘沿用。
#
#  **每支 StudioX4 外掛都把這支檔案複製一份到自己的資料夾裡一起發佈。**
#  下面的 SHARED_LOADED 守衛保證只有「最先載入的那一份」會生效，其餘自動略過，
#  所以重複沒關係 —— 這樣每個 .rbz 都是標準的「一支 root .rb ＋ 一個同名資料夾」，
#  官方簽章流程才認得出主檔。（放 Plugins 根目錄會變成兩個 root .rb。）
#
#  新外掛的標準寫法（三行）：
#      require File.join(File.dirname(__FILE__), 'studiox4_shared')
#      menu = StudioX4.menu
#      menu.add_item('你的功能…') { ... }
#  戳印：StudioX4.stamp!(group, StudioX4.stamp_base('工具名', '版本').merge(自訂參數))
# ============================================================================
require 'sketchup.rb'

module StudioX4
  unless defined?(SHARED_LOADED)
    SHARED_LOADED  = true
    SHARED_VERSION = '1.0.0'   # 只增不減：舊版先載入時，新版的東西才不會憑空消失

    AUTHOR     = 'StudioX4 乘四建築師事務所'
    URL        = 'https://www.studiox4.com'
    COPYRIGHT  = '© 2026 StudioX4'
    STAMP_DICT = 'StudioX4'

    # 共用的 Extensions › StudioX4 分頁。所有 StudioX4 外掛都用這個，不要自己 add_submenu。
    def self.menu
      @menu ||= UI.menu('Extensions').add_submenu('StudioX4')
    end

    # 分頁內的分隔線也要共用一份狀態，避免每個外掛各加一條
    def self.menu_separator_once(key)
      @seps ||= {}
      return if @seps[key]
      @seps[key] = true
      menu.add_separator
    end

    def self.stamp_base(tool, version)
      { 'tool' => tool, 'version' => version, 'author' => AUTHOR,
        'url' => URL, 'copyright' => COPYRIGHT,
        'stamped_at' => Time.now.strftime('%Y-%m-%d %H:%M:%S %z') }
    end

    # 戳印寫進 SketchUp 屬性字典，跟著 .skp 走（轉手、改名、重新群組都還在）
    def self.stamp!(ent, payload)
      return unless ent && ent.respond_to?(:set_attribute)
      payload.each { |k, v| ent.set_attribute(STAMP_DICT, k, v) }
      true
    rescue StandardError
      false
    end

    # 檔案指紋：內部確認手上這份沒被改過用的，不對外顯示
    def self.fingerprint(path)
      require 'digest'
      Digest::SHA256.file(path).hexdigest[0, 16]
    rescue StandardError, LoadError
      nil
    end
  end
end
