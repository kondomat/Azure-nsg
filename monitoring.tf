data "azurerm_network_watcher" "main" {
  name                = "NetworkWatcher_${azurerm_resource_group.main.location}"
  resource_group_name = "NetworkWatcherRG"

  depends_on = [azurerm_virtual_network.main]
}

resource "azurerm_storage_account" "flowlogs" {
  name                            = "st${var.project_name}${random_string.storage.result}"
  resource_group_name             = azurerm_resource_group.main.name
  location                        = azurerm_resource_group.main.location
  account_tier                    = "Standard"
  account_replication_type        = "LRS"
  account_kind                    = "StorageV2"
  min_tls_version                 = "TLS1_2"
  https_traffic_only_enabled      = true
  public_network_access_enabled   = true
  allow_nested_items_to_be_public = false

  tags = {
    purpose = "flowlogs"
    project = var.project_name
  }
}

resource "random_string" "storage" {
  length  = 6
  special = false
  upper   = false
}

resource "azurerm_storage_management_policy" "flowlogs" {
  storage_account_id = azurerm_storage_account.flowlogs.id

  rule {
    name    = "expire_flowlogs"
    enabled = true

    filters {
      blob_types = ["blockBlob"]
    }
    actions {
      base_blob {
        delete_after_days_since_modification_greater_than = 7
      }
    }
  }

  lifecycle {
    ignore_changes = [rule]
  }
}

resource "azurerm_log_analytics_workspace" "main" {
  name                = "law-${var.project_name}"
  location            = azurerm_resource_group.main.location
  resource_group_name = azurerm_resource_group.main.name
  sku                 = "PerGB2018"
  retention_in_days   = 30

  tags = {
    purpose = "flowlogs"
    project = var.project_name
  }
}

resource "azurerm_network_watcher_flow_log" "main" {
  name                 = "fl-${var.project_name}"
  network_watcher_name = data.azurerm_network_watcher.main.name
  resource_group_name  = data.azurerm_network_watcher.main.resource_group_name
  location             = azurerm_resource_group.main.location

  target_resource_id = azurerm_virtual_network.main.id
  storage_account_id = azurerm_storage_account.flowlogs.id
  enabled            = true
  version            = 2

  retention_policy {
    enabled = true
    days    = 7
  }

  traffic_analytics {
    enabled               = true
    workspace_id          = azurerm_log_analytics_workspace.main.workspace_id
    workspace_region      = azurerm_log_analytics_workspace.main.location
    workspace_resource_id = azurerm_log_analytics_workspace.main.id
    interval_in_minutes   = 60
  }

  tags = {
    project = var.project_name
  }
}