# Task Session 3 & 4: MySQL Read Replicas, RBAC, NetworkPolicy & Helm

## 📌 Project Overview

This project scales and hardens the multi-tier guestbook stack from Task 2 into an enterprise-grade, highly available, and secure Kubernetes deployment:
- **Database Read/Write Splitting & GTID Replication:** 
  - **`mysql-write`** (1 replica): Primary server handling all write operations (HTTP POST).
  - **`mysql-read`** (2 replicas): Read replicas synchronized asynchronously from `mysql-write` via MySQL GTID replication, handling all read operations (HTTP GET).
- **Advanced Dynamic Storage (`subPathExpr` & Downward API):**
  - A single 2Gi `hostPath` PersistentVolume (`mysql-pv`) pinned to `minikube-m02` is shared across all 3 MySQL pods.
  - The write server mounts `subPath: write`.
  - The read replicas dynamically isolate their data directories using `subPathExpr: read/$(POD_NAME)`.
- **Role-Based Access Control (RBAC):**
  - Configured a dedicated cluster user **`dev-user`** (group `webapp-devs`) authenticated via X.509 client certificates signed by the Kubernetes CA.
  - Scoped permissions using Role `webapp-developer` (strictly within `webapp-stack`) and ClusterRole `pv-manager` (for cluster-scoped PersistentVolumes).
  - Enforced least privilege: `dev-user` cannot access other namespaces or cluster nodes.
- **Zero-Trust Network Isolation (NetworkPolicy):**
  - Enforced `mysql-allow-app`: Port 3306 on MySQL pods is accessible **only** by `webapp-api` and by peer MySQL pods (for replication). All other pod traffic is strictly blocked.
- **Infrastructure as Code with Helm:**
  - Packaged the complete stack into a standardized Helm chart (`webapp-stack`) with parameterized `values.yaml` supporting declarative deployments, dry-runs, and rolling upgrades.

---

## 🏗️ Architecture Diagram

![Session 3 architecture](images/architecture.png)

```
[ dev-user (RBAC Context: dev-user@k8s-lab) ]
                       │
                       ▼ helm install / upgrade
┌────────────────────────────────────────────────────────────────────────┐
│ Namespace: webapp-stack                                                │
│                                                                        │
│   [ Ingress: webapp-ingress (path: /) ]                                │
│                   │                                                    │
│                   ▼                                                    │
│   [ Service: webapp-api (Port 80 -> 8000) ]                            │
│                   │                                                    │
│                   ▼                                                    │
│   [ Deployment: webapp-api (2 Replicas, tag: task3) ]                  │
│       ├── Writes (POST) ──► Service: mysql-write:3306                 │
│       └── Reads (GET)   ──► Service: mysql-read:3306                  │
│                                                                        │
│   ┌──────────────────────────────────────────────────────────────┐     │
│   │ NetworkPolicy: mysql-allow-app (Port 3306)                   │     │
│   │   ├── ALLOW from: app: webapp-api                            │     │
│   │   ├── ALLOW from: app: mysql (Replication traffic)           │     │
│   │   └── DENY  from: all other pods/namespaces                  │     │
│   └──────────────────────────────────────────────────────────────┘     │
│                                                                        │
│   [ Service: mysql-write ]             [ Service: mysql-read ]         │
│          │                                    │                        │
│          ▼                                    ▼                        │
│   [ Pod: mysql-write-xxxxx ]           [ Pods: mysql-read-xxxxx (x2) ] │
│     • role: write                        • role: read                  │
│     • GTID source                        • GTID replica (super_read_only)
│          │                                    │                        │
│          │ (GTID Replication via Port 3306)   │                        │
│          └────────────────────────────────────┘                        │
│                                                                        │
│   [ PVC: mysql-pvc ] (2Gi manual storageClass)                         │
│       ├── subPath: write                  ├── subPathExpr: read/pod-1  │
│       │                                   └── subPathExpr: read/pod-2  │
│       ▼                                                                │
│   [ PV: mysql-pv (/data/webapp-mysql on minikube-m02) ]                │
└────────────────────────────────────────────────────────────────────────┘
```

---

## 📂 Repository & Chart Structure

```
Task-3/
├── README.md                      # Comprehensive submission report
├── setup-dev-user.ps1             # Turnkey PowerShell script to configure dev-user RBAC
├── setup-dev-user.sh              # Equivalent Bash script for Linux/Git Bash
├── manifests/                     # Raw declarative Kubernetes manifests
│   ├── 01-rbac.yaml               # Role, RoleBinding, ClusterRole, ClusterRoleBinding
│   ├── 02-secret.yaml             # mysql-secret (root, app, replication passwords)
│   ├── 03-configmap.yaml          # webapp-config (split read/write hosts)
│   ├── 04-pv.yaml                 # mysql-pv (2Gi, pinned to minikube-m02)
│   ├── 05-pvc.yaml                # mysql-pvc
│   ├── 06-mysql-write.yaml        # mysql-write Deployment (1 replica) + Service
│   ├── 07-mysql-read.yaml         # mysql-read Deployment (2 replicas) + Service
│   ├── 08-webapp.yaml             # webapp-api Deployment (2 replicas) + Service
│   ├── 09-networkpolicy.yaml      # mysql-allow-app NetworkPolicy
│   └── 10-ingress.yaml            # webapp-ingress resource
├── webapp-stack/                  # Packaged Helm chart
│   ├── Chart.yaml                 # Chart metadata
│   ├── values.yaml                # Configurable parameters (replicas, images, storage)
│   └── templates/                 # Parametric templates
│       ├── _helpers.tpl
│       ├── secret.yaml
│       ├── configmap.yaml
│       ├── pv.yaml
│       ├── pvc.yaml
│       ├── mysql-write.yaml
│       ├── mysql-read.yaml
│       ├── webapp.yaml
│       ├── networkpolicy.yaml
│       ├── ingress.yaml
│       └── NOTES.txt
└── screenshots/                   # Verification screenshots
    ├── 01-rbac-identity.png
    ├── 02-helm-deployed.png
    ├── 03-all-resources.png
    ├── 04-pods-nodes.png
    ├── 05-storage-subpaths.png
    ├── 06-replication-status.png
    ├── 07-super-read-only.png
    ├── 08-app-env.png
    ├── 09-api-info.png
    ├── 10-write-read-split.png
    ├── 11-networkpolicy-test.png
    └── 12-helm-scaling.png
```

---

## 💡 Key Architectural Details

### 1. MySQL Read Replicas & GTID Replication
- When `mysql-write` starts, its entrypoint executes `/docker-entrypoint-initdb.d/01-setup.sh` with `MYSQL_ROLE=source`. It creates the database, app user, and a replication user `repl` with `REPLICATION SLAVE` privileges.
- When each `mysql-read` pod starts (`MYSQL_ROLE=replica`), it calculates a unique `server_id` derived from its Downward API `POD_IP` (`1000 + ip3 * 256 + ip4`), configures `CHANGE REPLICATION SOURCE TO SOURCE_HOST='mysql-write'`, starts replication (`START REPLICA`), and enables `SET PERSIST super_read_only = ON`.

### 2. Multi-Container Storage Sharing without Volume Collisions
All 3 MySQL servers run on `minikube-m02` via PV `nodeAffinity`. To prevent corruption:
- `mysql-write` mounts `subPath: write`.
- `mysql-read` uses Kubernetes Downward API to pass `metadata.name` into `POD_NAME`, mounting `subPathExpr: read/$(POD_NAME)`.
- On the host, the directory layout is completely separated:
  ```text
  /data/webapp-mysql/
  ├── write/
  └── read/
      ├── mysql-read-xxxxx/
      └── mysql-read-yyyyy/
  ```

### 3. Least-Privilege RBAC User (`dev-user`)
- User credentials are generated via OpenSSL and approved through the Kubernetes `CertificateSigningRequest` API with `CN=dev-user` and `O=webapp-devs`.
- Bound to Role `webapp-developer` (full control inside `webapp-stack`) and ClusterRole `pv-manager` (ability to manage persistent volumes).
- `dev-user` cannot read cluster nodes, secrets outside `webapp-stack`, or execute commands in kube-system.

### 4. Zero-Trust NetworkPolicy
- The `mysql-allow-app` policy isolates pods with label `app: mysql`.
- Only ingress traffic on TCP port 3306 from `app: webapp-api` (frontend queries) and `app: mysql` (replication sync) is allowed. Any unauthenticated pod (e.g. `nettest`) is blocked and times out.

---

## 📸 Verification & Screenshots

### 1. Dev-User Identity & Scoped RBAC Rights
Verifying `dev-user` credentials, permissions inside `webapp-stack`, and forbidden access outside:
```powershell
kubectl auth whoami
kubectl auth can-i create deployments -n webapp-stack
kubectl auth can-i create persistentvolumes
kubectl get nodes
```
![01 RBAC Identity](screenshots/01-rbac-identity.png)

---

### 2. Helm Chart Installation
Verifying the chart was installed as release `webapp` in namespace `webapp-stack` by `dev-user`:
```powershell
helm list -n webapp-stack
helm status webapp -n webapp-stack
```
![02 Helm Deployed](screenshots/02-helm-deployed.png)

---

### 3. All Kubernetes Resources Created by Helm
Verifying Deployments, Services, PVC, Secret, ConfigMap, Ingress, and NetworkPolicy:
```powershell
kubectl get deploy,svc,pvc,secret,configmap,ingress,networkpolicy -n webapp-stack
```
![03 All Resources](screenshots/03-all-resources.png)

---

### 4. Pods and Nodes Distribution
Verifying that all 5 application and database pods are running healthy with `task3` images:
```powershell
kubectl get deploy -n webapp-stack -o wide
kubectl get pods -n webapp-stack -o wide
```
![04 Pods and Nodes](screenshots/04-pods-nodes.png)

---

### 5. Storage Subpaths on Node (`minikube-m02`)
Verifying the physical directory isolation on node `minikube-m02`:
```powershell
minikube ssh -n minikube-m02 -- ls -la /data/webapp-mysql /data/webapp-mysql/read
```
![05 Storage Subpaths](screenshots/05-storage-subpaths.png)

---

### 6. MySQL GTID Replication Status
Verifying both `Replica_IO_Running: Yes` and `Replica_SQL_Running: Yes` on `mysql-read`:
```powershell
kubectl exec -n webapp-stack deploy/mysql-read -- mysql -uroot -prootpass123 -e "SHOW REPLICA STATUS\G"
```
![06 Replication Status](screenshots/06-replication-status.png)

---

### 7. Read-Only Protection on Read Replica
Verifying that direct write operations on read replicas are strictly forbidden:
```powershell
kubectl exec -n webapp-stack deploy/mysql-read -- mysql -uroot -prootpass123 -e "CREATE DATABASE test;"
```
*Expected Error:* `ERROR 1290 (HY000): The MySQL server is running with the --super-read-only option so it cannot execute this statement`

![07 Super Read Only](screenshots/07-super-read-only.png)

---

### 8. App Environment Configuration
Verifying that `webapp-api` receives `MYSQL_WRITE_HOST` and `MYSQL_READ_HOST` without obsolete `MYSQL_HOST`:
```powershell
kubectl exec -n webapp-stack deploy/webapp-api -- env | Select-String "MYSQL_|APP_"
```
![08 App Environment](screenshots/08-app-env.png)

---

### 9. Application Info Endpoint via Ingress
Port-forwarding Ingress (`kubectl --context minikube port-forward -n ingress-nginx svc/ingress-nginx-controller 8080:80`) and querying `/api/info`:
```powershell
curl.exe http://localhost:8080/api/info
```
*Shows `write_db` with `read_only: 0` and `read_db` with `read_only: 1`.*

![09 API Info](screenshots/09-api-info.png)

---

### 10. Split Write and Read Verification
Posting a new message (routed to `mysql-write`) and reading messages (served by `mysql-read`):
```powershell
# Write to primary server:
curl.exe -X POST http://localhost:8080/api/messages -H "Content-Type: application/json" --% -d "{\"author\":\"student\",\"content\":\"Testing MySQL Read Replicas!\"}"

# Read from read replica:
curl.exe http://localhost:8080/api/messages
```
![10 Write Read Split](screenshots/10-write-read-split.png)

---

### 11. NetworkPolicy Security Verification
Proving zero-trust isolation: `webapp-api` connects successfully, while unauthorized pods (`nettest`) are blocked:
```powershell
# 1. Allowed: From webapp-api pod
kubectl exec -n webapp-stack deploy/webapp-api -- python -c "import socket; socket.create_connection(('mysql-write', 3306), 3); print('connected')"

# 2. Blocked: From unauthorized temporary pod (Times out)
kubectl run nettest -n webapp-stack --rm -it --restart=Never --image=busybox:1.36 -- nc -zv -w 3 mysql-write 3306
```
![11 NetworkPolicy Enforcement](screenshots/11-networkpolicy-test.png)

---

### 12. Helm Dynamic Upgrade & Scaling
Scaling the app deployment from 2 to 3 replicas dynamically via Helm:
```powershell
helm upgrade webapp ./webapp-stack -n webapp-stack --set app.replicaCount=3
kubectl get deploy webapp-api -n webapp-stack
```
![12 Helm Scaling](screenshots/12-helm-scaling.png)

---

## 🛠️ Complete Step-by-Step Execution Guide

### Step 1: Clean Up Task 2 Resources & Old Data
Open PowerShell as administrator:
```powershell
# Switch to admin context
kubectl config use-context minikube

# Delete previous deployment objects and persistent volume
kubectl delete -n webapp-stack ingress/webapp-ingress deploy/webapp-api deploy/mysql svc/webapp-api svc/mysql configmap/webapp-config secret/mysql-secret pvc/mysql-pvc --ignore-not-found=true
kubectl delete pv mysql-pv --ignore-not-found=true

# Wipe old MySQL database folder from minikube-m02 so the write server starts clean
minikube ssh -n minikube-m02 -- sudo rm -rf /data/webapp-mysql
```

---

### Step 2: Build & Load `task3` Images
Navigate to `Task-3/`:
```powershell
cd D:\Courses\K8s\Kubernetes-Course-Tasks\Task-3

# Build task3 images
docker build -t webapp-api:task3 ./webapp
docker build -t webapp-mysql:task3 ./mysql

# Load images into Minikube
minikube image load webapp-api:task3
minikube image load webapp-mysql:task3

# Verify images are loaded
minikube image ls | Select-String "webapp.*task3"
```

---

### Step 3: Apply RBAC & Create `dev-user`
Apply the RBAC definitions and run the turnkey setup script:
```powershell
# Apply Role, RoleBinding, ClusterRole, and ClusterRoleBinding (as admin)
kubectl apply -f manifests/01-rbac.yaml

# Run the automated setup script to generate keys, CSR, and configure kubeconfig
.\setup-dev-user.ps1
```
*The script automatically generates client certificates, approves the CSR, configures context `dev-user@k8s-lab`, and switches your active context to `dev-user`.*

Verify `dev-user` permissions:
```powershell
kubectl auth whoami
kubectl auth can-i create deployments -n webapp-stack
kubectl get nodes  # Forbidden!
```

---

### Step 4: Install the Helm Chart as `dev-user`
Lint and install the chart as `dev-user`:
```powershell
# Verify chart syntax
helm lint ./webapp-stack

# Install release 'webapp'
helm install webapp ./webapp-stack -n webapp-stack

# Watch pods reach Ready state (MySQL write starts first, then read replicas sync)
kubectl get pods -n webapp-stack -w
```

---

### Step 5: Port-Forward Ingress & Test Stack
Open a second PowerShell window with admin privileges to port-forward the Ingress Controller:
```powershell
kubectl --context minikube port-forward -n ingress-nginx svc/ingress-nginx-controller 8080:80
```

Back in your main window (`dev-user`), test the endpoints:
```powershell
# Query Info endpoint
curl.exe http://localhost:8080/api/info

# Write a message to mysql-write
curl.exe -X POST http://localhost:8080/api/messages -H "Content-Type: application/json" --% -d "{\"author\":\"student\",\"content\":\"Testing MySQL Read Replicas!\"}"

# Read messages from mysql-read
curl.exe http://localhost:8080/api/messages
```

---

### Step 6: Test NetworkPolicy Enforcement
Verify that unauthorized pods cannot connect to MySQL port 3306:
```powershell
# Connection from app works
kubectl exec -n webapp-stack deploy/webapp-api -- python -c "import socket; socket.create_connection(('mysql-write', 3306), 3); print('connected')"

# Connection from random busybox pod is dropped/timed out
kubectl run nettest -n webapp-stack --rm -it --restart=Never --image=busybox:1.36 -- nc -zv -w 3 mysql-write 3306
```

---

### Step 7: Test Helm Scaling & Rollback
Scale the app replicas using Helm values:
```powershell
# Scale to 3 replicas
helm upgrade webapp ./webapp-stack -n webapp-stack --set app.replicaCount=3
kubectl get deploy webapp-api -n webapp-stack

# Rollback to revision 1
helm rollback webapp 1 -n webapp-stack
kubectl get deploy webapp-api -n webapp-stack
```

---

### Step 8: Commit & Push to GitHub
Place your captured screenshots in `Task-3/screenshots/` and push:
```powershell
git add .
git commit -m "Complete Task Session 3 & 4: MySQL Read Replicas, RBAC, NetworkPolicy & Helm"
git push origin main
```
