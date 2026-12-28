[![main](https://github.com/stevius10/Proxmox-GitOps/actions/workflows/build.yml/badge.svg?branch=main)](https://github.com/stevius10/Proxmox-GitOps/actions/workflows/build.yml) [![develop](https://github.com/stevius10/Proxmox-GitOps/actions/workflows/build.yml/badge.svg?branch=develop)](https://github.com/stevius10/Proxmox-GitOps/actions/workflows/build.yml)

[![PVE 8.4](https://img.shields.io/badge/PVE-8.4-orange)](https://www.proxmox.com/) [![PVE 9.3](https://img.shields.io/badge/PVE-9.3-orange)](https://www.proxmox.com/) [![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](https://opensource.org/licenses/MIT)

## Table of Contents
- [Overview](#overview)
- [Architecture](#architecture)
  - [Concepts](#concepts)
  - [Design](#design)
  - [Trade-offs](#trade-offs)
- [Usage](#usage)
  - [Requirements](#requirements)
  - [Deployment](#deployment)
  - [Files and Configuration](#files-and-configuration)
  - [Lifecycle](#lifecycle)
    - [Default Pipeline](#default-pipeline)
    - [Self-Containment](#self-containment)
  - [Development and Extension](#development-and-extension)
    - [Getting Started](#getting-started)
    - [Environment](#environment)

---

## Overview

Proxmox-GitOps implements a self-contained GitOps environment for provisioning and orchestrating Linux Containers (LXC) on Proxmox VE.

Encapsulating infrastructure within an extensible monorepository - recursively resolved from Git submodules at runtime - it provides a comprehensive Infrastructure-as-Code (IaC) abstraction for an entire automated, container-based infrastructure.

<p align="center"><br>
  <a href="docs/demo.gif" target="_blank" rel="noopener noreferrer">
    <img src="docs/demo.gif" alt="Demo" width="600px" />
  </a>
</p><br>

## Architecture

Proxmox-GitOps is an infrastructure automation framework capable of recursively deploying and configuring itself and its container libraries on Proxmox VE.

<p align="center">
  <a href="docs/concept.svg" target="_blank" rel="noopener noreferrer">
    <img src="docs/concept.svg" alt="Architecture and Concept" width="600px" />
  </a>
</p>

Initial bootstrapping is performed in a local Docker environment, with subsequent pipeline-based deployments targeting Proxmox VE.

### Concepts

Proxmox-GitOps standardizes infrastructure provisioning and establishes a common baseline for container configuration.

| Concept | Approach | Reasoning |
|:---|:---|:---|
| **Desired State**         | The monorepository is the Single Source of Truth for the desired infrastructure state. | Reproducible provisioning of the entire infrastructure from version-controlled code. |
| **Self-Containment**      | The composite monorepository includes provisioning logic, enabling automated pipeline-based deployment on Proxmox VE. | Fully automated infrastructure deployment mirroring the local development workflow. |
| **Dynamic Configuration** | Imperative logic resolves environment-specific references at runtime. | Reuse of common infrastructure definitions across deployment environments. |
| **Monorepository**        | Git submodules enable modular composition of the infrastructure within a single code artifact. | Separation of concerns between the reusable configuration baseline and container-specific application logic. |

### Design

- **Decoupled Architecture:** Containers operate independently, allowing for individual replacement at runtime and detached operation.

- **Configuration and Provisioning:** By convention, Ansible handles provisioning through `community.proxmox`, while Cinc (Chef) manages desired-state configuration through modular, reusable recipes.

- **Integrated Baseline:** The `base` role standardizes container configuration defaults. *Proxmox-GitOps* uses this baseline and its built-in libraries to deploy itself, establishing a common deployment pattern for [container libraries](libs).

### Trade-offs

- **Complexity:** Self-containment introduces additional complexity to enable automated bootstrapping and consistent deployment behavior across local development and production environments.

- **Git as State Engine:** Dynamically generated repositories represent the deployment state and may be recreated during provisioning. The composite monorepository allows the entire infrastructure definition to be versioned independently of individual repository lifecycles.

- **Automation vs. API Token Restriction:** Since Proxmox VE 9, stricter privilege separation prevents API tokens from creating privileged containers with mounts. Automation capabilities, however, are mainly within the root user context. As a consequence, root user-based API access is used for Proxmox VE authentication.

## Usage

### Requirements

- Docker
- Proxmox VE 8.4-9.3
- See [Getting Started](docs/reference/CONFIGURATION.md#getting-started) and [Wiki](https://github.com/stevius10/Proxmox-GitOps/wiki) for recommendations

### Deployment

- [Set](local/config.json) **Proxmox VE** configuration, credentials and default user. 

- [Ensure](globals.json) centralized **environment variables**.

- [Adjust](container.env) **container resource allocation**. 

- Run [`./local/run.sh`](local/run.sh) to spin up the local Docker environment.

  - If [`auto.deploy`](local/config.json) is `true`, **Proxmox-GitOps** will be deployed as `config` container, and from there subsequently deploys the [container libraries](`libs`).

    - Adjust [`auto.stage`](local/config.json) to override the automatic deployment stage.

  - If [`auto.deploy`](local/config.json) is `false`, the container deployment must be triggered manually:

    - Accept the Pull Request at `http://localhost:8080/main/config` to run the deployment pipeline. 
       
<p align="center"><br>
  <a href="docs/img/nutshell.png" target="_blank" rel="noopener noreferrer">
    <img src="docs/img/nutshell.png" alt="In a nutshell" width="600px" />
  </a>
</p><br>

### Files and Configuration

Configuration uses cascading overrides to separate infrastructure defaults:

- Global environment variables are set in [`globals.json`](globals.json) (stage-specific in [`globals.stage.json`](globals.stage.json)).

- `container.stage.env` is sourced for deployments of forked (`stage`) repositories.

- `.local` files are [excluded from versioning](.gitignore) (e.g., `globals.local.json`, `container.local.env`, or [`10-assistant.local.caddy`](libs/proxy/files/default/config/10-assistant.caddy)).

See the [Configuration Reference](docs/reference/CONFIGURATION.md) for details.

### Lifecycle

#### Default Pipeline
  - run `release`: creates and configures a container. 
  - run `main`: configures an existing container. 
  - run `snapshot`: creates a snapshot leveraging [`Utils.snapshot`](https://github.com/stevius10/Proxmox-GitOps/blob/develop/config/libraries/utils.rb).
  - run `rollback`: rolls back configuration changes.

#### Self-Containment

`git clone --recurse-submodules`, e.g., for **Version-Controlled Mirroring**.

- `./local/share/` can be used for [persistence](https://github.com/stevius10/Proxmox-GitOps/wiki/State-and-Persistence).

- Backup, Update and Rollback: See [Self-Containment](#self-containment), which mirrors the system's architecture, implying lifecycle operations emerge from the principle itself.

### Development and Extension

Reusable container definitions are stored in the [`libs`](libs) folder. 

#### Getting Started

Copy an example container (e.g., [`libs/broker`](libs/broker) or [`libs/proxy`](libs/proxy)) as a template, or create a new container lib from scratch:

- Add `container.env` to the container's root directory (e.g., `./libs/apache`):
```dotenv
IP="192.168.178.42"
ID="142"
CORES="2"
MEMORY="4096"
SWAP="512"
DISK="local-lvm:8"
MOUNT=""
BOOT="yes"
```

- Add your cookbook to the container definition root:

```ruby
# libs/apache/recipes/default.rb
package 'apache2'

file '/var/www/html/index.html' do
  content "<h1>Hello from #{Env.get(node, 'USER_LOGIN')}</h1>"
  mode '0644'
  owner Default.user   # see base/roles/base/tasks/main.yml
  group Default.group  # each container is configured identically
end

Common.application(self, 'apache2') # provided by convention
```

- Add to Monorepository and redeploy.

  <details>
  <summary>Getting Started: ./run.sh apache</summary>
  <br>
  <p align="center">
    <a href="docs/img/development.png">
      <img src="docs/img/development.png" alt="Local Apache" width="600">
    </a>
  </p> <br>
  </details><br>

- Container [`libs`](libs/) can be tested locally with `./local/run.sh [container]`:

  <details>
  <summary>Example: ./local/run.sh assistant -p 8123</summary>
  <br>
  <p align="center">
    <a href="docs/img/local.png">
      <img src="docs/img/local.png" alt="Local Home Assistant" width="600">
    </a>
  </p> <br>
  </details>

#### Environment

- Optionally, use [`Env.get()` and `Env.set()`](config/libraries/env.rb) to access environment variables, initially set by [globals](globals.json).
