########################################
# dev - cheapest viable shape, disposable
########################################

project     = "zayment"
environment = "dev"
aws_region  = "ap-south-1"

# Uncomment once the dev account ID is known; Terraform then refuses to apply
# this configuration anywhere else.
# allowed_account_ids = ["111111111111"]

owner       = "platform-engineering"
cost_center = "engineering-dev"

# Network - one NAT gateway shared across AZs keeps dev cheap.
vpc_cidr                 = "10.10.0.0/16"
az_count                 = 2
single_nat_gateway       = true
enable_ssm_endpoints     = false
flow_logs_retention_days = 14

# Application instance - Ubuntu 24.04 LTS on t3.micro.
instance_type                 = "t3.micro"
ami_id                        = ""
root_volume_size              = 20
enable_termination_protection = false
app_log_retention_days        = 14

# Reached over SSM, so no inbound rules at all. Add entries here when a load
# balancer or bastion security group needs to reach the instance.
app_ingress_rules = []

# Database - single AZ, short backup window, destroyable.
db_instance_class               = "db.t3.micro"
db_engine_version               = "16"
db_parameter_group_family       = "postgres16"
db_name                         = "zayment"
db_allocated_storage            = 20
db_max_allocated_storage        = 50
db_multi_az                     = false
db_backup_retention_period      = 1
db_deletion_protection          = false
db_skip_final_snapshot          = true
db_monitoring_interval          = 0
db_performance_insights_enabled = false
db_apply_immediately            = true

alert_email = ""
