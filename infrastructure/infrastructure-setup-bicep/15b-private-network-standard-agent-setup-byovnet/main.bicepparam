using './main.bicep'

param location = 'eastus'
param agentSubnetId = '/subscriptions/<workload-subscription-id>/resourceGroups/<network-resource-group>/providers/Microsoft.Network/virtualNetworks/<vnet-name>/subnets/<agent-subnet-name>'
param privateEndpointSubnetId = '/subscriptions/<workload-subscription-id>/resourceGroups/<network-resource-group>/providers/Microsoft.Network/virtualNetworks/<vnet-name>/subnets/<private-endpoint-subnet-name>'
param dnsZonesResourceGroupName = '<private-dns-resource-group>'
param dnsZonesSubscriptionId = '<infrastructure-subscription-id>'

param resourceNamePrefix = 'aifoundry'
param modelName = 'gpt-4o'
param modelFormat = 'OpenAI'
param modelVersion = '2024-11-20'
param modelSkuName = 'GlobalStandard'
param modelCapacity = 1

// For staged deployment, use false for infrastructure, then true after initial RBAC propagates.
param deployCapabilityHost = true
