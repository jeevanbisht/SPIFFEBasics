# terraform/main.tf — SPIFFE Tutorial Azure Infrastructure
# Alternative to Bicep — use this if you prefer Terraform

terraform {
  required_version = ">= 1.5"
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 3.90"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }
}

provider "azurerm" {
  features {
    key_vault {
      purge_soft_delete_on_destroy    = false
      recover_soft_deleted_key_vaults = true
    }
  }
}

# ─── Variables ────────────────────────────────────────────────────────────
variable "unique_suffix" {
  description = "Unique suffix for globally unique resource names (4-8 chars)"
  type        = string
  validation {
    condition     = can(regex("^[a-z0-9]{4,8}$", var.unique_suffix))
    error_message = "unique_suffix must be 4-8 lowercase alphanumeric characters."
  }
}

variable "location" {
  description = "Azure region"
  type        = string
  default     = "eastus"
}

variable "kubernetes_version" {
  description = "AKS Kubernetes version"
  type        = string
  default     = "1.29"
}

variable "node_count" {
  description = "Number of AKS nodes"
  type        = number
  default     = 3
}

variable "node_vm_size" {
  description = "AKS node VM size"
  type        = string
  default     = "Standard_B2s"
}

# ─── Data Sources ─────────────────────────────────────────────────────────
data "azurerm_client_config" "current" {}

# ─── Resource Group ────────────────────────────────────────────────────────
resource "azurerm_resource_group" "spiffe" {
  name     = "rg-spiffe-tutorial"
  location = var.location
  tags = {
    purpose = "spiffe-tutorial"
    managed = "terraform"
  }
}

# ─── Log Analytics ─────────────────────────────────────────────────────────
resource "azurerm_log_analytics_workspace" "spiffe" {
  name                = "log-spiffe-${var.unique_suffix}"
  location            = azurerm_resource_group.spiffe.location
  resource_group_name = azurerm_resource_group.spiffe.name
  sku                 = "PerGB2018"
  retention_in_days   = 30
}

# ─── Azure Container Registry ──────────────────────────────────────────────
resource "azurerm_container_registry" "spiffe" {
  name                = "acrspiffe${var.unique_suffix}"
  resource_group_name = azurerm_resource_group.spiffe.name
  location            = azurerm_resource_group.spiffe.location
  sku                 = "Basic"
  admin_enabled       = false
}

# ─── AKS Cluster ───────────────────────────────────────────────────────────
resource "azurerm_kubernetes_cluster" "spiffe" {
  name                = "aks-spiffe-${var.unique_suffix}"
  location            = azurerm_resource_group.spiffe.location
  resource_group_name = azurerm_resource_group.spiffe.name
  dns_prefix          = "spiffe-${var.unique_suffix}"
  kubernetes_version  = var.kubernetes_version

  default_node_pool {
    name       = "system"
    node_count = var.node_count
    vm_size    = var.node_vm_size

    os_disk_size_gb = 64
    os_disk_type    = "Managed"

    node_labels = {
      "role"               = "system"
      "spiffe.io/enabled"  = "true"
    }
  }

  identity {
    type = "SystemAssigned"
  }

  network_profile {
    network_plugin = "azure"
    network_policy = "azure"
    load_balancer_sku = "standard"
  }

  # Enable OIDC issuer for workload identity and SPIRE OIDC provider
  oidc_issuer_enabled = true

  # Enable workload identity (Azure AD federation)
  workload_identity_enabled = true

  # OMS Agent for monitoring
  oms_agent {
    log_analytics_workspace_id = azurerm_log_analytics_workspace.spiffe.id
  }

  tags = {
    purpose = "spiffe-tutorial"
  }
}

# ─── ACR Pull Role Assignment ──────────────────────────────────────────────
resource "azurerm_role_assignment" "aks_acr_pull" {
  scope                = azurerm_container_registry.spiffe.id
  role_definition_name = "AcrPull"
  principal_id         = azurerm_kubernetes_cluster.spiffe.kubelet_identity[0].object_id
}

# ─── Azure Key Vault ────────────────────────────────────────────────────────
resource "azurerm_key_vault" "spiffe" {
  name                = "kv-spiffe-${var.unique_suffix}"
  location            = azurerm_resource_group.spiffe.location
  resource_group_name = azurerm_resource_group.spiffe.name
  tenant_id           = data.azurerm_client_config.current.tenant_id
  sku_name            = "standard"

  enable_rbac_authorization       = true
  enabled_for_deployment          = true
  enabled_for_template_deployment = true
  soft_delete_retention_days      = 14
  purge_protection_enabled        = false  # Allow purge in tutorial for easy cleanup
}

# ─── Outputs ───────────────────────────────────────────────────────────────
output "aks_name" {
  value = azurerm_kubernetes_cluster.spiffe.name
}

output "aks_oidc_issuer_url" {
  value = azurerm_kubernetes_cluster.spiffe.oidc_issuer_url
}

output "acr_login_server" {
  value = azurerm_container_registry.spiffe.login_server
}

output "key_vault_uri" {
  value = azurerm_key_vault.spiffe.vault_uri
}

output "key_vault_name" {
  value = azurerm_key_vault.spiffe.name
}

output "kubelet_identity_object_id" {
  value = azurerm_kubernetes_cluster.spiffe.kubelet_identity[0].object_id
}

output "get_credentials_command" {
  value = "az aks get-credentials --resource-group ${azurerm_resource_group.spiffe.name} --name ${azurerm_kubernetes_cluster.spiffe.name}"
}
