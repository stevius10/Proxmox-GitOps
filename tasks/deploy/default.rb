%w(. ../config ../../config).each do |dir| d = File.join(__dir__, dir, 'libraries')
  Dir[File.join(d, '**', '*.rb')].sort.each { |f| require f } if Dir.exist?(d)
end

ctx = { "host" => ENV["HOST"], "stage" => ENV["STAGE"], "user_login" => ENV["USER_LOGIN"], "user_password" => ENV["USER_PASSWORD"] }
client = Clients::Git.new(Env.endpoint(ctx), ENV["USER_LOGIN"], ENV["USER_PASSWORD"])

stage, repo = ENV.fetch("DEPLOY").split("/", 2)

if repo
  client.auto_merge(stage, repo)
elsif Env.bootstrap?(ctx)
  client.auto_merge(Default.main, "config", message: "deploy: #{stage}")
else
  client.auto_merge(stage, except: Env.unmanaged?(ctx) ? ['config'] : [])
  %w(update health).each { |task| client.run_task(task) }
end
