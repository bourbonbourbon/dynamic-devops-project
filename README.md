# dynamic-devops-project
[![Dynamic DevOps Roadmap](https://devopshive.net/badges/dynamic-devops-roadmap.svg)](https://github.com/DevOpsHiveHQ/dynamic-devops-roadmap)

[![OpenSSF Scorecard](https://api.scorecard.dev/projects/github.com/bourbonbourbon/dynamic-devops-project/badge)](https://scorecard.dev/viewer/?uri=github.com/bourbonbourbon/dynamic-devops-project)

[![CI](https://github.com/bourbonbourbon/dynamic-devops-project/actions/workflows/main.yml/badge.svg)](https://github.com/bourbonbourbon/dynamic-devops-project/actions/workflows/main.yml)

[![OpenSSF Best Practices](https://www.bestpractices.dev/projects/16984/badge)](https://www.bestpractices.dev/projects/16984)

# HiveBox (ddp)

HiveBox is a small Python web service. It is my implementation of the
[HiveBox project](https://devopsroadmap.io/projects/hivebox/) from DevOps Roadmap.

The service reads temperature data from [openSenseMap](https://opensensemap.org)
senseBoxes. It calculates the average temperature and gives it a status:
`Too Cold`, `Good`, or `Too Hot`.

Current version: `0.4.4` (see `src/version.py`).

## How it works

1. A background thread runs one refresh cycle every 300 seconds.
2. The thread requests the data of each senseBox from the openSenseMap API.
3. The service uses only a temperature sensor that:
   - has the icon `osem-thermometer`
   - has the unit `°C`
   - has a measurement that is not older than one hour (compared in UTC)
4. The service calculates the average and rounds it to two decimals.
5. The service writes the result as JSON to:
   - RustFS (S3-compatible object storage), as a stored copy
   - Valkey, as a cache with a lifetime of 300 seconds
6. The service does not cache error results.

A senseBox that gives no usable reading counts as a failed senseBox.
The service writes one warning to the log for each failed senseBox.

### Status rules

| Average temperature | Status |
|---|---|
| 10 or lower | `Too Cold` |
| Above 10, up to and including 36 | `Good` |
| Above 36 | `Too Hot` |

The service rounds the average first. Then it selects the status.

## Endpoints

| Endpoint | Description | Success | Failure |
|---|---|---|---|
| `GET /version` | Returns the application version. | `200` `{"version": "0.4.4"}` | - |
| `GET /temperature` | Returns the average temperature from the cache. On a cache miss, it fetches new data. | `200` `{"avg_temp": 14.98, "status": "Good"}` | `500` when no senseBox gives a reading. `503` when Valkey is not available. |
| `GET /store` | Fetches new data and writes it to RustFS and to the cache. | `200` (same body as `/temperature`) | `503` `{"error": "object storage unavailable"}` when the RustFS write fails. |
| `GET /cache` | Fetches new data and writes it to the Valkey cache only. Does not use RustFS. | `200` (same body as `/temperature`) | `500` when no senseBox gives a reading. `503` when Valkey is not available. |
| `GET /readyz` | Readiness check. | `200` | `503` when a check fails. |
| `GET /metrics` | Prometheus metrics. | `200` | - |

### Readiness (`/readyz`)

The endpoint returns `200` only when all these conditions are true:

- At least half of the senseBoxes, plus one, give a usable reading.
- The last successful cache write is not older than two cycles (600 seconds).
- The last successful RustFS write is not older than two cycles (600 seconds).

The response body shows each check. Example:

```json
{
  "ready": true,
  "checks": {
    "senseboxes_reachable": true,
    "cache_fresh": true,
    "store_fresh": true
  },
  "reachable_senseboxes": 6
}
```

The endpoint returns `503` before the first successful refresh.

### Metrics (`/metrics`)

The service exports the default Python metrics and these custom metrics:

| Metric | Type | Description |
|---|---|---|
| `version_requests_total` | counter | Number of `/version` requests. |
| `temp_requests_total` | counter | Number of `/temperature` requests (cache hits and misses). |
| `store_requests_total` | counter | Number of `/store` requests. |
| `cache_requests_total` | counter | Number of `/cache` requests. |
| `cache_last_refresh_timestamp_seconds` | gauge | Unix time of the last successful cache write. |
| `store_last_write_timestamp_seconds` | gauge | Unix time of the last successful RustFS write. |
| `failed_sensebox_count` | gauge | Number of failed senseBoxes in the last refresh. |

Prometheus calculates the age at query time:

- Cache age in seconds: `time() - cache_last_refresh_timestamp_seconds`
- Store age in seconds: `time() - store_last_write_timestamp_seconds`

## Configuration

The service reads its settings from environment variables.
Environment variables take precedence over the `.env` file in the project root.
Kubernetes and CI pass their values as environment variables.

| Variable | Description | Example |
|---|---|---|
| `PORT` | Port of the web server. | `8080` |
| `HOST` | Address of the web server. | `0.0.0.0` |
| `SENSEBOXES` | senseBox IDs, separated by commas. | `6534539d7551270007664eaa,664375d1eb5aad000763e640` |
| `S3_ENDPOINT_URL` | URL of the S3-compatible storage (RustFS). | `http://localhost:9000` |
| `S3_ACCESS_KEY` | Access key of the storage. You can also set `S3_ACCESS_KEY_FILE` to a file path. | `ROOTUSER` |
| `S3_SECRET_KEY` | Secret key of the storage. You can also set `S3_SECRET_KEY_FILE` to a file path. | (set your own value) |
| `S3_BUCKET` | Bucket name. The service creates the bucket if it does not exist. | `avg-temp` |
| `S3_OBJECT` | Object name in the bucket. | `avg-temp` |
| `S3_REGION` | Region name for the S3 client. Optional. Default: `us-east-1`. | `us-east-1` |
| `VKURL` | Host name of Valkey. | `localhost` |
| `VKPORT` | Port of Valkey. | `6379` |

All variables are required except `S3_REGION`. The service fails at startup when a required variable is missing.

> **Warning:** Do not commit the `.env` file. Use placeholder values in `.env.example`.
> Use real secrets only in your local `.env`, in the CI secret `DOTENV`, or in Kubernetes Secrets.

## Requirements

- Python 3.14
- Docker (for Valkey, RustFS, and the image build)
- `kubectl`, `kind`, and `helm` (for the Kubernetes steps)
- terraform (version 1.17.x)
- az (Azure CLI)
- kubelogin

## Run locally

1. Create a virtual environment and install the packages:

   ```bash
   python -m venv venv
   source venv/bin/activate
   pip install --require-hashes -r requirements.txt -r requirements-test.txt
   ```

2. Create a `.env` file from `.env.example`. Set `VKURL=localhost` and
   `S3_ENDPOINT_URL=http://localhost:9000`. Set your own `S3_SECRET_KEY`.

3. Start Valkey:

   ```bash
   docker run -d --name valkey -p 6379:6379 valkey/valkey:latest
   ```

4. Start RustFS. Use a pinned tag from
   [Docker Hub](https://hub.docker.com/r/rustfs/rustfs) in place of `<rustfs-tag>`:

   ```bash
   docker run -d --name rustfs -p 9000:9000 \
     -e RUSTFS_ACCESS_KEY=ROOTUSER \
     -e RUSTFS_SECRET_KEY=<your-secret> \
     -v "$(pwd)/rustfs-data:/data" \
     rustfs/rustfs:<rustfs-tag>
   ```

   Port `9000` is the S3 API. Make sure the values in `.env` match the keys that you set here.

5. Start the application:

   ```bash
   python src/app.py
   ```

6. Test the endpoints:

   ```bash
   curl -i http://localhost:8080/version
   curl -i http://localhost:8080/temperature
   curl -i http://localhost:8080/readyz
   curl -s http://localhost:8080/metrics
   ```

## Run with Docker Compose

Docker Compose starts the app, Valkey, and RustFS together. The app runs in its
container, so you do not need a Python environment on your machine.

1. Create the `.env` file from `.env.example`. Set `S3_ACCESS_KEY` and `S3_SECRET_KEY`.
   Compose stops with an error if these values are missing.

2. Start the stack:

   ```bash
   docker compose up -d --build
   ```

3. Check the status. The `app` service must show `healthy` after about one minute:

   ```bash
   docker compose ps
   ```

4. Call the endpoints:

   ```bash
   curl -i http://localhost:8080/version
   curl -i http://localhost:8080/store
   ```

5. Stop the stack. The data in RustFS is kept:

   ```bash
   docker compose down
   ```

   To delete the stored data too, run `docker compose down -v`.

Inside the Compose network, the app reaches the services by their names, `valkey` and
`rustfs`. The values in `.env` for `localhost` apply only to runs outside Compose.

## Tests

The tests use `pytest`. The settings are in `pytest.ini`.
By default, `pytest.ini` skips the integration tests (`-m "not integration"`).

The tests need the same environment variables as the application. Create `.env` first
(see Run locally, step 2). `src/app.py` reads its configuration when it is imported.

### Unit tests

The unit tests in `tests/test_app.py` mock RustFS and the openSenseMap API.
They use a real Valkey server on `localhost:6379`. Start Valkey before you run them.

> **Warning:** The unit tests run `FLUSHDB` on Valkey before each test. They delete all keys
> in database 0. Use a disposable Valkey container.

Run the unit tests with a coverage report:

```bash
pytest --cov --cov-report=term-missing
```

### Integration tests

The integration tests are in `tests/integration/`. They use real Valkey and RustFS
containers. They mock only the openSenseMap API.

Run them with the marker:

```bash
pytest -m integration -v
```

> **Warning:** The integration tests delete all keys in Valkey database 0. They also delete
> the stored object in the bucket. They create temporary buckets with random names.
> Use disposable containers only, and set `S3_BUCKET` to a test bucket name.

CI runs the integration tests in the job `integration-tests`.

### Coverage

The minimum total coverage is 90 percent. The value is `fail_under` in `.coveragerc`.
The pytest step fails when coverage is below this value. The CI summary step writes
the report to the job summary and does not check the threshold.

### Lint and format

Run the linter. CI fails below a score of 9. The settings are in `.pylintrc`:

```bash
PYTHONPATH=src pylint --fail-under=9 src tests
```

Format the code before you commit:

```bash
isort src tests
black src tests
```

The file `.isort.cfg` sets `profile = black`. With this setting, isort and black do not change each other's output.

Check the Dockerfile with Hadolint:

```bash
docker run --rm -i hadolint/hadolint < Dockerfile
```

Pre-commit runs isort, black, pylint, and Hadolint on each commit:

```bash
pre-commit install
pre-commit run --all-files
```

## Docker

Build the image:

```bash
docker build -t ddp:test --target prod .
```

Run the image:

```bash
docker run -d -p 8080:8080 --name ddp ddp:test
curl -s http://localhost:8080/version
```

The container runs as UID 65534 and uses `tini` as the init process.
The image does not contain the `.env` file.
The container must reach Valkey and RustFS at the addresses in `.env`.
Use a Docker network, or set the variables with `-e`, when you run all
three containers on one host.

CI pushes the image to `ghcr.io/bourbonbourbon/ddp:<version>`.

## Kubernetes

The Kubernetes setup has two layers:

| Layer | Tool | Location | Content |
|---|---|---|---|
| Infrastructure | `kubectl apply -k` (Kustomize) | `k8s/` | Namespace, Valkey, RustFS, PersistentVolume, NetworkPolicies |
| Application | `helm upgrade --install` | `k8s/charts/ddp/` | Deployment, Service, ConfigMap |

Do not apply the application with `kubectl apply`. The chart manages the application objects.

| Path | Content |
|---|---|
| `kind.yaml` | KIND cluster configuration. Maps ports 80 and 443 to the host. |
| `k8s/kustomization.yml` | Lists the infrastructure resources. |
| `k8s/ddp-namespace.yml` | Namespace `ddp` with the `restricted` Pod Security level. |
| `k8s/ddp-secrets.yml` | Commented template for the RustFS Secret. Create the Secret with `kubectl` instead. |
| `k8s/rustfs/` | PersistentVolume, PersistentVolumeClaim, Deployment, Service, and NetworkPolicy of RustFS. |
| `k8s/valkey/` | Deployment, Service, and NetworkPolicy of Valkey. |
| `k8s/charts/ddp/templates/networkpolicy.yaml` | NetworkPolicy of the application. |
| `k8s/charts/ddp/` | Helm chart of the application. |

The NetworkPolicies allow only these paths:

- Ingress to the application on port `8080`.
- The application to Valkey on port `6379`.
- The application to RustFS on port `9000`.
- The application to DNS and to public addresses on port `443`.

### Install order

1. Create the KIND cluster:

   ```bash
   kind create cluster --config kind.yaml
   ```

2. Create the namespace and the RustFS Secret. Use your own values. Do not put them in a file in Git:

   ```bash
   kubectl create namespace ddp --dry-run=client -o yaml | kubectl apply -f -
   kubectl -n ddp create secret generic rustfs-credentials \
     --from-literal=RUSTFS_ACCESS_KEY=ROOTUSER \
     --from-literal=RUSTFS_SECRET_KEY='<your-secret>' \
     --dry-run=client -o yaml | kubectl apply -f -
   ```

   The second command is safe to run again. It updates the Secret when the values change.

3. Apply the infrastructure:

   ```bash
   kubectl apply -k k8s/
   kubectl -n ddp get pods
   ```

   Wait until `rustfs` and `valkey` show `1/1 Running`.

4. Install the application with Helm:

   ```bash
   helm lint k8s/charts/ddp
   helm upgrade --install ddp k8s/charts/ddp -n ddp -f k8s/charts/ddp/values-dev.yaml
   kubectl -n ddp rollout status deploy/ddp
   ```

   `helm upgrade --install` works on the first install and on later updates.

5. Check the release:

   ```bash
   helm list -n ddp
   kubectl -n ddp get pods -l app=ddp
   kubectl -n ddp port-forward svc/ddp-service 8080:80
   curl -i http://localhost:8080/readyz
   ```

   The pod becomes ready after the first refresh. `/readyz` returns `503` until at least
   four of the six senseBoxes give a usable reading. Check the reason with:

   ```bash
   kubectl -n ddp logs deploy/ddp
   ```

The chart values are in `k8s/charts/ddp/values.yaml`. The `senseBoxes` list, the bucket name,
and the image tag are set there. Change them in `values.yaml` or in an override file such as
`values-dev.yaml`, then run `helm upgrade` again. A change to the ConfigMap restarts the pods.

### Remove the stack

```bash
helm uninstall ddp -n ddp
kubectl delete -k k8s/
kubectl delete namespace ddp
```

Run `helm uninstall` first. Otherwise the application pods can restart while the infrastructure is removed.

## Infrastructure (Terraform on AKS)

The AKS cluster is created with Terraform. The state is stored in an Azure Storage
account, and the cluster uses the Azure Kubernetes Service (AKS) with managed disks.

### Components

| Resource | Purpose |
|---|---|
| Resource group `rg-<prefix>` | Holds all resources for one environment. |
| Virtual network and subnet | Network for the cluster nodes. |
| Log Analytics workspace | Stores container logs and cluster events. |
| AKS cluster `aks-<prefix>` | Kubernetes control plane with Entra ID and Azure RBAC. |
| System node pool | Runs system components only. |
| User node pool | Runs the application. |

The cluster uses:

- Azure RBAC for Kubernetes authorization, and local accounts are disabled.
- Workload identity and the OIDC issuer.
- The Azure network policy engine, which enforces the Kubernetes NetworkPolicies in the Helm chart.
- Managed OS disks (`os_disk_type = "Managed"`). These disks persist when a node stops, and Azure replicates them.

### Storage class for RustFS

RustFS uses a PersistentVolumeClaim with the storage class `managed-csi`. AKS provides this
class, and it creates an Azure Managed Disk when the claim is made. The hostPath
PersistentVolume used for KIND is not used on AKS.

Check the class and the claim:

```bash
kubectl get storageclass
kubectl -n ddp get pvc rustfs-data
```

The claim must show `Bound`.

### Prerequisites

- Azure CLI (`az`), signed in with `az login`.
- Terraform 1.17.x.
- `kubelogin`, for Entra ID login to the cluster.
- A storage account for the Terraform state, created once (see below).

### Register the resource providers

Azure creates a resource only when the resource provider is registered in the subscription.
A new subscription often has only some providers registered, so `terraform apply` can fail with
a `MissingSubscriptionRegistration` error. Register the providers once per subscription before
you apply.

| Provider | Used for |
|---|---|
| `Microsoft.ContainerService` | AKS cluster and node pools. |
| `Microsoft.Network` | Virtual network, subnet, and load balancer. |
| `Microsoft.Compute` | Virtual machine scale sets for the node pools, and managed disks. |
| `Microsoft.Storage` | Terraform state storage account, and the blobs used by the app. |
| `Microsoft.OperationalInsights` | Log Analytics workspace. |
| `Microsoft.OperationsManagement` | Monitoring solutions that AKS uses with the Log Analytics workspace. |
| `Microsoft.ContainerRegistry` | Azure Container Registry, if you use one. |
| `Microsoft.Authorization` | Role assignments created by Terraform. Usually registered by default. |
| `Microsoft.ManagedIdentity` | Managed identities used by AKS and workload identity. |

Register the providers with the Azure CLI:

```bash
for p in Microsoft.ContainerService Microsoft.Network Microsoft.Compute Microsoft.Storage \
         Microsoft.OperationalInsights Microsoft.OperationsManagement \
         Microsoft.ContainerRegistry Microsoft.ManagedIdentity; do
  az provider register --namespace "$p"
done
```

Registration runs in the background. Check the status until each provider shows `Registered`:

```bash
az provider list --query "[?registrationState!='Registered' && (namespace=='Microsoft.ContainerService' || namespace=='Microsoft.OperationalInsights' || namespace=='Microsoft.OperationsManagement' || namespace=='Microsoft.Network' || namespace=='Microsoft.Compute' || namespace=='Microsoft.Storage')].{namespace:namespace, state:registrationState}" -o table
```

The command must print an empty table when every provider is registered. Wait a few minutes,
then run it again if it lists any provider.

To check one provider:

```bash
az provider show --namespace Microsoft.OperationalInsights --query registrationState -o tsv
```

### State storage

Create the storage account and the container once:

```bash
az group create -n rg-tfstate -l <region>
az storage account create -n <storage-account> -g rg-tfstate -l <region> \
  --sku Standard_LRS --min-tls-version TLS1_2 \
  --allow-blob-public-access false --allow-shared-key-access false
az storage container create --name tfstate \
  --account-name <storage-account> --auth-mode login
```

Give your user the `Storage Blob Data Contributor` role on the storage account. With shared
keys disabled, the Owner or Contributor role does not allow blob data access.

Allow your current IP address in the storage firewall:

```bash
az storage account network-rule add -n <storage-account> -g rg-tfstate --ip-address <your-ip>
```

### Configuration files

Real values stay out of Git. Commit only the `.example` files:

| File | In Git | Content |
|---|---|---|
| `infra/envs/prod.tfvars.example` | Yes | Placeholder values. |
| `infra/envs/prod.tfvars` | No | Region, prefix, and VM size. |
| `infra/envs/prod.backend.hcl.example` | Yes | Placeholder storage account name. |
| `infra/envs/prod.backend.hcl` | No | Storage account name. |

Set the subscription ID as an environment variable, not in a file:

```bash
export TF_VAR_subscription_id="<subscription-id>"
```

### Deploy

Run these commands from the `infra/` folder:

```bash
terraform init \
  -backend-config="storage_account_name=<storage-account>" \
  -backend-config="container_name=tfstate" \
  -backend-config="key=prod.terraform.tfstate"

terraform fmt -recursive
terraform validate
terraform plan -var-file=envs/prod.tfvars -out=tfplan
terraform apply tfplan
```

Get the cluster credentials:

```bash
az aks get-credentials -g "$(terraform output -raw resource_group_name)" \
  -n "$(terraform output -raw aks_cluster_name)" --overwrite-existing
kubelogin convert-kubeconfig -l azurecli
kubectl get nodes
```

### Deploy the application

Apply the infrastructure manifests, then the Helm chart:

```bash
kubectl create namespace ddp --dry-run=client -o yaml | kubectl apply -f -
kubectl -n ddp create secret generic rustfs-credentials \
   --from-literal=RUSTFS_ACCESS_KEY=ROOTUSER \
   --from-literal=RUSTFS_SECRET_KEY='<your-secret>' \
   --dry-run=client -o yaml | kubectl apply -f -
kubectl apply -k k8s/
helm upgrade --install ddp k8s/charts/ddp -n ddp -f k8s/charts/ddp/values-dev.yaml
```

### Cost control

The cluster and the Log Analytics workspace cost money while they run. Stop the cluster when
you do not use it:

```bash
az aks stop -g "$(terraform output -raw resource_group_name)" -n "$(terraform output -raw aks_cluster_name)"
```

Destroy the environment at the end of a study session. Remove the Helm release first, because
it creates Azure load balancers that Terraform does not manage:

```bash
helm uninstall ddp -n ddp
kubectl delete -k k8s/
terraform destroy -var-file=envs/prod.tfvars
```

### Logs

Open the AKS cluster in the Azure portal, then **Monitoring > Insights**. You can run KQL
queries against the workspace, for example:

```kusto
ContainerLogV2
| where ContainerName == "ddp"
| where LogMessage contains "senseBox"
| order by TimeGenerated desc
```

### Limitations of the local KIND setup

- **RustFS storage uses `hostPath`.** The PersistentVolume stores data at `/mnt/data` on the KIND node.
  It works only on one node, and the data is lost when the KIND cluster is deleted.
  The path is inside the KIND node container, not on your computer. Do not use it in production.
- **Valkey has no persistent storage.** The Valkey deployment uses an `emptyDir` volume.
  The cache is empty after a pod restart. The service refills the cache on the next refresh.
- **The service type is `LoadBalancer`.** On KIND, the service stays in `<pending>` until you
  install a load balancer implementation, such as cloud-provider-kind or MetalLB. Use
  `port-forward` until then. To use `ClusterIP`, set `service.type` in `values.yaml`.
- **The RustFS Secret file is for reference only.** It is commented out, so it has no effect.
- The AKS setup uses managed disks. See Infrastructure.

## CI

The workflow `.github/workflows/main.yml` runs on each push to `main`.
The jobs run in this order:

1. `lint`: runs pylint and Hadolint.
2. `unittests`: starts Valkey and RustFS with Compose, and runs pytest with coverage.
3. `integration-tests`: starts Valkey and RustFS with Compose, and runs the integration tests.
4. `build`: builds the image and pushes it to GHCR. It runs after the test jobs.
5. `version-check`: runs the image and compares `/version` with `src/version.py`.

Each job that needs settings writes the `.env` file from the repository secret `DOTENV`.

Two more workflows run security checks:

- `scorecard.yml`: OpenSSF Scorecard analysis.
- `terrascan.yml`: Terrascan scan of the Kubernetes files.

## Project layout

```
.
├── .github/workflows/          CI and security workflows
├── infra
│   ├── backend.tf
│   ├── envs
│   │   ├── prod.backend.hcl.example
│   │   └── prod.tfvars.example
│   ├── main.tf
│   ├── outputs.tf
│   ├── providers.tf
│   ├── variables.tf
│   └── versions.tf
├── k8s/
│   ├── charts/ddp/             Helm chart of the application
│   ├── ddp/                    NetworkPolicy of the application
│   ├── rustfs/                 RustFS manifests
│   ├── valkey/                 Valkey manifests
│   ├── ddp-namespace.yml       Namespace
│   ├── ddp-secrets.yml         Commented Secret template
│   └── kustomization.yml       Infrastructure resources
├── src/
│   ├── app.py                  Flask application, scheduler, and endpoints
│   ├── version.py              Application version
│   └── services/
│       └── opensensemap.py     Client for the openSenseMap API
├── tests/
│   ├── integration/            Integration tests with real Valkey and RustFS
│   └── test_app.py             Unit tests
├── Dockerfile
├── docker-compose.yml
├── kind.yaml                   KIND cluster configuration
├── pytest.ini
├── .coveragerc
├── requirements.in             Runtime packages
├── requirements.txt            Runtime lock file (hashes)
├── requirements-test.in        Test and lint packages
└── requirements-test.txt       Test and lint lock file (hashes)
```

## Known limitations

- Each application instance has its own scheduler and its own readiness data.
  Running more than one replica multiplies the calls to openSenseMap.
- If Valkey is not available, `/temperature` returns `503`. It does not fetch data directly.
- The service stores error results in RustFS. It does not store them in Valkey.
- If openSenseMap has no recent data from most senseBoxes, `/readyz` returns `503`
  and Kubernetes removes the pods from the Service. The cached data is still valid.
- The Kubernetes storage uses `hostPath`. See the KIND limitations above.
- The AKS cluster has a public API endpoint, and the state storage account allows access from selected IP addresses only
- Azure resource providers must be registered in the subscription before Terraform runs.

## Project status

Done:

- [x] `/version`, `/temperature`, `/store`, `/cache`, `/readyz`, and `/metrics` endpoints
- [x] Valkey cache and RustFS storage (S3 API with `boto3`)
- [x] Background scheduler (no cron)
- [x] Custom Prometheus metrics
- [x] Unit tests, integration tests, pylint, and Hadolint in CI
- [x] Docker image on GHCR
- [x] OpenSSF Scorecard and Terrascan workflows
- [x] Docker Compose for the app, Valkey, and RustFS
- [x] Kubernetes manifests for Valkey and RustFS (Kustomize)
- [x] Helm chart for the application
- [x] Terraform for the Kubernetes cluster
- [x] Persistent storage for RustFS on a real cluster
- [x] Dependabot alerts

Open:

- [ ] Kustomize overlays for the infrastructure in dev and prod
- [ ] Use a Secret tool (for example Sealed Secrets) for real values
- [ ] Image scanning (Trivy), SonarQube or Semgrep, 
- [ ] Terraform state backend hardening (private endpoint)
- [ ] Build job only on `main` or on version tags
- [ ] Grafana for logs and metrics
- [ ] End-to-end tests with Venom
- [ ] Continuous delivery with Argo CD, ExternalDNS, and Cert-Manager

## License

This project is licensed under the MIT License. See `LICENSE`.

## Security

See `SECURITY.md` for how to report a vulnerability.