require_relative 'constants'
require_relative 'utils'

module Clients

  class Git

    def initialize(uri, username, password)
      @uri, @username, @password = uri, username, password
    end

    def get_repositories(owner=nil, repo=nil, body: nil, method: Net::HTTP::Get, target: nil)
      repositories = request(Constants::API_PATH_REPOSITORIES.call(@uri, owner, repo, target), body: body, method: method).json
      repositories.is_a?(Array) ? repositories : [repositories]
    end

    def auto_merge(owner=nil, repo=nil, except: [])
      get_repositories(owner, repo)
        .select { |r| r.is_a?(Hash) && r['name'] }
        .reject { |r| except.include?(r['name']) || [0, "0"].include?(r['open_pr_counter']) }
        .each   { |r|  get_repositories(owner, r['name'], target: "/pulls")
          .select { |rr| rr.is_a?(Hash) && rr['number'] }
          .each { |rr| get_repositories(owner, r['name'], target: "/pulls/#{rr['number']}/merge", body: {"Do": "merge"}, method: Net::HTTP::Post) }
        }
    end

    def run_task(repo, owner: "tasks", ref: "main")
      get_repositories(owner, repo, target: "/actions/workflows").flat_map { |w| w.is_a?(Hash) ? w['workflows'] : nil }.compact.each { |w|
        get_repositories(owner, repo, target: "/actions/workflows/#{w['id']}/dispatches", body: { ref: ref }, method: Net::HTTP::Post) }
    end

  private

    def request(uri, method: Net::HTTP::Get, body: nil)
      Utils.request(uri, method: method, body: body, headers: Constants::HEADER_JSON,
        user: @username, pass: @password, expect: false)
    end

  end

  class Proxmox

    def initialize(ctx)
      @host = Env.get(ctx, 'proxmox_host')
      @node = Env.get(ctx, 'proxmox_node')
      @user = Env.get(ctx, 'credentials_user')
      @pass = Env.get(ctx, 'credentials_password')
    end

    def request(path, method: Net::HTTP::Get, body: nil, retry_auth: true)
      uri = Constants::API_PATH_PROXMOX.call(@host, "nodes/#{@node}/#{path}")
      response = Utils.request(uri, method: method, headers: headers, body: body && URI.encode_www_form(body), sensitive: true, verify: OpenSSL::SSL::VERIFY_NONE, log: true)
      (@headers = nil and return request(path, method: method, body: body, retry_auth: false)) if response.code.to_i == 401 && retry_auth
      Logs.error("[#{@node}] #{path}: #{response.code}") unless response.is_a?(Net::HTTPSuccess)
      response.json.fetch('data')
    end; alias_method :get, :request

    def each
      return enum_for(__method__) unless block_given?
      get('lxc').each { |container| yield container, get("lxc/#{container['vmid']}/config") }
    end

    def execute(command = nil, env: {}, &block)
      command = block ? block.call : command
      exports = env.map do |k, v|
        raise ArgumentError, 'invalid environment variable' unless k.to_s.match?(/\A[A-Za-z_][A-Za-z0-9_]*\z/)
        raise ArgumentError, 'invalid terminal value' if v.to_s.match?(/[[:cntrl:]]/)
        "#{k}=#{Shellwords.escape(v.to_s)}"
      end
      command = "export #{exports.join(' ')} && #{command}" unless exports.empty?

      terminal do |driver, socket, ticket|
        marker = SecureRandom.hex(12); state = :auth; buffer = ''.b; status = nil
        input = "#{command}; printf '\\n%s=%s\\n' #{marker} \"$?\"\r"
        driver.on(:open) { driver.text("#{@user}:#{ticket}\n") }
        driver.on(:message) do |event|
          buffer << (event.data.is_a?(Array) ? event.data.pack('C*') : event.data.b)
          if state == :auth
            next if buffer.bytesize < 2
            Logs.error("[#{@node}] console auth failed", raise: true) unless buffer.slice!(0, 2) == 'OK'
            state = :prompt
          end
          if state == :prompt && buffer.match?(/#\s*\z/)
            state = :running; buffer.clear
            driver.text("0:#{input.bytesize}:#{input}")
          end
          status = buffer[/\n#{marker}=(\d+)\r?\n/, 1] if state == :running
          buffer = buffer.byteslice(-4096, 4096) if buffer.bytesize > 4096
        end
        driver.on(:error) { Logs.error("[#{@node}] websocket error", raise: true) }
        driver.on(:close) { raise EOFError unless status }

        driver.start
        Timeout.timeout(30) { driver.parse(socket.readpartial(16_384)) until state == :running }
        Timeout.timeout(7200) do until status
          if socket.pending.positive? || IO.select([socket], nil, nil, 20)
            driver.parse(socket.readpartial(16_384))
          else driver.text('2') end
        end end; driver.text("0:5:exit\r")
        Logs.error("[#{@node}] command exit #{status}", raise: true) unless status == '0'
      end
    rescue Timeout::Error, EOFError, SystemCallError, OpenSSL::SSL::SSLError
      Logs.error("[#{@node}] console interrupted", raise: true)
    end
  private

    def headers
      return @headers if @headers && @expires > Time.now
      response = Utils.request(Constants::API_PATH_PROXMOX.call(@host, 'access/ticket'), method: Net::HTTP::Post,
        body: URI.encode_www_form(username: @user, password: @pass), headers: Constants::HEADER_FORM, log: true, sensitive: true)
      Logs.error("[#{@node}] auth failed: #{response.code}", raise: true) unless response.is_a?(Net::HTTPSuccess)
      data = Logs.blank!("[#{@node}] proxmox auth failed", response.json.fetch('data'))
      @expires = Time.now + 1.hours
      @headers = Constants::HEADER_FORM.merge('Cookie' => "PVEAuthCookie=#{data.fetch('ticket')}", 'CSRFPreventionToken' => data.fetch('CSRFPreventionToken'))
    end

    Terminal = Struct.new(:url, :socket) do
      def write(data)
        socket.write(data)
      end
    end; private_constant :Terminal

    def terminal
      require 'websocket/driver'
      term = request('termproxy', method: Net::HTTP::Post, body: { cmd: 'login' })
      query = URI.encode_www_form(port: term.fetch('port'), vncticket: term.fetch('ticket'))
      url = Constants::API_PATH_PROXMOX.call(@host, "nodes/#{@node}/vncwebsocket?#{query}", 'wss')

      Socket.tcp(@host, 8006, connect_timeout: 10) do |tcp|
        ssl = OpenSSL::SSL::SSLContext.new
        ssl.verify_mode = OpenSSL::SSL::VERIFY_NONE
        socket = OpenSSL::SSL::SSLSocket.new(tcp, ssl)
        socket.hostname = @host unless @host.match?(/\A\d+\.\d+\.\d+\.\d+\z/)
        Timeout.timeout(10) { socket.connect }
        (driver = WebSocket::Driver.client(Terminal.new(url, socket), protocols: ['binary'])).set_header('Cookie', @headers.fetch('Cookie'))
        yield driver, socket, term.fetch('ticket')
      ensure
        socket&.close
      end
    end

  end

end
