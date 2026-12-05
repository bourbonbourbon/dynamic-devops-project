locals {
  name = var.prefix
}

resource "azurerm_resource_group" "this" {
  name     = "rg-${local.name}"
  location = var.location
  tags     = var.tags
}

resource "azurerm_virtual_network" "this" {
  name                = "vnet-${local.name}"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  address_space       = ["10.10.0.0/16"]
  tags                = var.tags
}

resource "azurerm_subnet" "aks" {
  name                 = "snet-aks"
  resource_group_name  = azurerm_resource_group.this.name
  virtual_network_name = azurerm_virtual_network.this.name
  address_prefixes     = ["10.10.0.0/22"]
}

resource "azurerm_log_analytics_workspace" "this" {
  name                = "log-${local.name}"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  sku                 = "PerGB2018"
  retention_in_days   = 30
  tags                = var.tags
}

resource "azurerm_kubernetes_cluster" "this" {
  name                = "aks-${local.name}"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  dns_prefix          = local.name
  sku_tier            = "Free"

  depends_on = [terraform_data.container_insights_cleanup]

  local_account_disabled       = true
  oidc_issuer_enabled          = true
  workload_identity_enabled    = true
  image_cleaner_enabled        = true
  image_cleaner_interval_hours = 48

  node_provisioning_profile {
    default_node_pools = "None"
    mode               = "Manual"
  }

  default_node_pool {
    name                         = "system"
    vm_size                      = var.node_vm_size
    node_count                   = var.system_node_count
    vnet_subnet_id               = azurerm_subnet.aks.id
    auto_scaling_enabled         = false
    only_critical_addons_enabled = true
    os_disk_type                 = "Managed"
    temporary_name_for_rotation  = "systemtmp"
    tags                         = var.tags
  }

  identity {
    type = "SystemAssigned"
  }

  azure_active_directory_role_based_access_control {
    tenant_id          = data.azurerm_client_config.current.tenant_id
    azure_rbac_enabled = true
  }

  network_profile {
    network_plugin    = "azure"
    network_policy    = "azure"
    service_cidr      = "10.240.0.0/16"
    dns_service_ip    = "10.240.0.10"
    load_balancer_sku = "standard"
  }

  oms_agent {
    log_analytics_workspace_id = azurerm_log_analytics_workspace.this.id
  }

  auto_scaler_profile {
    balance_similar_node_groups = true
  }

  node_os_upgrade_channel = "NodeImage"

  automatic_upgrade_channel = "patch"

  tags = var.tags
}

resource "azurerm_kubernetes_cluster_node_pool" "user" {
  name                  = "user"
  kubernetes_cluster_id = azurerm_kubernetes_cluster.this.id
  vm_size               = var.node_vm_size
  node_count            = var.node_count
  auto_scaling_enabled  = false
  mode                  = "User"
  vnet_subnet_id        = azurerm_subnet.aks.id
  os_disk_type          = "Managed"
  tags                  = var.tags
}

# Let your user manage Kubernetes objects with Entra ID (Azure RBAC).
data "azurerm_client_config" "current" {}

resource "azurerm_role_assignment" "me_aks_admin" {
  scope                = azurerm_kubernetes_cluster.this.id
  role_definition_name = "Azure Kubernetes Service RBAC Cluster Admin"
  principal_id         = data.azurerm_client_config.current.object_id
}

locals {
  container_insights_id = "/subscriptions/${var.subscription_id}/resourceGroups/${azurerm_resource_group.this.name}/providers/Microsoft.OperationsManagement/solutions/ContainerInsights(${azurerm_log_analytics_workspace.this.name})"
}

resource "terraform_data" "container_insights_cleanup" {
  input = local.container_insights_id

  depends_on = [azurerm_log_analytics_workspace.this]

  provisioner "local-exec" {
    when    = destroy
    command = "az resource delete --ids '${self.input}' || true"
  }
}