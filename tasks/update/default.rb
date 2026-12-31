# ! cron UPDATE_CONTAINER

%w(. ../config ../../config).each do |dir| d = File.join(__dir__, dir, 'libraries')
  Dir[File.join(d, '**', '*.rb')].sort.each { |f| require f } if Dir.exist?(d)
end
ctx = { "host" => ENV["HOST"], "stage" => ENV["STAGE"], "user_login" => ENV["USER_LOGIN"], "user_password" => ENV["USER_PASSWORD"] }

def update_container(id, ip)
  Utils.ssh(id, ip, 'sudo -n sh -s', stdin: <<~SHELL)
    nohup sh -c 'set -e
      export DEBIAN_FRONTEND=noninteractive
      apt-get update
      apt-get -y dist-upgrade
      apt-get autoremove -y
      apt-get clean
      if [ -f /var/run/reboot-required ]; then
        /sbin/shutdown -r +30 "reboot scheduled by update task"
      fi
    ' </dev/null > /var/log/task-update.log 2>&1 &
  SHELL
end

Clients::Proxmox.new(ctx).containers do |container, config|
  update_container(container['vmid'], config['net0']&.[](/ip=(\d+\.\d+\.\d+\.\d+)/, 1))
end
