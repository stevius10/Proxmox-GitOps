module Logs

  FORMAT="\e[1m[%s] %s (%s:%d)\e[0m"; NO_FORMAT="%s (%s:%d)"

  def self.log(msg = nil, verbose: true, level: :info)
    frames = caller_locations(2, 60); loc = frames.find { |f| f.path != __FILE__ } || frames.first
    file = File.basename(loc.path); line = loc.lineno; now = Time.now.utc
    ctx = (loc.respond_to?(:label) ? loc.label : loc.to_s).sub(/block.*in /, '').then { |v| %w[from_file Object#include].include?(v) ? nil : v }
    return (ctx ? "[#{ctx}]#{file}:#{line}" : "#{file}:#{line}") unless verbose

    body = ctx ? format(FORMAT, ctx, msg, file, line) : format(NO_FORMAT, msg, file, line)
    out = "[#{now.strftime('%d-%m-%y')}][#{now.strftime('%H:%M:%S')}] #{level.to_s.upcase}: #{body}\n"

    if Chef::Log.respond_to?(:loggers) && !Chef::Log.loggers.empty?
      Chef::Log.loggers.each { |l| l.instance_variable_get(:@logdev)&.dev&.write(out) || $stdout.write(out) }
    else; $stdout.write(out); end
  end

  def self.info(msg); log(msg) end; def self.warn(msg); log(msg, level: :warn) end
  def self.error(msg, raise: false); log(msg, level: :error); raise msg if raise end

  def self.debug(*args, level: :debug)
    message = args.reject(&:blank?).join(", ")
    log("(debug) #{message}", level: level)
  end

  def self.return(label, result, level: :debug)
    log("#{label}: #{result}", level: level); return result
  end

  def self.try!(label, raise: false)
    Logs.return(label, yield, level: :debug)
  rescue Exception => e
    raise ? raise("#{label}: #{e.message}") : debug("#{label}: #{e.message}")
  end

  def self.blank!(msg, value); error(msg, raise: true) if value.nil? || (value.respond_to?(:empty?) && value.empty?); value; end

  class << self
    { true: true, false: false, nil: nil }.each do |name, value|
      define_method(name) do |msg| info(msg); value end
    end
  end
end
