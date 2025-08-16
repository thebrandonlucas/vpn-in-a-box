#!/bin/bash

# Exit on any error
set -e

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
NC='\033[0m' # No Color

echo -e "${GREEN}WireGuard Easy with Caddy Setup Script${NC}"

# Check if running as root or with sudo
if [ "$(id -u)" != "0" ]; then
  echo -e "${RED}This script must be run as root or with sudo${NC}" 1>&2
  exit 1
fi

# Check if Bash is being used
if [ -z "$BASH_VERSION" ]; then
  echo -e "${RED}This script requires Bash. Run it with 'bash setup.sh'.${NC}" 1>&2
  exit 1
fi

# Prompt for domain name
read -p "Enter your domain name (e.g., wg-easy.example.com): " WG_DOMAIN
if [ -z "$WG_DOMAIN" ]; then
  echo -e "${RED}Domain name is required${NC}"
  exit 1
fi

# Prompt for password
read -p "Enter a password for the WireGuard Easy web UI: " WG_PASSWORD
echo
if [ -z "$WG_PASSWORD" ]; then
  echo -e "${RED}Password is required${NC}"
  exit 1
fi

# Install dependencies
echo -e "${GREEN}Installing dependencies...${NC}"
apt update && apt upgrade -y
apt install -y docker.io curl apache2-utils ufw linux-modules-extra-$(uname -r)

# Enable and start Docker
systemctl enable docker
systemctl start docker

# Install Docker Compose
curl -L "https://github.com/docker/compose/releases/latest/download/docker-compose-$(uname -s)-$(uname -m)" -o /usr/local/bin/docker-compose
chmod +x /usr/local/bin/docker-compose

# Generate bcrypt hash for password and escape $ symbols
echo -e "${GREEN}Generating bcrypt hash for password...${NC}"
BCRYPT_HASH=$(htpasswd -bnBC 10 "" "$WG_PASSWORD" | tr -d ':' | sed 's/\\$/\\\$\\\$/g')

# Create working directory
mkdir -p ~/wg-easy
cd ~/wg-easy
echo -e "${GREEN}Configuration files will be saved in: $(pwd)${NC}"

# Create docker-compose.yml
echo -e "${GREEN}Creating docker-compose.yml...${NC}"
cat >docker-compose.yml <<EOF
version: "3.8"
services:
  wg-easy:
    environment:
      WG_HOST: "${WG_DOMAIN}"
      PASSWORD_HASH: "${BCRYPT_HASH}"
      WG_PORT: 48320
      WG_DEFAULT_DNS: 1.1.1.1
    image: ghcr.io/wg-easy/wg-easy
    container_name: wg-easy
    volumes:
      - ~/.wg-easy:/etc/wireguard
    ports:
      - "48320:48320/udp"
      - "48321:48321/tcp"
    restart: unless-stopped
    cap_add:
      - NET_ADMIN
      - SYS_MODULE
    sysctls:
      - net.ipv4.ip_forward=1
      - net.ipv4.conf.all.src_valid_mark=1
    healthcheck:
      test: ["CMD", "curl", "-f", "http://localhost:51821"]
      interval: 30s
      timeout: 10s
      retries: 3
  caddy:
    image: caddy
    restart: unless-stopped
    ports:
      - "80:80"
      - "443:443"
      - "443:443/udp"
    volumes:
      - \$PWD/Caddyfile:/etc/caddy/Caddyfile
      - caddy_data:/data
      - caddy_config:/config
    depends_on:
      - wg-easy
    healthcheck:
      test: ["CMD", "caddy", "validate", "--config", "/etc/caddy/Caddyfile"]
      interval: 30s
      timeout: 10s
      retries: 3
volumes:
  caddy_data:
  caddy_config:
EOF

# Create Caddyfile
echo -e "${GREEN}Creating Caddyfile...${NC}"
cat >Caddyfile <<EOF
${WG_DOMAIN} {
    reverse_proxy wg-easy:51821
}
EOF

# Verify files were created
if [ -f "docker-compose.yml" ] && [ -f "Caddyfile" ]; then
  echo -e "${GREEN}Configuration files created successfully in $(pwd)${NC}"
else
  echo -e "${RED}Failed to create configuration files${NC}"
  exit 1
fi

# Validate docker-compose.yml
echo -e "${GREEN}Validating docker-compose.yml...${NC}"
docker-compose config --quiet || {
  echo -e "${RED}Invalid docker-compose.yml syntax${NC}"
  exit 1
}

# Configure firewall
echo -e "${GREEN}Configuring firewall...${NC}"
ufw allow 22/tcp # Allow SSH
ufw allow 48320/udp
ufw allow 80/tcp
ufw allow 443/tcp
ufw allow 443/udp
ufw --force enable

# Start services
echo -e "${GREEN}Starting services...${NC}"
docker-compose up -d

# Verify services
echo -e "${GREEN}Verifying services...${NC}"
docker ps

# Final instructions
echo -e "${GREEN}Setup complete!${NC}"
echo "Configuration files are located in: $(pwd)"
echo "Access the WireGuard Easy web UI at: https://${WG_DOMAIN}"
echo "Username: admin"
echo "Password: (the password you entered)"
echo -e "${GREEN}Ensure your domain's A record points to this server's public IP.${NC}"
