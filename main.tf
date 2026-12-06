# Config of aws provider
terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

# 1. Configuration of aws provider
provider "aws" {
  region = "eu-north-1"
}

# 2. Isolated network (VPC - Virtual Private Cloud)
resource "aws_vpc" "secure_vpc" {
  cidr_block = "10.0.0.0/16"
  tags = { Name = "Portfolio-Secure-VPC" }
}

# 3. Public subnet "Public" (DMZ)
# This subnet will welcome the LB (Load Balancer)
resource "aws_subnet" "public_subnet_a" {
  vpc_id                  = aws_vpc.secure_vpc.id
  cidr_block              = "10.0.1.0/24"
  availability_zone       = "eu-north-1a"
  map_public_ip_on_launch = true # The resources will have a public IP
  tags = { Name = "Public-Subnet-A" }
}

resource "aws_subnet" "public_subnet_b" {
  vpc_id                  = aws_vpc.secure_vpc.id
  cidr_block              = "10.0.3.0/24"
  availability_zone       = "eu-north-1b"
  map_public_ip_on_launch = true # The resources will have a public IP
  tags = { Name = "Public-Subnet-B" }
}

# 4. Private subnet (The vault)
# This network will welcome the webserver and data
resource "aws_subnet" "private_subnet" {
  vpc_id                  = aws_vpc.secure_vpc.id
  cidr_block              = "10.0.2.0/24"
  map_public_ip_on_launch = false # No public IP for private subnet
  tags = { Name = "Private-Subnet" }
}

# 5. Public Firewall : Security Group du Load Balancer (DMZ)
resource "aws_security_group" "alb_sg" {
  name        = "public-loadbalancer-sg"
  description = "Allows web trafic from Internet"
  vpc_id      = aws_vpc.secure_vpc.id

  # Incoming traffic allowed (Internet -> Load Balancer)
  ingress {
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"] # 0.0.0.0/0 = Tout internet
  }
  egress { # Authorize the Load Balancer to send traffic to the outside
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# 6. Private Firewall : Security Group of the Web Server (The vault)
resource "aws_security_group" "web_server_sg" {
  name        = "private-web-sg"
  description = "Allows only trafinc from Load balancer"
  vpc_id      = aws_vpc.secure_vpc.id

  # Incoming traffic allowed (Load Balancer -> web server)
  ingress {
    from_port       = 80
    to_port         = 80
    protocol        = "tcp"
    # SECURE BY DESIGN : Instead of allowing IP addresses?
    # We allow only the Load Balancer to access the web server
    security_groups = [aws_security_group.alb_sg.id] 
  } 
  egress { # Authorize the sever to download updates
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# 7. La porte vers Internet (Internet Gateway)
resource "aws_internet_gateway" "igw" {
  vpc_id = aws_vpc.secure_vpc.id
  tags = { Name = "Portfolio-IGW" }
}

# 8.The public routing table (for the public subnet)
resource "aws_route_table" "public_rt" {
  vpc_id = aws_vpc.secure_vpc.id
  
  # All outgoing traffic (0.0.0.0/0) is directed to the Internet Gateway
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.igw.id
  }
  tags = { Name = "Public-RouteTable" }
}

# 9. Association of the public routing table to the public subnet
resource "aws_route_table_association" "public_assoc_a" {
  subnet_id      = aws_subnet.public_subnet_a.id
  route_table_id = aws_route_table.public_rt.id
}


resource "aws_route_table_association" "public_assoc_b" {
  subnet_id      = aws_subnet.public_subnet_b.id
  route_table_id = aws_route_table.public_rt.id
}

# 10. The NAT Gateway (Network Address Translation)
resource "aws_eip" "nat_eip" {
  domain = "vpc"

  depends_on = [aws_internet_gateway.igw]
}

resource "aws_nat_gateway" "private_nat" {
  allocation_id = aws_eip.nat_eip.id
  subnet_id     = aws_subnet.public_subnet_a.id

  depends_on = [aws_internet_gateway.igw]

  tags = { Name = "Private-NAT-Gateway" }
}

resource "aws_route_table" "private_rt" {
  vpc_id = aws_vpc.secure_vpc.id

  route {
    cidr_block     = "0.0.0.0/0"
    nat_gateway_id = aws_nat_gateway.private_nat.id
  }

  tags = { Name = "Private-RouteTable" }
}

resource "aws_route_table_association" "private_assoc" {
  subnet_id      = aws_subnet.private_subnet.id
  route_table_id = aws_route_table.private_rt.id
}

# 11. Search for the system image (Amazon Linux 2023)
data "aws_ami" "amazon_linux" {
  most_recent = true
  owners      = ["amazon"]
  filter {
    name   = "name"
    values = ["al2023-ami-2023.*-x86_64"]
  }
}

# 12. The private server (EC2 Instance)
resource "aws_instance" "web_server" {
  ami           = data.aws_ami.amazon_linux.id
  instance_type = "t3.micro" # 100% free tier eligible
  
  # We put it in the private subnet created previously
  subnet_id              = aws_subnet.private_subnet.id
  # On it attaches the Security Group strict created previously
  vpc_security_group_ids = [aws_security_group.web_server_sg.id]

  tags = { Name = "Private-Web-Server" }
  user_data = <<-EOF
              #!/bin/bash
              yum update -y
              yum install -y httpd
              echo "<h1>Bienvenue sur mon architecture Secure-by-Design !</h1>" > /var/www/html/index.html
              systemctl start httpd
              systemctl enable httpd
              EOF

}

#Load Balancer (ALB) to distribute traffic to the private web server
resource "aws_lb" "web_alb" {
  name               = "portfolio-web-alb"
  internal           = false
  load_balancer_type = "application"
  security_groups    = [aws_security_group.alb_sg.id]
  subnets            = [aws_subnet.public_subnet_a.id, aws_subnet.public_subnet_b.id]

  tags = { Name = "Web-ALB" }
}

# Target group which will receive the traffic from the ALB and forward it to the private web server
resource "aws_lb_target_group" "web_tg" {
  name     = "portfolio-web-tg"
  port     = 80
  protocol = "HTTP"
  vpc_id   = aws_vpc.secure_vpc.id

  health_check {
    path                = "/"
    interval            = 30
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 2
    matcher             = "200-299"
  }

  tags = { Name = "Web-TG" }
}

# Listener which will listen to the traffic on the ALB and forward it to the target group
resource "aws_lb_listener" "web_listener" {
  load_balancer_arn = aws_lb.web_alb.arn
  port              = "80"
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.web_tg.arn
  }
}

# The attachment : we attach our private EC2 instance to the target group
resource "aws_lb_target_group_attachment" "web_tg_attach" {
  target_group_arn = aws_lb_target_group.web_tg.arn
  target_id        = aws_instance.web_server.id
  port             = 80
}

# Final result : we have a private web server behind a public load balancer, with strict security groups and a secure architecture.
output "website_url" {
  value       = "http://${aws_lb.web_alb.dns_name}"
  description = "L'URL publique pour tester ton architecture"
}
