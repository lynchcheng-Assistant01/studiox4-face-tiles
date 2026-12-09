# frozen_string_literal: true
# © 2026 StudioX4 乘四建築師事務所

module StudioX4
  unless respond_to?(:install_individual_toolbars)
    def self.install_individual_toolbars(group_name, *commands)
      return unless Sketchup.platform == :platform_osx && Sketchup.version.to_i >= 27

      @individual_toolbars ||= {}
      commands.each do |command|
        name = "#{group_name}｜#{command.menu_text.delete_suffix('…')}"
        next if @individual_toolbars.key?(name)

        toolbar = UI::Toolbar.new(name)
        toolbar.add_item(command)
        toolbar.get_last_state == TB_NEVER_SHOWN ? toolbar.hide : toolbar.restore
        @individual_toolbars[name] = toolbar
      end
    end
  end

  unless const_defined?(:CONSOLE_PRODUCT_NAMES, false)
    CONSOLE_MENU_TEXT = '主控台 Console'
    # V4 actions register only the command label, so supply their product names here.
    CONSOLE_PRODUCT_NAMES = {
      'renderer' => 'X4 Renderer',
      'face_tiles' => 'X4面磁磚分割系統',
      'fillet' => 'X4圓角倒角系統',
      'louvres' => 'X4格柵/百葉系統',
      'tubes' => 'X4線轉管系統',
      'shell' => 'X4 Shell',
      'slicer' => 'X4 Slicer',
      'bezier_line' => 'X4 Bezier Line',
      'material_replacer' => 'X4 Material Replacer',
      'solid_inspector' => 'X4 Solid Inspector'
    }.freeze
  end
  PLUGIN_PRODUCT_IDS = CONSOLE_PRODUCT_NAMES.keys.freeze unless const_defined?(:PLUGIN_PRODUCT_IDS, false)

  # V2 uses the same provider slot and defers its own menu registration.
  unless respond_to?(:register_modeling_update_provider)
    def self.register_modeling_update_provider(revision, &open_panel)
      return if @modeling_update_revision && revision <= @modeling_update_revision

      @modeling_update_revision = revision
      @open_modeling_update_panel = open_panel
    end
  end

  unless respond_to?(:register_extension_console)
    def self.open_extension_catalog
      if warehouse_plugins_catalog?
        console_dialog = extension_console_panel&.dialog
        console_dialog.close if console_dialog&.visible?
      end
      @open_modeling_update_panel.call
    rescue StandardError, LoadError => error
      UI.messagebox("無法開啟外掛目錄。#{error.message}")
    end

    def self.menu
      native_menu = @menu ||= UI.menu('Extensions').add_submenu('StudioX4')
      return native_menu unless @plugins_command

      # V4 and Warehouse set @plugins_command before calling menu.add_item.
      # Change its text here, before SketchUp copies it into the native menu.
      @plugins_command.menu_text = CONSOLE_MENU_TEXT unless @plugins_command.menu_text == CONSOLE_MENU_TEXT
      if @console_menu_ready || (@console_reuses_plugins_entry && @modeling_update_menu_item != :plugins_pending)
        @console_menu_ready = true
        add_console_tool_items(native_menu)
      end
      native_menu
    end

    def self.register_extension_console(directory)
      @console_bundle_directories ||= []
      @console_bundle_directories |= [directory]
      return if @console_catalog_scheduled

      @console_catalog_scheduled = true
      @console_reuses_plugins_entry = @plugins_catalog_scheduled
      legacy_menu = @modeling_update_menu_item
      legacy_toolbar_scheduled = @extension_catalog_scheduled
      # Keep old entry points on the shared command and provider slot.
      @modeling_update_menu_item ||= :plugins_pending
      @modeling_update_menu_scheduled = true
      @extension_catalog_scheduled = true
      @plugins_catalog_scheduled = true

      # Existing GitHub providers have revision 4. The Warehouse provider has 5.
      register_modeling_update_provider(4.1) do
        bundle = console_bundle_directory
        raise LoadError, '找不到完整的主控台元件，請重新安裝 StudioX4 外掛主控台。' unless bundle

        set_console_icons(bundle)
        Sketchup.require(File.join(bundle, 'update_service'))
        Sketchup.require(File.join(bundle, 'update_panel'))
        StudioX4::ExtensionConsole::Panel.show
      end

      UI.start_timer(0, false) do
        if @console_reuses_plugins_entry
          configure_console_command(directory) unless warehouse_plugins_catalog?
        else
          command = @extension_catalog_command unless legacy_menu
          command ||= UI::Command.new(CONSOLE_MENU_TEXT) { open_extension_catalog }
          @plugins_command = command
          configure_console_command(directory)
          item = menu.add_item(command)
          @modeling_update_menu_item = item unless legacy_menu
          install_console_toolbar(command) unless legacy_toolbar_scheduled
          @console_menu_ready = true
        end
        menu
      end
    end

    def self.configure_console_command(directory)
      return unless @plugins_command

      @plugins_command.tooltip = 'StudioX4 主控台'
      @plugins_command.status_bar_text = if warehouse_plugins_catalog?
                                           '啟動 StudioX4 外掛。安裝及更新請使用 SketchUp Extension Warehouse。'
                                         else
                                           '啟動、安裝及更新 StudioX4 外掛。'
                                         end
      set_console_icons(console_bundle_directory || directory)
    end

    def self.console_bundle_directory
      @console_bundle_directories.find do |directory|
        %w[update_service update_panel].all? do |feature|
          %w[rb rbe rbs].any? { |suffix| File.file?(File.join(directory, "#{feature}.#{suffix}")) }
        end && %w[catalog_24.png catalog_32.png].all? do |icon|
          File.file?(File.join(directory, icon))
        end
      end
    end

    def self.set_console_icons(directory)
      return if @console_icon_directory == directory

      commands = [@plugins_command, @extension_catalog_command].compact.uniq
      return if commands.empty?

      icon_path = File.join(directory, 'catalog.svg')
      vector = icon_path if Sketchup.version.to_i >= 27 && File.file?(icon_path)
      commands.each do |command|
        command.small_icon = vector || File.join(directory, 'catalog_24.png')
        command.large_icon = vector || File.join(directory, 'catalog_32.png')
      end
      @console_icon_directory = directory
    end

    def self.install_console_toolbar(command)
      @extension_catalog_toolbar = UI::Toolbar.new('StudioX4 外掛目錄')
      @extension_catalog_toolbar.add_item(command)
      case @extension_catalog_toolbar.get_last_state
      when TB_NEVER_SHOWN then @extension_catalog_toolbar.show
      when TB_VISIBLE then @extension_catalog_toolbar.restore
      end
    end

    def self.register_plugin_action(product_id, action_id, label, product_name: nil, &action)
      return unless [product_id, action_id].all? { |id| id.is_a?(String) && /\A[a-z][a-z0-9_]*\z/.match?(id) }
      return unless label.is_a?(String) && !label.strip.empty? && action

      unless CONSOLE_PRODUCT_NAMES.key?(product_id) || @console_product_names&.key?(product_id)
        return unless product_name.is_a?(String) && !product_name.strip.empty?

        (@console_product_names ||= {})[product_id] = product_name.dup.freeze
      end

      actions = ((@plugins_actions ||= {})[product_id] ||= {})
      entry = actions[action_id] ||= [label.dup.freeze, action].freeze
      schedule_console_tool_items if @console_menu_ready && !@console_product_items&.key?(product_id)
      entry.last
    end

    def self.add_console_tool_items(native_menu)
      return unless @plugins_actions

      @console_product_items ||= {}
      names = CONSOLE_PRODUCT_NAMES.merge(@console_product_names || {})
      names.each do |product_id, name|
        actions = @plugins_actions[product_id]
        next if !actions || actions.empty? || @console_product_items.key?(product_id)

        if actions.size == 1
          native_menu.add_item(name, &actions.values.first.last)
        else
          product_menu = native_menu.add_submenu(name)
          actions.each_value { |label, action| product_menu.add_item(label, &action) }
        end
        @console_product_items[product_id] = true
      end
    end

    def self.schedule_console_tool_items
      return if @console_tool_items_scheduled

      @console_tool_items_scheduled = true
      UI.start_timer(0, false) do
        @console_tool_items_scheduled = false
        menu
      end
    end

    def self.warehouse_plugins_catalog?
      !!(@warehouse_plugin_provider || @catalog_busy_checks&.key?('warehouse_distribution'))
    end

    def self.register_catalog_busy(id, &busy)
      return unless busy

      (@catalog_busy_checks ||= {})[id] = busy
      if id == 'warehouse_distribution'
        panel = extension_console_panel
        panel.refresh if panel.respond_to?(:refresh)
      end
    rescue StandardError, ScriptError => error
      warn("StudioX4 Console: #{error.class}: #{error.message}")
    end

    def self.extension_console_panel
      return unless const_defined?(:ExtensionConsole, false) && ExtensionConsole.const_defined?(:Panel, false)

      ExtensionConsole::Panel
    end

    def self.legacy_plugins_panels(include_v4: false)
      names = %i[ExtensionCatalogV3 ModelingUpdatesV2]
      names.unshift(:ExtensionCatalogV4) if include_v4
      names.map do |name|
        next unless const_defined?(name, false)

        catalog = const_get(name, false)
        catalog.const_get(:Panel, false) if catalog.const_defined?(:Panel, false)
      end.compact
    end

    def self.plugins_install_locked?(id)
      return false unless id.is_a?(String)

      ([extension_console_panel] + legacy_plugins_panels(include_v4: true)).compact.any? do |panel|
        if panel.respond_to?(:install_locked?)
          panel.install_locked?(id)
        elsif (service = panel.instance_variable_get(:@service))
          Array(service.state[:rows]).any? do |row|
            row[:id] == id && %w[installing installed].include?(row[:phase])
          end
        end
      end
    end

    # Already loaded V3 commands call this name from their toolbar guards.
    def self.catalog_install_locked?(id)
      plugins_install_locked?(id)
    end

    private_class_method :configure_console_command, :console_bundle_directory, :set_console_icons,
                         :install_console_toolbar, :add_console_tool_items, :schedule_console_tool_items,
                         :extension_console_panel
  end

  unless respond_to?(:plugin_actions_for)
    def self.plugin_actions_for(product_id)
      actions = @plugins_actions&.fetch(product_id, nil)
      return [] unless actions

      actions.map { |id, (label, _action)| [id, label] }
    end
  end

  unless respond_to?(:plugin_action)
    def self.plugin_action(product_id, action_id)
      @plugins_actions&.dig(product_id, action_id, 1)
    end
  end

  unless respond_to?(:catalog_busy?)
    def self.catalog_busy?
      return true if modeling_update_busy? || @catalog_busy_checks&.values&.any?(&:call)
      return false if @catalog_busy_checks&.key?('renderer')

      legacy_renderer_busy?
    rescue StandardError, ScriptError
      true
    end

    # Renderer v3.9 keeps work state in its render panel and material ID inspector.
    def self.legacy_renderer_busy?
      return false unless const_defined?(:OpenAIRender, false)

      inspector = OpenAIRender.instance_variable_get(:@material_id_inspector)
      return true unless inspector&.instance_variable_get(:@work).nil?

      panel = OpenAIRender.instance_variable_get(:@panel)
      updater = panel&.instance_variable_get(:@updater)
      state = updater.state if updater.respond_to?(:state)
      return false unless state.is_a?(Hash)
      return true if %w[downloading installing installed].include?(state[:phase])

      work_busy = updater.instance_variable_get(:@busy)
      work_busy.is_a?(Proc) && !!work_busy.call
    end
    private_class_method :legacy_renderer_busy?
  end

  unless respond_to?(:with_catalog_modeling_command)
    def self.with_catalog_modeling_command(id, &work)
      if catalog_install_locked?(id)
        UI.messagebox('請完成外掛安裝後儲存模型，並重新啟動 SketchUp。')
        return
      end

      with_modeling_command(&work)
    end
  end

  unless respond_to?(:with_plugins_modeling_command)
    def self.with_plugins_modeling_command(id, &work)
      with_catalog_modeling_command(id, &work)
    end
  end

  unless respond_to?(:modeling_update_versions)
    def self.modeling_update_versions
      return {} unless respond_to?(:tools)

      names = { 'face_tiles' => :FaceTiles, 'fillet' => :Fillet, 'louvres' => :Louvres, 'tubes' => :Tubes }
      loaded = tools.to_h
      names.each_with_object({}) do |(id, constant), versions|
        next unless const_defined?(constant, false)

        tool = const_get(constant, false)
        next unless tool.const_defined?(:TOOLNAME, false) && tool.const_defined?(:VERSION, false)

        registered = loaded[tool.const_get(:TOOLNAME, false)]
        versions[id] = registered if registered
      end
    end
  end

  unless respond_to?(:with_modeling_command)
    def self.with_modeling_command
      @modeling_command_depth = @modeling_command_depth.to_i + 1
      yield
    ensure
      @modeling_command_depth -= 1
    end
  end

  unless respond_to?(:modeling_tool_active)
    def self.modeling_tool_active(tool, active)
      @active_modeling_tools ||= {}
      if active
        @active_modeling_tools[tool] = true
      else
        @active_modeling_tools.delete(tool)
      end
    end
  end

  unless respond_to?(:modeling_update_busy?)
    def self.modeling_update_busy?
      @modeling_command_depth.to_i > 0 || !!(@active_modeling_tools && !@active_modeling_tools.empty?)
    end
  end
end

# Keep release requests and the HTML dialog out of SketchUp's startup path.
StudioX4.register_extension_console(File.dirname(__FILE__))
