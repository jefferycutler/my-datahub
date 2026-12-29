# My Datahub Kubernetes Infrastructure

## Deployment

### Prerequisites
- `kubectl` configured
- `helm` installed

### 1. Namespaces
Create the required namespaces:
```bash
kubectl apply -f namespaces.yaml
```

### 2. Kubernetes Dashboard
Install the Kubernetes Dashboard:
```bash
helm repo add kubernetes-dashboard https://kubernetes.github.io/dashboard
helm repo update
helm upgrade --install kubernetes-dashboard kubernetes-dashboard/kubernetes-dashboard \
    -n kubernetes-dashboard --create-namespace \
    -f k8s/charts/kubernetes-dashboard/values.yaml
```

#### Access
1. Create Admin User (if not already done):
```bash
   kubectl apply -f k8s/charts/kubernetes-dashboard/dashboard-admin.yaml
```
2. Generate Token:
```bash
   kubectl -n kubernetes-dashboard create token admin-user
```
3. Open https://dashboard.k8spr.area51 and login with the token.

### 3. Kafka UI
Install the Kafka UI:
```bash
helm repo add kafka-ui https://provectus.github.io/kafka-ui-charts
helm repo update
helm upgrade --install kafka-ui kafka-ui/kafka-ui \
    -n kafka-ui --create-namespace \
    -f charts/kafka-ui/values.yaml
```

# Airflow
helm repo add apache-airflow https://airflow.apache.org
helm repo update
helm install airflow apache-airflow/airflow \
    --namespace airflow \
    -f k8s/charts/airflow/values.yaml

# Grafana
Datasources (provisioned, read-only in the UI): VictoriaLogs on `viclog`, and
MariaDB via the MaxScale VIP. Grafana's own config DB is the `grafana` schema
on MariaDB, so the pod is stateless (no PVC).

1. MariaDB (created manually on the current primary — it replicates; MaxScale
   sends all queries to the primary):
   - Database `grafana`, user `gf` with full access to `grafana.*`
     (Grafana's own config store). The account's host part must match the
     k3s node IPs and the MaxScale hosts (`%`).
   - A separate read-only user for the MariaDB datasource. Grant table-level
     `SELECT` only — never schema-wide on `airflow` (`airflow.connection` /
     `airflow.variable` hold stored credentials).
   - After creating users, reload MaxScale's user cache on both DB hosts:
     `ansible databases -i inventory.pr.yaml -b -m ansible.builtin.command -a "maxctrl reload service RW-Split-Service"`
2. Create the `grafana-secrets` Secret. The command prompts for each value,
   so no value is echoed or written to shell history:
```bash
kubectl apply -f k8s/namespaces.yaml
args=()
for k in admin-user admin-password GF_DATABASE_USER GF_DATABASE_PASSWORD \
         MARIADB_RO_USER MARIADB_RO_PW VICTORIALOGS_USER VICTORIALOGS_PW; do
  read -rsp "$k: " v; echo; args+=(--from-literal="$k=$v")
done
kubectl create secret generic grafana-secrets -n grafana "${args[@]}" \
    --dry-run=client -o yaml | kubectl apply -f -
unset args v
```
3. Install (the old `grafana/grafana` chart is deprecated — use grafana-community):
```bash
helm repo add grafana-community https://grafana-community.github.io/helm-charts
helm repo update
helm upgrade --install grafana grafana-community/grafana --version 14.7.1 \
    -n grafana -f k8s/charts/grafana/values.yaml
```
4. Add `192.168.30.100 grafana.k8spr.area51` to `/etc/hosts`, open
   https://grafana.k8spr.area51 and log in with the admin values from step 2.

Troubleshooting: if the pod crash-loops with `Error 1054: Unknown column 'uid'`,
the `grafana` schema is inconsistent (see the Grafana gotcha in CLAUDE.md).
Redeploying will not fix it: scale to 0, drop all tables in `grafana`, scale
to 1.

# cert-manager

Single Let's Encrypt (DNS-01, Cloud DNS zone `jeffdoesdata-ca`) client for
every lab certificate. Values in `k8s/charts/cert-manager/values.yaml`,
issuers in `k8s/charts/cert-manager/clusterissuers.yaml`. GCP side (zone,
records, SA `acme-certmanager`) is in `gcp/terraform/dns.tf`.

1. Create the namespace and the SA key Secret. The key goes straight from
   gcloud into the Secret and is never printed or written to disk:
```bash
kubectl create namespace cert-manager
set -o pipefail
gcloud iam service-accounts keys create - \
    --iam-account acme-certmanager@cutlernet-datahub.iam.gserviceaccount.com \
    --project cutlernet-datahub 2>/dev/null \
  | kubectl -n cert-manager create secret generic clouddns-acme-sa \
    --from-file=key.json=/dev/stdin
```
   Then delete any older key for the SA in GCP (IAM → Service accounts →
   acme-certmanager → Keys).
2. Install:
```bash
helm repo add jetstack https://charts.jetstack.io
helm repo update jetstack
helm upgrade --install cert-manager jetstack/cert-manager --version v1.22.0 \
    -n cert-manager -f k8s/charts/cert-manager/values.yaml --wait
```
3. Issuers:
```bash
kubectl apply -f k8s/charts/cert-manager/clusterissuers.yaml
```
