module Logs

  FORMAT="\e[1m[%s] %s (%s:%d)\e[0m"; NO_FORMAT="%s (%s:%d)"

  def self.log(*args, verbose: true, level: :info)
    frames = caller_locations(2, 60); loc = frames.find { |f| f.path != __FILE__ } || frames.first
    file = File.basename(loc.path); line = loc.lineno; now = Time.now.utc
    ctx = (loc.respond_to?(:label) ? loc.label : loc.to_s).sub(/block.*in /, '').then { |v| %w[from_file Object#include].include?(v) ? nil : v }
    return (ctx ? "[#{ctx}]#{file}:#{line}" : "#{file}:#{line}") unless verbose

    msg = args.flatten.reject(&:blank?).join("\n")
    body = ctx ? format(FORMAT, ctx, msg, file, line) : format(NO_FORMAT, msg, file, line)
    out = "[#{now.strftime('%d-%m-%y')}][#{now.strftime('%H:%M:%S')}] #{level.to_s.upcase}: #{body}\n"

    if Chef::Log.respond_to?(:loggers) && !Chef::Log.loggers.empty?
      Chef::Log.loggers.each { |l| l.instance_variable_get(:@logdev)&.dev&.write(out) || $stdout.write(out) }
    else; $stdout.write(out); end
  end

  def self.info(*args); log(*args) end
  def self.warn(*args); log(*args, level: :warn) end
  def self.error(*args, raise: false); log(*args, level: :error); raise args.first if raise end
  def self.debug(*args, level: :debug); log("(debug) #{args.flatten.reject(&:blank?).join(', ')}", level: level) end

  def self.return(label, result, level: :debug)
    log("#{label}: #{result}", level: level); return result
  end

  def self.try!(label, raise: false)
    Logs.return(label, yield, level: :debug)
  rescue Exception => e
    raise ? raise("#{label}: #{e.message}") : debug("#{label}: #{e.message}")
  end

  def self.blank!(msg, value); error(msg, raise: true) if value.nil? || (value.respond_to?(:empty?) && value.empty?); value; end

  def self.execution(pre = nil, post = nil, *a, level: :info, **kw, &b)
    name = b.source_location&.join(':') || 'block'
    log(pre || "#{name} started", level: level)
    (result = (kw.empty? ? b.call(*a) : b.call(*a, **kw))).tap { log(post || "#{name}: #{result}", level: level) }
  end

  class << self
    { true: true, false: false, nil: nil }.each do |name, value|
      define_method(name) do |*args, level: :info| log(*args, level: level); value
  end end end

end
