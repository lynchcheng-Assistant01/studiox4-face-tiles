# frozen_string_literal: true

require 'date'
require 'digest'
require 'json'
require 'tmpdir'
require 'uri'

module StudioX4
  module ExtensionConsole
    unless const_defined?(:Service, false)
      NUM = '(?:0|[1-9][0-9]*)'
      SEMVER = "#{NUM}\\.#{NUM}\\.#{NUM}"
      RENDERER_VERSION = "#{NUM}\\.#{NUM}(?:\\.#{NUM})?"
      VERSION_MATCH = /\A#{SEMVER}\z/
      RENDERER_VERSION_MATCH = /\A#{RENDERER_VERSION}\z/

      def self.version_parts(id, value)
        valid = id == 'renderer' ? RENDERER_VERSION_MATCH : VERSION_MATCH
        return unless value.is_a?(String) && valid.match?(value)

        parts = value.split('.').map(&:to_i)
        parts << 0 if parts.length == 2
        parts
      end

      def self.newer?(id, target, installed)
        (version_parts(id, target) <=> version_parts(id, installed)) == 1
      end

      PRODUCTS = {
        'renderer' => {
          name: 'X4 Renderer', registered_name: 'StudioX4 OpenAI Render', loader: 'studiox4_openai_render',
          purpose: '以目前視角與材質生成寫實圖，並疊回 SketchUp 線稿核對。'
        },
        'face_tiles' => {
          name: 'X4面磁磚分割系統', loader: 'studiox4_face_tiles',
          purpose: '為地板、牆面與天花放樣，生成磁磚與轉角收邊。'
        },
        'fillet' => {
          name: 'X4圓角倒角系統', loader: 'studiox4_fillet',
          purpose: '為實體稜線製作圓角或倒角。'
        },
        'louvres' => {
          name: 'X4格柵/百葉系統', loader: 'studiox4_louvres',
          purpose: '沿面與開口的輪廓生成可傾斜的格柵葉片。'
        },
        'tubes' => {
          name: 'X4線轉管系統', loader: 'studiox4_tubes',
          purpose: '將路徑轉成指定截面的管件，處理轉角與分岔。'
        },
        'shell' => {
          name: 'X4 Shell', loader: 'x4_shell',
          purpose: '為選取的曲面加厚，建立可預覽的封閉殼體。'
        },
        'slicer' => {
          name: 'X4 Slicer', loader: 'x4_slicer',
          purpose: '從封閉母體產生可交錯組裝的肋板，並輸出排料 DXF。'
        },
        'bezier_line' => {
          name: 'X4 Bezier Line', loader: 'x4_bezier_line',
          purpose: '以控制點繪製 Bézier 曲線，並可調整曲線與分段數。'
        },
        'material_replacer' => {
          name: 'X4 Material Replacer', loader: 'x4_material_replacer',
          purpose: '替換模型材質，或獨立調整選取物件的貼圖定位。'
        },
        'solid_inspector' => {
          name: 'X4 Solid Inspector', loader: 'x4_solid_inspector',
          purpose: '檢查群組與元件的實體問題，定位缺陷並修補開口。'
        }
      }.transform_values(&:freeze).freeze

      module Inventory
        RUBY_EXTENSION = /\.(?:rb|rbe|rbs)\z/i
        LOADER_LIMIT = 32 * 1024
        VERSION_LITERAL = /(['"])(#{RENDERER_VERSION})\1/
        LOADER_VERSION = /^[ \t]*(?:ext|extension)\.version[ \t]*=[ \t]*(?:#{VERSION_LITERAL}|(VERSION))(?:\.freeze)?[ \t]*(?:#[^\n]*)?\r?$/
        BEZIER_VERSION = /^[ \t]*VERSION[ \t]*=[ \t]*#{VERSION_LITERAL}(?:\.freeze)?[ \t]*(?:#[^\n]*)?\r?$/
        def self.read(products = PRODUCTS)
          loaded = StudioX4.respond_to?(:modeling_update_versions) ? StudioX4.modeling_update_versions : {}
          registry = registered_extensions(products)
          files = plugin_files(products)
          products.each_key.with_object({}) do |id, result|
            result[id] = local_state(id, loaded[id], registry && registry[id], !registry.nil?, files)
          end
        end

        def self.registered_extensions(products)
          loader_ids = products.transform_values { |product| product.fetch(:loader) }.invert
          registered_ids = products.transform_values do |product|
            product.fetch(:registered_name, product.fetch(:name))
          end.invert
          groups = {}
          Sketchup.extensions.each do |extension|
            path = extension.respond_to?(:extension_path) ? extension.extension_path : nil
            basename = File.basename(path.to_s.tr('\\', '/')).downcase
            loader = basename.sub(RUBY_EXTENSION, '')
            id = loader_ids[loader] unless loader == basename
            id ||= registered_ids[extension.name]
            (groups[id] ||= []) << extension if id
          end
          groups
        rescue StandardError
          nil
        end

        def self.plugin_files(products)
          directory = Sketchup.find_support_file('Plugins')
          return unless directory && File.directory?(directory)

          entries = Dir.entries(directory).each_with_object({}) { |name, list| list[name.downcase] = name }
          products.each_with_object({}) do |(id, product), files|
            loader = product.fetch(:loader)
            if (plain = entries[loader + '.rb'])
              files[id] = plain_loader_version(File.join(directory, plain), id) || true
            elsif %w[.rbe .rbs].any? { |suffix| entries.key?(loader + suffix) }
              files[id] = true
            elsif (folder = entries[loader])
              contents = Dir.entries(File.join(directory, folder))
              files[id] = contents.any? { |name| RUBY_EXTENSION.match?(name) }
            end
          end
        rescue SystemCallError, IOError, EncodingError
          nil
        end

        # Read only the known outer loader. Plain version assignments are data.
        def self.plain_loader_version(path, id)
          return unless File.file?(path)

          bytes = File.binread(path, LOADER_LIMIT + 1)
          return unless bytes && bytes.bytesize <= LOADER_LIMIT

          assignments = bytes.scan(LOADER_VERSION)
          return unless assignments.length == 1

          _quote, version, constant = assignments.first
          if id == 'bezier_line' && constant
            declared = bytes.scan(BEZIER_VERSION)
            version = declared.first.last if declared.length == 1
          end
          version if ExtensionConsole.version_parts(id, version)
        rescue SystemCallError, IOError
          nil
        end

        def self.local_state(id, running, entries, registry_ok, files)
          if entries && entries.size > 1
            return { presence: 'unknown', version: nil }
          end

          on_disk = files && files[id]
          disk_version = on_disk if on_disk.is_a?(String)
          if entries && (entry = entries.first)
            registered = entry.version
            installed = newest_version(id, registered, disk_version)
            if entry.respond_to?(:load_on_start?) && !entry.load_on_start?
              return { presence: 'disabled', version: installed }
            end
            loaded = entry.respond_to?(:loaded?) ? entry.loaded? : !!running
            return loaded_state(id, running || registered, installed) if loaded

            return { presence: 'unloaded', version: installed }
          end
          return loaded_state(id, running, disk_version) if running
          return { presence: 'unloaded', version: disk_version } if on_disk

          { presence: (registry_ok && files ? 'missing' : 'unknown'), version: nil }
        rescue StandardError
          { presence: 'unknown', version: nil }
        end

        def self.newest_version(id, registered, disk_version)
          return registered unless disk_version
          return disk_version unless ExtensionConsole.version_parts(id, registered)

          ExtensionConsole.newer?(id, disk_version, registered) ? disk_version : registered
        end

        def self.loaded_state(id, running, installed)
          if ExtensionConsole.newer?(id, installed, running)
            return { presence: 'unloaded', version: installed }
          end

          { presence: 'loaded', version: running }
        end
        private_class_method :registered_extensions, :plugin_files, :plain_loader_version, :local_state,
                             :newest_version, :loaded_state
      end

      class UpdateError < StandardError; end

      # Keep the native request alive until the callback or deadline. SketchUp
      # owns TLS and the OS proxy configuration. Validate every exposed redirect.
      class GithubHttp
        CATALOG_URL = 'https://raw.githubusercontent.com/lynchcheng-Assistant01/studiox4-sketchup-tools/main/catalog/console-v2.json'
        LEGACY_CATALOG_URL = 'https://raw.githubusercontent.com/lynchcheng-Assistant01/studiox4-sketchup-tools/main/catalog/releases.json'
        CATALOG_URLS = [CATALOG_URL, LEGACY_CATALOG_URL].freeze
        ASSET_HOSTS = %w[github.com release-assets.githubusercontent.com objects.githubusercontent.com].freeze
        REDIRECT_CODES = [301, 302, 303, 307, 308].freeze
        MAX_REDIRECTS = 4
        TIMEOUT_SECONDS = 60
        CONNECTION_ERROR = '無法連線到 GitHub，請重新檢查更新。'

        def initialize
          @flights = {}
        end

        def fetch(url, limit, kind, &complete)
          token = Object.new
          flight = { token: token, request: nil, timer: nil, kind: kind, limit: limit,
                     visited: [], complete: complete }
          @flights[token] = flight
          uri = trusted_uri(url, kind)
          flight[:timer] = UI.start_timer(TIMEOUT_SECONDS, false) do
            finish(flight, nil, '連線逾時，請重新檢查更新。', cancel: true)
          end
          raise UpdateError, CONNECTION_ERROR unless flight[:timer]

          start_request(flight, uri)
        rescue UpdateError => error
          finish(flight, nil, error.message)
        rescue StandardError, ScriptError
          finish(flight, nil, CONNECTION_ERROR, cancel: true)
        end

        private

        def trusted_uri(value, kind)
          uri = URI.parse(value)
          return uri if kind == :catalog && CATALOG_URLS.include?(uri.to_s)
          if kind == :asset && uri.is_a?(URI::HTTPS) && ASSET_HOSTS.include?(uri.host&.downcase) &&
             uri.port == 443 && !uri.userinfo && !uri.fragment
            return uri
          end

          raise UpdateError, 'GitHub 下載轉址無效。'
        rescue URI::Error, ArgumentError
          raise UpdateError, 'GitHub 下載轉址無效。'
        end

        def start_request(flight, uri)
          url = uri.to_s
          if flight[:visited].include?(url) || flight[:visited].length > MAX_REDIRECTS
            raise UpdateError, 'GitHub 下載轉址次數過多。'
          end
          flight[:visited] << url
          request = Sketchup::Http::Request.new(url)
          flight[:request] = request
          request.headers = { 'User-Agent' => 'StudioX4-Modeling-Updater',
                              'Cache-Control' => 'no-cache',
                              'Accept' => flight[:kind] == :catalog ? 'application/json, text/plain' : 'application/octet-stream' }
          started = request.start do |_native_request, response|
            next unless @flights.key?(flight[:token]) && flight[:request].equal?(request)

            # Consume this hop before processing it. Some native callbacks can
            # arrive late or more than once.
            flight[:request] = nil
            receive(flight, uri, response)
          end
          if started == false && flight[:request].equal?(request)
            finish(flight, nil, CONNECTION_ERROR)
          end
        end

        def receive(flight, uri, response)
          code = response.status_code
          if REDIRECT_CODES.include?(code)
            location = response.headers.find { |key, _| key.to_s.downcase == 'location' }
            address = location && location.last
            unless address.is_a?(String) && !address.empty?
              raise UpdateError, 'GitHub 下載轉址無效。'
            end

            next_uri = trusted_uri(URI.join(uri.to_s, address).to_s, flight[:kind])
            if flight[:kind] == :catalog && next_uri != uri
              raise UpdateError, 'GitHub 下載轉址無效。'
            end
            start_request(flight, next_uri)
          elsif code == 200
            bytes = response.body
            unless bytes.is_a?(String) && bytes.bytesize.between?(1, flight[:limit])
              raise UpdateError, '下載資料大小不符，請重新檢查更新。'
            end

            finish(flight, bytes, nil)
          elsif code == 0
            finish(flight, nil, CONNECTION_ERROR)
          else
            finish(flight, nil, "GitHub 回應 #{code.to_i}，請稍後重新檢查。")
          end
        rescue UpdateError => error
          finish(flight, nil, error.message)
        rescue URI::Error, ArgumentError
          finish(flight, nil, 'GitHub 下載轉址無效。')
        rescue StandardError, ScriptError
          finish(flight, nil, CONNECTION_ERROR)
        end

        def finish(flight, bytes, error, cancel: false)
          return unless flight && @flights.delete(flight[:token])

          begin
            UI.stop_timer(flight[:timer]) if flight[:timer]
          rescue StandardError
            # The timer may already have been released by the host.
          end
          if cancel
            begin
              flight[:request].cancel if flight[:request]
            rescue StandardError
              # The ignored native callback may still arrive.
            end
          end
          flight[:request] = nil
          flight[:complete].call(bytes, error)
        end
      end

      class Service
        OWNER = 'lynchcheng-Assistant01'
        TILES_REPO = "#{OWNER}/studiox4-face-tiles"
        FAMILY_REPO = "#{OWNER}/studiox4-sketchup-tools"
        RENDERER_REPO = "#{OWNER}/studiox4-render-downloads"
        REPOSITORIES = [TILES_REPO, FAMILY_REPO, RENDERER_REPO].freeze
        PLATFORMS = { platform_osx: 'mac', platform_win: 'windows' }.freeze
        MIN_SKETCHUP = 2017
        PRODUCT_FIELDS = %w[id loader min_sketchup name platforms purpose registered_name repo].freeze
        PRODUCT_ID = /\A[a-z][a-z0-9_]{0,63}\z/
        PRODUCT_LOADER = /\A(?:x4|studiox4)_[a-z][a-z0-9_]{0,63}\z/
        DEFAULT_PRODUCTS = PRODUCTS.each_with_object({}) do |(id, product), result|
          repo = { 'renderer' => RENDERER_REPO, 'face_tiles' => TILES_REPO }.fetch(id, FAMILY_REPO)
          result[id] = product.merge(registered_name: product.fetch(:registered_name, product.fetch(:name)),
                                     repo: repo, platforms: PLATFORMS.values.freeze, min_sketchup: MIN_SKETCHUP).freeze
        end.freeze
        RENDERER_ASSET_MATCH = /\AStudioX4-OpenAI-Render-(#{RENDERER_VERSION})-mac-windows\.rbz\z/
        FAMILY_TAG_MATCH = /\Av([0-9]{4})\.([1-9][0-9]?)\.([1-9][0-9]?)(?:\.#{NUM})?\z/
        DIGEST_MATCH = /\Asha256:([a-f0-9]{64})\z/
        META_LIMIT = 512 * 1024
        ASSET_LIMIT = 64 * 1024 * 1024
        PRESENCES = %w[loaded missing disabled unloaded unknown].freeze
        OFFER_PHASE = { 'install' => 'installable', 'update' => 'available' }.freeze
        PRESENCE_MESSAGES = {
          'missing' => '尚未安裝。檢查正式發行後可單獨安裝。',
          'disabled' => '已停用，將保留停用設定。啟用並載入後才可更新。',
          'unloaded' => '已安裝但未載入。請重新開啟 SketchUp 或在擴充功能管理員檢查。',
          'unknown' => '無法確認本機安裝狀態。請在擴充功能管理員檢查。'
        }.freeze
        BUSY_MESSAGE = '目前有建模或渲染工作正在執行，完成後可再安裝或更新。'
        WAREHOUSE_MESSAGE = '此環境由 Extension Warehouse 管理安裝與更新。'
        INCOMPATIBLE_MESSAGE = '此版本不支援目前的 SketchUp 版本或作業系統。'
        CHECKING_MESSAGE = '正在檢查 X4 外掛的正式版本…'
        CATALOG_FORMAT_ERROR = 'X4 外掛發行目錄的格式無效，請重新檢查。'
        CATALOG_READ_ERROR = '無法讀取 X4 外掛發行目錄，請重新檢查。'
        INSTALLED_INVALID = '讀不到有效的已載入版本。'
        INVENTORY_CHANGED = '本機安裝狀態已變更，請重新檢查正式發行。'

        # Older Ruby JSON parsers silently replace earlier values for duplicate keys.
        class CatalogObject < Hash
          def []=(key, value)
            raise UpdateError, CATALOG_FORMAT_ERROR if key?(key)

            super
          end
        end
        private_constant :CatalogObject

        def initialize(busy:, publish:, inventory: nil, warehouse: -> { false })
          @inventory = inventory
          @busy = busy
          @warehouse = warehouse
          @publish = publish
          @http = GithubHttp.new
          @rows = {}
          @check = nil
          @releases = {}
          @install_job = nil
          @batch = { phase: 'idle', pending: [], installed: [], failed: [] }
          @batch_offers = {}
          set_products(DEFAULT_PRODUCTS)
        end

        def state
          refresh_inventory
          rows = @rows.values.map do |row|
            row.transform_values { |value| value.is_a?(String) ? value.dup : value }
          end
          batch = @batch.transform_values { |value| value.is_a?(Array) ? value.map(&:dup) : value.dup }
          { rows: rows, checking: !@check.nil?, installing: !!@install_job || @batch[:phase] == 'running', batch: batch }
        end

        def install_locked?(id)
          %w[installing installed].include?(@rows.dig(id, :phase))
        end

        def check
          return false if @check || @install_job || active_batch? || warehouse?

          refresh_inventory
          token = @check = Object.new
          @releases.clear
          @rows.each_key do |id|
            status(id, 'checking', CHECKING_MESSAGE) if eligible_for_check?(id) && !@batch[:failed].include?(id)
          end
          publish
          request_catalog(token, legacy: false)
          true
        end

        def install(id, intent = 'update')
          return false unless (id.is_a?(String) || id.is_a?(Symbol)) && OFFER_PHASE.key?(intent) &&
                              !@check && !@install_job && !active_batch? && !warehouse?

          refresh_inventory
          id = id.to_s
          release = offer(id, intent)
          release ? start_download(id, release, batch: false) : false
        end

        def install_batch(ids)
          return false unless ids.is_a?(Array) && !@check && !@install_job && !active_batch? && !warehouse?

          refresh_inventory
          requested = ids.each_with_object({}) do |id, selected|
            selected[id.to_s] = true if id.is_a?(String) || id.is_a?(Symbol)
          end
          offers = @rows.each_key.with_object({}) do |id, accepted|
            next unless requested.key?(id)

            release = offer(id, 'install')
            accepted[id] = release if release
          end
          return false if offers.empty?

          @batch_offers = offers
          @batch = { phase: 'running', pending: offers.keys, installed: [], failed: [] }
          advance_batch
          true
        end

        def resume_batch
          return false unless @batch[:phase] == 'paused' && !warehouse? && !busy?

          @batch[:phase] = 'running'
          advance_batch
          true
        end

        def retry_batch
          return false unless @batch[:phase] == 'finished' && @batch[:failed].any? && !@check && !@install_job && !warehouse?

          @batch[:phase] = 'running'
          @batch[:pending] = @batch[:failed]
          @batch[:failed] = []
          advance_batch
          true
        end

        private

        def set_products(products)
          @products = @rows.each_with_object(products.dup) do |(id, row), current|
            if row[:phase] == 'installed' || @batch[:failed].include?(id)
              current[id] ||= @products.fetch(id)
            end
          end
          @rows = @products.each_with_object({}) do |(id, product), rows|
            row = @rows[id] || { id: id, presence: 'unknown', installed: nil, version: nil,
                                 phase: 'idle', message: PRESENCE_MESSAGES.fetch('unknown'), notes: nil }
            rows[id] = row.merge!(name: product.fetch(:name), purpose: product.fetch(:purpose))
          end
        end

        def host
          version = Sketchup.version.to_s[/\A[0-9]+(?=\.|\z)/].to_i
          [PLATFORMS[Sketchup.platform], version < 100 ? version + 2000 : version]
        rescue StandardError, ScriptError
          [nil, nil]
        end

        def inventory_records
          records = @inventory ? @inventory.call : Inventory.read(@products)
          records.is_a?(Hash) ? records : {}
        rescue StandardError, ScriptError
          {}
        end

        def inventory_state(records, id)
          record = records.fetch(id, nil)
          return ['unknown', nil] unless record.is_a?(Hash)
          if [:presence, :version].any? do |key|
            record.key?(key) && record.key?(key.to_s) && record.fetch(key) != record.fetch(key.to_s)
          end
            return ['unknown', nil]
          end

          reported = record.fetch(:presence) { record.fetch('presence', nil) }
          raw_version = record.fetch(:version) { record.fetch('version', nil) }
          presence = PRESENCES.find { |value| value == reported } if reported.is_a?(String)
          presence ||= 'unknown'
          # Absence must be explicit and cannot accompany evidence of a version.
          presence = 'unknown' if presence == 'missing' && !raw_version.nil?
          version = raw_version.dup.force_encoding(Encoding::UTF_8).scrub if raw_version.is_a?(String)
          [presence, version]
        rescue StandardError, ScriptError
          ['unknown', nil]
        end

        def local_state(row)
          row.values_at(:presence, :installed)
        end

        def refresh_inventory
          records = inventory_records
          platform, year = host
          @rows.each do |id, row|
            presence, version = inventory_state(records, id)
            product = @products.fetch(id)
            compatible = !year.nil? && year >= product.fetch(:min_sketchup) && product.fetch(:platforms).include?(platform)
            next if row.values_at(:presence, :installed, :compatible) == [presence, version, compatible]

            row[:presence] = presence
            row[:installed] = version
            row[:compatible] = compatible
            # The installer can load an extension immediately. Its row still
            # stays pending until this service is recreated after restarting.
            next if row[:phase] == 'installed'
            if @install_job && @install_job[:id] == id
              @install_job[:inventory_changed] = true
              next
            end

            @releases.delete(id)
            reset_local_phase(id, row) unless @batch[:failed].include?(id) && row[:phase] == 'error'
          end
        end

        def reset_local_phase(id, row)
          if !row[:compatible]
            status(id, 'incompatible', INCOMPATIBLE_MESSAGE)
          elsif row[:presence] == 'loaded' && !ExtensionConsole.version_parts(id, row[:installed])
            status(id, 'error', INSTALLED_INVALID)
          elsif @check && eligible_for_check?(id)
            status(id, 'checking', CHECKING_MESSAGE)
          else
            status(id, 'idle', PRESENCE_MESSAGES[row[:presence]])
          end
        end

        def eligible_for_check?(id)
          row = @rows.fetch(id)
          row[:phase] != 'installed' && row[:compatible] &&
            (row[:presence] == 'missing' || (row[:presence] == 'loaded' && ExtensionConsole.version_parts(id, row[:installed])))
        end

        def request_catalog(token, legacy:)
          url = legacy ? GithubHttp::LEGACY_CATALOG_URL : GithubHttp::CATALOG_URL
          fetch(url, META_LIMIT, :catalog) { |body, error| complete_check(token, body, error, legacy: legacy) }
        rescue StandardError, ScriptError
          complete_check(token, nil, GithubHttp::CONNECTION_ERROR, legacy: legacy)
        end

        def complete_check(token, body, error, legacy:)
          return unless @check.equal?(token)

          if error && !legacy && !warehouse?
            request_catalog(@check = Object.new, legacy: true)
            return
          end

          refresh_inventory
          @check = nil
          begin
            raise UpdateError, WAREHOUSE_MESSAGE if warehouse?
            raise UpdateError, error if error

            products, releases = parse_catalog(body, legacy: legacy)
            set_products(products)
            refresh_inventory
            ids = products.keys.select { |id| eligible_for_check?(id) }
            ids.group_by { |id| products.fetch(id).fetch(:repo) }.each do |repo, products_for_repo|
              release = releases.fetch(repo)
              validate_release(repo, release)
              products_for_repo.each { |id| update_offer(id, repo, release) }
            rescue UpdateError => problem
              products_for_repo.each { |id| status(id, 'error', problem.message) }
            end
          rescue UpdateError => problem
            @rows.each_key do |id|
              status(id, 'error', problem.message) if eligible_for_check?(id) && !@batch[:failed].include?(id)
            end
          end
          publish
        end

        def parse_catalog(body, legacy:)
          text = body.dup.force_encoding(Encoding::UTF_8) if body.is_a?(String)
          raise UpdateError, CATALOG_READ_ERROR unless text && text.valid_encoding?

          catalog = JSON.parse(text, object_class: CatalogObject)
          expected_schema, expected_fields = legacy ? [1, 2] : [2, 3]
          unless catalog.is_a?(Hash) && catalog.size == expected_fields && catalog['schema'].eql?(expected_schema)
            raise UpdateError, CATALOG_FORMAT_ERROR
          end

          releases = catalog['releases']
          unless releases.is_a?(Hash) && releases.size == REPOSITORIES.size && REPOSITORIES.all? { |repo| releases.key?(repo) }
            raise UpdateError, CATALOG_FORMAT_ERROR
          end

          products = if legacy
                       # V4 supplies release assets only. Keep any trusted V2 restrictions for its known products.
                       @products.select { |id, _product| DEFAULT_PRODUCTS.key?(id) }
                     else
                       parse_products(catalog['products'])
                     end
          [products, releases]
        rescue JSON::ParserError, TypeError, EncodingError
          raise UpdateError, CATALOG_READ_ERROR
        end

        def parse_products(items)
          raise UpdateError, CATALOG_FORMAT_ERROR unless items.is_a?(Array)

          products = {}
          loaders = {}
          registered_names = {}
          items.each do |item|
            unless item.is_a?(Hash) && item.keys.sort == PRODUCT_FIELDS
              raise UpdateError, CATALOG_FORMAT_ERROR
            end

            id, loader, name, registered, purpose, repo, platforms, minimum =
              item.values_at('id', 'loader', 'name', 'registered_name', 'purpose', 'repo', 'platforms', 'min_sketchup')
            unless id.is_a?(String) && id.ascii_only? && PRODUCT_ID.match?(id) && id != 'console' && !products.key?(id) &&
                   loader.is_a?(String) && loader.ascii_only? && PRODUCT_LOADER.match?(loader) &&
                   loader != 'studiox4_console' && !loaders.key?(loader) &&
                   [name, registered, purpose].all? { |value| value.is_a?(String) && value.valid_encoding? && !value.strip.empty? } &&
                   !registered_names.key?(registered) && platforms.is_a?(Array) && platforms.any? &&
                   (platforms - PLATFORMS.values).empty? && platforms.uniq == platforms &&
                   minimum.is_a?(Integer) && minimum.between?(MIN_SKETCHUP, 9999)
              raise UpdateError, CATALOG_FORMAT_ERROR
            end

            known = DEFAULT_PRODUCTS[id]
            identity = known ? known.values_at(:loader, :registered_name, :repo) : [loader, registered, FAMILY_REPO]
            raise UpdateError, CATALOG_FORMAT_ERROR unless [loader, registered, repo] == identity

            products[id] = { name: name, registered_name: registered, loader: loader, purpose: purpose,
                             repo: repo, platforms: platforms, min_sketchup: minimum }.freeze
            loaders[loader] = true
            registered_names[registered] = true
          end
          raise UpdateError, CATALOG_FORMAT_ERROR unless DEFAULT_PRODUCTS.keys.all? { |id| products.key?(id) }

          { 'renderer' => products.delete('renderer') }.merge(products)
        end

        def validate_release(repo, item)
          # A JSON parser can decode escaped Unicode into invalid UTF-8 even after validating the input bytes.
          unless item.is_a?(Hash) && item['draft'] == false && item['prerelease'] == false &&
                 item['tag_name'].is_a?(String) && item['tag_name'].ascii_only? && item['assets'].is_a?(Array) &&
                 (item['body'].nil? || item['body'].is_a?(String))
            raise UpdateError, 'GitHub 正式發行資料無效。'
          end

          tag = item['tag_name']
          valid_tag = if repo == FAMILY_REPO
                        date = FAMILY_TAG_MATCH.match(tag)
                        date && Date.valid_date?(*date.captures.map(&:to_i))
                      elsif repo == RENDERER_REPO
                        tag.start_with?('v') && ExtensionConsole.version_parts('renderer', tag.delete_prefix('v'))
                      else
                        tag.start_with?('v') && ExtensionConsole.version_parts('face_tiles', tag.delete_prefix('v'))
                      end
          raise UpdateError, 'GitHub 正式發行的版本標籤無效。' unless valid_tag
        end

        def update_offer(id, repo, item)
          release = select_asset(id, repo, item)
          row = @rows.fetch(id)
          installed = row[:installed]
          case row[:presence]
          when 'missing'
            @releases[id] = release.merge(intent: 'install', from: local_state(row))
            status(id, 'installable', "可安裝 v#{release[:version]}。", release)
          when 'loaded'
            if ExtensionConsole.newer?(id, release[:version], installed)
              @releases[id] = release.merge(intent: 'update', from: local_state(row))
              status(id, 'available', "可更新至 v#{release[:version]}。", release)
            else
              @releases.delete(id)
              status(id, 'current', "目前使用 v#{installed}，沒有較新的正式版本。", release)
            end
          end
        rescue UpdateError => error
          @releases.delete(id)
          status(id, 'error', error.message)
        end

        def select_asset(id, repo, item)
          prefix = @products.fetch(id).fetch(:loader).tr('_', '-')
          names = id == 'renderer' ? RENDERER_ASSET_MATCH : /\A#{Regexp.escape(prefix)}-v(#{SEMVER})\.rbz\z/
          tag = item.fetch('tag_name')
          candidates = item.fetch('assets').each_with_object([]) do |asset, found|
            next unless asset.is_a?(Hash)

            name = asset['name']
            next unless name.is_a?(String) && name.ascii_only?

            name_match = names.match(name)
            next unless name_match

            version = name_match[1]
            next if repo != FAMILY_REPO && "v#{version}" != tag

            found << [version, asset]
          end
          latest = candidates.max_by { |version, _asset| ExtensionConsole.version_parts(id, version) }
          unless latest && candidates.count { |version, _asset| version == latest.first } == 1
            raise UpdateError, '正式發行缺少唯一的官方安裝包。'
          end

          version, asset = latest
          name = asset.fetch('name')
          url = "https://github.com/#{repo}/releases/download/#{tag}/#{name}"
          size = asset['size']
          digest_text = asset['digest']
          digest = DIGEST_MATCH.match(digest_text) if digest_text.is_a?(String) && digest_text.ascii_only?
          unless asset['state'] == 'uploaded' && asset['browser_download_url'] == url &&
                 size.is_a?(Integer) && size.between?(1, ASSET_LIMIT) && digest
            raise UpdateError, '官方安裝包的下載位址、大小或 SHA-256 驗證資料無效。'
          end

          body = item['body']
          { version: version, name: name, url: url, size: size,
            digest: digest[1], notes: body.is_a?(String) ? body.scrub.strip : '' }
        end

        def offer(id, intent)
          release = @releases[id]
          release if @rows.dig(id, :phase) == OFFER_PHASE.fetch(intent) && release && release[:intent] == intent
        end

        def active_batch?
          %w[running paused].include?(@batch[:phase])
        end

        def advance_batch
          return if @advancing_batch

          @advancing_batch = true
          begin
            while @batch[:phase] == 'running' && !@install_job
              id = @batch[:pending].first
              start_download(id, @batch_offers.fetch(id), batch: true)
            end
          ensure
            @advancing_batch = false
          end
        end

        def start_download(id, release, batch:)
          job = @install_job = { id: id, release: release, batch: batch, waiting: true, inventory_changed: false }
          outcome = installation_hold(job)
          unless outcome
            status(id, 'downloading', '正在下載並核對安裝包…', release)
            publish
            outcome = installation_hold(job)
          end
          if outcome
            finish_install(job, outcome)
            return false
          end

          begin
            fetch(release[:url], release[:size], :asset) { |body, error| complete_download(job, body, error) }
          rescue StandardError, ScriptError
            complete_download(job, nil, GithubHttp::CONNECTION_ERROR)
          end
          true
        end

        def complete_download(job, bytes, error)
          return unless @install_job.equal?(job) && job[:waiting]

          job[:waiting] = false
          id = job.fetch(:id)
          release = job.fetch(:release)
          begin
            outcome = install_download(job, bytes, error)
          rescue UpdateError => problem
            status(id, 'error', problem.message, release)
          rescue Interrupt
            status(id, 'error', '安裝已取消，可重新檢查更新。', release)
          rescue Exception => problem # SketchUp can raise a plain Exception during archive extraction.
            raise unless problem.instance_of?(Exception) || problem.is_a?(StandardError) || problem.is_a?(ScriptError)

            status(id, 'error', 'SketchUp 無法完成安裝，請重新檢查更新。', release)
          ensure
            finish_install(job, outcome || :failed)
          end
        end

        def install_download(job, bytes, error)
          id = job.fetch(:id)
          release = job.fetch(:release)
          raise UpdateError, error if error
          unless bytes.is_a?(String) && bytes.bytesize == release[:size] &&
                 Digest::SHA256.hexdigest(bytes) == release[:digest]
            raise UpdateError, '下載檔案未通過大小與 SHA-256 核對，請重新檢查更新。'
          end

          hold = installation_hold(job)
          return hold if hold

          status(id, 'installing', '正在安裝外掛…', release)
          publish
          hold = installation_hold(job)
          return hold if hold

          Dir.mktmpdir('studiox4-modeling-update-') do |directory|
            path = File.join(directory, release[:name])
            File.binwrite(path, bytes)
            hold = installation_hold(job)
            return hold if hold

            raise UpdateError, 'SketchUp 安裝失敗，請重新檢查更新。' unless install_archive(path)
          end
          status(id, 'installed', "已安裝 v#{release[:version]}。儲存模型後，請重新啟動 SketchUp。", release)
          :installed
        end

        def installation_hold(job)
          refresh_inventory
          id = job.fetch(:id)
          release = job.fetch(:release)
          row = @rows.fetch(id)
          if warehouse?
            status(id, 'error', WAREHOUSE_MESSAGE, release)
            return :paused
          end
          unless row[:compatible]
            status(id, job[:batch] ? 'error' : 'incompatible', INCOMPATIBLE_MESSAGE, release)
            return :failed
          end
          if job[:inventory_changed] || local_state(row) != release[:from]
            if job[:batch]
              status(id, 'error', INVENTORY_CHANGED, release)
            elsif release[:intent] == 'update' && row[:presence] == 'loaded' &&
               ExtensionConsole.version_parts(id, row[:installed]) && !ExtensionConsole.newer?(id, release[:version], row[:installed])
              status(id, 'current', "目前使用 v#{row[:installed]}，沒有較新的正式版本。", release)
            elsif eligible_for_check?(id)
              status(id, 'error', INVENTORY_CHANGED)
            else
              reset_local_phase(id, row)
            end
            return :failed
          end
          if busy?
            status(id, OFFER_PHASE.fetch(release[:intent]), BUSY_MESSAGE, release)
            return :paused
          end

          nil
        end

        def finish_install(job, outcome)
          @install_job = nil
          id = job.fetch(:id)
          @releases.delete(id) unless outcome == :paused
          if job[:batch]
            if outcome == :paused
              @batch[:phase] = 'paused'
            else
              @batch[:pending].shift
              @batch.fetch(outcome) << id
              @batch_offers.delete(id) if outcome == :installed
              @batch[:phase] = 'finished' if @batch[:pending].empty?
            end
          elsif outcome == :installed && @batch[:failed].delete(id)
            @batch[:installed] << id
            @batch_offers.delete(id)
          end
          publish
          advance_batch if job[:batch] && @batch[:phase] == 'running'
        end

        def status(id, phase, message, release = nil)
          row = @rows[id]
          return unless row

          row.merge!(phase: phase, message: message, version: release && release[:version],
                     notes: release && release[:notes])
        end

        def busy?
          @busy.call
        rescue StandardError, ScriptError
          true
        end

        def warehouse?
          @warehouse.call
        rescue StandardError, ScriptError
          true
        end

        def publish
          return if @publishing

          begin
            @publishing = true
            @publish.call
          rescue StandardError
            # Closing the window does not cancel a download or reset review state.
          ensure
            @publishing = false
          end
        end

        def fetch(url, limit, kind, &complete)
          @http.fetch(url, limit, kind, &complete)
        end

        def install_archive(path)
          Sketchup.install_from_archive(path, false)
        end
      end
    end
  end
end
