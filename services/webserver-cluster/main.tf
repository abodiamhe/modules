# Local values for the webserver cluster
locals {
  http_port    = 80
  any_port     = 0
  any_protocol = "-1"
  tcp_protocol = "tcp" # HTTP/HTTPS
  all_ips      = ["0.0.0.0/0"] # incoming request from any IP
}

# used to fetch the Terraform state output stored by another set of terraform configuration
data "terraform_remote_state" "db" {
  backend = "s3"

  config = {
    # Your bucket name
    bucket = "${var.db_remote_state_bucket}"
    key    = "${var.db_remote_state_key}" # read the file of databse's state
    region = "us-east-2"
  }
}

# specifies how to configure each EC2 instance in the ASG
resource "aws_launch_template" "example" {
  name_prefix   = "${var.cluster_name}-template"
  image_id      = "ami-00c110ece1fb90c0f"
  instance_type = var.instance_type
  # reference: tell the EC2 instance to use the security group
  vpc_security_group_ids = [aws_security_group.instance.id]

  # pass a script to instance to execute on boot
  # Render the User script as a template
  user_data = base64encode(templatefile("${path.module}/user-data.sh", {
    server_port = var.server_port
    db_address  = data.terraform_remote_state.db.outputs.address
    db_port     = data.terraform_remote_state.db.outputs.port
  }))

  # required when using a launch configuration with an auto scaling group.associate_public_ip_address
  lifecycle {
    create_before_destroy = true
  }
}

# ASG
resource "aws_autoscaling_group" "example" {
  name = "${var.cluster_name}-asg"

  # which VPC subnets the EC2 instances should be deployed
  vpc_zone_identifier = data.aws_subnets.default.ids

  # integration between the ASG and ALB: allowing target group to know the EC2 instance to send request
  target_group_arns = [aws_lb_target_group.asg.arn]
  health_check_type = "ELB" # use the target group's health check instead
  health_check_grace_period = 300

  min_size         = var.min_size
  max_size         = var.max_size
  desired_capacity = var.desired_capacity

  launch_template {
    id      = aws_launch_template.example.id
    version = "$Latest"
  }

  tag {
    key                 = "Name"
    value               = "terraform-asg-example"
    propagate_at_launch = true
  }
}

# security group to allow traffic incoming/outgoing from an EC2 instance
resource "aws_security_group" "instance" {
  # Sets the actual display name of the security group inside your AWS console
  name = "${var.cluster_name}-instance"

  
  ingress {
    from_port   = var.server_port
    to_port     = var.server_port
    protocol    = local.tcp_protocol         
    cidr_blocks = local.all_ips # incoming request from any IP
  }
}

# define an ALB
resource "aws_lb" "example" {
  name               = "${var.cluster_name}-alb"
  load_balancer_type = "application"
  # configures the lb to use all subnets in our default VPC
  subnets = data.aws_subnets.default.ids
  # use the alb security group
  security_groups = [aws_security_group.alb.id]
}

# define a listener for the ALB
resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.example.arn
  port              = local.http_port # listen on port
  protocol          = "HTTP"

  # By default, return a simple 404 page for request that don't match any rules
  default_action {
    type = "fixed-response"

    fixed_response {
      content_type = "text/plain"
      message_body = "404: page not found"
      status_code  = 404
    }
  }
}

# creating a target group for the ASG 
resource "aws_lb_target_group" "asg" {
  name     = "terraform-asg-example"
  port     = var.server_port
  protocol = "HTTP"
  vpc_id   = data.aws_vpc.default.id

  # health check the instances by periodically sending http request to each instance
  health_check {
    path                = "/"
    protocol            = "HTTP"
    matcher             = "200" # consider intance healthy
    interval            = 15
    timeout             = 3
    healthy_threshold   = 2
    unhealthy_threshold = 2
  }
}

# create a listener rules
resource "aws_lb_listener_rule" "asg" {
  listener_arn = aws_lb_listener.http.arn
  priority     = 100

  condition {
    path_pattern {
      values = ["*"] # request that match any path to the target group that contains the ASG
    }
  }

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.asg.arn
  }
}

# security group specifically for the ALB
resource "aws_security_group" "alb" {
  name = "${var.cluster_name}-alb"
}

# Allow inbound HTTP request 
resource "aws_security_group_rule" "allow_http_inbound" {
  type              = "ingress"
  security_group_id = aws_security_group.alb.id

  from_port   = local.http_port
  to_port     = local.http_port
  protocol    = local.tcp_protocol
  cidr_blocks = local.all_ips
}

# Allow all outbound request (so the lb can perform health check)
resource "aws_security_group_rule" "allow_http_outbound" {
  type              = "egress"
  security_group_id = aws_security_group.alb.id

  from_port   = local.any_port
  to_port     = local.any_port
  protocol    = local.any_protocol
  cidr_blocks = local.all_ips
}

# fetch default VPC in our aws account
data "aws_vpc" "default" {
  default = true
}

# look up the subnets(list of subnets) in the deafult vpc
data "aws_subnets" "default" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }
}

