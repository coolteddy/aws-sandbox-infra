output "vpc_id" {
  description = "Sandbox VPC ID."
  value       = module.vpc.vpc_id
}

output "vpc_cidr_block" {
  description = "Sandbox VPC CIDR block."
  value       = module.vpc.vpc_cidr_block
}

output "public_subnet_ids" {
  description = "Sandbox public subnet IDs."
  value       = module.vpc.public_subnet_ids
}

output "private_subnet_ids" {
  description = "Sandbox private subnet IDs."
  value       = module.vpc.private_subnet_ids
}

output "public_route_table_id" {
  description = "Sandbox public route table ID."
  value       = module.vpc.public_route_table_id
}

output "private_route_table_id" {
  description = "Sandbox private route table ID."
  value       = module.vpc.private_route_table_id
}

# output "sandbox_tgw_attachment_id" {
#   description = "Sandbox VPC attachment ID."
#   value       = aws_ec2_transit_gateway_vpc_attachment.sandbox.id
# }

output "tgw_test_instance_id" {
  description = "Temporary sandbox TGW test EC2 instance ID, or null when disabled."
  value       = var.create_tgw_test_instance ? module.tgw_test_ec2[0].instance_id : null
}

output "tgw_test_instance_private_ip" {
  description = "Temporary sandbox TGW test EC2 private IP, or null when disabled."
  value       = var.create_tgw_test_instance ? module.tgw_test_ec2[0].private_ip : null
}

output "tgw_test_instance_public_ip" {
  description = "Temporary sandbox TGW test EC2 public IP, or null when disabled."
  value       = var.create_tgw_test_instance ? module.tgw_test_ec2[0].public_ip : null
}

# Commented out alongside eks.tf — these depend on module.eks. Uncomment together.
# output "eks_cluster_name" {
#   description = "EKS cluster name — used with: aws eks update-kubeconfig --name <value>"
#   value       = module.eks.cluster_name
# }
#
# output "eks_cluster_endpoint" {
#   description = "EKS cluster endpoint"
#   value       = module.eks.cluster_endpoint
# }
#
# output "eks_cluster_oidc_issuer_url" {
#   description = "OIDC issuer URL — needed for IRSA in Session 6."
#   value       = module.eks.cluster_oidc_issuer_url
# }
