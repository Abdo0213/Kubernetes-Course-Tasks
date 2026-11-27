# Turnkey script to set up dev-user RBAC credentials and kubeconfig
param(
    [string]$Namespace = "webapp-stack"
)

$ErrorActionPreference = "Stop"

Write-Host "=== Setting up dev-user for Kubernetes ===" -ForegroundColor Cyan

# 0. Pre-flight check: Ensure cluster is reachable as admin
Write-Host "[0/7] Checking Kubernetes cluster connectivity..." -ForegroundColor Yellow
kubectl config use-context minikube 2>$null
$clusterInfo = kubectl cluster-info 2>&1
if ($LASTEXITCODE -ne 0) {
    Write-Error "Cannot connect to Minikube API server. Please run 'minikube start' first, then rerun this script."
}

# 1. Locate openssl
$opensslCmd = (Get-Command openssl -ErrorAction SilentlyContinue).Source
if (-not $opensslCmd) {
    $gitOpenssl = "C:\Program Files\Git\usr\bin\openssl.exe"
    if (Test-Path $gitOpenssl) {
        $opensslCmd = $gitOpenssl
    } else {
        Write-Error "openssl was not found. Please install Git for Windows or OpenSSL."
    }
}
Write-Host "[1/7] Using OpenSSL at: $opensslCmd" -ForegroundColor Green

# 2. Generate private key and CSR
Write-Host "[2/7] Generating private key (dev-user.key) and CSR (dev-user.csr)..." -ForegroundColor Yellow
& $opensslCmd genrsa -out dev-user.key 2048
$env:MSYS_NO_PATHCONV = "1"
& $opensslCmd req -new -key dev-user.key -out dev-user.csr -subj "/CN=dev-user/O=webapp-devs"

# 3. Read CSR as Base64 (single line)
$csrBytes = [System.IO.File]::ReadAllBytes("$PSScriptRoot\dev-user.csr")
$csrBase64 = [Convert]::ToBase64String($csrBytes)

# 4. Clean up any previous CSR and submit new CertificateSigningRequest
Write-Host "[3/7] Submitting CertificateSigningRequest to Kubernetes..." -ForegroundColor Yellow
kubectl delete csr dev-user --ignore-not-found=true

$csrYaml = @"
apiVersion: certificates.k8s.io/v1
kind: CertificateSigningRequest
metadata:
  name: dev-user
spec:
  request: $csrBase64
  signerName: kubernetes.io/kube-apiserver-client
  usages:
    - client auth
"@

$csrYaml | kubectl apply -f -

# 5. Approve CSR
Write-Host "[4/7] Approving CSR as admin..." -ForegroundColor Yellow
kubectl certificate approve dev-user

# 6. Extract signed certificate
Write-Host "[5/7] Extracting signed client certificate (dev-user.crt)..." -ForegroundColor Yellow
$certBase64 = ""
for ($i=1; $i -le 10; $i++) {
    $certBase64 = (kubectl get csr dev-user -o jsonpath='{.status.certificate}')
    if ($certBase64) { break }
    Start-Sleep -Seconds 1
}

if (-not $certBase64) {
    Write-Error "Failed to retrieve signed certificate from CSR dev-user."
}

$certBytes = [Convert]::FromBase64String($certBase64)
[System.IO.File]::WriteAllBytes("$PSScriptRoot\dev-user.crt", $certBytes)

# 7. Configure kubeconfig
Write-Host "[6/7] Configuring kubeconfig context dev-user@k8s-lab..." -ForegroundColor Yellow
$server = (kubectl config view --minify -o jsonpath='{.clusters[0].cluster.server}')
$minikubeCa = "$env:USERPROFILE\.minikube\ca.crt"
if (-not (Test-Path $minikubeCa)) {
    # Try getting embedded CA
    $caData = (kubectl config view --raw --minify -o jsonpath='{.clusters[0].cluster.certificate-authority-data}')
    $minikubeCa = "$PSScriptRoot\cluster-ca.crt"
    [System.IO.File]::WriteAllBytes($minikubeCa, [Convert]::FromBase64String($caData))
}

kubectl config set-cluster k8s-lab --server="$server" --certificate-authority="$minikubeCa" --embed-certs=true
kubectl config set-credentials dev-user --client-certificate="$PSScriptRoot\dev-user.crt" --client-key="$PSScriptRoot\dev-user.key" --embed-certs=true
kubectl config set-context dev-user@k8s-lab --cluster=k8s-lab --user=dev-user --namespace=$Namespace
kubectl config use-context dev-user@k8s-lab

# 8. Verify identity
Write-Host "[7/7] Verifying dev-user identity..." -ForegroundColor Yellow
kubectl auth whoami
Write-Host "`nSuccessfully switched context to dev-user@k8s-lab!" -ForegroundColor Green
