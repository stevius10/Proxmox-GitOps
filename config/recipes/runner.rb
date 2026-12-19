template "#{node['runner']['dir']['app']}/config.yaml" do
  source 'runner.config.yaml.erb'
  owner node['app']['user']
  group node['app']['group']
  mode '0644'
  action :create_if_missing
end

ruby_block "#{self.recipe_name}_install" do block do
  node.run_state["#{self.recipe_name}_updated"] = Utils.download(self, "#{node['runner']['dir']['app']}/#{self.recipe_name}",
    "#{node['runner']['app']['mirror']}#{node['runner']['app']['version']}/gitea-runner-#{node['runner']['app']['version']}-linux-#{Utils.arch()}").updated_by_last_action?
end end

ruby_block "#{self.recipe_name}_register" do
  block do
    Logs.error("gitea unreachable", raise: true) unless Utils.wait("#{node['git']['host']['local']}:#{node['git']['port']['http']}")

    (token = Mixlib::ShellOut.new("#{node['git']['dir']['app']}/gitea actions --config #{node['git']['dir']['app']}/app.ini generate-runner-token",
      user: node['app']['user'])).run_command; token.error!

    (register = Mixlib::ShellOut.new("#{node['runner']['dir']['app']}/#{self.recipe_name} register --instance #{node['git']['host']['local']}:#{node['git']['port']['http']} " \
        "--token #{token.stdout.strip} --no-interactive --config #{node['runner']['dir']['app']}/config.yaml --labels #{node['runner']['conf']['label']} ",
      cwd: node['runner']['dir']['app'],
      user: node['app']['user']
    )).run_command; register.error!
  end
  not_if { ::File.exist?("#{node['runner']['dir']['app']}/.runner") }
end

ruby_block "#{self.recipe_name}_application" do block do
  Common.application(self, self.recipe_name, user: node['app']['user'], cwd: node['runner']['dir']['app'],
    actions: (node.run_state["#{self.recipe_name}_updated"] && Mixlib::ShellOut.new("systemctl is-active --quiet #{self.recipe_name}").run_command.exitstatus.zero?) ? [:enable, :force_restart] : [:enable, :start],
    exec: "#{node['runner']['dir']['app']}/#{self.recipe_name} daemon --config #{node['runner']['dir']['app']}/config.yaml",
    unit: { 'Service' => { 'Environment' => "HOME=#{node['runner']['dir']['app']}" } },
    subscribe: ["template[#{node['runner']['dir']['app']}/config.yaml]", "remote_file[#{node['runner']['dir']['app']}/#{self.recipe_name}]"] )
end end
