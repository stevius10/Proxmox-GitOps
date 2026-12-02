default['title']                      = "Proxmox-GitOps"
default['online']                     = "https://github.com/stevius10/Proxmox-GitOps"
default['version']                    = "v1.6.0"

default['id']                         = ENV['ID']
default['host'] = ( default['ip']     = ENV['IP'].to_s.presence  || Constants::LOCALHOST )
default['unmanaged']                  = ENV['UNMANAGED'].to_s == 'true'
default['stage']                      = Default.stage
default['ssh']                        = ENV['DIR_KEYS'].to_s.presence || "/share/.keys"
default['key']                        = ENV['KEY'].to_s.presence || "#{node['ssh']}/#{node['id']}"
default['mail']                       = "#{node['id']}@#{node['host']}"

default['app']['user']                = Default.user
default['app']['group']               = Default.group
default['app']['config']              = Default.config

default['git']['app']['mirror']       = 'https://dl.gitea.com/gitea/'
default['git']['app']['version']      = '28.4.0' # latest: Utils.request(node['git']['app']['mirror']).body.scan(/[0-9]+\.[0-9]+\.[0-9]+/).uniq.max_by { |v| Gem::Version.new(v) }

default['git']['dir']['app']          = '/app/git'
default['git']['dir']['home']         = Dir.home(node['app']['user']) || ENV['HOME'] || '/app'
default['git']['dir']['custom']       = "#{node['git']['dir']['app']}/custom"
default['git']['dir']['data']         = "#{node['git']['dir']['app']}/data"
default['git']['dir']['workspace']    = "#{node['git']['dir']['home']}/workspace"

default['git']['conf']['customize']   = true
default['git']['conf']['repo']        = [ "./", "./base", "./config/libraries", "./libs" ]

default['git']['env']['defaults']     = [ 'ip', 'id', 'host', 'unmanaged', 'unmanaged', 'proxmox', 'settings' ]
default['git']['env']['secrets']      = [ 'credentials', 'user' ]
default['git']['env']['main']         = [ "./globals.json", "./globals.local.json" ] # order prioritize .*.local.*
default['git']['env']['stage']        = [ "./globals.stage.json", "./globals.stage.local.json" ] # order prioritize .*.local.*

default['git']['port']['http']        = 8080
default['git']['port']['ssh']         = 2222
default['git']['host']['local']       = "http://#{Constants::LOCALHOST}"
default['git']['host']['http']        = "http://#{node['host']}:#{node['git']['port']['http']}"
default['git']['host']['ssh']         = "#{node['host']}:#{node['git']['port']['ssh']}"

default['git']['api']['version']      = "v1"
default['git']['api']['endpoint']     = "http://#{node['host']}:#{node['git']['port']['http']}/api/#{node['git']['api']['version']}"

default['git']['org']['main']         = 'main'
default['git']['org']['stage']        = 'stage'
default['git']['org']['tasks']        = 'tasks'

default['git']['branch']['rollback']  = 'rollback'

default['git']['var']['deploy']       = 'AUTO_DEPLOY'
default['git']['var']['stage']        = 'AUTO_STAGE'

default['runner']['app']['mirror']    = 'https://dl.gitea.com/gitea-runner/'
default['runner']['app']['version']   = '6.1.0'  # latest: Utils.request(node['runner']['app']['mirror']).body.scan(/[0-9]+\.[0-9]+\.[0-9]+/).uniq.max_by { |v| Gem::Version.new(v) }

default['runner']['dir']['app']       = '/app/runner'
default['runner']['conf']['label']    = 'shell'
default['runner']['dependencies']     = [ 'https://gitea.com/actions/checkout' ] # 'https://github.com/actions/checkout'
