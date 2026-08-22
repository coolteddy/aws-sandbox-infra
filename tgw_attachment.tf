# locals {
#   permanent_tgw_routes = {
#     shared_services = var.shared_services_vpc_cidr
#   }

#   temporary_tgw_routes = length(var.tgw_test_account_ids) > 0 ? {
#     management = var.management_test_vpc_cidr
#   } : {}

#   tgw_routes = merge(local.permanent_tgw_routes, local.temporary_tgw_routes)
# }

# resource "aws_ec2_transit_gateway_vpc_attachment" "sandbox" {
#   transit_gateway_id = var.tgw_id
#   vpc_id             = module.vpc.vpc_id
#   subnet_ids         = module.vpc.private_subnet_ids

#   tags = {  
#     Name      = "sandbox-tgw-attachment"
#     Component = "network"
#   }
# }

# resource "aws_route" "public_to_tgw_cidrs" {
#   for_each = local.tgw_routes

#   route_table_id         = module.vpc.public_route_table_id
#   destination_cidr_block = each.value
#   transit_gateway_id     = var.tgw_id

#   depends_on = [aws_ec2_transit_gateway_vpc_attachment.sandbox]
# }

# resource "aws_route" "private_to_tgw_cidrs" {
#   for_each = local.tgw_routes

#   route_table_id         = module.vpc.private_route_table_id
#   destination_cidr_block = each.value
#   transit_gateway_id     = var.tgw_id

#   depends_on = [aws_ec2_transit_gateway_vpc_attachment.sandbox]
# }
