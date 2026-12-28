require_relative 'common'
require_relative 'constants'

require 'digest'
require 'fileutils'
require 'json'
require 'net/http'
require 'open3'
require 'openssl'
require 'shellwords'
require 'socket'
require 'timeout'
require 'tmpdir'
require 'uri'

module Utils

  # General

  def self.wait(cond = nil, timeout: 30, sleep_interval: 3)
    return Kernel.sleep(cond) if cond.is_a?(Integer)
    return Timeout.timeout(timeout) { yield } if block_given?
    return Kernel.sleep(timeout) if cond.nil?

    begin Timeout.timeout(timeout) do
        begin uri = URI.parse(cond.to_s); rescue; end
        loop do Logs.info("[wait] #{cond}")
          if uri.is_a?(URI::HTTP)
            http = Net::HTTP.new(uri.host, uri.port)
            http.use_ssl = (uri.scheme == 'https')
            http.verify_mode = OpenSSL::SSL::VERIFY_NONE if http.use_ssl?
            begin break true if http.get(uri.path.empty? ? '/' : uri.path).code.to_i < 500
            rescue; end
          else
            host, port = cond.split(':', 2); port = (port || '80').to_i
            begin Socket.tcp(host, port, connect_timeout: sleep_interval) { |sock| sock.close }; break true
            rescue; end
          end
          sleep sleep_interval
        end
    end; rescue Timeout::Error; return false; end end

  # System

  def self.arch
    { 'x86_64'=>'amd64', 'aarch64'=>'arm64', 'arm64'=>'arm64', 'armv7l'=>'armv7' }.fetch(`uname -m`.strip, 'amd64')
  end

  def self.read(path = (ENV['PWD'] || Dir.pwd), *parts)
    File.read(parts.empty? ? path : File.expand_path(File.join(*parts.compact.reject(&:empty?).map(&:to_s)), path.or(Dir.pwd)))
  end

  def self.mapping(file)
    JSON.parse(read(ENV['PWD'] || Dir.pwd, file)).each_with_object({}) { |(k, v), hash| hash[k] = v.presence unless v.nil? || (v.respond_to?(:empty?) && v.empty?) }
  rescue Exception => e
    Logs.return("#{file}: #{e.message}", {}, level: :warn )
  end

  def self.snapshot(ctx, data_dir, name: ctx.cookbook_name, restore: false, user: Default.user, group: Default.group, snapshot_dir: Default.snapshot_dir, mode: 0o755)
    return true unless data_dir.present?

    snapshot_dir = "#{snapshot_dir}/#{name}"
    snapshot = File.join(snapshot_dir, "#{name}-#{Time.now.strftime('%y%m%d-%H%M')}.tar.gz")

    md5_dir = ->(path) {
      entries = Dir.glob("#{path}/**/*", File::FNM_DOTMATCH)
      files = entries.reject { |f| File.directory?(f) || File.symlink?(f) || ['.', '..'].include?(File.basename(f)) || File.basename(f).start_with?('._') }
      Digest::MD5.new.tap { |md5| files.sort.each { |f| File.open(f, 'rb') { |io| md5.update(io.read) } } }.hexdigest  }

    verify = ->(archive, compare_dir) {
      Dir.mktmpdir do |tmp|
        Logs.try!("snapshot extraction", raise: true) do
          system("tar -xzf #{Shellwords.escape(archive)} -C #{Shellwords.escape(tmp)}") or raise("snapshot verification failed")
        end
        raise("verify snapshot failed") unless md5_dir.(tmp) == (Dir.exist?(compare_dir) ? md5_dir.(compare_dir) : '')
      end; true }

    if restore
      latest = Dir[File.join(snapshot_dir, "#{name}-*.tar.gz")].sort.reverse.first
      if latest && ::File.exist?(latest)
        Logs.try!("snapshot verify", raise: true) do
          system("tar -tzf #{Shellwords.escape(latest)} >/dev/null") or raise("tar verify failed")
        end
        FileUtils.rm_rf(data_dir)
        FileUtils.mkdir_p(data_dir)
        Logs.try!("snapshot restore", raise: true) do
          system("tar -xzf #{Shellwords.escape(latest)} -C #{Shellwords.escape(data_dir)}") or raise("tar extract failed")
        end
        FileUtils.chown_R(user, group, data_dir)
        FileUtils.chmod_R(mode, data_dir)
      end
      return true
    end
    return true unless Dir.exist?(data_dir) && !Dir.children(data_dir).empty? # true to be idempotent integrable before installation

    FileUtils.mkdir_p(File.dirname(snapshot))
    Logs.try!("snapshot creation", raise: true) do
      system("tar -czf #{Shellwords.escape(snapshot)} -C #{Shellwords.escape(data_dir)} .") or raise("tar compress failed")
    end

    return verify.(snapshot, data_dir)
  end

  # Remote

  def self.request(uri, method: Net::HTTP::Get, body: nil, headers: {}, user: nil, pass: nil, log: nil, expect: false, raise: true, sensitive: false, verify: OpenSSL::SSL::VERIFY_NONE)
    begin
      request = method.new(uri = URI(uri)); headers.each { |k, v| request[k] = v }
      request.basic_auth(user, pass) if user && pass
      if body and body.is_a?(Hash)
        Constants::HEADER_JSON.each { |k, v| request[k] = v }
        body = body.try(:json).or(body)
      end
      request.body = body

      response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == 'https', verify_mode: verify ) { |http| http.request(request) }
      if response.is_a?(Net::HTTPRedirection) && (location = response['location'])
        response = request(location.start_with?('/') ? "#{uri.scheme}://#{uri.host}#{location}" : URI.join("#{uri.scheme}://#{uri.host}#{uri.path}", location).to_s,
          user: user, pass: pass, headers: headers, method: method, body: body, expect: expect, log: log, raise: raise, sensitive: sensitive, verify: verify)
      end

      message = "#{method} [#{uri}] #{response&.code} #{response&.message} #{'(' + (sensitive ? '[REDACTED]' : body) + ')' if body}"
      Logs.info(message) if log
      if expect
        result = (expect == true ? response.is_a?(Net::HTTPSuccess) : expect.include?(response.code.to_i))
        (raise and not result) ? raise(message) : result
      else return response end
    rescue Exception => e
      message = "[#{uri}] #{e.message}"; raise ? raise(message) : (Logs.error(message); nil)
    end
  end

  def self.proxmox(ctx, path, retry_auth: true)
    host = Env.get(ctx, 'proxmox_host')
    user = Env.get(ctx, 'credentials_user')
    pass = Env.get(ctx, 'credentials_password')
    node = Env.get(ctx, 'proxmox_node')

    @proxmox_tickets ||= {}
    key = [host, user]
    headers = @proxmox_tickets[key]&.then { |t| t[:exp] > Time.now ? t[:headers] : nil }
    unless headers
      response = request("https://#{host}:8006/api2/json/access/ticket", log: "Proxmox: Ticket", method: Net::HTTP::Post,
        body: URI.encode_www_form(username: user, password: pass), headers: Constants::HEADER_FORM, sensitive: true)
      data = Logs.blank!("proxmox auth failed", response.json&.[]('data'))
      headers = { 'Cookie' => "PVEAuthCookie=#{data['ticket']}", 'CSRFPreventionToken' => data['CSRFPreventionToken'] }
      @proxmox_tickets[key] = { headers: headers, exp: Time.now + 1.hours }
    end

    response = request("https://#{host}:8006/api2/json/nodes/#{node}/#{path}", headers: headers)
    if response.code.to_i == 401 && retry_auth
      @proxmox_tickets.delete(key)
      return proxmox(ctx, path, retry_auth: false)
    end
    response.json.then { |d| d.is_a?(Hash) ? d['data'] : nil }
  end

  def self.ssh(id, ip, command = nil, stdin: nil, timeout: 10, key_dir: nil, user: Default.config)
    key_dir ||= ENV['DIR_KEYS'].presence || File.join(ENV['PROXMOX_SHARE'].presence || '/share', '.keys')
    key = File.join(key_dir, id.to_s); label = "ssh #{id} (#{user}@#{ip})"
    return Logs.nil("#{label}: key unavailable") unless File.file?(key) && File.readable?(key)

    args = ['ssh', '-o', "ConnectTimeout=#{timeout}", '-o', 'BatchMode=yes', '-o', 'StrictHostKeyChecking=no', '-i', key, "#{user}@#{ip}"]; args << command if command
    input = stdin.to_s; input += "\n" if stdin && !input.end_with?("\n")
    output, _, status = Open3.capture3(*args, stdin_data: input)
    status.success? ? Logs.debug("#{label}: success") : Logs.warn("#{label}: #{status.signaled? ? "signal #{status.termsig}" : "exit #{status.exitstatus}"}")

    return status.success? if stdin; return nil if status.exitstatus == 255 || (!status.success? && output.empty?); output
  rescue SystemCallError => e
    Logs.error("#{label}: #{e.class}"); stdin ? false : nil
  end

  def self.install(ctx, owner:, repo:, app_dir:, name: nil, version: 'latest', user: Default.user, group: Default.group, extract: true, strip_components: 1)
    Common.directories(ctx, FileUtils.mkdir_p(app_dir), owner: user, group: group, mode: '0755')

    arch = { 'amd64' => 'amd64|x86_64', 'arm64' => 'arm64|aarch64' }.fetch(Utils.arch, Utils.arch)
    assets = ->(a) { a[:name].match?(/linux[-_](?:#{arch})/i) && !a[:name].end_with?('.asc', '.sha256', '.pem', '.deb') }

    version_file = File.join(app_dir, '.version')
    version_installed = ::File.exist?(version_file) ? ::File.read(version_file).strip.presence : nil

    if version == 'latest'
      release = latest(owner, repo)
      release = release.first if release.is_a?(Array)
      unless release.is_a?(Hash) && release[:tag_name].present?
        return false if version_installed
        Logs.error("release '#{owner}/#{repo}' not found", raise: true)
      end
      version = release[:tag_name].to_s.gsub(/^v/, '')
    end

    updated = (
      if version_installed.nil?
        Logs.true("initial installation '#{version}'")
      elsif Gem::Version.new(version) > Gem::Version.new(version_installed)
        Logs.true("update from '#{version_installed}' to '#{version}'")
      else Logs.false("no update required '#{version_installed}' to '#{version}'")
    end )
    return false unless updated

    unless release
      response = request(Constants::URI_GITHUB_TAG.call(owner, repo, version), headers: { 'Accept' => 'application/vnd.github+json' })
      Logs.error("release '#{repo}' '#{version}' not found", raise: true) unless response.is_a?(Net::HTTPSuccess)
      release = response.json(symbolize_names: true)
    end

    download_url, filename = (
      if (asset = Array(release[:assets]).find(&assets))
        [asset[:browser_download_url], File.basename(URI.parse(asset[:browser_download_url]).path)]
      else Logs.return("no asset for '#{arch}'", [release[:tarball_url], "#{repo}-#{version}.tar.gz"], level: :warn) end )

    install_package = -> do Dir.mktmpdir do |tmpdir|
      Utils.download(ctx, (path = File.join(tmpdir, filename)), download_url, owner: user, group: group)
      Dir.mkdir((files = File.join(tmpdir, 'files')))

      if extract && path.end_with?('.tar.gz', '.tgz')
        system('tar', '-xzf', path, "--strip-components=#{strip_components}", '-C', files) or Logs.error("extract failed for #{path}", raise: true)
      elsif extract && path.end_with?('.zip')
        system('python3', '-m', 'zipfile', '-e', path, files) or Logs.error("extract failed for #{path}", raise: true)
      else FileUtils.mv(path, File.join(app_dir, name || repo)); next true end

      next false unless Dir.glob('**/*', File::FNM_DOTMATCH, base: files).any? { |file| ::File.file?(File.join(files, file)) }
      FileUtils.cp_r("#{files}/.", app_dir); true
    end end

    install_package.call || install_package.call || Logs.error("no files for #{repo} #{version}", raise: true)
    FileUtils.chown_R(user, group, app_dir)

    Ctx.dsl(ctx).file version_file do
      content version.to_s; owner user; group group; mode '0755'
      action :create
    end
    version
  end

  def self.download(ctx, path, url, owner: Default.user, group: Default.group, mode: '0755', action: :create)
    FileUtils.mkdir_p(File.dirname(path)) if action == :create
    Common.directories(Ctx.dsl(ctx), File.dirname(path), owner: owner, group: group, mode: mode)
    Ctx.dsl(ctx).remote_file path do
      source Logs.return("download", url.respond_to?(:call)? lazy { url.call } : url, level: :info)
      owner owner; group group; mode mode; action action
    end.tap { |r| r.run_action(action); r.action(:nothing) }
  end

  def self.latest(owner, repo)
    api_url = Constants::URI_GITHUB_LATEST.call(owner, repo)
    response = request(api_url, headers: { 'Accept' => 'application/vnd.github+json' })
    return false unless response.is_a?(Net::HTTPSuccess)
    response.json(symbolize_names: true)
  end

end
