variable "github_cd_launch_scopes" {
  description = "Environment-specific EC2 launch permissions for GitHub CD"
  type = map(object({
    launch_template_id = string
    ami_id             = string
    instance_type      = string
    security_group_id  = string
    subnet_ids         = list(string)
  }))
  default = {}
}

resource "aws_iam_role_policy" "github_cd_launch" {
  for_each = var.github_cd_launch_scopes

  name = "scoped-instance-launch"
  role = aws_iam_role.github_deploy[each.key].id

  policy = jsonencode({
    Version = "2012-10-17"

    Statement = [
      {
        Sid    = "AllowScopedLaunch"
        Effect = "Allow"
        Action = "ec2:RunInstances"

        Resource = concat([
          "arn:aws:ec2:${var.region}::image/${each.value.ami_id}",
          "arn:aws:ec2:${var.region}:${data.aws_caller_identity.current.account_id}:security-group/${each.value.security_group_id}",
          "arn:aws:ec2:${var.region}:${data.aws_caller_identity.current.account_id}:launch-template/${each.value.launch_template_id}",
          "arn:aws:ec2:${var.region}:${data.aws_caller_identity.current.account_id}:volume/*",
          "arn:aws:ec2:${var.region}:${data.aws_caller_identity.current.account_id}:network-interface/*"
          ], [
          for subnet in each.value.subnet_ids :
          "arn:aws:ec2:${var.region}:${data.aws_caller_identity.current.account_id}:subnet/${subnet}"
        ])

        Condition = {
          ArnEquals = {
            "ec2:LaunchTemplate" = "arn:aws:ec2:${var.region}:${data.aws_caller_identity.current.account_id}:launch-template/${each.value.launch_template_id}"
          }
        }
      },
      {
        Sid      = "AllowApprovedInstanceType"
        Effect   = "Allow"
        Action   = "ec2:RunInstances"
        Resource = "arn:aws:ec2:${var.region}:${data.aws_caller_identity.current.account_id}:instance/*"

        Condition = {
          StringEquals = {
            "ec2:InstanceType" = each.value.instance_type
          }
          ArnEquals = {
            "ec2:LaunchTemplate" = "arn:aws:ec2:${var.region}:${data.aws_caller_identity.current.account_id}:launch-template/${each.value.launch_template_id}"
          }
        }
      },
      {
        Sid    = "AllowTagsDuringLaunch"
        Effect = "Allow"
        Action = "ec2:CreateTags"

        Resource = [
          "arn:aws:ec2:${var.region}:${data.aws_caller_identity.current.account_id}:instance/*",
          "arn:aws:ec2:${var.region}:${data.aws_caller_identity.current.account_id}:volume/*"
        ]

        Condition = {
          StringEquals = {
            "ec2:CreateAction"           = "RunInstances"
            "aws:RequestTag/Environment" = each.key
          }
        }
      }
    ]
  })
}
