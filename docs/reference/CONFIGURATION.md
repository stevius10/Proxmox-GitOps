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

Run [`./local/run.sh`](../../local/run.sh) to set up the local Docker environment.

* Accept the [Pull Request](http://localhost:8080/main/config) to deploy `Proxmox-GitOps` as the `config` container on Proxmox VE.
* Subsequently, accept the respective Pull Requests in the `config` container to deploy the container libraries (`/libs`).

Alternatively, use `./local/run.sh deploy [OPTIONS] [stage] [lib]` to deploy the infrastructure automatically. The default stage is `main`.

```bash
./local/run.sh deploy                  # Full deployment on main
./local/run.sh deploy stage            # Full deployment on stage
./local/run.sh deploy -u               # Local Gitea
./local/run.sh deploy bridge           # Deploy bridge to main
./local/run.sh deploy stage bridge     # Deploy bridge to stage
./local/run.sh deploy -r bridge -v     # Restart on reconfiguration, verbose logging
./local/run.sh bridge                  # Local development
```

Specifying a library implies `--unmanaged`. Local Gitea merges only that library's pull requests and skips global update and health dispatches. A release recreates the selected Proxmox container. The `config` container stays in place.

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

  "settings": {
    "locale": "(adjust)",
    "timezone": "(adjust)"
  },

  "update": {
    "health": "(adjust)",
    "container": "(adjust)",
    "host": "(set)"
  }
}

```

#### Global Environment

`Proxmox-GitOps` centralizes configuration via environment variables set in [`globals.json`](../../globals.json) (or `globals.local.json`) and, for stage-specific values, [`globals.stage.json`](../../globals.stage.json) (or `globals.stage.local.json`).

Example `globals.json`:

```json
{
  "LIBS_BROKER_ENDPOINT": "mqtt://192.168.178.109:1883",
  "LIBS_BRIDGE_ADAPTER": "zstack",
  "LIBS_BRIDGE_SERIAL": "/dev/serial/by-id/"
}

```

#### Container Resources

`Proxmox-GitOps` resource allocation is adjusted via `container.env` (or `./container.local.env`):

```dotenv
# container.env
IP="192.168.178.254"
ID="100"
```

```dotenv
# container.local.env
MOUNT="/mnt/ext:/share/files" # proxmox mountpoint, e.g., for external devices
```

Container library resource allocation is adjusted via `./libs/{lib}/container[.local|.stage].env`:

```dotenv
MOUNT="share" # mount proxmox-gitops default share
```

### Advanced Configuration

#### Persistence

Proxmox-GitOps (`config`) provides the (network) share `/share`.

* `./local/run.sh` initializes `./local/share/` to override the generated default share, e.g., to pin keys or provide snapshots.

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

* Run the container library's `snapshot` pipeline to write a snapshot to `/share/snapshots/{lib}/`.

* Snapshots are restored automatically from `/share/snapshots/{lib}/` (provided via `./local/share/snapshots/{lib}/`).

#### Reverse Proxy

The Caddy-based reverse proxy dynamically includes configuration files via `./libs/proxy/templates/Caddyfile.erb`:

```erb
<%= domain %> {
  import <%= @config_dir %>/*<%= hostname %>.caddy
  ...
} <% end -%>
import <%= @config_dir %>/*.local.caddy

```

Custom logic can be injected via `.caddy` and `.local.caddy` files, e.g., `./libs/proxy/files/default/config/10-assistant.local.caddy`:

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
