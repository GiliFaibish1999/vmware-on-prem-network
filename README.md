# VMware On-Prem Kubernetes Network

<img src="./docs/title-dia.png" style="width:690px;height:345px;"/> <br />

This project is a full on-prem vSphere lab that I built with Terraform Infrastructure as Code. <br />
It creates a segmented virtual network with dedicated Kubernetes, database, and operations networks. <br />
And on this virtual network, it deploys a Flask RBAC Tic-Tac-Toe Honeypot application on k3s.<br /> 

The lab demonstrates **practical system architecture** skills across infrastructure, networking, automation, Kubernetes, security, and operations. <br /> It shows how a small **on-prem environment** can be designed like a real production-style system: separated networks, controlled routing, infrastructure automation, persistent storage, application hosting, and operational validation.

### Real infrastructure concepts: 
- vSphere automation    
- VLAN-backed port groups 
- firewall-controlled routing
- Kubernetes application hosting 
- PostgreSQL persistence 
- lightweight GUI-based app testing 
- Prometheus-compatible monitoring endpoints


---

## **🔷 Project Explanation Chapters  🔷**
1) [On-Prem Lab Concept](#on-prem-lab-concept)

2) [Terraform Modules](#terraform-modules)

3) [System Networks](#system-networks)

4) [Virtual Machines](#system-vms)

5) [Hosted Application](#hosted-application)

6) [Project Purpose](#project-purpose)

---

## On-Prem Lab Concept
<img src="./docs/on_prem_lab_arch.gif" alt="mk" style="width:570px;height:345px;"/> <br />

The lab is built around a **control machine**, a **vCenter Server VM**, and an **ESXi host**.<br /> 
* The **ESXi host** runs the **vCenter VM** and the **Linux virtual machines**, while an
attached **SSD datastore** provides the storage layer for the lab workloads.<br /><br />
* The **control machine** runs **Terraform** and uses the **vSphere UI/browser** to manage
the environment through **vCenter** over the local network. <br />
For **direct host-level access**, the control machine can also use the **ESXi Host Client** to connect straight to the ESXi host. <br />

> **ESXi Host Setup** -
> For this setup, refer to my detailed tutorial [here](./esxi-host-set/README.md). 

> **vCenter Setup** - 
> For this setup, refer to my detailed tutorial [here](./vcsa-install/README.md).


---


## Terraform Modules

The lab infrastructure is managed with **Terraform Infrastructure as Code**, allowing the vSphere environment, networking layer, and virtual machines to be defined and recreated from version-controlled configuration.

To control and automate my lab, **I built three custom Terraform modules**

I used a **modular Terraform design** to separate the lab into clear responsibility layers: infrastructure foundation, networking, and workloads.  
This makes the system easier to understand, reuse, test, change, and rebuild.

**My Modules :**

1) [datacenter](#datacenter)
2) [networking](#networking)
3) [vms](#vms)

<img src="./docs/tf-modules.png" alt="tfm" style="width:780px;height:390px;"/> <br />

### Datacenter
The **Datacenter** module creates the first Terraform-managed vSphere layer on top of the existing ESXi host.  
It creates the vSphere **Datacenter**, adds the existing **ESXi host**, configures **NTP**, creates a **Resource Pool**, and prepares basic organization with **folders**, **tags**, and **tag categories**.

In this lab, it provides the base vCenter inventory structure that all later modules depend on. <br />
It simplifies management by replacing the manual vSphere setup steps with a repeatable Terraform configuration.
> For full module documentation, refer to the module specification [here](./modules/datacenter/docs/terraform.md).

### Networking
The **Networking** module creates the ESXi standard networking layer for the lab.  
It provisions **vSwitches**, creates **Port Groups**, applies VLAN settings when needed, and resolves each Port Group into a VM-usable **network ID**.

In this lab, it provides the logical networks that the VM module later consumes. <br />
It simplifies management by making network creation declarative and by exposing ready-to-use `network_id` outputs.
> For full module documentation, refer to the module specification [here](./modules/networking/docs/terraform.md).

### VMs
The **VMs** module creates the Linux virtual machines that run on the lab infrastructure.  
It resolves the required **Datastore**, **Network**, and **Template**, optionally creates **Guest OS Customization Specs**, and deploys VMs with CPU, memory, disks, networks, tags, and annotations.
In this lab, it consumes the Datacenter and Networking module outputs to create the actual workload machines. <br />
It simplifies management by replacing manual VM creation in vCenter with a reusable Terraform map.
> For full module documentation, refer to the module specification [here](./modules/vms/docs/terraform.md).

---

## System Networks

The system is built with a clear separation between the ESXi host management networks and the isolated lab networks used by the application. <br />The ESXi host keeps its own management access on the standard `Management Network` and `VM Network`, <br />while the lab workload runs on dedicated port groups connected to `vSwitch-lab`.

### On Host
<img src="./docs/sys-nets.png" style="width:950px;height:240px;"/> <br />

### Explanation

| Network | VLAN ID | Purpose |
|---|---:|---|
| `Management Network` | 0 | ESXi host management network. Used for managing the host itself. It is not part of the internal application flow. |
| `VM Network` | 0 | External/WAN-side network for the lab. `fw01` connects to this network so the lab can reach the home LAN and external network when needed. |
| `K8S-NET` | 10 | Kubernetes network. Contains `k8s-cp1`, which runs the k3s cluster and hosts the Flask RBAC Honeypot application. |
| `DATA-NET` | 20 | Database network. Contains `db01`, the PostgreSQL server used by the application for users, games, audit events, and honeypot logs. |
| `OPS-NET` | 30 | Operations network. Contains `ops01`, the lightweight GUI/admin VM used to open the app in browsers, test the honeypot, and run validation tools. |

The important distinction is that the **host management networks** are used to operate ESXi and the virtual infrastructure, while the **lab networks** are used by the application environment itself and managed by Terraform. <br />The lab networks are separated into VLAN-backed port groups and routed through `fw01`, which acts as the firewall and network control point.


### **This demonstrates a realistic segmented on-prem architecture** 
The user/admin workstation is isolated from the Kubernetes network, <br />the database runs on a separate data network, <br />and all cross-network access is controlled through firewall rules instead of a flat network.<br />
<img src="./docs/nets-arch.png" style="width:690px;height:345px;"/> <br />

---


## System VMs
<img src="./docs/vms-nets-des.png" style="width:680px;height:390px;"/> <br />

The lab is a segmented on-prem vSphere environment, that consists 4 VMs. <br />
fw01 separates the Kubernetes, database, and operations networks. <br /> 
The application runs inside k3s on k8s-cp1, stores data in PostgreSQL on db01,<br /> 
ops01 access the app using lightweight GUI browsers.<br /><br />

<img src="./docs/inventory1.png" style="width:950px;height:240px;"/> <br />

1) [fw01 ](#fw01---firewall) - firewall/router
2) [db01](#db01---database) - PostgreSQL database
3) [k8s-cp1](#k8s-cp1---app) - k3s Kubernetes + Flask app
4) [ops01](#ops01---user) - lightweight GUI browser/admin VM

### fw01 - Firewall
```fw01``` is the router and firewall.

It connects all networks:

```
WAN/Home LAN: 192.168.1.250
K8S-NET:      10.10.10.1
DATA-NET:     10.10.20.1
OPS-NET:      10.10.30.1
```

It controls which machine can talk to which machine. For example:

```
ops01 -> k8s-cp1:30080   allowed
ops01 -> k8s-cp1:6443    allowed
ops01 -> db01:5432       allowed
k8s-cp1/app -> db01:5432 allowed
```

This is what gives the lab a real segmented architecture instead of all VMs being on one flat network.
### db01 - DataBase    
```db01``` is the PostgreSQL database server.

It runs:
```
PostgreSQL
IP:       10.10.20.10
Port:     5432
Database: rbac_lab
User:     rbac_app
```

The Flask app uses this database for:
```
users
roles
game history
honeypot attempts
audit/security events
```
So when someone submits fake credentials on /login, the event is stored in PostgreSQL on db01. 
### k8s-cp1 - App  
```k8s-cp1``` is the Kubernetes node.

It runs:
```
k3s control plane
containerd
Flask RBAC Tic-Tac-Toe Honeypot app
NodePort service on 30080
```
The app is cloned from my GitHub repo, built locally with Buildah, imported into k3s containerd, and deployed with Kubernetes manifests.

The app is exposed here:
```
http://10.10.10.10:30080
```
Important routes:
```
/login            Honeypot login
/loguser          Real login
/admin            Admin dashboard
/admin/honeypot   View captured honeypot attempts
/games            Game history
/healthz          App health
/readyz           App + DB readiness
/metrics          Prometheus-compatible app metrics 
```
### ops01 - User     
```ops01``` is the lightweight GUI operations/test VM.

It sits on:
```
OPS-NET
IP: 10.10.30.10
```
It is used to simulate a real internal user/admin machine.

It has:
```
GUI desktop
lightweight browsers
curl
ssh
psql
kubectl
network tools
```
This is where you open the app visually and test both the honeypot and the real login.

---

## Hosted Application

The workload hosted on this infrastructure is a **Flask RBAC Tic-Tac-Toe Honeypot application**.  
The application is deployed on `k8s-cp1` inside the local **k3s Kubernetes cluster** and is exposed internally through a Kubernetes **NodePort service** on port `30080`.<br />
> The app is cloned from my own [repository](https://github.com/GiliFaibish1999/flask-rbac-tictactoe-k8s) into the **k8s-cp1 vm** 

The app is accessed from `ops01`, the lightweight GUI operations VM.  
The browsers on `ops01` open the app through the Kubernetes NodePort on `k8s-cp1`.

### Application Architecture



The Flask RBAC Tic-Tac-Toe Honeypot app is a containerized Flask application that combines a normal **user/admin flow** with a controlled security-lab **honeypot flow**.<br /> 
**Honeypot** - when a visitor or test browser goes to the public-looking `/login` route and submits credentials there, the app does not perform a real login but records the attempt in PostgreSQL.<br /> 
**Register** option allows you to add a user to the system.<br /> 
**Users** can access the Tic-Tac-Toe application, authenticate through the real login route `/loguser`, play games, and view their own persistent game history. <br /> 
**Admins** can additionally access `/admin`, modify users, view all games history, and review security activity through /admin/honeypot.<br /> 
The app also exposes **operational endpoints** such as `/healthz`, `/readyz`, and `/metrics`, so Kubernetes can check liveness/readiness and monitoring tools can collect request metrics.

<img src="./docs/hosted-app.png" style="width:810px;height:390px;"/> <br />

#### Key features
- Flask application factory structure.
- Role-based access control with normal users and admins.
- Tic-Tac-Toe game flow with persistent game history.
- Honeypot login route separated from the real login route.
- PostgreSQL-backed honeypot logging.
- Prometheus metrics for app health and security events.
- Kubernetes manifests for namespace, secrets, config, init job, deployment, NodePort service, and cleanup CronJob.
- Cleanup script for old games and sensitive honeypot fields.
- Dockerfile and Gunicorn configuration for containerized deployment.

### Screenshots
Here are some added examples of how it looks from `ops01`.
#### Real Login
<img src="./docs/falkon-log.png" style="width:380px;height:300px;"/> 

#### HoneyPot Login
<img src="./docs/falkon-honeypot.png" style="width:380px;height:300px;"/> 

#### Admin Home Page
<img src="./docs/falkon-welcome.png" style="width:380px;height:300px;"/> 

#### Admin HoneyPot Records view
<img src="./docs/falkon-honeypot-full.png" style="width:380px;height:300px;"/> 

#### TicTacToe game
<img src="./docs/falkon-play-tictactoe.png" style="width:380px;height:300px;"/> 

### Application Purpose

This app is useful for the lab because it demonstrates more than simple web hosting.<br />
It requires real infrastructure behavior across multiple layers:

- browser access from a separate operations VM
- firewall-controlled traffic between networks
- Kubernetes application hosting
- external PostgreSQL persistence
- admin and user role separation
- security-event capture through the honeypot route
- operational validation through health, readiness, and metrics endpoints

In this lab, the application proves that the segmented vSphere network is not only created successfully, but also supports a working end-to-end hosted system.

---

## Project Purpose

This project demonstrates a complete on-prem infrastructure workflow: from vSphere host networking and Terraform-based VM creation, through segmented routing and firewall rules, to Kubernetes application hosting and database-backed application behavior.

The goal was not only to deploy a VM or run a container, but to build a small realistic environment where each layer has a clear role: infrastructure, networking, security, application hosting, database persistence, operations, and validation.

| Area | Demonstrated Capability |
|---|---|
| **vSphere / ESXi** | Running a complete lab on an ESXi host, using vCenter for management, VM templates, datastores, port groups, and VM inventory organization. |
| **Terraform Infrastructure as Code** | Creating reusable Terraform modules for datacenter setup, networking, and VM deployment. The lab can be rebuilt from version-controlled configuration instead of manual vSphere steps. |
| **Virtual Networking** | Building a segmented network design with dedicated port groups for `K8S-NET`, `DATA-NET`, and `OPS-NET`, including VLAN-backed separation on `vSwitch-lab`. |
| **Firewall-Controlled Routing** | Using `fw01` as the routing and security control point between networks. Cross-network access is explicitly allowed only where needed, instead of using a flat open network. |
| **Linux Automation** | Using guest customization scripts to configure each VM role automatically, including networking, packages, systemd services, logs, validation scripts, and role-specific setup. |
| **Kubernetes Hosting** | Running k3s on `k8s-cp1`, deploying the app as a Kubernetes workload, exposing it through a NodePort service, and using Kubernetes objects such as Deployments, Services, Jobs, and CronJobs. |
| **Container Build and Runtime Flow** | Cloning the public app repository, building the container image locally with Buildah, importing it into k3s containerd, and deploying it into the cluster. |
| **Application Hosting** | Hosting a containerized Flask RBAC Tic-Tac-Toe Honeypot application inside Kubernetes, with real routes for user login, admin access, game flow, honeypot capture, health checks, readiness checks, and metrics. |
| **Database Persistence** | Using `db01` as an external PostgreSQL backend on a dedicated `DATA-NET`, separating the application runtime from persistent data storage. |
| **Security Lab Behavior** | Demonstrating a honeypot login route at `/login`, a real login route at `/loguser`, captured suspicious login attempts, and admin review through `/admin/honeypot`. |
| **Operations VM** | Using `ops01` as a lightweight GUI operations machine with browsers and CLI tools for realistic internal access, testing, validation, and administration. |
| **Monitoring Readiness** | Exposing application metrics through `/metrics` and node-level metrics through `prometheus-node-exporter`, making the system ready for future Prometheus scraping. |
| **End-to-End Validation** | Verifying the full flow from browser access on `ops01`, through `fw01`, into the Kubernetes app on `k8s-cp1`, and finally into PostgreSQL on `db01`. |

### Key Infrastructure Concepts Demonstrated

- **Infrastructure as Code** for repeatable vSphere lab creation.
- **Modular Terraform design** separating datacenter, networking, and VM responsibilities.
- **Network segmentation** using dedicated lab networks instead of a flat VM network.
- **Firewall-based access control** between operations, Kubernetes, and database networks.
- **Kubernetes application deployment** on a lightweight on-prem k3s cluster.
- **External database architecture** with PostgreSQL running outside the Kubernetes node.
- **Security-oriented application behavior** using a honeypot login path and admin review.
- **Operational testing from a separate VM**, using browsers, `curl`, `kubectl`, and `psql`.
- **Monitoring-compatible design**, with metrics endpoints already exposed.

### End-to-End Demonstrated Flow
<img src="./docs/myflow.gif" style="width:630px;height:400px;"/> <br />
1. Terraform creates the vSphere networks and VMs.
2. Guest customization scripts configure each VM role.
3. fw01 becomes the firewall/router between lab networks.
4. db01 runs PostgreSQL on DATA-NET.
5. k8s-cp1 runs k3s and deploys the Flask app.
6. ops01 opens the app in a lightweight browser.
7. /login captures honeypot attempts.
8. /loguser provides the real login flow.
9. /admin/honeypot displays captured attempts.
10. PostgreSQL stores users, games, audit events, and honeypot logs.
11. /healthz, /readyz, /metrics, and node_exporter endpoints expose operational visibility.

---
