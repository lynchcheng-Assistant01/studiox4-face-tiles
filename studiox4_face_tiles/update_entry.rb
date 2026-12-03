# frozen_string_literal: true
# © 2026 StudioX4 乘四建築師事務所

module StudioX4
  # Use the same Extensions submenu when a catalog-only provider loads first.
  unless respond_to?(:menu)
    def self.menu
      @menu ||= UI.menu('Extensions').add_submenu('StudioX4')
    end
  end

  # V2 uses the same provider slot and defers its own menu registration.
  unless respond_to?(:register_modeling_update_provider)
    def self.register_modeling_update_provider(revision, &open_panel)
      return if @modeling_update_revision && revision <= @modeling_update_revision

      @modeling_update_revision = revision
      @open_modeling_update_panel = open_panel
    end
  end

  unless respond_to?(:open_extension_catalog)
    def self.open_extension_catalog
      @open_modeling_update_panel.call
    rescue StandardError, LoadError => error
      UI.messagebox("無法開啟外掛目錄。#{error.message}")
    end
  end

  unless respond_to?(:register_extension_catalog)
    def self.register_extension_catalog(directory)
      @extension_catalog_directories ||= []
      @extension_catalog_directories |= [directory]
      return if @extension_catalog_scheduled

      register_modeling_update_provider(3) do
        bundle = catalog_bundle_directory
        raise LoadError, '找不到完整的外掛目錄元件，請重新安裝一款 StudioX4 外掛。' unless bundle

        set_catalog_icons(bundle)
        Sketchup.require(File.join(bundle, 'update_service'))
        Sketchup.require(File.join(bundle, 'update_panel'))
        StudioX4::ExtensionCatalogV3::Panel.show
      end
      @extension_catalog_scheduled = true

      UI.start_timer(0, false) do
        label = '檢查外掛更新…'
        command = @extension_catalog_command = UI::Command.new(label) { open_extension_catalog }
        command.menu_text = label
        command.tooltip = 'StudioX4 外掛目錄'
        command.status_bar_text = '查看、安裝及更新 StudioX4 外掛。'
        set_catalog_icons(catalog_bundle_directory || directory)
        # The V2 menu, if already created, reads the same provider slot.
        @modeling_update_menu_item ||= menu.add_item(command)

        @extension_catalog_toolbar = UI::Toolbar.new('StudioX4 外掛目錄')
        @extension_catalog_toolbar.add_item(command)
        case @extension_catalog_toolbar.get_last_state
        when TB_NEVER_SHOWN then @extension_catalog_toolbar.show
        when TB_VISIBLE then @extension_catalog_toolbar.restore
        end
      end
    end
    def self.catalog_bundle_directory
      @extension_catalog_directories.find do |directory|
        %w[update_service.rb update_panel.rb catalog_24.png catalog_32.png].all? do |filename|
          File.file?(File.join(directory, filename))
        end
      end
    end

    def self.set_catalog_icons(directory)
      return if !@extension_catalog_command || @extension_catalog_icon_directory == directory

      @extension_catalog_command.small_icon = File.join(directory, 'catalog_24.png')
      @extension_catalog_command.large_icon = File.join(directory, 'catalog_32.png')
      @extension_catalog_icon_directory = directory
    end
    private_class_method :catalog_bundle_directory, :set_catalog_icons
  end

  unless respond_to?(:register_catalog_busy)
    def self.register_catalog_busy(id, &busy)
      (@catalog_busy_checks ||= {})[id] = busy if busy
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

  unless respond_to?(:catalog_install_locked?)
    def self.catalog_install_locked?(id)
      const_defined?(:ExtensionCatalogV3, false) &&
        ExtensionCatalogV3.const_defined?(:Panel, false) && ExtensionCatalogV3::Panel.install_locked?(id)
    end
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
StudioX4.register_extension_catalog(File.dirname(__FILE__))
