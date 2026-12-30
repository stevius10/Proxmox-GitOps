# ! cron UPDATE_CONTAINER

%w(. ../config ../../config).each do |dir| d = File.join(__dir__, dir, 'libraries')
  Dir[File.join(d, '**', '*.rb')].sort.each { |f| require f } if Dir.exist?(d)
end
ctx = { "host" => ENV["HOST"], "stage" => ENV["STAGE"], "user_login" => ENV["USER_LOGIN"], "user_password" => ENV["USER_PASSWORD"] }

def update_container(id, ip)
  script = <<~SHELL
    nohup sh -c 'set -e; export DEBIAN_FRONTEND=noninteractive
      apt-get update && apt-get -y dist-upgrade && apt-get autoremove -y && apt-get clean
      if [ -f /var/run/reboot-required ]; then
        /sbin/shutdown -r +30 "reboot scheduled by update task"
      fi
    ' > /var/log/task-update.log 2>&1 &
  SHELL

  IO.popen([ "ssh", "-o", "ConnectTimeout=10", "-o", "BatchMode=yes", "-o", "StrictHostKeyChecking=no",
    "-i", "/share/.keys/#{id}", "config@#{ip}", "sudo sh" ], "w") { |pipe| pipe.puts script }
end

Clients::Proxmox.new(ctx).containers do |container, config|
  update_container(container['vmid'], (config['net0'] && config['net0'][/ip=(\d+\.\d+\.\d+\.\d+)/, 1]))
end
