- [ ] **Service type:** Confirm the `LoadBalancer` service gets a real external IP; remove the KIND port-forward workaround.
- [ ] **Ingress:** Enable the app routing add-on in Terraform (`web_app_routing`) or install the NGINX controller with Helm. Add the ingress rule to the chart and set `ingressClassName: nginx`.
- [ ] **Secrets:** Replace `kubectl create secret` with Key Vault and the CSI driver, or with Sealed Secrets. Keep the Secret name unchanged so the chart does not need to change.
- [ ] **Network policy:** Test the chart NetworkPolicy again. Check whether DNS and egress rules need the AKS DNS address.
- [ ] Deploy in the same order as before:
  - [ ] `kubectl apply -k k8s/`
  - [ ] `helm upgrade --install ddp k8s/charts/ddp -n ddp -f k8s/charts/ddp/values-dev.yaml`

## Phase 6: Automate with GitHub Actions

- [ ] Use OIDC; do not store a client secret.
- [ ] Create an app registration in Entra ID.
- [ ] Add a federated credential for the repository’s `main` branch.
- [ ] Add a federated credential for the environment used for apply.
- [ ] Assign roles at the smallest scope that works:
  - [ ] Terraform identity: `Contributor` on the resource group only.
  - [ ] Terraform identity: `Storage Blob Data Contributor` on the state container.
  - [ ] Deploy identity: `Azure Kubernetes Service RBAC Writer` on the cluster.
- [ ] Store `AZURE_CLIENT_ID`, `AZURE_TENANT_ID`, and `AZURE_SUBSCRIPTION_ID` as repository variables; they are identifiers, not secrets.
- [ ] Add a workflow with two jobs:
  - [ ] `terraform-plan` runs on pull requests; run `fmt`, `validate`, `tflint`, and `checkov` (or `tfsec`), then `plan`, and upload the plan as an artifact.
  - [ ] `terraform-apply` runs on `main` after manual approval, using a GitHub environment with required reviewers.
- [ ] Pin each action to a full commit SHA.
- [ ] Use `azure/login` with `id-token: write` in the job permissions.
- [ ] Configure branch protection and the `pull_request` trigger. The plan job needs the `pull_request` trigger to be useful.

## Mapping to your checklist (section K)

- [ ] Choose a cloud provider — Decisions table (Azure).
- [ ] Create an Azure user — Phase 0 and Phase 6 (use an Entra ID identity, not a user object).
- [ ] Choose Terraform or OpenTofu — Decisions table (Terraform).
- [ ] Write the code for the cluster — Phase 3.
- [ ] Configure a remote state backend — Phase 2.
- [ ] Add variables and outputs — Phase 3 (`variables.tf`, `outputs.tf`).
- [ ] Run `fmt`, `validate`, and a scanner in CI — Phase 6.
- [ ] Apply and confirm the cluster works — Phase 4.
- [ ] Add a README section documenting Phases 2 to 4 after you finish.
- [ ] Keep the README and state-bootstrap commands in the repository so anyone can rebuild the environment.
- [ ] Do not commit `*.tfstate`, `*.tfvars` with secrets, or plan files; add them to `.gitignore`.