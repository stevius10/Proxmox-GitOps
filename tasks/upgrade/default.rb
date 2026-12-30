# ! cron UPDATE_HOST

%w(. ../config ../../config).each do |dir| d = File.join(__dir__, dir, 'libraries')
  Dir[File.join(d, '**', '*.rb')].sort.each { |f| require f } if Dir.exist?(d)
end
ctx = { "host" => ENV["HOST"], "stage" => ENV["STAGE"], "user_login" => ENV["USER_LOGIN"], "user_password" => ENV["USER_PASSWORD"] }

Logs.execution {
  Clients::Proxmox.new(ctx).execute("apt-get --error-on=any update && apt-get -y --no-remove -o Dpkg::Options::=--force-confold dist-upgrade",
    env: {
      DEBIAN_FRONTEND: 'noninteractive',
      APT_LISTCHANGES_FRONTEND: 'none'
    } ) }
