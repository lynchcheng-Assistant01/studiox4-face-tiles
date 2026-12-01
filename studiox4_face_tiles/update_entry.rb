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

  module ModelingUpdatesV2
    unless const_defined?(:Inventory, false)
      module Inventory
        TITLES = {
          'face_tiles' => 'X4面磁磚分割系統',
          'fillet' => 'X4圓角倒角系統',
          'louvres' => 'X4格柵/百葉系統',
          'tubes' => 'X4線轉管系統'
        }.freeze

        def self.read
          loaded = StudioX4.modeling_update_versions
          registry = registered_extensions
          files = plugin_files
          TITLES.each_with_object({}) do |(id, _name), result|
            entries = registry && registry[id]
            result[id] = local_state(id, loaded[id], entries, !registry.nil?, files)
          end
        end

        def self.registered_extensions
          groups = {}
          Sketchup.extensions.each do |extension|
            path = extension.extension_path if extension.respond_to?(:extension_path)
            basename = File.basename(path.to_s.tr('\\', '/')).downcase
            match = /\Astudiox4_(face_tiles|fillet|louvres|tubes)\.(?:rb|rbe|rbs)\z/.match(basename)
            id = match ? match[1] : TITLES.key(extension.name)
            (groups[id] ||= []) << extension if id
          end
          groups
        rescue StandardError
          nil
        end

        def self.plugin_files
          directory = Sketchup.find_support_file('Plugins')
          return unless directory && File.directory?(directory)

          entries = Dir.entries(directory).each_with_object({}) { |name, list| list[name.downcase] = name }
          TITLES.keys.each_with_object({}) do |id, files|
            slug = "studiox4_#{id}"
            if ['.rb', '.rbe', '.rbs'].any? { |suffix| entries.key?(slug + suffix) }
              files[id] = true
            elsif (folder = entries[slug])
              contents = Dir.entries(File.join(directory, folder))
              files[id] = contents.any? { |name| /\.(?:rb|rbe|rbs)\z/i.match?(name) }
            end
          end
        rescue SystemCallError, IOError, EncodingError
          nil
        end

        def self.local_state(id, running, entries, registry_ok, files)
          if entries && entries.size > 1
            return { presence: 'unknown', version: nil }
          end
          if entries && (entry = entries.first)
            if entry.respond_to?(:load_on_start?) && !entry.load_on_start?
              return { presence: 'disabled', version: entry.version }
            end
            if !running || (entry.respond_to?(:loaded?) && !entry.loaded?)
              return { presence: 'unloaded', version: entry.version }
            end
          end
          return { presence: 'loaded', version: running } if running

          if files && files[id]
            return { presence: 'unloaded', version: nil }
          end
          { presence: (registry_ok && files ? 'missing' : 'unknown'), version: nil }
        rescue StandardError
          { presence: 'unknown', version: nil }
        end
        private_class_method :registered_extensions, :plugin_files, :local_state
      end
    end
  end

  unless respond_to?(:modeling_update_inventory)
    def self.modeling_update_inventory
      StudioX4::ModelingUpdatesV2::Inventory.read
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
StudioX4.register_modeling_update_provider(2) do
  Sketchup.require(File.join(directory, 'update_service'))
  Sketchup.require(File.join(directory, 'update_panel'))
  StudioX4::ModelingUpdatesV2::Panel.show
end
