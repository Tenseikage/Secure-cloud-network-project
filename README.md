# Secure-by-Design AWS Web Architecture (Terraform)

Automated provisioning of an isolated web infrastructure on AWS (`eu-north-1`) according to the principle of least privilege.

## Architecture

- **VPC multi-AZ (`10.0.0.0/16`)** with strict separation between public DMZ and private subnet.
- **Public Subnets (DMZ) :** Host the Application Load Balancer (ALB) and the NAT Gateway.
- **Private Subnet :** Hosts the EC2 instance (Amazon Linux 2023) without a public IP address.
- **Security Group Chaining :** The web server only accepts HTTP traffic (port 80) from the ID of the ALB’s Security Group.
- **Controlled output :** Outbound system updates only via the NAT Gateway.


## Utilization


```bash
terraform init
terraform plan
terraform apply