Env.dump(self, *Default.defaults(self), repo: Default.name(self))

Common.directories(self, [ node['proxy']['dir']['app'], node['proxy']['dir']['config'], node['proxy']['dir']['logs'] ] )

package 'golang-go'

ruby_block "get_xcaddy" do block do
  node.run_state['proxy_build'] = Utils.install(self, owner: 'caddyserver', repo: 'xcaddy', app_dir: node['proxy']['dir']['app'], strip_components: 0) ||
    !::File.exist?("#{node['proxy']['dir']['app']}/caddy")
end end

execute 'build_caddy' do
  command [ "#{node['proxy']['dir']['app']}/xcaddy build",
    Array(node['proxy']['modules']).compact.map { |m| "--with #{m}" }.join(' '),
    "--output #{node['proxy']['dir']['app']}/caddy" ].reject(&:empty?).join(' ')
  user node['app']['user']
  only_if { node.run_state['proxy_build'] }
  action :run
end

ruby_block 'proxmox_containers' do
  block do
    node.run_state['proxy_hosts'] = Array(Utils.proxmox(node, 'lxc')).map do |state|
      config = Utils.proxmox(node, "lxc/#{state['vmid']}/config")
      ip = config&.dig('net0')&.match(/ip=([\d\.]+)/)&.[](1) || "404"
      "#{state['name']}.#{node['proxy']['config']['domain']} #{ip} #{state['name']}"
    end
  end
end

remote_directory node['proxy']['dir']['config'] do
  source 'config'
  owner node['app']['user']
  group node['app']['group']
  mode '0775'
  files_mode '0664'
end

template "#{node['proxy']['dir']['app']}/Caddyfile" do
  source 'Caddyfile.erb'
  owner node['app']['user']
  group node['app']['group']
  mode   '0644'
  variables( hosts: lazy { node.run_state['proxy_hosts'] || [] },  app_dir: node['proxy']['dir']['app'],
    config_dir: node['proxy']['dir']['config'], log_dir: node['proxy']['dir']['logs'], logs_roll_size: node['proxy']['logs']['roll_size'],
    logs_roll_keep: node['proxy']['logs']['roll_keep'], logs_roll_for: node['proxy']['logs']['roll_for'],
    internal: node['proxy']['config']['internal'] )
end

Common.application(self, cookbook_name, actions: [:start, :enable],
  exec: "#{node['proxy']['dir']['app']}/caddy run --config #{node['proxy']['dir']['app']}/Caddyfile",
  subscribe: ["template[#{node['proxy']['dir']['app']}/Caddyfile]", "remote_directory[#{node['proxy']['dir']['config']}]"],
  unit: { 'Unit' => { 'Wants' => 'share.service', 'After' => 'network.target share.service' },
    'Service' => { 'AmbientCapabilities' => 'CAP_NET_BIND_SERVICE' } } )
