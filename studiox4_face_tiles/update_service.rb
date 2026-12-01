# frozen_string_literal: true

require 'date'
require 'digest'
require 'json'
require 'tmpdir'
require 'uri'

module StudioX4
  module ModelingUpdatesV2
    unless const_defined?(:Service, false)
      class UpdateError < StandardError; end

      # Keep the native request alive until the callback or deadline. SketchUp
      # owns TLS and the OS proxy configuration. Validate every exposed redirect.
      class GithubHttp
        API_HOSTS = %w[api.github.com].freeze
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
          hosts = kind == :release ? API_HOSTS : ASSET_HOSTS
          if uri.is_a?(URI::HTTPS) && hosts.include?(uri.host&.downcase) &&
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
                              'Accept' => flight[:kind] == :release ? 'application/vnd.github+json' : 'application/octet-stream' }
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
        NUM = '(?:0|[1-9][0-9]*)'
        SEMVER = "#{NUM}\\.#{NUM}\\.#{NUM}"
        VERSION_MATCH = /\A#{SEMVER}\z/
        FAMILY_TAG_MATCH = /\Av([0-9]{4})\.(#{NUM})\.(#{NUM})(?:\.#{NUM})?\z/
        DIGEST_MATCH = /\Asha256:([a-f0-9]{64})\z/
        META_LIMIT = 512 * 1024
        ASSET_LIMIT = 64 * 1024 * 1024
        TITLES = {
          'face_tiles' => 'X4面磁磚分割系統',
          'fillet' => 'X4圓角倒角系統',
          'louvres' => 'X4格柵/百葉系統',
          'tubes' => 'X4線轉管系統'
        }.freeze
        PRESENCES = %w[loaded missing disabled unloaded unknown].freeze
        OFFER_PHASE = { 'install' => 'installable', 'update' => 'available' }.freeze
        PRESENCE_MESSAGES = {
          'missing' => '尚未安裝。檢查正式發行後可單獨安裝。',
          'disabled' => '已停用，將保留停用設定。啟用並載入後才可更新。',
          'unloaded' => '已安裝但未載入。請重新開啟 SketchUp 或在擴充功能管理員檢查。',
          'unknown' => '無法確認本機安裝狀態。請在擴充功能管理員檢查。'
        }.freeze
        BUSY_MESSAGE = '目前有建模工作正在執行，完成後可再安裝或更新。'
        INSTALLED_INVALID = '讀不到有效的已載入版本。'
        INVENTORY_CHANGED = '本機安裝狀態已變更，請重新檢查正式發行。'

        def initialize(inventory:, busy:, publish:)
          @inventory = inventory
          @busy = busy
          @publish = publish
          @http = GithubHttp.new
          @rows = TITLES.each_with_object({}) do |(id, name), rows|
            rows[id] = { id: id, name: name, presence: 'unknown', installed: nil, version: nil,
                         phase: 'idle', message: PRESENCE_MESSAGES.fetch('unknown'), notes: nil }
          end
          @checks = {}
          @releases = {}
          @install_job = nil
        end

        def state
          refresh_inventory
          rows = @rows.values.map do |row|
            row.transform_values { |value| value.is_a?(String) ? value.dup : value }
          end
          { rows: rows, checking: !@checks.empty?, installing: !@install_job.nil? }
        end

        def check
          return false unless @checks.empty? && !@install_job

          refresh_inventory
          ids = @rows.keys.select { |id| eligible_for_check?(id) }
          repositories = ids.map { |id| repository(id) }.uniq
          if repositories.empty?
            publish
            return false
          end

          # Reserve every repository before notifying the window or starting
          # requests, including hosts whose callbacks run immediately.
          repositories.each { |repo| @checks[repo] = Object.new }
          ids.each do |id|
            @releases.delete(id)
            status(id, 'checking', '正在檢查 GitHub 正式版本…')
          end
          publish
          repositories.each do |repo|
            token = @checks.fetch(repo)
            url = "https://api.github.com/repos/#{repo}/releases/latest"
            begin
              fetch(url, META_LIMIT, :release) { |body, error| complete_check(repo, token, body, error) }
            rescue StandardError, ScriptError
              complete_check(repo, token, nil, GithubHttp::CONNECTION_ERROR)
            end
          end
          true
        end

        def install(id, intent = 'update')
          return false unless (id.is_a?(String) || id.is_a?(Symbol)) && OFFER_PHASE.key?(intent) &&
                              @checks.empty? && !@install_job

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
          id == 'face_tiles' ? TILES_REPO : FAMILY_REPO
        end

        def version_parts(value)
          value.split('.').map(&:to_i) if value.is_a?(String) && VERSION_MATCH.match?(value)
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
          if row[:presence] == 'loaded' && !version_parts(row[:installed])
            status(id, 'error', INSTALLED_INVALID)
          elsif @checks.key?(repository(id)) && eligible_for_check?(id)
            status(id, 'checking', '正在檢查 GitHub 正式版本…')
          else
            status(id, 'idle', PRESENCE_MESSAGES[row[:presence]])
          end
        end

        def eligible_for_check?(id)
          row = @rows.fetch(id)
          row[:phase] != 'installed' &&
            (row[:presence] == 'missing' || (row[:presence] == 'loaded' && version_parts(row[:installed])))
        end

        def complete_check(repo, token, body, error)
          return unless @checks[repo].equal?(token)

          refresh_inventory
          @checks.delete(repo)
          ids = @rows.keys.select { |id| repository(id) == repo && eligible_for_check?(id) }
          begin
            raise UpdateError, error if error

            release = parse_release(repo, body)
            ids.each { |id| update_offer(id, repo, release) }
          rescue UpdateError => problem
            ids.each { |id| status(id, 'error', problem.message) }
          end
          publish
        end

        def parse_release(repo, body)
          text = body.dup.force_encoding(Encoding::UTF_8) if body.is_a?(String)
          unless text && text.valid_encoding?
            raise UpdateError, '無法讀取 GitHub 正式發行資料，請重新檢查。'
          end

          item = JSON.parse(text)
          unless item.is_a?(Hash) && item['draft'] == false && item['prerelease'] == false &&
                 item['tag_name'].is_a?(String) && item['assets'].is_a?(Array)
            raise UpdateError, 'GitHub 正式發行資料無效。'
          end

          tag = item['tag_name']
          valid_tag = if repo == TILES_REPO
                        tag.start_with?('v') && version_parts(tag[1..-1])
                      else
                        date = FAMILY_TAG_MATCH.match(tag)
                        date && Date.valid_date?(*date.captures.map(&:to_i))
                      end
          raise UpdateError, 'GitHub 正式發行的版本標籤無效。' unless valid_tag

          item
        rescue JSON::ParserError, TypeError, EncodingError
          raise UpdateError, '無法讀取 GitHub 正式發行資料，請重新檢查。'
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
            if newer?(release[:version], installed)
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
          prefix = "studiox4-#{id.tr('_', '-')}"
          names = /\A#{Regexp.escape(prefix)}-v(#{SEMVER})\.rbz\z/
          tag = item.fetch('tag_name')
          candidates = item.fetch('assets').each_with_object([]) do |asset, found|
            next unless asset.is_a?(Hash) && asset['name'].is_a?(String)

            name_match = names.match(asset['name'])
            next unless name_match

            version = name_match[1]
            next if repo == TILES_REPO && "v#{version}" != tag

            found << [version, asset]
          end
          latest = candidates.max_by { |version, _asset| version_parts(version) }
          unless latest && candidates.count { |version, _asset| version == latest.first } == 1
            raise UpdateError, '正式發行缺少唯一的官方安裝包。'
          end

          version, asset = latest
          name = asset.fetch('name')
          url = "https://github.com/#{repo}/releases/download/#{tag}/#{name}"
          size = asset['size']
          digest = DIGEST_MATCH.match(asset['digest']) if asset['digest'].is_a?(String)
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

            status(id, 'installing', '正在安裝新版…', release)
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
               version_parts(row[:installed]) && !newer?(release[:version], row[:installed])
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

        def newer?(target, installed)
          (version_parts(target) <=> version_parts(installed)) == 1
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
