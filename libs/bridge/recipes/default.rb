Env.dump(self, *Default.defaults(self), repo: Default.name(self))

login     = Env.get(self, 'USER_LOGIN')
password  = Env.get(self, 'USER_PASSWORD')
broker    = Env.get(self, 'LIBS_BROKER_ENDPOINT')

package "npm"

execute 'install_pnpm' do
  command 'npm i -g pnpm'
  not_if 'which pnpm'
end

group 'dialout' do
  action :modify
  members [node['app']['user']]
  append true
end

Common.directories(self, [node['bridge']['data'], node['bridge']['logs']])

if Utils.install(self, owner: "Koenkk", repo: "zigbee2mqtt", app_dir: node['bridge']['dir'])

  if ::File.exist?("/etc/systemd/system/zigbee2mqtt.service")
    execute 'stop_zigbee2mqtt' do
      command 'systemctl stop zigbee2mqtt || true'
      action :run
    end
  end

  execute 'zigbee2mqtt_build' do
    command 'pnpm install --frozen-lockfile && pnpm build'
    user node['app']['user']
    group node['app']['group']
    environment('HOME' => '/tmp')
    cwd node['bridge']['dir']
  end

  template "#{node['bridge']['data']}/configuration.yaml" do
    source 'configuration.yaml.erb'
    owner node['app']['user']
    group node['app']['group']
    mode '0644'
    variables(
      port: node['bridge']['port'],
      serial: node['bridge']['serial'],
      adapter: node['bridge']['adapter'],
      data_dir: node['bridge']['data'],
      logs_dir: node['bridge']['logs'],
      broker_host: broker,
      broker_user: login,
      broker_password: password
    )
    only_if { !::File.exist?("#{node['bridge']['data']}/configuration.yaml") }
  end

end

ruby_block "restore_snapshot_if_exists" do block do
  Utils.snapshot(self, node['snapshot']['data'], restore: true)
end end

ruby_block "#{self.cookbook_name}_application" do block do
  Common.application(self, cookbook_name, cwd: node['bridge']['dir'],
    exec: "/usr/bin/node #{node['bridge']['dir']}/index.js",
    unit: { 'Service' => { 'Environment' => 'NODE_ENV=production', 'PermissionsStartOnly' => 'true',
      'ExecStartPre' => "-/bin/chown #{node['app']['user']}:#{node['app']['group']} #{node['bridge']['serial']}" } } )
end end
