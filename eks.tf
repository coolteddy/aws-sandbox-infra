# EKS learning cluster — commented out to destroy between sessions (cost rule,
# see EKS-LEARNING-PLAN.md). Uncomment and re-apply to resume a session.
#
# module "eks" {
#   source          = "git::https://github.com/coolteddy/aws-terraform-modules.git//modules/eks?ref=v1.1.0"
#
#   name            = "sandbox-eks-learning"
#   cluster_version = "1.34"
#   subnet_ids      = module.vpc.public_subnet_ids  # no NAT Gateway in this VPC — POC decision, see EKS-LEARNING-PLAN.md
#   vpc_id          = module.vpc.vpc_id
#
#   enable_addons   = false
#
#   cluster_endpoint_public_access        = true
#   cluster_endpoint_public_access_cidrs  = ["82.30.255.64/32"]
#   cluster_endpoint_private_access       = true
#
#   node_desired_size = 1
#   node_min_size     = 1
#   node_max_size     = 1
#
#   tags = {
#     Component = "eks-learning"
#   }
# }
