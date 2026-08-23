# Session 5 — New user access. Commented out alongside eks.tf (depends on
# module.eks.cluster_name) — destroy between sessions, see EKS-LEARNING-PLAN.md.
# Uncomment together with eks.tf to resume.
#
# resource "aws_eks_access_entry" "test_scoped_user" {
#   cluster_name  = module.eks.cluster_name
#   principal_arn = var.test_user_role_arn
# }
#
# resource "aws_eks_access_policy_association" "test_scoped_user" {
#   cluster_name  = module.eks.cluster_name
#   principal_arn = var.test_user_role_arn
#   policy_arn    = "arn:aws:eks::aws:cluster-access-policy/AmazonEKSEditPolicy"
#
#   access_scope {
#     type       = "namespace"
#     namespaces = ["default"]
#   }
#
#   depends_on = [aws_eks_access_entry.test_scoped_user]
# }
