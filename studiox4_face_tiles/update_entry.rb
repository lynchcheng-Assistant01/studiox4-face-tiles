# frozen_string_literal: true
# © 2026 StudioX4 乘四建築師事務所

module StudioX4
  PLUGIN_PRODUCT_IDS = %w[
    renderer face_tiles fillet louvres tubes shell slicer bezier_line material_replacer solid_inspector
  ].freeze unless const_defined?(:PLUGIN_PRODUCT_IDS, false)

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

  unless respond_to?(:register_plugins_catalog)
    def self.register_plugins_catalog(directory)
      @plugins_catalog_directories ||= []
      @plugins_catalog_directories |= [directory]
      return if @plugins_catalog_scheduled

      # Older deferred callbacks share this menu slot. Reserve it while SketchUp
      # starts so only an already visible legacy entry can coexist with Plugins.
      legacy_menu = @modeling_update_menu_item
      legacy_toolbar_scheduled = @extension_catalog_scheduled
      @modeling_update_menu_item ||= :plugins_pending
      @modeling_update_menu_scheduled = true
      @extension_catalog_scheduled = true
      @plugins_catalog_scheduled = true

      register_modeling_update_provider(4) do
        bundle = plugins_bundle_directory
        raise LoadError, '找不到完整的 Plugins 元件，請重新安裝一款 StudioX4 外掛。' unless bundle

        set_plugins_icons(bundle)
        Sketchup.require(File.join(bundle, 'update_service'))
        Sketchup.require(File.join(bundle, 'update_panel'))
        StudioX4::ExtensionCatalogV4::Panel.show
      end

      UI.start_timer(0, false) do
        command = @extension_catalog_command unless legacy_menu
        command ||= UI::Command.new('Plugins') { open_extension_catalog }
        @plugins_command = command
        command.menu_text = 'Plugins'
        command.tooltip = 'StudioX4 Plugins'
        command.status_bar_text = '啟動、安裝及更新 StudioX4 外掛。'
        set_plugins_icons(plugins_bundle_directory || directory)
        item = menu.add_item(command)
        @modeling_update_menu_item = item unless legacy_menu
        # A V3 toolbar callback may still be queued. Its command uses the same provider.
        install_plugins_toolbar(command) unless legacy_toolbar_scheduled
      end
    end

    def self.plugins_bundle_directory
      @plugins_catalog_directories.find do |directory|
        %w[update_service.rb update_panel.rb catalog_24.png catalog_32.png].all? do |filename|
          File.file?(File.join(directory, filename))
        end
      end
    end

    def self.set_plugins_icons(directory)
      return if @plugins_icon_directory == directory

      commands = [@plugins_command, @extension_catalog_command].compact.uniq
      return if commands.empty?

      commands.each do |command|
        command.small_icon = File.join(directory, 'catalog_24.png')
        command.large_icon = File.join(directory, 'catalog_32.png')
      end
      @plugins_icon_directory = directory
    end

    def self.install_plugins_toolbar(command)
      @extension_catalog_toolbar = UI::Toolbar.new('StudioX4 外掛目錄')
      @extension_catalog_toolbar.add_item(command)
      case @extension_catalog_toolbar.get_last_state
      when TB_NEVER_SHOWN then @extension_catalog_toolbar.show
      when TB_VISIBLE then @extension_catalog_toolbar.restore
      end
    end
    private_class_method :plugins_bundle_directory, :set_plugins_icons, :install_plugins_toolbar
  end

  unless respond_to?(:register_plugin_action)
    def self.register_plugin_action(product_id, action_id, label, &action)
      return unless PLUGIN_PRODUCT_IDS.include?(product_id) && action_id.is_a?(String) &&
                    /\A[a-z][a-z0-9_]*\z/.match?(action_id) && label.is_a?(String) && !label.strip.empty? && action

      actions = ((@plugins_actions ||= {})[product_id] ||= {})
      entry = actions[action_id] ||= [label.dup.freeze, action].freeze
      entry.last
    end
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

  unless respond_to?(:legacy_plugins_panels)
    def self.legacy_plugins_panels
      %i[ExtensionCatalogV3 ModelingUpdatesV2].map do |name|
        next unless const_defined?(name, false)

        catalog = const_get(name, false)
        catalog.const_get(:Panel, false) if catalog.const_defined?(:Panel, false)
      end.compact
    end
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

  unless respond_to?(:plugins_install_locked?)
    def self.plugins_install_locked?(id)
      return false unless PLUGIN_PRODUCT_IDS.include?(id)
      return true if const_defined?(:ExtensionCatalogV4, false) &&
                     ExtensionCatalogV4.const_defined?(:Panel, false) && ExtensionCatalogV4::Panel.install_locked?(id)

      legacy_plugins_panels.any? do |panel|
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
StudioX4.register_plugins_catalog(File.dirname(__FILE__))
