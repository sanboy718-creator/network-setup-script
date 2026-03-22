#!/bin/bash
# Скрипт автоматической настройки сети по заданию Модуль 1
# Версия: 5.0 (финальная, с исправленными именами политик)
# Имя скрипта: ded
# Автор: au-team.irpo

set -e

# Цвета для вывода
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

log_info() { echo -e "${GREEN}[INFO]${NC} $1"; }
log_error() { echo -e "${RED}[ERROR]${NC} $1"; }
log_warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }
log_step() { echo -e "${BLUE}[STEP]${NC} $1"; }

# Проверка прав root
if [[ $EUID -ne 0 ]]; then
   log_error "Этот скрипт должен запускаться от root (sudo)"
   exit 1
fi

# Определение имени хоста
HOSTNAME=$(hostnamectl status --static)
log_info "Настройка устройства: $HOSTNAME"

# ============================================================================
# Функция настройки ISP
# ============================================================================
configure_isp() {
    log_step "Настройка ISP"
    
    # 1. Включение IP forwarding в sysctl.conf
    log_info "Включение IP forwarding..."
    sed -i 's/^#net.ipv4.ip_forward=1/net.ipv4.ip_forward=1/' /etc/sysctl.conf 2>/dev/null || true
    echo "net.ipv4.ip_forward=1" >> /etc/sysctl.conf
    sysctl -p /etc/sysctl.conf
    
    # 2. Настройка интерфейсов
    log_info "Настройка интерфейсов..."
    
    cat > /etc/sysconfig/network-scripts/ifcfg-enp0s3 << EOF
DEVICE=enp0s3
BOOTPROTO=dhcp
ONBOOT=yes
EOF

    cat > /etc/sysconfig/network-scripts/ifcfg-enp0s8 << EOF
DEVICE=enp0s8
BOOTPROTO=static
ONBOOT=yes
IPADDR=172.16.1.2
NETMASK=255.255.255.240
EOF

    cat > /etc/sysconfig/network-scripts/ifcfg-enp0s9 << EOF
DEVICE=enp0s9
BOOTPROTO=static
ONBOOT=yes
IPADDR=172.16.2.1
NETMASK=255.255.255.240
EOF

    ifup enp0s3 2>/dev/null || true
    ifup enp0s8 2>/dev/null || true
    ifup enp0s9 2>/dev/null || true
    
    # 3. Установка и настройка firewalld
    log_info "Установка и настройка firewalld..."
    dnf install -y firewalld
    systemctl start firewalld
    systemctl enable firewalld
    
    # 4. Назначение интерфейсов в зоны
    log_info "Назначение интерфейсов в зоны..."
    firewall-cmd --zone=external --change-interface=enp0s3 --permanent 2>/dev/null || true
    firewall-cmd --zone=internal --change-interface=enp0s8 --permanent 2>/dev/null || true
    firewall-cmd --zone=internal --change-interface=enp0s9 --permanent 2>/dev/null || true
    
    # 5. Включение маскарадинга в зоне external
    log_info "Включение маскарадинга в зоне external..."
    firewall-cmd --zone=external --add-masquerade --permanent 2>/dev/null || true
    
    # 6. Включение форвардинга в обеих зонах
    log_info "Включение форвардинга в зонах..."
    firewall-cmd --zone=external --add-forward --permanent 2>/dev/null || true
    firewall-cmd --zone=internal --add-forward --permanent 2>/dev/null || true
    
    # 7. Настройка политики (короткое имя lan2world, не более 18 символов)
    log_info "Настройка политики lan2world..."
    firewall-cmd --permanent --new-policy=lan2world 2>/dev/null || true
    firewall-cmd --permanent --policy=lan2world --add-ingress-zone=internal 2>/dev/null || true
    firewall-cmd --permanent --policy=lan2world --add-egress-zone=external 2>/dev/null || true
    firewall-cmd --permanent --policy=lan2world --set-target=ACCEPT 2>/dev/null || true
    
    # 8. Разрешение SSH в internal зоне
    firewall-cmd --zone=internal --add-service=ssh --permanent 2>/dev/null || true
    
    # 9. Перезагрузка и проверка
    firewall-cmd --reload
    
    # 10. Проверка настроек
    log_info "Проверка настроек firewalld..."
    firewall-cmd --get-active-zones
    firewall-cmd --zone=external --list-all
    firewall-cmd --zone=internal --list-all
    firewall-cmd --info-policy=lan2world 2>/dev/null || log_warn "Политика lan2world не создана"
    
    log_info "Настройка ISP завершена"
}

# ============================================================================
# Функция настройки HQ-RTR
# ============================================================================
configure_hq_rtr() {
    log_step "Настройка HQ-RTR"
    
    # 1. Включение IP forwarding
    log_info "Включение IP forwarding..."
    sed -i 's/^#net.ipv4.ip_forward=1/net.ipv4.ip_forward=1/' /etc/sysctl.conf 2>/dev/null || true
    echo "net.ipv4.ip_forward=1" >> /etc/sysctl.conf
    sysctl -p /etc/sysctl.conf
    
    # 2. Создание VLAN интерфейсов
    log_info "Создание VLAN интерфейсов..."
    ip link add link enp0s8 name enp0s8.100 type vlan id 100 2>/dev/null || true
    ip link add link enp0s8 name enp0s8.200 type vlan id 200 2>/dev/null || true
    ip link add link enp0s8 name enp0s8.999 type vlan id 999 2>/dev/null || true
    
    # 3. Настройка IP адресов
    log_info "Настройка IP адресов..."
    cat > /etc/sysconfig/network-scripts/ifcfg-enp0s3 << EOF
DEVICE=enp0s3
BOOTPROTO=static
ONBOOT=yes
IPADDR=172.16.1.1
NETMASK=255.255.255.240
GATEWAY=172.16.1.2
EOF

    cat > /etc/sysconfig/network-scripts/ifcfg-enp0s8.100 << EOF
DEVICE=enp0s8.100
VLAN=yes
BOOTPROTO=static
ONBOOT=yes
IPADDR=192.168.1.1
NETMASK=255.255.255.224
EOF

    cat > /etc/sysconfig/network-scripts/ifcfg-enp0s8.200 << EOF
DEVICE=enp0s8.200
VLAN=yes
BOOTPROTO=static
ONBOOT=yes
IPADDR=192.168.1.33
NETMASK=255.255.255.240
EOF

    cat > /etc/sysconfig/network-scripts/ifcfg-enp0s8.999 << EOF
DEVICE=enp0s8.999
VLAN=yes
BOOTPROTO=static
ONBOOT=yes
IPADDR=192.168.1.49
NETMASK=255.255.255.248
EOF

    ifup enp0s3 2>/dev/null || true
    ifup enp0s8.100 2>/dev/null || true
    ifup enp0s8.200 2>/dev/null || true
    ifup enp0s8.999 2>/dev/null || true
    
    # 4. Настройка firewalld
    log_info "Настройка firewalld на HQ-RTR..."
    dnf install -y firewalld
    systemctl start firewalld
    systemctl enable firewalld
    
    # Назначение интерфейсов в зоны
    firewall-cmd --zone=external --change-interface=enp0s3 --permanent 2>/dev/null || true
    firewall-cmd --zone=internal --change-interface=enp0s8.100 --permanent 2>/dev/null || true
    firewall-cmd --zone=internal --change-interface=enp0s8.200 --permanent 2>/dev/null || true
    firewall-cmd --zone=internal --change-interface=enp0s8.999 --permanent 2>/dev/null || true
    
    # Установка target ACCEPT для зон
    firewall-cmd --zone=external --set-target=ACCEPT --permanent 2>/dev/null || true
    firewall-cmd --zone=internal --set-target=ACCEPT --permanent 2>/dev/null || true
    
    # Включение форвардинга
    firewall-cmd --zone=external --add-forward --permanent 2>/dev/null || true
    firewall-cmd --zone=internal --add-forward --permanent 2>/dev/null || true
    
    # Разрешение SSH
    firewall-cmd --zone=internal --add-service=ssh --permanent 2>/dev/null || true
    
    # Политика lan2world
    firewall-cmd --permanent --new-policy=lan2world 2>/dev/null || true
    firewall-cmd --permanent --policy=lan2world --add-ingress-zone=internal 2>/dev/null || true
    firewall-cmd --permanent --policy=lan2world --add-egress-zone=external 2>/dev/null || true
    firewall-cmd --permanent --policy=lan2world --set-target=ACCEPT 2>/dev/null || true
    
    firewall-cmd --reload
    
    # 5. Настройка GRE туннеля
    log_info "Настройка GRE туннеля..."
    ip tunnel add tun0 mode gre remote 172.16.2.2 local 172.16.1.1 ttl 255 2>/dev/null || true
    ip addr add 10.0.0.1/30 dev tun0 2>/dev/null || true
    ip link set tun0 up
    
    # Добавление туннеля в зону trusted
    firewall-cmd --zone=trusted --add-interface=tun0 --permanent 2>/dev/null || true
    firewall-cmd --permanent --policy=lan2world --add-egress-zone=trusted 2>/dev/null || true
    
    # Разрешение GRE в зоне external
    firewall-cmd --zone=external --add-service=gre --permanent 2>/dev/null || true
    
    firewall-cmd --reload
    
    # 6. Настройка OSPF через FRR
    log_info "Настройка OSPF..."
    dnf install -y frr
    
    cat > /etc/frr/frr.conf << 'EOF'
hostname HQ-RTR
password P@ssw0rd
log syslog
!
router ospf
 ospf router-id 10.0.0.1
 network 10.0.0.0/30 area 0
 network 192.168.1.0/27 area 0
 network 192.168.1.32/28 area 0
 network 192.168.1.48/29 area 0
 area 0 authentication message-digest
!
interface tun0
 ip ospf authentication message-digest
 ip ospf message-digest-key 1 md5 P@ssw0rd
!
interface enp0s8.100
 no ip ospf enable
!
interface enp0s8.200
 no ip ospf enable
!
interface enp0s8.999
 no ip ospf enable
!
interface enp0s3
 no ip ospf enable
!
EOF
    
    systemctl enable frr
    systemctl start frr
    
    # 7. Настройка DHCP сервера
    log_info "Настройка DHCP сервера..."
    dnf install -y dhcp-server
    
    cat > /etc/dhcp/dhcpd.conf << EOF
option domain-name "au-team.irpo";
option domain-name-servers 192.168.1.2;

subnet 192.168.1.32 netmask 255.255.255.240 {
    range 192.168.1.34 192.168.1.46;
    option routers 192.168.1.33;
    option domain-name-servers 192.168.1.2;
    option domain-name "au-team.irpo";
}
EOF

    echo 'DHCPDARGS="enp0s8.200"' > /etc/sysconfig/dhcpd
    
    firewall-cmd --zone=internal --add-service=dhcp --permanent 2>/dev/null || true
    firewall-cmd --reload
    
    systemctl enable dhcpd
    systemctl start dhcpd
    
    # 8. Создание пользователя net_admin
    log_info "Создание пользователя net_admin..."
    useradd -m net_admin 2>/dev/null || true
    echo "net_admin:P@ssw0rd" | chpasswd
    usermod -aG wheel net_admin
    echo "net_admin ALL=(ALL) NOPASSWD: ALL" > /etc/sudoers.d/net_admin
    chmod 440 /etc/sudoers.d/net_admin
    
    log_info "Настройка HQ-RTR завершена"
}

# ============================================================================
# Функция настройки BR-RTR
# ============================================================================
configure_br_rtr() {
    log_step "Настройка BR-RTR"
    
    # 1. Включение IP forwarding
    log_info "Включение IP forwarding..."
    sed -i 's/^#net.ipv4.ip_forward=1/net.ipv4.ip_forward=1/' /etc/sysctl.conf 2>/dev/null || true
    echo "net.ipv4.ip_forward=1" >> /etc/sysctl.conf
    sysctl -p /etc/sysctl.conf
    
    # 2. Настройка IP адресов
    cat > /etc/sysconfig/network-scripts/ifcfg-enp0s3 << EOF
DEVICE=enp0s3
BOOTPROTO=static
ONBOOT=yes
IPADDR=172.16.2.2
NETMASK=255.255.255.240
GATEWAY=172.16.2.1
EOF

    cat > /etc/sysconfig/network-scripts/ifcfg-enp0s8 << EOF
DEVICE=enp0s8
BOOTPROTO=static
ONBOOT=yes
IPADDR=172.16.2.2
NETMASK=255.255.255.240
EOF

    ifup enp0s3 2>/dev/null || true
    ifup enp0s8 2>/dev/null || true
    
    # 3. Настройка firewalld
    log_info "Настройка firewalld на BR-RTR..."
    dnf install -y firewalld
    systemctl start firewalld
    systemctl enable firewalld
    
    # Назначение интерфейсов в зоны
    firewall-cmd --zone=external --change-interface=enp0s3 --permanent 2>/dev/null || true
    firewall-cmd --zone=internal --change-interface=enp0s8 --permanent 2>/dev/null || true
    
    # Установка target ACCEPT для зон
    firewall-cmd --zone=external --set-target=ACCEPT --permanent 2>/dev/null || true
    firewall-cmd --zone=internal --set-target=ACCEPT --permanent 2>/dev/null || true
    
    # Включение форвардинга
    firewall-cmd --zone=external --add-forward --permanent 2>/dev/null || true
    firewall-cmd --zone=internal --add-forward --permanent 2>/dev/null || true
    
    # Разрешение SSH
    firewall-cmd --zone=internal --add-service=ssh --permanent 2>/dev/null || true
    
    # Политика lan2world
    firewall-cmd --permanent --new-policy=lan2world 2>/dev/null || true
    firewall-cmd --permanent --policy=lan2world --add-ingress-zone=internal 2>/dev/null || true
    firewall-cmd --permanent --policy=lan2world --add-egress-zone=external 2>/dev/null || true
    firewall-cmd --permanent --policy=lan2world --set-target=ACCEPT 2>/dev/null || true
    
    firewall-cmd --reload
    
    # 4. Настройка GRE туннеля
    log_info "Настройка GRE туннеля..."
    ip tunnel add tun0 mode gre remote 172.16.1.1 local 172.16.2.2 ttl 255 2>/dev/null || true
    ip addr add 10.0.0.2/30 dev tun0 2>/dev/null || true
    ip link set tun0 up
    
    # Добавление туннеля в зону trusted
    firewall-cmd --zone=trusted --add-interface=tun0 --permanent 2>/dev/null || true
    firewall-cmd --permanent --policy=lan2world --add-egress-zone=trusted 2>/dev/null || true
    
    # Разрешение GRE в зоне external
    firewall-cmd --zone=external --add-service=gre --permanent 2>/dev/null || true
    
    firewall-cmd --reload
    
    # 5. Настройка OSPF через FRR
    log_info "Настройка OSPF..."
    dnf install -y frr
    
    cat > /etc/frr/frr.conf << 'EOF'
hostname BR-RTR
password P@ssw0rd
log syslog
!
router ospf
 ospf router-id 10.0.0.2
 network 10.0.0.0/30 area 0
 network 172.16.2.0/28 area 0
 area 0 authentication message-digest
!
interface tun0
 ip ospf authentication message-digest
 ip ospf message-digest-key 1 md5 P@ssw0rd
!
interface enp0s8
 no ip ospf enable
!
interface enp0s3
 no ip ospf enable
!
EOF
    
    systemctl enable frr
    systemctl start frr
    
    # 6. Создание пользователя net_admin
    log_info "Создание пользователя net_admin..."
    useradd -m net_admin 2>/dev/null || true
    echo "net_admin:P@ssw0rd" | chpasswd
    usermod -aG wheel net_admin
    echo "net_admin ALL=(ALL) NOPASSWD: ALL" > /etc/sudoers.d/net_admin
    chmod 440 /etc/sudoers.d/net_admin
    
    log_info "Настройка BR-RTR завершена"
}

# ============================================================================
# Функция настройки HQ-SRV
# ============================================================================
configure_hq_srv() {
    log_step "Настройка HQ-SRV"
    
    # Настройка VLAN интерфейса
    ip link add link enp0s8 name enp0s8.100 type vlan id 100 2>/dev/null || true
    
    cat > /etc/sysconfig/network-scripts/ifcfg-enp0s8.100 << EOF
DEVICE=enp0s8.100
VLAN=yes
BOOTPROTO=static
ONBOOT=yes
IPADDR=192.168.1.2
NETMASK=255.255.255.224
GATEWAY=192.168.1.1
DNS1=192.168.1.2
EOF

    ifup enp0s8.100 2>/dev/null || true
    
    # Настройка firewalld
    dnf install -y firewalld
    systemctl start firewalld
    systemctl enable firewalld
    
    firewall-cmd --zone=internal --add-interface=enp0s8.100 --permanent 2>/dev/null || true
    firewall-cmd --zone=internal --add-service=ssh --permanent 2>/dev/null || true
    firewall-cmd --zone=internal --add-port=2026/tcp --permanent 2>/dev/null || true
    firewall-cmd --reload
    
    # Создание пользователя sshuser
    log_info "Создание пользователя sshuser..."
    useradd -u 2026 -m sshuser 2>/dev/null || true
    echo "sshuser:P@ssw0rd" | chpasswd
    echo "sshuser ALL=(ALL) NOPASSWD: ALL" > /etc/sudoers.d/sshuser
    chmod 440 /etc/sudoers.d/sshuser
    
    # Настройка SSH
    log_info "Настройка SSH..."
    sed -i 's/#Port 22/Port 2026/' /etc/ssh/sshd_config
    sed -i 's/#PermitRootLogin yes/PermitRootLogin no/' /etc/ssh/sshd_config
    echo "AllowUsers sshuser" >> /etc/ssh/sshd_config
    echo "MaxAuthTries 2" >> /etc/ssh/sshd_config
    echo "Banner /etc/ssh/banner.txt" >> /etc/ssh/sshd_config
    
    cat > /etc/ssh/banner.txt << EOF
Authorized access only
Unauthorized access is prohibited
EOF
    
    systemctl restart sshd
    
    # Настройка DNS сервера
    log_info "Настройка DNS сервера..."
    dnf install -y bind bind-utils
    
    cat > /etc/named.conf << 'EOF'
options {
    listen-on port 53 { 192.168.1.2; 127.0.0.1; };
    directory "/var/named";
    allow-query { 192.168.1.0/27; 192.168.1.32/28; 172.16.2.0/28; localhost; };
    recursion yes;
    forwarders {
        77.88.8.7;
        77.88.8.3;
    };
};

zone "au-team.irpo" IN {
    type master;
    file "au-team.irpo.zone";
    allow-update { none; };
};

zone "1.168.192.in-addr.arpa" IN {
    type master;
    file "192.168.1.rev";
    allow-update { none; };
};
EOF

    cat > /var/named/au-team.irpo.zone << 'EOF'
$TTL 86400
@   IN  SOA     hq-srv.au-team.irpo. admin.au-team.irpo. (
            2026032201
            3600
            1800
            604800
            86400
)
@       IN  NS      hq-srv.au-team.irpo.
hq-srv  IN  A       192.168.1.2
hq-rtr  IN  A       192.168.1.1
hq-cli  IN  A       192.168.1.34
br-rtr  IN  A       172.16.2.2
br-srv  IN  A       172.16.2.10
EOF

    cat > /var/named/192.168.1.rev << 'EOF'
$TTL 86400
@   IN  SOA     hq-srv.au-team.irpo. admin.au-team.irpo. (
            2026032201
            3600
            1800
            604800
            86400
)
@       IN  NS      hq-srv.au-team.irpo.
2       IN  PTR     hq-srv.au-team.irpo.
1       IN  PTR     hq-rtr.au-team.irpo.
34      IN  PTR     hq-cli.au-team.irpo.
EOF

    chown named:named /var/named/au-team.irpo.zone
    chown named:named /var/named/192.168.1.rev
    
    firewall-cmd --zone=internal --add-service=dns --permanent 2>/dev/null || true
    firewall-cmd --reload
    
    systemctl enable named
    systemctl start named
    
    log_info "Настройка HQ-SRV завершена"
}

# ============================================================================
# Функция настройки BR-SRV
# ============================================================================
configure_br_srv() {
    log_step "Настройка BR-SRV"
    
    cat > /etc/sysconfig/network-scripts/ifcfg-enp0s8 << EOF
DEVICE=enp0s8
BOOTPROTO=static
ONBOOT=yes
IPADDR=172.16.2.10
NETMASK=255.255.255.240
GATEWAY=172.16.2.2
DNS1=192.168.1.2
EOF

    ifup enp0s8 2>/dev/null || true
    
    # Настройка firewalld
    dnf install -y firewalld
    systemctl start firewalld
    systemctl enable firewalld
    
    firewall-cmd --zone=internal --add-interface=enp0s8 --permanent 2>/dev/null || true
    firewall-cmd --zone=internal --add-service=ssh --permanent 2>/dev/null || true
    firewall-cmd --zone=internal --add-port=2026/tcp --permanent 2>/dev/null || true
    firewall-cmd --reload
    
    # Создание пользователя sshuser
    log_info "Создание пользователя sshuser..."
    useradd -u 2026 -m sshuser 2>/dev/null || true
    echo "sshuser:P@ssw0rd" | chpasswd
    echo "sshuser ALL=(ALL) NOPASSWD: ALL" > /etc/sudoers.d/sshuser
    chmod 440 /etc/sudoers.d/sshuser
    
    # Настройка SSH
    log_info "Настройка SSH..."
    sed -i 's/#Port 22/Port 2026/' /etc/ssh/sshd_config
    sed -i 's/#PermitRootLogin yes/PermitRootLogin no/' /etc/ssh/sshd_config
    echo "AllowUsers sshuser" >> /etc/ssh/sshd_config
    echo "MaxAuthTries 2" >> /etc/ssh/sshd_config
    echo "Banner /etc/ssh/banner.txt" >> /etc/ssh/sshd_config
    
    cat > /etc/ssh/banner.txt << EOF
Authorized access only
Unauthorized access is prohibited
EOF
    
    systemctl restart sshd
    
    log_info "Настройка BR-SRV завершена"
}

# ============================================================================
# Функция настройки HQ-CLI
# ============================================================================
configure_hq_cli() {
    log_step "Настройка HQ-CLI"
    
    ip link add link enp0s8 name enp0s8.200 type vlan id 200 2>/dev/null || true
    
    cat > /etc/sysconfig/network-scripts/ifcfg-enp0s8.200 << EOF
DEVICE=enp0s8.200
VLAN=yes
BOOTPROTO=dhcp
ONBOOT=yes
EOF

    ifup enp0s8.200 2>/dev/null || true
    
    # Настройка firewalld
    dnf install -y firewalld
    systemctl start firewalld
    systemctl enable firewalld
    
    firewall-cmd --zone=internal --add-interface=enp0s8.200 --permanent 2>/dev/null || true
    firewall-cmd --reload
    
    log_info "Настройка HQ-CLI завершена"
}

# ============================================================================
# Функция создания отчета
# ============================================================================
generate_report() {
    log_step "Создание отчета о настройке"
    
    REPORT_FILE="/root/network_setup_report_$(date +%Y%m%d_%H%M%S).txt"
    
    cat > $REPORT_FILE << EOF
========================================
Отчет по настройке сети
Устройство: $HOSTNAME
Дата: $(date)
========================================

1. Информация о сетевых интерфейсах:
$(ip addr show)

2. Таблица маршрутизации:
$(ip route show)

3. Настройки firewalld:
$(firewall-cmd --list-all-zones 2>/dev/null || echo "firewalld не запущен")

4. Активные зоны:
$(firewall-cmd --get-active-zones 2>/dev/null)

5. Политики:
$(firewall-cmd --list-all-policies 2>/dev/null)

6. Состояние туннелей:
$(ip tunnel show)

7. OSPF соседи:
$(vtysh -c "show ip ospf neighbor" 2>/dev/null || echo "FRR не запущен")

8. DHCP статус:
$(systemctl status dhcpd --no-pager 2>/dev/null || echo "DHCP не настроен")

9. DNS статус:
$(systemctl status named --no-pager 2>/dev/null || echo "DNS не настроен")

10. SSH статус:
$(systemctl status sshd --no-pager)

11. Список пользователей:
$(grep -E "sshuser|net_admin" /etc/passwd)

========================================
Конец отчета
========================================
EOF

    log_info "Отчет сохранен в $REPORT_FILE"
}

# ============================================================================
# Функция проверки настроек
# ============================================================================
verify_configuration() {
    log_step "Проверка настроек"
    
    log_info "Проверка IP адресов..."
    ip addr show | grep -E "inet (192.168|172.16|10.0)" || log_warn "Не найдены ожидаемые IP адреса"
    
    log_info "Проверка IP forwarding..."
    cat /proc/sys/net/ipv4/ip_forward | grep 1 && log_info "IP forwarding включен" || log_warn "IP forwarding выключен"
    
    log_info "Проверка firewalld..."
    if systemctl is-active firewalld >/dev/null 2>&1; then
        log_info "firewalld активен"
        firewall-cmd --zone=external --query-masquerade && log_info "Маскарадинг включен" || log_warn "Маскарадинг выключен"
    else
        log_warn "firewalld не запущен"
    fi
    
    log_info "Проверка маршрутов..."
    ip route show | grep default || log_warn "Маршрут по умолчанию не найден"
    
    log_info "Проверка пользователей..."
    id sshuser 2>/dev/null && echo "Пользователь sshuser создан" || log_warn "Пользователь sshuser не найден"
    id net_admin 2>/dev/null && echo "Пользователь net_admin создан" || log_warn "Пользователь net_admin не найден"
    
    log_info "Проверка завершена"
}

# ============================================================================
# Основная логика выбора конфигурации
# ============================================================================
case "$HOSTNAME" in
    *ISP*)
        configure_isp
        verify_configuration
        generate_report
        ;;
    *HQ-RTR*)
        configure_hq_rtr
        verify_configuration
        generate_report
        ;;
    *BR-RTR*)
        configure_br_rtr
        verify_configuration
        generate_report
        ;;
    *HQ-SRV*)
        configure_hq_srv
        verify_configuration
        generate_report
        ;;
    *BR-SRV*)
        configure_br_srv
        verify_configuration
        generate_report
        ;;
    *HQ-CLI*)
        configure_hq_cli
        verify_configuration
        generate_report
        ;;
    *)
        log_error "Неизвестное устройство: $HOSTNAME"
        log_info "Доступные варианты: ISP, HQ-RTR, BR-RTR, HQ-SRV, BR-SRV, HQ-CLI"
        exit 1
        ;;
esac

log_info "Настройка устройства $HOSTNAME успешно завершена!"