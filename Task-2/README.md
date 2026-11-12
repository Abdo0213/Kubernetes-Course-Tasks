# Task Session 2: FastAPI + MySQL with ConfigMap, Secret & Ingress

## 📌 Project Overview

This project implements a multi-tier, production-ready web application architecture on Kubernetes:
- **Frontend / Application Layer:** A **FastAPI** guestbook application running **2 replicas** (`webapp-api`), exposing REST endpoints (`/`, `/health`, `/api/info`, `/api/messages`).
- **Database Layer:** A **MySQL 8.4** database running **1 replica** (`mysql`) with a `Recreate` deployment strategy.
- **Storage & State Persistence:** MySQL data is stored on a **2Gi hostPath PersistentVolume (`mysql-pv`)** bound to a PersistentVolumeClaim (`mysql-pvc`), strictly pinned to worker node **`minikube-m02`** via `nodeAffinity`.
- **Decoupled Configuration:**
  - Non-sensitive parameters (`APP_TITLE`, `APP_ENV`, `MYSQL_HOST`, `MYSQL_PORT`, `MYSQL_DATABASE`) are decoupled into a **ConfigMap** (`webapp-config`).
  - Sensitive credentials (`root-password`, `app-user`, `app-password`) are protected in a **Secret** (`mysql-secret`).
- **Traffic Routing:** An **NGINX Ingress Controller** exposes the application to external traffic on path `/`.
- **Fault-Tolerance & Data Persistence:** Verified that when the MySQL Pod is terminated, submitted messages survive container restarts without data loss.

---

## 🏗️ Architecture Diagram

![Session 2 architecture](images/architecture.png)

```
[ Client Browser / curl ]
           │
           ▼ (HTTP Port 80 / 8080)
┌────────────────────────────────────────────────────────┐
│ NGINX Ingress Controller (ingress-nginx namespace)    │
│  └── Ingress: webapp-ingress (path: /)                 │
└──────────────────────────┬─────────────────────────────┘
                           │
                           ▼
┌────────────────────────────────────────────────────────┐
│ Service: webapp-api (ClusterIP, Port 80 -> 8000)       │
├────────────────────────────────────────────────────────┤
│ Deployment: webapp-api (2 Replicas)                    │
│  ├── Pod 1 (FastAPI, Port 8000)                        │
│  └── Pod 2 (FastAPI, Port 8000)                        │
│                                                        │
│ Config & Secrets injected:                             │
│  ├── ConfigMap: webapp-config                          │
│  └── Secret: mysql-secret                              │
└──────────────────────────┬─────────────────────────────┘
                           │
                           ▼
┌────────────────────────────────────────────────────────┐
│ Service: mysql (ClusterIP, Port 3306)                  │
├────────────────────────────────────────────────────────┤
│ Deployment: mysql (1 Replica, Recreate strategy)       │
│  └── Pod: mysql-xxxxx (pinned to minikube-m02)         │
│                                                        │
│ Mounted Volume:                                        │
│  └── PVC: mysql-pvc (2Gi, storageClass: manual)        │
│       └── PV: mysql-pv (/data/webapp-mysql)            │
│            └── nodeAffinity: minikube-m02              │
└────────────────────────────────────────────────────────┘
```

---

## 📂 Manifests Structure

All Kubernetes manifests are organized under the [`k8s/`](./k8s) directory:

| Manifest | Kind | Description |
| :--- | :--- | :--- |
| [`k8s/01-namespace.yaml`](./k8s/01-namespace.yaml) | `Namespace` | Creates isolated namespace `webapp-stack`. |
| [`k8s/02-secret.yaml`](./k8s/02-secret.yaml) | `Secret` | Stores MySQL root password and application database user credentials. |
| [`k8s/03-configmap.yaml`](./k8s/03-configmap.yaml) | `ConfigMap` | Stores application title, environment, MySQL host, and database name. |
| [`k8s/04-pv.yaml`](./k8s/04-pv.yaml) | `PersistentVolume` | 2Gi volume with `storageClassName: manual` pinned to `minikube-m02`. |
| [`k8s/05-pvc.yaml`](./k8s/05-pvc.yaml) | `PersistentVolumeClaim` | Claims `mysql-pv` in `webapp-stack` with `ReadWriteOnce`. |
| [`k8s/06-mysql.yaml`](./k8s/06-mysql.yaml) | `Deployment` + `Service` | MySQL server mounting PVC at `/var/lib/mysql`, ClusterIP on 3306. |
| [`k8s/07-webapp.yaml`](./k8s/07-webapp.yaml) | `Deployment` + `Service` | 2-replica FastAPI app pulling config/secrets, ClusterIP on 80. |
| [`k8s/08-ingress.yaml`](./k8s/08-ingress.yaml) | `Ingress` | NGINX Ingress routing root path `/` to `webapp-api:80`. |

---

## 💡 Key Technical Decisions

1. **Why `nodeAffinity` on the PersistentVolume?**
   `hostPath` volumes reside on the local filesystem of a specific node. Without pinning, if the MySQL Pod were rescheduled to another node (e.g. `minikube` or `minikube-m03`), it would mount an empty folder and existing database data would be unavailable. `nodeAffinity` guarantees MySQL always runs on `minikube-m02` where the data actually resides.
2. **Why `storageClassName: manual`?**
   Specifying a custom storage class prevents Minikube's default dynamic provisioner from intercepting the PVC and creating a separate volume, ensuring the PVC binds directly to our pre-created `mysql-pv`.
3. **Why `strategy: Recreate` on MySQL?**
   Because MySQL cannot safely permit multiple instances writing concurrently to the same `/var/lib/mysql` data directory. `Recreate` guarantees the old Pod is completely stopped before a new one is launched.

---

## 📸 Verification & Screenshots

### 1. Built Images Loaded into Minikube
Verification that `webapp-api:task2` and `webapp-mysql:task2` are available inside Minikube.
```bash
minikube image ls | grep webapp
```
![01 Minikube Images](screenshots/01-images.png)

---

### 2. Bound PersistentVolume and PersistentVolumeClaim
Verification that `mysql-pv` is `Bound` to `webapp-stack/mysql-pvc` with `2Gi` capacity and `manual` storage class.
```bash
kubectl get pv mysql-pv
kubectl get pvc mysql-pvc -n webapp-stack
```
![02 PV and PVC](screenshots/02-pv-pvc.png)

---

### 3. Deployments & Pods Running Across Cluster Nodes
Verification that MySQL is scheduled on `minikube-m02` and both `webapp-api` replicas are running healthy.
```bash
kubectl get deploy,pods -n webapp-stack -o wide
```
![03 Deployments and Pods](screenshots/03-pods-running.png)

---

### 4. Ingress Controller and Ingress Resource
Verification that the NGINX Ingress controller is running and `webapp-ingress` is configured with path `/`.
```bash
kubectl get pods -n ingress-nginx
kubectl get ingress webapp-ingress -n webapp-stack
```
![04 Ingress](screenshots/04-ingress.png)

---

### 5. Ingress API Access (`/api/info` and `/api/messages`)
Verification of application configuration and reading default database messages via Ingress:
```bash
curl.exe http://localhost:8080/api/info
curl.exe http://localhost:8080/api/messages
```
![05 API Info and Messages](screenshots/05-api-info-messages.png)

---

### 6. Submitting a New Message (HTTP POST)
Creating a new message in the database via the API:
```powershell
# PowerShell with stop-parsing operator (--%):
curl.exe -X POST http://127.0.0.1:8080/api/messages -H "Content-Type: application/json" --% -d "{\"author\":\"student\",\"content\":\"hello from MLOPS MENA\"}"

# Or native PowerShell Invoke-RestMethod:
Invoke-RestMethod -Uri "http://127.0.0.1:8080/api/messages" -Method Post -ContentType "application/json" -Body '{"author":"student","content":"hello from MLOPS MENA"}'
```
![06 Post Message](screenshots/06-post-message.png)

---

### 7. MySQL Pod Deletion
Simulating a Pod crash/restart by deleting the MySQL Pod:
```bash
kubectl delete pod -n webapp-stack -l app=mysql
kubectl get pods -n webapp-stack -w
```
![07 Pod Deletion](screenshots/07-pod-deletion.png)

---

### 8. Data Persistence Verification
Verifying that after the MySQL Pod restarts, all previous messages (including the submitted message) remain completely intact:
```bash
curl.exe http://127.0.0.1:8080/api/messages
```
![08 Data Persistence Verified](screenshots/08-data-persistence.png)

---

### 9. Live Web Application UI (Browser Ingress Access)
Accessing the application frontend via browser at `http://localhost:8080` (or `http://127.0.0.1:8080`) routed through the NGINX Ingress Controller. 
The UI displays:
- Application Title: `hello in MLOPS MENA COMMUNITY`
- Serving App Pod & Environment from ConfigMap: `dev`
- Connected MySQL backend server: `mysql-785fc86dd4-2d9hj`
- Interactive Guestbook with submitted and persistent messages (`Abdo: Heloo 123`, `student: hello from MLOPS MENA`, and default entries):

![Live Web UI](screenshots/web-ui.jpg)

---

## 🛠️ Step-by-Step Instructions to Reproduce

### Step 1: Start 3-Node Cluster & Enable Ingress
```powershell
minikube start --nodes 3 --driver=docker
minikube addons enable ingress
```

### Step 2: Build and Load Docker Images
Navigate to `Task-2/`:
```powershell
cd Task-2
docker build -t webapp-api:task2 ./webapp
docker build -t webapp-mysql:task2 ./mysql

minikube image load webapp-api:task2
minikube image load webapp-mysql:task2
```

### Step 3: Apply Kubernetes Manifests in Order
```powershell
kubectl apply -f k8s/01-namespace.yaml
kubectl apply -f k8s/02-secret.yaml
kubectl apply -f k8s/03-configmap.yaml
kubectl apply -f k8s/04-pv.yaml
kubectl apply -f k8s/05-pvc.yaml
kubectl apply -f k8s/06-mysql.yaml
kubectl apply -f k8s/07-webapp.yaml
kubectl apply -f k8s/08-ingress.yaml
```

Wait for all pods to be `Running` and ready:
```powershell
kubectl get pods -n webapp-stack -w
```

### Step 4: Access Ingress & Verify Data
In a separate terminal, port-forward the Ingress controller:
```powershell
kubectl port-forward -n ingress-nginx svc/ingress-nginx-controller 8080:80
```

In your main terminal, test endpoints and submit a message:
```powershell
curl.exe http://127.0.0.1:8080/api/info
curl.exe http://127.0.0.1:8080/api/messages

# Submit message via curl or Invoke-RestMethod:
curl.exe -X POST http://127.0.0.1:8080/api/messages -H "Content-Type: application/json" --% -d "{\"author\":\"student\",\"content\":\"hello from MLOPS MENA\"}"
```

You can also open **`http://localhost:8080`** in your browser to view the interactive Guestbook UI.

### Step 5: Verify Persistence Across Restarts
```powershell
# Delete the MySQL pod
kubectl delete pod -n webapp-stack -l app=mysql

# Wait for the replacement pod to become ready
kubectl get pods -n webapp-stack -w

# Check messages again - all messages persist!
curl.exe http://localhost:8080/api/messages
```
