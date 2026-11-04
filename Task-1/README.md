# Task 1: Multi-Container Pod with Shared Process Namespace & Lifecycle Observation

Deploy an Nginx "Hello" page on a 3-node Minikube cluster that dynamically displays the current timestamp every 5 seconds without using any storage volumes, followed by failure injection and zero-downtime observation.

```
hello in MLOPS MENA COMMUNITY : 2026-10-15 10:15:05
```

---

## 🏗️ Architecture & Core Concept

### Pod Architecture (No Volumes)
Each Pod runs three containers inside a shared process namespace (`shareProcessNamespace: true`):

```
+-----------------------------------------------------------------------------------------+
| Pod: nginx-hello-deployment-xxxxx                                                       |
|                                                                                         |
|  [Init Container: init-done]                                                            |
|    - Prints "done" and exits with status code 0.                                        |
|    - Main and sidecar containers only start after init-done finishes successfully.      |
|                                                                                         |
|  [Main Container: nginx] (PID: 1 or master process)                                     |
|    - Writes initial index.html with current timestamp on start.                         |
|    - Serves web traffic on port 80 (Docroot: /usr/share/nginx/html/index.html).        |
|                                                                                         |
|  [Sidecar Container: time-updater]                                                      |
|    - Runs busybox in a background loop every 5 seconds.                                 |
|    - Locates nginx's PID via `pidof nginx`.                                             |
|    - Writes new timestamp into `/proc/<nginx_pid>/root/usr/share/nginx/html/index.html`. |
|    - *No Kubernetes Volume used!* Cross-container filesystem access via /proc!         |
+-----------------------------------------------------------------------------------------+
```

### Why `shareProcessNamespace: true`?
Under standard container isolation, each container has its own separate PID and mount namespaces. By enabling `shareProcessNamespace: true`:
1. Processes in all containers become visible to each other under `/proc`.
2. The root filesystem of any process running in container A can be accessed by container B via `/proc/<PID>/root`.
3. The `time-updater` sidecar can write directly to Nginx's document root without mounting any shared `emptyDir` or persistent volumes.

---

## 📋 Prerequisites

Before running the commands, ensure you have:
1. **Docker Desktop** installed and running.
2. **Minikube** installed. (If not installed: `winget install Kubernetes.minikube` or download from [minikube.sigs.k8s.io](https://minikube.sigs.k8s.io/docs/start/)).
3. **kubectl** installed (comes bundled with Docker Desktop or Minikube).
4. **PowerShell** or **Git Bash**.

---

## 🚀 Step-by-Step Execution Guide

### Step 1: Start 3-Node Minikube Cluster

Open **PowerShell** (as Administrator if required) and run:

```powershell
# Start minikube with 3 nodes using docker driver
minikube start --nodes 3 --driver=docker

# Verify the 3-node cluster
kubectl get nodes -o wide
```

*Expected Output:*
You should see 3 nodes (`minikube`, `minikube-m02`, `minikube-m03`) in `Ready` status.

> 📷 **Screenshot Placeholder:**
> Save screenshot to `screenshots/01-minikube-nodes.png`
> ![01 Minikube Nodes](screenshots/01-minikube-nodes.png)

---

### Step 2: Deploy the Application

Apply the manifests located in `Task-1/`:

```powershell
# Navigate to Task-1 folder
cd Task-1

# Apply Deployment and Service
kubectl apply -f deployment.yaml
kubectl apply -f service.yaml

# Check rollout status
kubectl rollout status deployment/nginx-hello-deployment
```

Verify Pods and their container statuses:

```powershell
# Get all pods across nodes
kubectl get pods -o wide
```

*Expected Output:*
3 Pods in `Running` status with `2/2` ready containers (the init container has already finished and exited).

> 📷 **Screenshot Placeholder:**
> Save screenshot to `screenshots/02-pods-running.png`
> ![02 Pods Running](screenshots/02-pods-running.png)

---

### Step 3: Verify Init Container & Process Namespace

Check the logs of the `init-done` container and verify the process namespace:

```powershell
# Get pod name
$POD_NAME = (kubectl get pods -l app=nginx-hello -o jsonpath='{.items[0].metadata.name}')

# Check init container logs (prints "done")
kubectl logs $POD_NAME -c init-done

# Verify time-updater can see nginx process
kubectl exec $POD_NAME -c time-updater -- ps aux
```

*Expected Output:*
- `init-done` outputs `done`.
- `ps aux` inside `time-updater` shows both `nginx` processes and `time-updater` processes sharing the PID table.

---

### Step 4: Verify Dynamic Timestamp Updates (No Volumes)

Forward traffic from your local machine to port 8080:

```powershell
# In a separate PowerShell terminal:
kubectl port-forward svc/nginx-hello-service 8080:80
```

Now in your main terminal, test requests every second to observe the timestamp updating every 5 seconds:

```powershell
# Run the included test script:
.\test-loop.ps1 -Url "http://localhost:8080"
```

*Or manually:*
```powershell
for ($i=1; $i -le 10; $i++) {
    curl.exe -s http://localhost:8080
    Start-Sleep -Seconds 2
}
```

*Expected Output:*
```text
hello in MLOPS MENA COMMUNITY : 2026-11-04 13:20:00
hello in MLOPS MENA COMMUNITY : 2026-11-04 13:20:00
hello in MLOPS MENA COMMUNITY : 2026-11-04 13:20:05
hello in MLOPS MENA COMMUNITY : 2026-11-04 13:20:05
hello in MLOPS MENA COMMUNITY : 2026-11-04 13:20:10
```

> 📷 **Screenshot Placeholder:**
> Save screenshot to `screenshots/03-timestamp-updates.png`
> ![03 Timestamp Updates](screenshots/03-timestamp-updates.png)

---

### Step 5: Final Step - Induce Failure & Observe `Init:CrashLoopBackOff`

Now, intentionally force the `init-done` container to fail with exit code 1.

Keep the continuous curl script running in one terminal window, and in your main window apply the broken deployment:

```powershell
# Apply broken deployment where init container exits with 1
kubectl apply -f deployment-broken.yaml

# Watch pods status
kubectl get pods -w
```

*Expected Lifecycle Observation:*
1. Kubernetes starts a new Pod for the rolling update (`maxSurge: 1`).
2. The new Pod executes `init-done` which exits with code 1.
3. The new Pod transitions to: `Init:Error` ➔ `Init:CrashLoopBackOff`.
4. Because the init container never completes, `nginx` and `time-updater` are **never started**.

> 📷 **Screenshot Placeholder:**
> Save screenshot to `screenshots/04-failure-crashloopbackoff.png`
> ![04 CrashLoopBackOff](screenshots/04-failure-crashloopbackoff.png)

---

### Step 6: Failure Diagnosis & Zero-Downtime Verification

#### 1. Zero-Downtime Verification:
Check your running curl terminal (`test-loop.ps1`). You will observe:
- **0 failed HTTP requests**: Requests continue returning HTTP 200 with dynamic timestamps!
- **Reason**: Kubernetes Rolling Update strategy (`maxUnavailable: 0`) keeps the existing healthy Pods in service until the new Pod passes readiness. Because the new Pod is stuck in `Init:CrashLoopBackOff`, Kubernetes refuses to decommission healthy replicas.

> 📷 **Screenshot Placeholder:**
> Save screenshot showing uninterrupted HTTP 200 responses alongside the failing pod:
> `screenshots/05-zero-downtime.png`
> ![05 Zero Downtime](screenshots/05-zero-downtime.png)

#### 2. Pod Failure Diagnosis:
Diagnose the failure using standard Kubernetes inspection commands:

```powershell
# Find the failing pod
$FAIL_POD = (kubectl get pods | Select-String "Init:CrashLoopBackOff" | ForEach-Object { ($_ -split '\s+')[0] })

# View init container logs
kubectl logs $FAIL_POD -c init-done

# Inspect events and failure details
kubectl describe pod $FAIL_POD
```

*Observed Events:*
- `Back-off restarting failed container init-done in pod ...`
- Container exited with status code `1`.

---

### Step 7: Recovery & Rollback

Restore the cluster to a healthy state by re-applying the working deployment or undoing the rollout:

```powershell
# Method A: Re-apply the valid deployment
kubectl apply -f deployment.yaml

# Or Method B: Rollback using rollout undo
# kubectl rollout undo deployment/nginx-hello-deployment

# Verify all pods return to Running
kubectl rollout status deployment/nginx-hello-deployment
kubectl get pods -o wide
```

*Expected Output:*
The failing Pod is terminated, new healthy Pods start, and all replicas show `Running` with `2/2` ready.

> 📷 **Screenshot Placeholder:**
> Save screenshot to `screenshots/06-recovery.png`
> ![06 Recovery](screenshots/06-recovery.png)

---

## 📁 Repository Structure

```
Kubernetes-Course-Tasks/
└── Task-1/
    ├── README.md                 # Complete documentation & report
    ├── deployment.yaml           # Healthy Deployment manifest (3 containers, shareProcessNamespace)
    ├── deployment-broken.yaml    # Manifest with failing init container (exit code 1)
    ├── service.yaml              # NodePort Service manifest
    ├── test-loop.ps1             # PowerShell script to test timestamp & zero downtime
    ├── test-loop.sh              # Bash script to test timestamp & zero downtime
    └── screenshots/              # Required submission screenshots
        ├── 01-minikube-nodes.png
        ├── 02-pods-running.png
        ├── 03-timestamp-updates.png
        ├── 04-failure-crashloopbackoff.png
        ├── 05-zero-downtime.png
        └── 06-recovery.png
```

---

## 🎯 Summary of Key Concepts Demonstrated

| Concept | Implementation in this Task |
| :--- | :--- |
| **Multi-Node Cluster** | 3-node Minikube cluster using Docker driver. |
| **Shared Process Namespace** | `shareProcessNamespace: true` allows sidecar container to inspect and access other containers' filesystem via `/proc/<pid>/root`. |
| **Zero-Volume Inter-Container Sharing** | Dynamically modifying `index.html` across container boundaries without `emptyDir` or persistent storage. |
| **Init Container Semantics** | Main containers wait until init container completes with status `0`. |
| **Failure Handling & Zero Downtime** | Failing init containers cause `Init:CrashLoopBackOff`; RollingUpdate maintains 100% availability on healthy replicas. |
| **Rollback & Self-Healing** | Instant recovery through declarative re-application or `kubectl rollout undo`. |

