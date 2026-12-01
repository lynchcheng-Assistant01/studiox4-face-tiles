# frozen_string_literal: true
# © 2026 StudioX4 乘四建築師事務所
module StudioX4
  # One command for any combination of the four RBZs. The menu resolves its
  # provider when clicked, including a newer provider installed later in a session.
  unless respond_to?(:register_modeling_update_provider)
    def self.register_modeling_update_provider(revision, &open_panel)
      if !@modeling_update_revision || revision > @modeling_update_revision
        @modeling_update_revision = revision
        @open_modeling_update_panel = open_panel
      end
      return if @modeling_update_menu_scheduled

      @modeling_update_menu_scheduled = true
      UI.start_timer(0, false) do
        unless @modeling_update_menu_item
          @modeling_update_menu_item = menu.add_item('檢查外掛更新…') do
            begin
              @open_modeling_update_panel.call
            rescue StandardError, LoadError => error
              UI.messagebox("無法開啟外掛更新視窗。#{error.message}")
            end
          end
        end
      end
    end
  end

  unless respond_to?(:modeling_update_versions)
    def self.modeling_update_versions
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

# Keep HTTP, JSON and the HTML panel out of SketchUp's startup path.
directory = File.dirname(__FILE__)
StudioX4.register_modeling_update_provider(1) do
  Sketchup.require(File.join(directory, 'update_service'))
  Sketchup.require(File.join(directory, 'update_panel'))
  StudioX4::ModelingUpdatesV1::Panel.show
end
