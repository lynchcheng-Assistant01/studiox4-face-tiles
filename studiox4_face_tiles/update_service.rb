# frozen_string_literal: true

require 'date'
require 'digest'
require 'json'
require 'tmpdir'
require 'uri'

module StudioX4
  module ExtensionCatalogV4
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
        LOADER_IDS = PRODUCTS.transform_values { |product| product.fetch(:loader) }.invert.freeze
        REGISTERED_IDS = PRODUCTS.transform_values do |product|
          product.fetch(:registered_name, product.fetch(:name))
        end.invert.freeze

        def self.read
          loaded = StudioX4.modeling_update_versions
          registry = registered_extensions
          files = plugin_files
          PRODUCTS.each_key.with_object({}) do |id, result|
            result[id] = local_state(id, loaded[id], registry && registry[id], !registry.nil?, files)
          end
        end

        def self.registered_extensions
          groups = {}
          Sketchup.extensions.each do |extension|
            path = extension.respond_to?(:extension_path) ? extension.extension_path : nil
            basename = File.basename(path.to_s.tr('\\', '/')).downcase
            loader = basename.sub(RUBY_EXTENSION, '')
            id = LOADER_IDS[loader] unless loader == basename
            id ||= REGISTERED_IDS[extension.name]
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
          PRODUCTS.each_with_object({}) do |(id, product), files|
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
          version if ExtensionCatalogV4.version_parts(id, version)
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
          return disk_version unless ExtensionCatalogV4.version_parts(id, registered)

          ExtensionCatalogV4.newer?(id, disk_version, registered) ? disk_version : registered
        end

        def self.loaded_state(id, running, installed)
          if ExtensionCatalogV4.newer?(id, installed, running)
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
        CATALOG_URL = 'https://raw.githubusercontent.com/lynchcheng-Assistant01/studiox4-sketchup-tools/main/catalog/releases.json'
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
          return uri if kind == :catalog && uri.to_s == CATALOG_URL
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

        def initialize(inventory:, busy:, publish:)
          @inventory = inventory
          @busy = busy
          @publish = publish
          @http = GithubHttp.new
          @rows = PRODUCTS.each_with_object({}) do |(id, product), rows|
            rows[id] = { id: id, name: product.fetch(:name), presence: 'unknown', installed: nil, version: nil,
                         phase: 'idle', message: PRESENCE_MESSAGES.fetch('unknown'), notes: nil }
          end
          @check = nil
          @releases = {}
          @install_job = nil
        end

        def state
          refresh_inventory
          rows = @rows.values.map do |row|
            row.transform_values { |value| value.is_a?(String) ? value.dup : value }
          end
          { rows: rows, checking: !@check.nil?, installing: !@install_job.nil? }
        end

        def install_locked?(id)
          %w[installing installed].include?(@rows.dig(id, :phase))
        end

        def check
          return false if @check || @install_job

          refresh_inventory
          ids = @rows.keys.select { |id| eligible_for_check?(id) }
          if ids.empty?
            publish
            return false
          end

          token = @check = Object.new
          ids.each do |id|
            @releases.delete(id)
            status(id, 'checking', CHECKING_MESSAGE)
          end
          publish
          begin
            fetch(GithubHttp::CATALOG_URL, META_LIMIT, :catalog) { |body, error| complete_check(token, body, error) }
          rescue StandardError, ScriptError
            complete_check(token, nil, GithubHttp::CONNECTION_ERROR)
          end
          true
        end

        def install(id, intent = 'update')
          return false unless (id.is_a?(String) || id.is_a?(Symbol)) && OFFER_PHASE.key?(intent) &&
                              !@check && !@install_job

          refresh_inventory
          id = id.to_s
          row = @rows[id]
          release = @releases[id]
          phase = OFFER_PHASE.fetch(intent)
          return false unless row && row[:phase] == phase && release && release[:intent] == intent
          if busy?
            status(id, phase, BUSY_MESSAGE, release)
            publish
            return false
          end

          job = { id: id, release: release, waiting: true, inventory_changed: false }
          @install_job = job
          status(id, 'downloading', '正在下載並核對安裝包…', release)
          publish
          unless ready_to_install?(job)
            @install_job = nil
            publish
            return false
          end

          begin
            fetch(release[:url], release[:size], :asset) { |body, error| complete_download(job, body, error) }
          rescue StandardError, ScriptError
            complete_download(job, nil, GithubHttp::CONNECTION_ERROR)
          end
          true
        end

        private

        def repository(id)
          return TILES_REPO if id == 'face_tiles'
          return RENDERER_REPO if id == 'renderer'

          FAMILY_REPO
        end

        def inventory_records
          records = @inventory.call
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
          @rows.each do |id, row|
            presence, version = inventory_state(records, id)
            next if local_state(row) == [presence, version]

            row[:presence] = presence
            row[:installed] = version
            # The installer can load an extension immediately. Its row still
            # stays pending until this service is recreated after restarting.
            next if row[:phase] == 'installed'
            if @install_job && @install_job[:id] == id
              @install_job[:inventory_changed] = true
              next
            end

            @releases.delete(id)
            reset_local_phase(id, row)
          end
        end

        def reset_local_phase(id, row)
          if row[:presence] == 'loaded' && !ExtensionCatalogV4.version_parts(id, row[:installed])
            status(id, 'error', INSTALLED_INVALID)
          elsif @check && eligible_for_check?(id)
            status(id, 'checking', CHECKING_MESSAGE)
          else
            status(id, 'idle', PRESENCE_MESSAGES[row[:presence]])
          end
        end

        def eligible_for_check?(id)
          row = @rows.fetch(id)
          row[:phase] != 'installed' &&
            (row[:presence] == 'missing' || (row[:presence] == 'loaded' && ExtensionCatalogV4.version_parts(id, row[:installed])))
        end

        def complete_check(token, body, error)
          return unless @check.equal?(token)

          refresh_inventory
          @check = nil
          ids = @rows.keys.select { |id| eligible_for_check?(id) }
          begin
            raise UpdateError, error if error

            releases = parse_catalog(body)
            ids.group_by { |id| repository(id) }.each do |repo, products|
              release = releases.fetch(repo)
              validate_release(repo, release)
              products.each { |id| update_offer(id, repo, release) }
            rescue UpdateError => problem
              products.each { |id| status(id, 'error', problem.message) }
            end
          rescue UpdateError => problem
            ids.each { |id| status(id, 'error', problem.message) }
          end
          publish
        end

        def parse_catalog(body)
          text = body.dup.force_encoding(Encoding::UTF_8) if body.is_a?(String)
          raise UpdateError, CATALOG_READ_ERROR unless text && text.valid_encoding?

          catalog = JSON.parse(text, object_class: CatalogObject)
          unless catalog.is_a?(Hash) && catalog.size == 2 && catalog['schema'].eql?(1)
            raise UpdateError, CATALOG_FORMAT_ERROR
          end

          releases = catalog['releases']
          unless releases.is_a?(Hash) && releases.size == REPOSITORIES.size && REPOSITORIES.all? { |repo| releases.key?(repo) }
            raise UpdateError, CATALOG_FORMAT_ERROR
          end

          releases
        rescue JSON::ParserError, TypeError, EncodingError
          raise UpdateError, CATALOG_READ_ERROR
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
                        tag.start_with?('v') && ExtensionCatalogV4.version_parts('renderer', tag.delete_prefix('v'))
                      else
                        tag.start_with?('v') && ExtensionCatalogV4.version_parts('face_tiles', tag.delete_prefix('v'))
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
            if ExtensionCatalogV4.newer?(id, release[:version], installed)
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
          prefix = PRODUCTS.fetch(id).fetch(:loader).tr('_', '-')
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
          latest = candidates.max_by { |version, _asset| ExtensionCatalogV4.version_parts(id, version) }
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

        def complete_download(job, bytes, error)
          return unless @install_job.equal?(job) && job[:waiting]

          job[:waiting] = false
          id = job.fetch(:id)
          release = job.fetch(:release)
          begin
            raise UpdateError, error if error
            unless bytes.is_a?(String) && bytes.bytesize == release[:size] &&
                   Digest::SHA256.hexdigest(bytes) == release[:digest]
              raise UpdateError, '下載檔案未通過大小與 SHA-256 核對，請重新檢查更新。'
            end
            return unless ready_to_install?(job)

            status(id, 'installing', '正在安裝外掛…', release)
            publish
            return unless ready_to_install?(job)

            Dir.mktmpdir('studiox4-modeling-update-') do |directory|
              path = File.join(directory, release[:name])
              File.binwrite(path, bytes)
              return unless ready_to_install?(job)
              raise UpdateError, 'SketchUp 安裝失敗，請重新檢查更新。' unless install_archive(path)
            end
            @releases.delete(id)
            status(id, 'installed', "已安裝 v#{release[:version]}。儲存模型後，請重新啟動 SketchUp。", release)
          rescue UpdateError => problem
            @releases.delete(id)
            status(id, 'error', problem.message, release)
          rescue Interrupt
            @releases.delete(id)
            status(id, 'error', '安裝已取消，可重新檢查更新。', release)
          rescue Exception => problem # SketchUp can raise a plain Exception during archive extraction.
            raise unless problem.instance_of?(Exception) || problem.is_a?(StandardError) || problem.is_a?(ScriptError)

            @releases.delete(id)
            status(id, 'error', 'SketchUp 無法完成安裝，請重新檢查更新。', release)
          ensure
            @install_job = nil
            publish
          end
        end

        def ready_to_install?(job)
          refresh_inventory
          id = job.fetch(:id)
          release = job.fetch(:release)
          row = @rows.fetch(id)
          if job[:inventory_changed] || local_state(row) != release[:from]
            @releases.delete(id)
            if release[:intent] == 'update' && row[:presence] == 'loaded' &&
               ExtensionCatalogV4.version_parts(id, row[:installed]) && !ExtensionCatalogV4.newer?(id, release[:version], row[:installed])
              status(id, 'current', "目前使用 v#{row[:installed]}，沒有較新的正式版本。", release)
            elsif eligible_for_check?(id)
              status(id, 'error', INVENTORY_CHANGED)
            else
              reset_local_phase(id, row)
            end
            return false
          end
          if busy?
            status(id, OFFER_PHASE.fetch(release[:intent]), BUSY_MESSAGE, release)
            return false
          end

          true
        end

        def status(id, phase, message, release = nil)
          row = @rows[id]
          return unless row

          row.merge!(phase: phase, message: message, version: release && release[:version],
                     notes: release && release[:notes])
        end

        def busy?
          @busy.call
        rescue StandardError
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
