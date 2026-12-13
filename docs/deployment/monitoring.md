# Monitoring and incident response

The Terraform monitoring module creates a dashboard for ALB request/5XX/target health, EC2 CPU, and RDS CPU/connections. Alarms notify an SNS topic. Application logs use a configurable CloudWatch retention period. Email is optional and requires the recipient to confirm SNS's subscription message; no email address is stored here.

## First checks

1. Dashboard: compare request count, target response, unhealthy host count, and 5XX count.
2. ASG: inspect activity history and Instance Refresh status; verify desired/in-service count.
3. Target Group: inspect health-check reason and `/ready` result.
4. CloudWatch Logs: inspect application and bootstrap logs; logs must not contain DB credentials.
5. RDS: check connections/CPU and security-group reachability from app subnets.
6. If a rollout failed, verify the previous stable digest and runbook rollback result.

Thresholds and log retention are variables. CloudWatch native AWS metrics are used to avoid custom-metric charges. SNS delivery and alarm behavior remain unverified until deployed in an approved test account.
