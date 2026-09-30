output "web_public_ip" {
  description = "Public IP of the Web VM (nginx80, ssh22)"
  value       = azurerm_public_ip.web.ip_address
}

output "web_private_ip" {
  description = "Public IP of the web VM (nginx on 80, SSH on 22 from admin IP)"
  value       = azurerm_network_interface.web.private_ip_address
}

output "app_private_ip" {
  description = "Private IP of the app VM"
  value       = azurerm_network_interface.app.private_ip_address
}

output "log_analytics_workspaces_id" {
  description = "Workspace GUID, used to run KQL from the CLI"
  value       = azurerm_log_analytics_workspace.main.workspace_id
}

output "flowlogs_storage_account" {
  description = "Storage account holding raw VNet flow log JSON"
  value       = azurerm_storage_account.flowlogs.name
}