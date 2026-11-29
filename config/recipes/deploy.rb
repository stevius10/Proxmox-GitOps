login     = (node.run_state['user_login']    ||= Env.get(self, 'user_login'))
password  = (node.run_state['user_password'] ||= Env.get(self, 'user_password'))

ruby_block 'git_auto_deploy' do block do
  [["checkout", "/info/refs"], ["deploy", "/actions/workflows"]].each do |repo, path|
    Utils.wait(Constants::API_PATH_REPOSITORIES.call(node['git']['api']['endpoint'], node['git']['org']['tasks'], repo, path))
  end

  begin
    Clients::Git.new(node['git']['api']['endpoint'], login, password).run_task("deploy")
  ensure
    Env.set_variable(self, node['git']['var']['deploy'], "false", owner: Default.main)
  end end
  only_if { Env.get_variable(self, node['git']['var']['deploy'], owner: Default.main).condition }
end
