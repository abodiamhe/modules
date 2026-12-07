# Output variable
# output "public_id" {
#   value = aws_instance.example.public_ip
#   description = "The public IP address of the web server"
# }

# Output variable for the ALB DNS name
output "alb_dns_name" {
  value       = aws_lb.example.dns_name
  description = "The domain name of the load balancer"
}

# ASG name output variable
output "asg_name" {
  value       = aws_autoscaling_group.example.name
  description = "The name of the auto scaling group"
}

output "alb_security_group_id" {
  value       = aws_security_group.alb.id
  description = "The ID of the security group attached to the load balancer"
}