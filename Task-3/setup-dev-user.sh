#!/usr/bin/env bash
# Turnkey script to set up dev-user RBAC credentials and kubeconfig
set -e

NAMESPACE=${1:-"webapp-stack"}

echo "=== Setting up dev-user for Kubernetes ==="

# 1. Generate private key and CSR
echo "[1/6] Generating private key (dev-user.key) and CSR (dev-user.csr)..."
openssl genrsa -out dev-user.key 2048
export MSYS_NO_PATHCONV=1
openssl req -new -key dev-user.key -out dev-user.csr -subj "/CN=dev-user/O=webapp-devs"

# 2. Submit CertificateSigningRequest
echo "[2/6] Submitting CertificateSigningRequest to Kubernetes..."
CSR_BASE64=$(base64 < dev-user.csr | tr -d '\n')
kubectl delete csr dev-user --ignore-not-found=true

cat <<EOF | kubectl apply -f -
apiVersion: certificates.k8s.io/v1
kind: CertificateSigningRequest
metadata:
  name: dev-user
spec:
  request: ${CSR_BASE64}
  signerName: kubernetes.io/kube-apiserver-client
  usages:
    - client auth
EOF

# 3. Approve CSR
echo "[3/6] Approving CSR as admin..."
kubectl certificate approve dev-user

# 4. Extract signed certificate
echo "[4/6] Extracting signed client certificate (dev-user.crt)..."
kubectl get csr dev-user -o jsonpath='{.status.certificate}' | base64 -d > dev-user.crt

# 5. Configure kubeconfig
echo "[5/6] Configuring kubeconfig context dev-user@k8s-lab..."
SERVER=$(kubectl config view --minify -o jsonpath='{.clusters[0].cluster.server}')
MINIKUBE_CA="${HOME}/.minikube/ca.crt"

kubectl config set-cluster k8s-lab --server="${SERVER}" --certificate-authority="${MINIKUBE_CA}" --embed-certs=true
kubectl config set-credentials dev-user --client-certificate=dev-user.crt --client-key=dev-user.key --embed-certs=true
kubectl config set-context dev-user@k8s-lab --cluster=k8s-lab --user=dev-user --namespace="${NAMESPACE}"
kubectl config use-context dev-user@k8s-lab

# 6. Verify
echo "[6/6] Verifying dev-user identity..."
kubectl auth whoami
echo "Successfully switched context to dev-user@k8s-lab!"
