targetScope = 'resourceGroup'

@description('Region of the existing VNet. All new regional resources are deployed here.')
param location string = resourceGroup().location

@description('Full resource ID of the existing subnet delegated to Microsoft.App/environments. The subnet is not modified.')
@minLength(1)
param agentSubnetId string

@description('Full resource ID of the existing private endpoint subnet. The subnet is not modified.')
@minLength(1)
param privateEndpointSubnetId string

@description('Resource group containing the existing private DNS zones, including Azure Monitor zones.')
@minLength(1)
param dnsZonesResourceGroupName string

@description('Subscription containing the existing private DNS zones. Supply a bare subscription GUID.')
param dnsZonesSubscriptionId string = subscription().subscriptionId

@description('Lowercase alphanumeric prefix for resource names.')
@minLength(2)
@maxLength(10)
param resourceNamePrefix string = 'aifoundry'

@description('Name of the model to deploy. Model availability and quota must be checked in the target region.')
param modelName string = 'gpt-4o'

@description('Model provider.')
param modelFormat string = 'OpenAI'

@description('Model version.')
param modelVersion string = '2024-11-20'

@description('Model deployment SKU.')
param modelSkuName string = 'GlobalStandard'

@description('Model deployment capacity in units of the selected SKU.')
@minValue(1)
param modelCapacity int = 1

@description('Deploy the project capability host and its post-provisioning data-plane role assignments. Set false for the infrastructure phase, then true in a subsequent deployment after initial RBAC has propagated.')
param deployCapabilityHost bool = true

var suffix = substring(uniqueString(resourceGroup().id), 0, 6)
var invalidPrefixCharacters = filter(
  range(0, length(resourceNamePrefix)),
  i => !contains('abcdefghijklmnopqrstuvwxyz0123456789', substring(resourceNamePrefix, i, 1))
)
var validatedResourceNamePrefix = empty(invalidPrefixCharacters)
  ? resourceNamePrefix
  : fail('resourceNamePrefix must contain only lowercase letters and digits.')
var accountName = '${validatedResourceNamePrefix}${suffix}'
var projectName = 'project${suffix}'
var monitorDnsZones = {
  'privatelink.monitor.azure.com': dnsZonesResourceGroupName
  'privatelink.oms.opinsights.azure.com': dnsZonesResourceGroupName
  'privatelink.ods.opinsights.azure.com': dnsZonesResourceGroupName
  'privatelink.agentsvc.azure-automation.net': dnsZonesResourceGroupName
}

resource storage 'Microsoft.Storage/storageAccounts@2023-05-01' = {
  name: '${accountName}storage'
  location: location
  kind: 'StorageV2'
  sku: {
    name: 'Standard_ZRS'
  }
  properties: {
    allowSharedKeyAccess: false
    allowBlobPublicAccess: false
    minimumTlsVersion: 'TLS1_2'
    supportsHttpsTrafficOnly: true
    networkAcls: {
      defaultAction: 'Deny'
      bypass: 'AzureServices'
    }
  }
}

resource cosmos 'Microsoft.DocumentDB/databaseAccounts@2024-11-15' = {
  name: '${accountName}cosmosdb'
  location: location
  kind: 'GlobalDocumentDB'
  properties: {
    databaseAccountOfferType: 'Standard'
    enableFreeTier: false
    disableLocalAuth: true
    publicNetworkAccess: 'Disabled'
    enableAutomaticFailover: false
    enableMultipleWriteLocations: false
    consistencyPolicy: {
      defaultConsistencyLevel: 'Session'
    }
    locations: [
      {
        locationName: location
        failoverPriority: 0
        isZoneRedundant: false
      }
    ]
  }
}

resource search 'Microsoft.Search/searchServices@2025-05-01' = {
  name: '${accountName}search'
  location: location
  sku: {
    name: 'standard'
  }
  identity: {
    type: 'SystemAssigned'
  }
  properties: {
    replicaCount: 1
    partitionCount: 1
    hostingMode: 'default'
    semanticSearch: 'disabled'
    disableLocalAuth: false
    authOptions: {
      aadOrApiKey: {
        aadAuthFailureMode: 'http401WithBearerChallenge'
      }
    }
    publicNetworkAccess: 'disabled'
    networkRuleSet: {
      bypass: 'None'
    }
  }
}

resource account 'Microsoft.CognitiveServices/accounts@2025-06-01' = {
  name: accountName
  location: location
  kind: 'AIServices'
  sku: {
    name: 'S0'
  }
  identity: {
    type: 'SystemAssigned'
  }
  properties: {
    disableLocalAuth: false
    allowProjectManagement: true
    customSubDomainName: accountName
    publicNetworkAccess: 'Disabled'
    networkAcls: {
      defaultAction: 'Allow'
    }
    networkInjections: [
      {
        scenario: 'agent'
        subnetArmId: agentSubnetId
        useMicrosoftManagedNetwork: false
      }
    ]
  }
}

resource model 'Microsoft.CognitiveServices/accounts/deployments@2025-06-01' = {
  parent: account
  name: modelName
  sku: {
    name: modelSkuName
    capacity: modelCapacity
  }
  properties: {
    model: {
      format: modelFormat
      name: modelName
      version: modelVersion
    }
  }
}

module storageEndpoint 'modules/private-endpoint.bicep' = {
  name: 'storage-private-endpoint'
  params: {
    location: location
    resourceName: storage.name
    targetResourceId: storage.id
    groupId: 'blob'
    subnetId: privateEndpointSubnetId
    dnsZonesSubscriptionId: dnsZonesSubscriptionId
    dnsZonesResourceGroupName: dnsZonesResourceGroupName
    dnsZoneNames: [
      'privatelink.blob.core.windows.net'
    ]
  }
}

module cosmosEndpoint 'modules/private-endpoint.bicep' = {
  name: 'cosmos-private-endpoint'
  params: {
    location: location
    resourceName: cosmos.name
    targetResourceId: cosmos.id
    groupId: 'Sql'
    subnetId: privateEndpointSubnetId
    dnsZonesSubscriptionId: dnsZonesSubscriptionId
    dnsZonesResourceGroupName: dnsZonesResourceGroupName
    dnsZoneNames: [
      'privatelink.documents.azure.com'
    ]
  }
  dependsOn: [
    storageEndpoint
  ]
}

module searchEndpoint 'modules/private-endpoint.bicep' = {
  name: 'search-private-endpoint'
  params: {
    location: location
    resourceName: search.name
    targetResourceId: search.id
    groupId: 'searchService'
    subnetId: privateEndpointSubnetId
    dnsZonesSubscriptionId: dnsZonesSubscriptionId
    dnsZonesResourceGroupName: dnsZonesResourceGroupName
    dnsZoneNames: [
      'privatelink.search.windows.net'
    ]
  }
  dependsOn: [
    cosmosEndpoint
  ]
}

module accountEndpoint 'modules/private-endpoint.bicep' = {
  name: 'foundry-private-endpoint'
  params: {
    location: location
    resourceName: account.name
    targetResourceId: account.id
    groupId: 'account'
    subnetId: privateEndpointSubnetId
    dnsZonesSubscriptionId: dnsZonesSubscriptionId
    dnsZonesResourceGroupName: dnsZonesResourceGroupName
    dnsZoneNames: [
      'privatelink.cognitiveservices.azure.com'
      'privatelink.services.ai.azure.com'
      'privatelink.openai.azure.com'
    ]
  }
  dependsOn: [
    searchEndpoint
  ]
}

resource project 'Microsoft.CognitiveServices/accounts/projects@2025-06-01' = {
  parent: account
  name: projectName
  location: location
  identity: {
    type: 'SystemAssigned'
  }
  properties: {
    displayName: 'project'
    description: 'A project for the AI Foundry account with network secured deployed Agent'
  }
  dependsOn: [
    accountEndpoint
  ]
}

resource cosmosConnection 'Microsoft.CognitiveServices/accounts/projects/connections@2025-06-01' = {
  parent: project
  name: cosmos.name
  properties: {
    category: 'CosmosDB'
    target: cosmos.properties.documentEndpoint
    authType: 'AAD'
    metadata: {
      ApiType: 'Azure'
      ResourceId: cosmos.id
      location: location
    }
  }
}

resource storageConnection 'Microsoft.CognitiveServices/accounts/projects/connections@2025-06-01' = {
  parent: project
  name: storage.name
  properties: {
    category: 'AzureStorageAccount'
    target: storage.properties.primaryEndpoints.blob
    authType: 'AAD'
    metadata: {
      ApiType: 'Azure'
      ResourceId: storage.id
      location: location
    }
  }
}

resource searchConnection 'Microsoft.CognitiveServices/accounts/projects/connections@2025-06-01' = {
  parent: project
  name: search.name
  properties: {
    category: 'CognitiveSearch'
    target: 'https://${search.name}.search.windows.net'
    authType: 'AAD'
    metadata: {
      ApiType: 'Azure'
      ApiVersion: '2025-05-01-preview'
      ResourceId: search.id
      location: location
    }
  }
}

module cosmosOperator '../15-private-network-standard-agent-setup/modules-network-secured/cosmosdb-account-role-assignment.bicep' = {
  name: 'project-cosmos-operator'
  params: {
    cosmosDBName: cosmos.name
    projectPrincipalId: project.identity.principalId
  }
}

module storageContributor '../15-private-network-standard-agent-setup/modules-network-secured/azure-storage-account-role-assignment.bicep' = {
  name: 'project-storage-contributor'
  params: {
    azureStorageName: storage.name
    projectPrincipalId: project.identity.principalId
  }
}

module searchRoles '../15-private-network-standard-agent-setup/modules-network-secured/ai-search-role-assignments.bicep' = {
  name: 'project-search-roles'
  params: {
    aiSearchName: search.name
    projectPrincipalId: project.identity.principalId
  }
}

// Network injection automatically creates the account capability host. Only create the project host.
module projectCapabilityHost '../15-private-network-standard-agent-setup/modules-network-secured/add-project-capability-host.bicep' = if (deployCapabilityHost) {
  name: 'project-capability-host'
  params: {
    accountName: account.name
    projectName: project.name
    projectCapHost: 'caphostproj'
    cosmosDBConnection: cosmosConnection.name
    azureStorageConnection: storageConnection.name
    aiSearchConnection: searchConnection.name
  }
  dependsOn: [
    cosmosOperator
    storageContributor
    searchRoles
  ]
}

resource cosmosDataContributor 'Microsoft.DocumentDB/databaseAccounts/sqlRoleAssignments@2024-11-15' = if (deployCapabilityHost) {
  parent: cosmos
  name: guid(cosmos.id, project.id, 'cosmos-data-contributor')
  properties: {
    principalId: project.identity.principalId
    roleDefinitionId: '${cosmos.id}/sqlRoleDefinitions/00000000-0000-0000-0000-000000000002'
    scope: cosmos.id
  }
  dependsOn: [
    projectCapabilityHost
  ]
}

module projectWorkspaceId '../15-private-network-standard-agent-setup/modules-network-secured/format-project-workspace-id.bicep' = {
  name: 'format-project-workspace-id'
  params: {
    #disable-next-line BCP053
    projectWorkspaceId: project.properties.internalId
  }
}

module storageOwner '../15-private-network-standard-agent-setup/modules-network-secured/blob-storage-container-role-assignments.bicep' = if (deployCapabilityHost) {
  name: 'project-storage-owner'
  params: {
    storageName: storage.name
    aiProjectPrincipalId: project.identity.principalId
    workspaceId: projectWorkspaceId.outputs.projectWorkspaceIdGuid
  }
  dependsOn: [
    projectCapabilityHost
  ]
}

resource logAnalytics 'Microsoft.OperationalInsights/workspaces@2023-09-01' = {
  name: 'loganalytics-tracing-${suffix}'
  location: location
  properties: {
    sku: {
      name: 'PerGB2018'
    }
    retentionInDays: 30
  }
}

resource appInsights 'Microsoft.Insights/components@2020-02-02' = {
  name: 'appinsights-tracing-${suffix}'
  location: location
  kind: 'web'
  properties: {
    Application_Type: 'web'
    WorkspaceResourceId: logAnalytics.id
    publicNetworkAccessForIngestion: 'Disabled'
    publicNetworkAccessForQuery: 'Enabled'
  }
}

module monitorPrivateLink '../15-private-network-standard-agent-setup/modules-network-secured/monitor-private-link-scope.bicep' = {
  name: 'monitor-private-link'
  params: {
    location: location
    suffix: suffix
    appInsightsId: appInsights.id
    logAnalyticsId: logAnalytics.id
    vnetId: substring(privateEndpointSubnetId, 0, lastIndexOf(toLower(privateEndpointSubnetId), '/subnets/'))
    peSubnetId: privateEndpointSubnetId
    existingDnsZones: monitorDnsZones
    dnsZonesSubscriptionId: dnsZonesSubscriptionId
    existingBlobDnsZoneId: resourceId(
      dnsZonesSubscriptionId,
      dnsZonesResourceGroupName,
      'Microsoft.Network/privateDnsZones',
      'privatelink.blob.core.windows.net'
    )
  }
  dependsOn: [
    accountEndpoint
  ]
}

resource appInsightsConnection 'Microsoft.CognitiveServices/accounts/projects/connections@2025-06-01' = {
  parent: project
  name: appInsights.name
  properties: {
    category: 'AppInsights'
    target: appInsights.id
    authType: 'ApiKey'
    credentials: {
      key: appInsights.properties.ConnectionString
    }
    metadata: {
      ApiType: 'Azure'
      ResourceId: appInsights.id
      location: location
    }
  }
}

module monitoringRoles '../15-private-network-standard-agent-setup/modules-network-secured/application-insights-role-assignment.bicep' = {
  name: 'project-monitoring-roles'
  params: {
    appInsightsName: appInsights.name
    projectPrincipalId: project.identity.principalId
  }
}

output accountResourceId string = account.id
output projectResourceId string = project.id
output projectEndpoint string = 'https://${account.name}.services.ai.azure.com/api/projects/${project.name}'
output storageAccountResourceId string = storage.id
output cosmosDbAccountResourceId string = cosmos.id
output searchServiceResourceId string = search.id
output applicationInsightsResourceId string = appInsights.id
output logAnalyticsWorkspaceResourceId string = logAnalytics.id
output monitorPrivateLinkScopeResourceId string = monitorPrivateLink.outputs.amplsId
