# Homelab Docker Server

Infraestructura reproducible de un servidor casero Linux (*Home Lab*) montado reutilizando un PC de sobremesa antiguo con **Ubuntu Server 26.04.1 LTS** y **Docker Compose**, diseñado para operar 24/7 con bajo consumo de recursos, aislamiento de red, copias de seguridad automatizadas y despliegue de una aplicación web full-stack.

[![Ubuntu Server](https://img.shields.io/badge/Ubuntu%20Server-26.04.1%20LTS-E95420?style=flat-square&labelColor=12171f&logo=ubuntu&logoColor=E95420)](https://ubuntu.com/download/server)
[![Docker](https://img.shields.io/badge/Docker-29.10.1-2496ED?style=flat-square&labelColor=12171f&logo=docker&logoColor=2496ED)](https://www.docker.com/)
[![Docker Compose](https://img.shields.io/badge/Compose-v5.8.1-2496ED?style=flat-square&labelColor=12171f&logo=docker&logoColor=2496ED)](https://docs.docker.com/compose/)
[![PostgreSQL](https://img.shields.io/badge/PostgreSQL-16%20Alpine-4169E1?style=flat-square&labelColor=12171f&logo=postgresql&logoColor=699ECA)](https://www.postgresql.org/)

> **Portfolio y código:** [jorgefuentes.dev](https://jorgefuentes.dev) · [github.com/jorgefuentess9](https://github.com/jorgefuentess9)

---

## Descripción del proyecto

Este repositorio documenta y empaqueta la configuración de infraestructura como código (IaC) necesaria para transformar una torre ATX en desuso en un servidor doméstico modular con 7 contenedores Docker en ejecución continua:

- **Stack de aplicación full-stack:** PostgreSQL 16 en red privada, API REST en Node 22 + Express + TypeScript y SPA en Angular 21 servida con `nginx:alpine` como proxy inverso (`/api/`).
- **Servicios de infraestructura:** nube privada de archivos con **FileBrowser**, gestión web de base de datos con **Adminer** y acceso SSH desde el navegador con **Apache Guacamole** (`guacamole` + `guacd`).
- **Operación y resiliencia:** dos redes Docker aisladas (`app_net` e `infra_net`), límites estrictos de RAM por servicio, endurecimiento para operación 24/7 (`systemd` + `udev`/`iw`) y backups diarios automatizados de PostgreSQL con retención de 14 días.

---

## Hardware reutilizado

| Componente | Especificación verificada | Notas técnicas |
| --- | --- | --- |
| **Formato / Fuente** | Torre ATX con fuente interna AC/220V (IEC C14) | Sin adaptador externo; operación diaria *headless* por SSH |
| **Placa base** | ASUS P8H77-M (BIOS 1306) | Soporte UEFI/BIOS y virtualización por hardware |
| **CPU** | Intel Core i5-3450 @ 3.10 GHz | 4 núcleos físicos / 4 hilos, VT-x habilitado |
| **Memoria RAM** | 8 GB DDR3 (1333 MHz) | ~7,4 GB útiles |
| **Almacenamiento** | HDD SATA 2 TB (WDC WD20EARX) | Volumen raíz LVM ampliado de 100 GB a **1,8 TB útiles** |
| **Red inalámbrica** | Adaptador USB Dual-Band 5 GHz (Realtek RTL8812BU) | 802.11ac, soporte nativo en kernel Linux 6.2+ (`rtw88_8822bu`) |
| **Sistema operativo** | Ubuntu Server 26.04.1 LTS | Kernel Linux `7.0.0-48-generic x86_64`, sin GUI ni cifrado LUKS |
| **Motor de contenedores** | Docker Engine 29.10.1 + Compose v5.8.1 | Instalados desde el repositorio oficial `apt` de Docker |

---

## Comparativa de rendimiento (Antes vs. Después)

Al sustituir el Windows 10 preinstalado por Ubuntu Server 26.04.1 LTS sin entorno gráfico y contenedores ligeros sobre Alpine/Linux, el mismo hardware pasó de estar saturado en reposo a alojar 7 servicios con amplio margen térmico y de memoria:

| Métrica | Antes (Windows 10) | Después (Ubuntu Server 26.04.1 LTS, Kernel 7.0) |
| --- | --- | --- |
| **RAM en reposo** | ~3,4 GB (~46 %) | **~4 %** (>7 GB libres) |
| **RAM con 7 contenedores activos** | No viable con fluidez | **~15 % total** (0 % swap, ~41 °C) |
| **Disco mecánico (WD20EARX)** | Saturado al 100 % (>100 ms de latencia media) | Sin cuello de botella en reposo (~0,6 % usado de 1,8 TB) |
| **Espacio útil en raíz (`/`)** | Partición de escritorio | Volumen LVM ampliado de 100 GB por defecto a **1,8 TB** |
| **Administración** | Local con monitor y teclado | 100 % remota por SSH y portal web (Apache Guacamole) |

---

## Arquitectura

La pila separa el tráfico en dos redes bridge de Docker: `app_net` (aislada para la aplicación y la base de datos) e `infra_net` (servicios de administración y entrada web). Ni PostgreSQL (`5432`), ni la API (`3000`), ni `guacd` (`4822`) publican puertos en el host.

```mermaid
flowchart LR
    Client["Cliente en red local (192.168.1.X)"]

    subgraph Host["Ubuntu Server 26.04.1 LTS (Host Docker)"]
        subgraph InfraNet["Red bridge: infra_net"]
            Web["app-web (Angular 21 + Nginx :8080)"]
            FB["filebrowser (:8081)"]
            Adminer["adminer (:8082)"]
            Guac["guacamole (:8085 /guacamole)"]
            Guacd["guacd (:4822 interno)"]
        end

        subgraph AppNet["Red bridge: app_net"]
            API["app-api (Node 22 + Express :3000 interno)"]
            DB[("app-db (PostgreSQL 16 :5432 interno)")]
        end

        SSH["OpenSSH Server (host.docker.internal:22)"]
        LVM[("Volumen LVM 1,8 TB (/data y /backups)")]
        Cron["Cron diario 03:30 (scripts/backup-db.sh)"]
    end

    Client -- "HTTP :8080" --> Web
    Client -- "HTTP :8081" --> FB
    Client -- "HTTP :8082" --> Adminer
    Client -- "HTTP :8085" --> Guac
    Client -- "SSH :22" --> SSH

    Web -- "Proxy inverso /api/" --> API
    API --> DB
    Adminer --> DB
    Guac --> Guacd
    Guacd -- "TCP :22 via host-gateway" --> SSH
    FB --> LVM
    Cron -- "pg_dump | gzip" --> DB
    Cron -- "Retención 14 días" --> LVM
```

---

## Servicios y límites de memoria

Todos los contenedores cuentan con `restart: unless-stopped` y límites explícitos de RAM (`mem_limit`) para evitar *OOM kills* sobre los 8 GB DDR3 del equipo. La suma máxima reservada entre los 7 servicios es de **2.176 MB** (~2,1 GB).

| Contenedor | Imagen / Stack | Red(es) | Puerto | `mem_limit` | Función |
| --- | --- | --- | --- | --- | --- |
| `app-db` | `postgres:16-alpine` | `app_net` | `5432` *(solo interno)* | 512 MB | Base de datos relacional PostgreSQL con `healthcheck` (`pg_isready`) |
| `app-api` | Node 22 + Express + TS | `app_net` | `3000` *(solo interno)* | 512 MB | API REST (`/api/health`), `NODE_OPTIONS="--max-old-space-size=384"` |
| `app-web` | Angular 21 + `nginx:alpine` | `app_net`, `infra_net` | `8080` (LAN) | 128 MB | Frontend SPA + proxy inverso `/api/` hacia `app-api` |
| `adminer` | `adminer:latest` | `app_net`, `infra_net` | `8082` (LAN) | 128 MB | Gestor web ligero para PostgreSQL |
| `filebrowser` | `filebrowser/filebrowser:s6` | `infra_net` | `8081` (LAN) | 256 MB | Nube privada de archivos sobre el volumen del servidor |
| `guacd` | `guacamole/guacd:latest` | `infra_net` | `4822` *(solo interno)* | 128 MB | Daemon proxy de protocolos (SSH/RDP) con `extra_hosts` al host |
| `guacamole` | `guacamole/guacamole:latest` | `infra_net` | `8085` (`/guacamole`) | 512 MB | Portal web de acceso remoto (`JAVA_OPTS="-Xmx384m"`) |

---

## Estructura del repositorio

```text
homelab-docker-server/
├── docker-compose.yml              # Orquestación de los 7 servicios, redes y límites de RAM
├── .env.example                    # Plantilla documentada de variables de entorno
├── .gitignore                      # Bloquea .env, *.db, *.sql.gz, backups/, data/ y credenciales XML
├── .gitattributes                  # Fuerza LF en scripts y archivos de configuración
├── filebrowser/
│   └── settings.json               # Configuración base válida para FileBrowser
├── guacamole/
│   ├── guacamole.properties        # Conexión interna hacia guacd:4822
│   └── user-mapping.example.xml    # Plantilla de conexión SSH hacia el host
├── scripts/
│   └── backup-db.sh                # Backup comprimido de PostgreSQL con retención de 14 días
└── README.md
```

---

## Guía rápida de despliegue

### 1. Preparación base del servidor Linux

Tras instalar Ubuntu Server 26.04.1 LTS con OpenSSH Server y Docker Engine + Compose desde el repositorio oficial de Docker:

```bash
# Ampliar el volumen lógico LVM por defecto (100 GB) al 100 % del disco disponible (1,8 TB)
sudo lvextend -l +100%FREE /dev/ubuntu-vg/ubuntu-lv
sudo resize2fs /dev/ubuntu-vg/ubuntu-lv
df -h /
```

### 2. Clonar y configurar variables de entorno

```bash
git clone https://github.com/jorgefuentess9/homelab-docker-server.git
cd homelab-docker-server

cp .env.example .env
chmod 600 .env
```

Genera credenciales seguras y edita `.env` (actualizando también `CORS_ORIGIN` con tu IP local `192.168.1.X`):

```bash
openssl rand -hex 16   # Para POSTGRES_PASSWORD y DATABASE_URL
openssl rand -hex 32   # Para JWT_SECRET
```

### 3. Inicializar archivos locales ignorados por Git

```bash
mkdir -p data backups
touch filebrowser/filebrowser.db

cp guacamole/user-mapping.example.xml guacamole/user-mapping.xml
chmod 600 guacamole/user-mapping.xml
# Edita guacamole/user-mapping.xml con tu usuario y contraseña reales
```

### 4. Desplegar los contenedores

- **Stack completo (infraestructura + aplicación full-stack):** coloca el código de tu aplicación (`backend/` y `frontend/`) en la ruta indicada en `APP_DIR` (`./app` por defecto) y ejecuta:

  ```bash
  docker compose up -d --build
  ```

- **Solo servicios de infraestructura (sin montar una aplicación propia):**

  ```bash
  docker compose up -d filebrowser guacd guacamole
  ```

### 5. Verificación rápida

```bash
docker compose ps
curl -s http://127.0.0.1:8080/api/health
docker logs filebrowser   # Muestra la contraseña inicial generada para el usuario admin
```

Accesos en la red local (sustituyendo `192.168.1.X` por la IP del servidor):

- **Aplicación web:** `http://192.168.1.X:8080`
- **FileBrowser:** `http://192.168.1.X:8081`
- **Adminer:** `http://192.168.1.X:8082`
- **Apache Guacamole:** `http://192.168.1.X:8085/guacamole`

---

## Estabilidad y operación 24/7

Para evitar caídas silenciosas en un PC de sobremesa conectado por Wi-Fi USB:

1. **Desactivar suspensión e hibernación en `systemd`:**

   ```bash
   sudo systemctl mask sleep.target suspend.target hibernate.target hybrid-sleep.target
   ```

2. **Desactivar ahorro de energía en la interfaz Wi-Fi y en el bus USB (`udev` + `iw`):**

   ```bash
   sudo apt install -y iw

   echo 'ACTION=="add", SUBSYSTEM=="net", KERNEL=="wl*", RUN+="/usr/sbin/iw dev $name set power_save off"' \
     | sudo tee /etc/udev/rules.d/70-wifi-powersave.rules > /dev/null

   # Evita autosuspend en el adaptador USB Realtek RTL8812BU (VID:PID genérico 0bda:b812)
   echo 'ACTION=="add", SUBSYSTEM=="usb", ATTR{idVendor}=="0bda", ATTR{idProduct}=="b812", TEST=="power/control", ATTR{power/control}="on"' \
     | sudo tee /etc/udev/rules.d/70-wifi-usb-on.rules > /dev/null

   # Aplicar en caliente sustituyendo <tu-interfaz-wifi> (consúltala con `ip link`)
   sudo iw dev <tu-interfaz-wifi> set power_save off
   ```

3. **Arranque desatendido tras cortes de luz:** instalación sin cifrado LUKS en disco y política `restart: unless-stopped` en todos los servicios para que el servidor vuelva a estar operativo automáticamente en ~30 segundos tras reiniciar.

---

## Backups automatizados de PostgreSQL

El script [`scripts/backup-db.sh`](scripts/backup-db.sh) automatiza copias de seguridad consistentes de PostgreSQL:

- Ejecución estricta con `set -euo pipefail` y `umask 077` (archivos legibles solo por el propietario).
- Volcado lógico mediante `docker exec ... pg_dump | gzip` a archivos `.sql.gz` con marca de tiempo.
- Verificación de integridad del archivo comprimido (`gzip -t`) y de que el volcado descomprimido no esté vacío, eliminando restos parciales en caso de error.
- Rotación automática que borra copias con más de **14 días** (`RETENTION_DAYS`).

### Programación en `cron` (diario a las 03:30)

```bash
chmod +x scripts/backup-db.sh

# Prueba manual inmediata
./scripts/backup-db.sh

# Programar ejecución diaria a las 03:30 (ajusta la ruta real del repositorio)
(crontab -l 2>/dev/null | grep -v backup-db.sh; echo "30 3 * * * /ruta/al/repo/scripts/backup-db.sh >> /ruta/al/repo/backups/backup.log 2>&1") | crontab -
```

### Restauración manual

```bash
gunzip -c backups/app_db_YYYY-MM-DD_HH-MM.sql.gz \
  | docker exec -i app-db psql -U app_user -d app_db
```

---

## Decisiones técnicas y problemas reales resueltos

- **Elección de chipset Wi-Fi para Linux:** se seleccionó un adaptador basado en **Realtek RTL8812BU** (`rtw88_8822bu` integrado de serie desde el kernel Linux 6.2+) y se descartaron modelos económicos basados en **AIC8800**, evitando compilar drivers externos tras cada actualización del kernel.
- **Ampliación del volumen LVM tras la instalación:** el instalador estándar de Ubuntu Server asigna por defecto 100 GB al volumen lógico raíz aunque el disco sea de 2 TB; se expandió el volumen lógico y el sistema de archivos `ext4` para aprovechar los 1,8 TB reales.
- **Error `unexpected end of JSON input` en FileBrowser:** montar un `settings.json` vacío (0 bytes) impide arrancar el contenedor; incluir un JSON mínimo válido en [`filebrowser/settings.json`](filebrowser/settings.json) resolvió el arranque limpio.
- **Conexión SSH al host desde Apache Guacamole:** aunque el portal web corre en `guacamole`, es el daemon `guacd` quien abre el socket TCP saliente; declarar `extra_hosts: ["host.docker.internal:host-gateway"]` en `guacd` permitió abrir sesiones SSH al host Ubuntu directamente desde el navegador.
- **Límites de heap en runtimes pesados:** combinar `mem_limit` a nivel de cgroup con `NODE_OPTIONS="--max-old-space-size=384"` en Node 22 y `JAVA_OPTS="-Xmx384m"` en la JVM de Guacamole evita que el recolector de basura supere el límite del contenedor.

---

## Roadmap

- [ ] **Acceso remoto seguro fuera de la LAN sin abrir puertos en el router:**
  - **Tailscale** para acceso privado punto a punto desde portátil y móvil.
  - **Cloudflare Tunnel + Cloudflare Access** para exponer servicios concretos bajo HTTPS con dominio propio y autenticación previa.
- [ ] **Automatización de despliegues y migraciones SQL** para actualizar la aplicación sin recrear el volumen `app_pgdata`.
- [ ] **Monitorización ligera** de contenedores, temperatura y espacio en disco con alertas básicas.

---

## Privacidad y seguridad

Este repositorio contiene únicamente plantillas y configuración de infraestructura. Todas las direcciones IP (`192.168.1.X`), nombres de usuario (`tu_usuario`), interfaces y contraseñas son valores genéricos de ejemplo. El archivo [`.gitignore`](.gitignore) bloquea explícitamente `.env`, bases de datos locales (`*.db`), volcados comprimidos (`*.sql.gz`), copias de seguridad (`backups/`) y credenciales reales (`guacamole/user-mapping.xml`).

---

## Autor

**Jorge Fuentes Aguilar**
- GitHub: [@jorgefuentess9](https://github.com/jorgefuentess9)
- Portfolio: [jorgefuentes.dev](https://jorgefuentes.dev)
