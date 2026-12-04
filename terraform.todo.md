This plan builds the AKS cluster with Terraform in phases. Each phase ends with a check, so you can stop at any point.

## Decisions to make first

| Decision | Recommendation | Reason |
|---|---|---|
| Terraform or OpenTofu | Terraform | The `azurerm` provider is mature and well documented. |
| Identity for you and for CI | Entra ID user for you, and a federated app registration for GitHub Actions | Avoids long-lived client secrets. Your checklist item "Create an Azure user" should become this. |
| Ingress | AKS app routing add-on | Azure manages the NGINX controller for you. |
| Secrets | Azure Key Vault with the Secrets Store CSI driver, or Sealed Secrets | Pick one. Key Vault is the Azure-native choice. |
| Region and VM size | Your nearest region, and a small size such as `Standard_D2as_v5` | Check quota and availability first (see Phase 1). |

## Phase 0: Prerequisites

Install these tools:

```bash
az version
terraform version
kubectl version --client
helm version
```

Sign in and select the subscription:

```bash
az login
az account set --subscription "<subscription-id>"
az provider register --namespace Microsoft.ContainerService
```

## Phase 1: Check quota and VM sizes

Quota problems are the most common reason an AKS deployment fails. Check the region before you write any code:

```bash
az vm list-skus --location <region> --resource-type virtualMachines \
  --query "[?name=='Standard_D2as_v5'].{name:name, restrictions:restrictions}" -o table
az vm list-usage --location <region> -o table | grep -i "Total Regional vCPUs"
```

Check that the restrictions column is empty and that you have at least 4 free vCPUs.

## Phase 2: Create the state storage

Terraform state contains sensitive values. Store it in a private storage account that uses Entra ID authentication. Create it once with the CLI, not with Terraform:

```bash
az group create -n rg-tfstate -l <region>
az storage account create -n <uniquestorage> -g rg-tfstate -l <region> \
  --sku Standard_LRS --min-tls-version TLS1_2 --allow-blob-public-access false \
  --allow-shared-key-access false
az storage container create --name tfstate --account-name <uniquestorage> --auth-mode login
az storage account blob-service-properties update -n <uniquestorage> -g rg-tfstate \
  --enable-versioning true --enable-delete-retention true --delete-retention-days 14
```

Each setting protects the state. Versioning lets you recover from a bad write, and disabled shared keys force Entra ID login.

## Phase 3: Write the Terraform code

Use this folder layout:

```
infra/
├── versions.tf      # Terraform and provider versions (pinned)
├── backend.tf       # Remote state in the storage account above
├── providers.tf     # azurerm provider settings
├── variables.tf
├── main.tf          # Resource group, network, AKS cluster, node pools
├── outputs.tf
└── envs/
    └── dev.tfvars   # No secrets in this file
```

The core of `main.tf` is the cluster:

```hcl
resource "azurerm_kubernetes_cluster" "this" {
  name                = "${var.prefix}-aks"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  dns_prefix          = "${var.prefix}-aks"
  sku_tier            = "Free"

  local_account_disabled    = true
  oidc_issuer_enabled       = true
  workload_identity_enabled = true

  azure_active_directory_role_based_access_control {
    azure_rbac_enabled = true
  }

  default_node_pool {
    name                         = "system"
    vm_size                      = var.node_vm_size
    node_count                   = 2
    vnet_subnet_id               = azurerm_subnet.aks.id
    only_critical_addons_enabled = true
  }

  identity {
    type = "SystemAssigned"
  }

  network_profile {
    network_plugin = "azure"
    network_policy = "azure"
    service_cidr   = "10.240.0.0/16"
    dns_service_ip = "10.240.0.10"
  }

  auto_upgrade_profile {
    upgrade_channel = "patch"
  }
}
```

Key choices:

- `network_policy = "azure"` is required. Your Helm chart uses NetworkPolicies, and they do nothing without a policy engine. You cannot add a network policy engine to a cluster later without a rebuild, so set it now.
- `local_account_disabled = true` forces all access through Entra ID.
- The system pool runs only critical add-ons. Your app runs in a separate user pool, defined with `azurerm_kubernetes_cluster_node_pool` and `mode = "User"`.
- The Free tier has no uptime SLA. Use it for dev. Use the Standard tier for prod.

Provider attribute names change between major versions. Check the `azurerm` documentation for the version you pin.

## Phase 4: Plan and apply

```bash
cd infra
terraform init
terraform fmt -check
terraform validate
terraform plan -var-file=envs/dev.tfvars -out=tfplan
terraform apply tfplan
```

Read the plan before you apply it. Check the node count, the VM size, and the network settings.

Connect to the cluster:

```bash
az aks get-credentials -g <rg> -n <cluster> --overwrite-existing
kubectl get nodes
```

## Phase 5: Move the application to AKS

Most of your current manifests run unchanged. These changes are needed:

1. **Storage.** Remove the `hostPath` PersistentVolume. It does not work reliably on AKS. Set `storageClassName: managed-csi` in the RustFS PVC. Azure Disk then provides the storage. The `ReadWriteOnce` mode works with one replica and the `Recreate` strategy.
2. **Service type.** The `LoadBalancer` service now gets a real external IP. Your KIND port-forward workaround is no longer needed.
3. **Ingress.** Enable the app routing add-on in Terraform (`web_app_routing`), or install the NGINX controller with Helm. Then add the ingress rule to the chart and set `ingressClassName`. This closes the open item "Add `ingressClassName: nginx`."
4. **Secrets.** Replace `kubectl create secret` with Key Vault and the CSI driver, or with Sealed Secrets. The Secret name stays the same, so the chart does not change.
5. **Network policy.** Test the chart NetworkPolicy again. The Azure policy engine enforces the same rules, but the DNS and egress rules may need the AKS DNS address.

Deploy in the same order as before:

```bash
kubectl apply -k k8s/
helm upgrade --install ddp k8s/charts/ddp -n ddp -f k8s/charts/ddp/values-dev.yaml
```

## Phase 6: Automate with GitHub Actions

Use OIDC. Do not store a client secret.

1. Create an app registration in Entra ID. Add a federated credential for your repository and the `main` branch. Also add one for the `environment` you use for apply.
2. Assign roles at the smallest scope that works:
   - Terraform identity: `Contributor` on the resource group only, and `Storage Blob Data Contributor` on the state container.
   - Deploy identity: `Azure Kubernetes Service RBAC Writer` on the cluster.
3. Store `AZURE_CLIENT_ID`, `AZURE_TENANT_ID`, and `AZURE_SUBSCRIPTION_ID` as repository variables. They are identifiers, not secrets.
4. Add a workflow with two jobs:
   - `terraform-plan` runs on pull requests. It runs `fmt`, `validate`, `tflint`, and `checkov` (or `tfsec`), then `plan`, and it uploads the plan as an artifact.
   - `terraform-apply` runs on `main` after a manual approval, using a GitHub environment with required reviewers.

Pin each action to a full commit SHA, as your checklist requires. Use `azure/login` with `id-token: write` in the job permissions.

Note: your branch protection and the `pull_request` trigger are still open items. The plan job needs the `pull_request` trigger to be useful.

## Phase 7: Clean up and cost control

- Stop the cluster when you do not use it:

  ```bash
  az aks stop -g <rg> -n <cluster>
  ```

- Destroy the environment at the end of a study session:

  ```bash
  helm uninstall ddp -n ddp
  terraform destroy -var-file=envs/dev.tfvars
  ```

  Run `helm uninstall` first. It removes the app's load balancer before Terraform deletes the network.

- Set a budget alert in Cost Management.

## Mapping to your checklist (section K)

| Checklist item | Covered in |
|---|---|
| Choose a cloud provider | Decisions table (Azure) |
| Create an Azure user | Phase 0 and Phase 6 (use an Entra ID identity, not a user object) |
| Choose Terraform or OpenTofu | Decisions table (Terraform) |
| Write the code for the cluster | Phase 3 |
| Configure a remote state backend | Phase 2 |
| Add variables and outputs | Phase 3 (`variables.tf`, `outputs.tf`) |
| Run `fmt`, `validate`, and a scanner in CI | Phase 6 |
| Apply and confirm the cluster works | Phase 4 |
| Add a README section | Document Phases 2 to 4 in the README after you finish |

Keep the README and the state-bootstrap commands in the repository, so that anyone can rebuild the environment. Do not commit `*.tfstate`, `*.tfvars` with secrets, or the plan files. Add them to `.gitignore`.