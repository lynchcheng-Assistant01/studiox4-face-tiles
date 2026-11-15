# ============================================================================
#  StudioX4 SketchUp 外掛共用層 (StudioX4 Shared)
#  © 2026 StudioX4 乘四建築師事務所 — https://www.studiox4.com
#
#  給「所有」StudioX4 外掛共用，讓它們看起來、用起來像同一家公司出的東西：
#    * 選單分頁只建立一次（自己 add_submenu 會多出同名分頁）
#    * **只有一個「關於 StudioX4」**，排在分頁最後，不要每支外掛各放一個
#    * 對話框標題、群組命名、訊息格式、材質命名、數位戳印，全部走同一組函式
#
#  **每支 StudioX4 外掛都把這支檔案複製一份到自己的資料夾裡一起發佈。**
#  三份都會被載入（各自的路徑不同），彼此靠下面的守衛互相補齊。
#
#  ⚠⚠ **一個方法一把鎖，一個常數一把鎖。**
#     用一把鎖守一整塊會有未爆彈：日後在塊裡加新方法時，使用者手上若是
#     「有錨方法、沒有新方法」的中間版本、而且那一支字母序在前先載入，
#     整塊就被跳過 → 新方法永遠不存在 → NoMethodError。而且多半是在選單
#     proc 裡爆掉：畫面上**完全沒反應**，只有 Ruby Console 看得到。
#
#  新外掛的標準寫法：
#      Sketchup.require(File.join(File.dirname(__FILE__), 'studiox4_shared'))
#      StudioX4.menu.add_item('你的功能…') { prompt }
#      StudioX4.register_tool(TOOLNAME, VERSION)   # 關於選單會自動列出來
# ============================================================================
require 'sketchup.rb'

module StudioX4
  # ---------------- 常數：各自守自己 ----------------
  SHARED_LOADED  = true      unless defined?(SHARED_LOADED)
  SHARED_VERSION = '1.2.0'   unless defined?(SHARED_VERSION)
  AUTHOR     = 'StudioX4 乘四建築師事務所' unless defined?(AUTHOR)
  URL        = 'https://www.studiox4.com'  unless defined?(URL)
  COPYRIGHT  = '© 2026 StudioX4'           unless defined?(COPYRIGHT)
  STAMP_DICT = 'StudioX4'                  unless defined?(STAMP_DICT)
  PREFIX     = 'X4'                        unless defined?(PREFIX)

  # ---------------- 選單 ----------------
  unless respond_to?(:menu)
    # 共用的 Extensions › StudioX4 分頁。所有外掛都用這個，不要自己 add_submenu。
    def self.menu
      @menu ||= UI.menu('Extensions').add_submenu('StudioX4')
    end
  end

  unless respond_to?(:menu_separator_once)
    def self.menu_separator_once(key)
      @seps ||= {}
      return if @seps[key]
      @seps[key] = true
      menu.add_separator
    end
  end

  # ---------------- 外掛註冊 + 唯一的「關於」 ----------------
  unless respond_to?(:tools)
    def self.tools
      @tools ||= []
    end
  end

  unless respond_to?(:register_tool)
    # 每支外掛在載入尾端呼叫一次。關於選單會自動列出所有已註冊的外掛。
    def self.register_tool(name, version)
      tools << [name.to_s, version.to_s] unless tools.any? { |n, _| n == name.to_s }
      register_about
    end
  end

  unless respond_to?(:register_about)
    # ⚠ 用一次性 timer 延後安裝，讓「關於」排在分頁**最後** ——
    #   外掛是同步依序載入的，timer 要等載入跑完、進到訊息迴圈才觸發。
    def self.register_about
      return if @about_scheduled
      @about_scheduled = true
      UI.start_timer(0.0, false) { install_about }
    end
  end

  unless respond_to?(:install_about)
    def self.install_about
      return if @about_installed
      # ⚠ 旗標要在**真的加完**選單之後才設。先設旗標再動選單的話，
      #   一次失敗就永遠不重試，「關於」靜靜消失、沒人知道。
      menu.add_separator
      menu.add_item('關於 StudioX4…') { UI.messagebox(about_text, MB_OK) }
      @about_installed = true
    rescue StandardError => e
      if defined?(SKETCHUP_CONSOLE)
        SKETCHUP_CONSOLE.write("StudioX4：關於選單安裝失敗 #{e.class}: #{e.message}\n")
      end
      nil
    end
  end

  unless respond_to?(:about_text)
    def self.about_text
      lst = tools.sort_by { |n, _| n }.map { |n, v| "　• #{n}　v#{v}" }.join("\n")
      lst = '　（尚未註冊）' if lst.empty?
      "#{AUTHOR}\nStudioX4 Architects\n\n" \
      "本機安裝的 StudioX4 外掛：\n#{lst}\n\n" \
      "產生的群組都帶有 StudioX4 數位戳印（屬性字典「StudioX4」），\n" \
      "記錄工具、版本與本次使用的參數，方便日後查對。\n\n" \
      "#{URL}\n#{COPYRIGHT}\n" \
      "未經授權不得移除本標示或散布修改版本。"
    end
  end

  # ---------------- 一致的 UI 慣例 ----------------
  unless respond_to?(:title)
    # 對話框標題：「X4圓角倒角系統 v2.2.0　│　已選 12 條邊」
    def self.title(tool, version, hint = nil)
      s = "#{tool} v#{version}"
      hint.to_s.empty? ? s : "#{s}　│　#{hint}"
    end
  end

  unless respond_to?(:gname)
    # 群組命名：一律 X4 開頭，大模型裡一眼看得出是誰做的
    def self.gname(*parts)
      ([PREFIX] + parts.compact.map(&:to_s).reject(&:empty?)).join(' ')
    end
  end

  unless respond_to?(:material)
    def self.material(model, key, rgb)
      name = "#{PREFIX}_#{key}"
      m = model.materials[name]
      return m if m
      m = model.materials.add(name)
      m.color = Sketchup::Color.new(*rgb)
      m
    rescue StandardError
      nil
    end
  end

  unless respond_to?(:say)
    def self.say(tool, body)
      UI.messagebox("#{tool}\n\n#{body}", MB_OK)
    end
  end

  unless respond_to?(:say_error)
    def self.say_error(tool, msg)
      UI.messagebox("#{tool}　做不出來\n\n#{msg}", MB_OK)
    end
  end

  unless respond_to?(:need_selection)
    def self.need_selection(tool, body)
      UI.messagebox("#{tool}\n\n請先選好東西再執行。\n\n#{body}", MB_OK)
    end
  end

  unless respond_to?(:done_text)
    # 完成訊息：本文 → 請注意 → 沒做出來的，順序固定
    def self.done_text(head, notes = nil, fails = nil)
      s = head.to_s
      s += "\n\n請注意：\n" + Array(notes).join("\n") unless Array(notes).empty?
      unless Array(fails).empty?
        s += "\n\n有 #{Array(fails).length} 項沒做出來：\n" + Array(fails).first(5).join("\n")
      end
      s
    end
  end

  # ---------------- 數位戳印 ----------------
  unless respond_to?(:stamp_base)
    def self.stamp_base(tool, version)
      { 'tool' => tool, 'version' => version, 'author' => AUTHOR,
        'url' => URL, 'copyright' => COPYRIGHT,
        'stamped_at' => Time.now.strftime('%Y-%m-%d %H:%M:%S %z') }
    end
  end

  unless respond_to?(:stamp!)
    # 戳印寫進 SketchUp 屬性字典，跟著 .skp 走（轉手、改名、重新群組都還在）
    def self.stamp!(ent, payload)
      return false unless ent && ent.respond_to?(:set_attribute)
      payload.each { |k, v| ent.set_attribute(STAMP_DICT, k, v) }
      true
    rescue StandardError
      false
    end
  end

  unless respond_to?(:stamp_model!)
    # ⚠ 模型層只寫共同欄位。三支共用同一個字典，如果各自把參數也寫上去，
    #   先跑磁磚再跑格柵就變成「格柵的工具名 + 磁磚的參數」混種紀錄 ——
    #   號稱可以日後查對，其實是誤導。各自的參數只寫在自己的群組上。
    def self.stamp_model!(model, tool, version)
      stamp!(model, stamp_base(tool, version))
    end
  end

  unless respond_to?(:fingerprint)
    # 檔案指紋：內部確認手上這份沒被改過用的，不對外顯示
    def self.fingerprint(path)
      require 'digest'
      Digest::SHA256.file(path).hexdigest[0, 16]
    rescue StandardError, LoadError
      nil
    end
  end
end
