// main.bicep — SPIFFE Tutorial Azure Infrastructure
// Deploys: AKS, ACR, Key Vault, networking

targetScope = 'resourceGroup'

@description('Unique suffix to avoid global naming conflicts (6 chars, lowercase alphanumeric)')
@minLength(4)
@maxLength(8)
param uniqueSuffix string

@description('Azure region for all resources')
param location string = resourceGroup().location

@description('Kubernetes version')
param kubernetesVersion string = '1.29'

@description('Number of nodes in the system node pool')
@minValue(1)
@maxValue(10)
param nodeCount int = 3

@description('VM size for AKS nodes')
param nodeVmSize string = 'Standard_B2s'

// ─── Naming ────────────────────────────────────────────────────────────────
var aksName        = 'aks-spiffe-${uniqueSuffix}'
var acrName        = 'acrspiffe${uniqueSuffix}'      // ACR name: alphanumeric only
var kvName         = 'kv-spiffe-${uniqueSuffix}'
var logWorkspace   = 'log-spiffe-${uniqueSuffix}'

// ─── Log Analytics (for AKS monitoring) ────────────────────────────────────
resource logAnalyticsWorkspace 'Microsoft.OperationalInsights/workspaces@2022-10-01' = {
  name: logWorkspace
  location: location
  properties: {
    sku: {
      name: 'PerGB2018'
    }
    retentionInDays: 30
  }
}

// ─── Azure Container Registry ──────────────────────────────────────────────
resource acr 'Microsoft.ContainerRegistry/registries@2023-01-01-preview' = {
  name: acrName
  location: location
  sku: {
    name: 'Basic'
  }
  properties: {
    adminUserEnabled: false   // Use managed identity, not admin password
  }
}

// ─── AKS Cluster ───────────────────────────────────────────────────────────
resource aksCluster 'Microsoft.ContainerService/managedClusters@2024-01-01' = {
  name: aksName
  location: location
  identity: {
    type: 'SystemAssigned'
  }
  properties: {
    kubernetesVersion: kubernetesVersion
    dnsPrefix: 'spiffe-${uniqueSuffix}'

    agentPoolProfiles: [
      {
        name: 'system'
        count: nodeCount
        vmSize: nodeVmSize
        osType: 'Linux'
        osDiskSizeGB: 64
        osDiskType: 'Managed'
        mode: 'System'
        // Enable auto-scaling for cost efficiency
        enableAutoScaling: false
        // Node labels for SPIRE scheduling
        nodeLabels: {
          'role': 'system'
          'spiffe.io/enabled': 'true'
        }
      }
    ]

    networkProfile: {
      networkPlugin: 'azure'
      networkPolicy: 'azure'
      loadBalancerSku: 'standard'
    }

    // Enable OIDC issuer — needed for SPIRE OIDC provider & workload identity
    oidcIssuerProfile: {
      enabled: true
    }

    // Enable workload identity — needed for Azure AD federation (Level 300)
    securityProfile: {
      workloadIdentity: {
        enabled: true
      }
    }

    // Monitoring
    addonProfiles: {
      omsagent: {
        enabled: true
        config: {
          logAnalyticsWorkspaceResourceID: logAnalyticsWorkspace.id
        }
      }
    }

    // Disable local accounts — use Azure AD (best practice)
    disableLocalAccounts: false  // Keep enabled for tutorial simplicity

    autoUpgradeProfile: {
      upgradeChannel: 'patch'  // Auto-patch minor versions
    }
  }
}

// ─── Grant AKS pull access to ACR ─────────────────────────────────────────
resource acrPullRoleAssignment 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(acr.id, aksCluster.id, 'acrpull')
  scope: acr
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '7f951dda-4ed3-4680-a7ca-43fe172d538d') // AcrPull
    principalId: aksCluster.properties.identityProfile.kubeletidentity.objectId
    principalType: 'ServicePrincipal'
  }
}

// ─── Azure Key Vault (pre-provisioned for Level 300) ───────────────────────
resource keyVault 'Microsoft.KeyVault/vaults@2023-07-01' = {
  name: kvName
  location: location
  properties: {
    sku: {
      family: 'A'
      name: 'standard'
    }
    tenantId: subscription().tenantId

    // Enable for disk encryption, deployment, and template deployment
    enabledForDeployment: true
    enabledForDiskEncryption: true
    enabledForTemplateDeployment: true

    // Enable RBAC for access control (modern approach — no access policies)
    enableRbacAuthorization: true

    // Enable soft delete for safety (14-day retention)
    enableSoftDelete: true
    softDeleteRetentionInDays: 14

    // Network access — open for tutorial (restrict to AKS subnet in production)
    networkAcls: {
      defaultAction: 'Allow'
      bypass: 'AzureServices'
    }
  }
}

// ─── Outputs ───────────────────────────────────────────────────────────────
output aksName string = aksCluster.name
output aksResourceId string = aksCluster.id
output acrLoginServer string = acr.properties.loginServer
output acrName string = acr.name
output keyVaultUri string = keyVault.properties.vaultUri
output keyVaultName string = keyVault.name
output aksOidcIssuerUrl string = aksCluster.properties.oidcIssuerProfile.issuerUrl
output kubeletIdentityObjectId string = aksCluster.properties.identityProfile.kubeletidentity.objectId
output logAnalyticsWorkspaceId string = logAnalyticsWorkspace.id
