## Configuration

- [Getting Started](#getting-started)
  - [Configure Credentials](#configure-credentials)
  - [Deployment and Automation](#deployment-and-automation)
- [Configuration Reference](#configuration-reference)
  - [General Configuration](#general-configuration)
  - [Global Environment](#global-environment)
  - [Container Resources](#container-resources)
- [Advanced Configuration](#advanced-configuration)
  - [Persistence](#persistence)
  - [Reverse Proxy](#reverse-proxy)
  - [Optional](#optional)

### Getting Started

Edit the configuration according to [Deployment](../../README.md#deployment).

#### Configure Credentials

```bash
jq '
  .proxmox.host = "192.168.178.100" |
  .credentials.user = "root@pam" |
  .credentials.password = "GITOPS.PM" |
  .user.login = "steven" |
  .user.password = "gitops.pm"
' local/config.json > local/config.local.json
```

#### Deployment and Automation

Run `./local/run.sh` to start the local Docker environment.

* If `auto.deploy` (`./local/config.json` or `./local/config.local.json`) is set to `true`, `./local/run.sh` will deploy `Proxmox-GitOps` to PVE as `config` container, and subsequently deploy the container libraries (`/libs`) from within the `config` container itself.
* Otherwise, the container deployment must be triggered manually by accepting the Pull Request, either via `http://localhost:8080/main/config` or directly from the `config` container for the respective container library.

### Configuration Reference

#### General Configuration

General **configuration** and **credentials** (`./local/config.json` or `./local/config.local.json`):

```json
{
  "proxmox": {
    "host": "(set)",
    "node": "(adjust)",
    "gateway": "(adjust)",
    "mask": "(adjust)",
    "interface": "(adjust)",
    "bridge": "(adjust)",
    "storage": "(adjust)",
    "template": "(adjust)"
  },

  "credentials": {
    "user": "(set)",
    "password": "(set)"
  },

  "user": {
    "login": "(set)",
    "password": "(set)"
  },

  "auto": {
    "deploy": "(adjust)",
    "stage": "(adjust)"
  },

  "settings": {
    "locale": "(adjust)", 
    "timezone": "(adjust)"
  }
}

```

#### Global Environment

`Proxmox-GitOps` centralizes configuration via environment set in [`globals.json`](../../globals.json) (or `globals.local.json`) and [`globals.stage.json`](../../globals.stage.json) (or `globals.stage.local.json`) for stage-specific values.

Example `globals.json`:

```json
{
  "LIBS_BROKER_ENDPOINT": "mqtt://192.168.178.109:1883",
  "LIBS_BRIDGE_ADAPTER": "zstack",
  "LIBS_BRIDGE_SERIAL": "/dev/serial/by-id/"
}

```

#### Container Resources

`Proxmox-GitOps` resource allocation can be adjusted via `container.env` (or `./container.local.env`): 

```dotenv
# container.env
IP="192.168.178.254"
ID="100"
```

```dotenv
# container.local.env
MOUNT="/mnt/ext:/share/files" # proxmox mountpoint, e. g. for external devices
```

Container libraries resource allocation can be adjusted via  `./libs/{lib}/container[.local|.stage].env`:  

```dotenv
MOUNT="share" # mount proxmox-gitops default share
```

### Advanced Configuration

#### Persistence

Proxmox-GitOps (`config`) defines the (network) `/share`.

* Create `./local/share/` to override the `Proxmox-GitOps` generated default share (e.g., to fix keys or set specific snapshots).

```text
tree -a ./local/share
./local/share
├── .certs
│   ├── .lego
│   │   ├── accounts
│   │   └── certificates
├── .keys
│   ├── 100
│   ├── 100.pub
│   ├── 101
│   ├── ...
└── snapshots
    ├── assistant
    │   ├── assistant-260420.tar.gz
    └── bridge
        ├── bridge-260420.tar.gz

```

* Run the default container library pipeline for `snapshot` to create a snapshot written to `/share/snapshots/{lib}/`. 

* Snapshots are automatically restored from `/share/snapshots/{lib}/` (can be defined via `./local/share/snapshots/{lib}/`). 

#### Reverse Proxy

The Caddy-based reverse proxy dynamically includes configuration files via `./libs/proxy/templates/Caddyfile`:

```erb
<%= domain %> {
  import <%= @config_dir %>/*<%= hostname %>.caddy
  ...
} <% end -%>
import <%= @config_dir %>/*.local.caddy

```

You can inject custom logic via `.caddy` and `.local.caddy` files, for example in `./libs/proxy/files/default/config/10-assistant.local.caddy`:

```caddy
proxmox.gitops.pm {
    @denied not remote_ip 192.168.178.0/24
    abort @denied
    tls /share/.certs/cert.crt /share/.certs/cert.key
    import default assistant 192.168.178.110:8123
}
```

#### Optional

- `./globals.local.json`
- `./libs/{lib}/container.local.env`
- `./libs/proxy/files/default/config/10-assistant.local.caddy`
- `./local/config.local.json`
- `./container.local.env`
